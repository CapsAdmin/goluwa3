local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local pvars = import("goluwa/cli/pvars.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local system = import("goluwa/system.lua")
local terrain_layer_rules = import("goluwa/render3d/scatter/terrain_layer_rules.lua")
local vk = import("goluwa/bindings/vk.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Visual = import("goluwa/entities/components/visual.lua")
local Material = import("goluwa/render3d/material/material.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local BuddyPool = import("goluwa/render3d/model/buddy_pool.lua")
local scene_draw = import("goluwa/render3d/scene/draw.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local event = import("goluwa/event.lua")
local Entity = import("goluwa/entities/entity.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local ScatterSet = import("goluwa/render3d/scatter/set.lua")
local ViewPriority = import("goluwa/render3d/core/view_priority.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local grime_cache = import("goluwa/render3d/weather/grime_cache.lua")
local bridge = import("goluwa/render3d/scene/bridge.lua")
local scatter = {}
scatter.MAX_SURFACES = 512
scatter.SURFACE_RING = 4
scatter.MAX_JOBS = 2 ^ 20
scatter.JOB_ROW = 2 ^ 15
scatter.TILE_GROUPS_PER_ROW = 2 ^ 15
scatter.MIN_ROOM = 256
scatter.BAKE_CELLS = {64, 256, 1024}
scatter.BAKE_SPLIT = 1.5
scatter.PROBE_ABOVE = 2048
scatter.PROBE_ROOM = 1024
scatter.BAND_FIRST = 16
scatter.BAND_RATIO = 1.6
scatter.BAKE_BUDGET = 8
scatter.view_priority = ViewPriority.New()
scatter.MAX_UNITS = 16384
scatter.MAX_BAKED = 2 ^ 21
scatter.GROW_MARGIN = 1.5
scatter.BILLBOARD_REACH_UNIT = 0.25
scatter.TILE_CELLS = 32
scatter.MAX_LEVEL = 4
pvars.StartGroup("Rendering", "Scatter", {store = false, prefix = "feature_"})
local enabled = pvars.Setup2{
	key = "r_feature_scatter",
	default = true,
	help = "the models scattered over surfaces that ask for them, grass, rocks and trees",
}
pvars.EndGroup()
pvars.StartGroup("Rendering", "Scatter", {store = false, prefix = "scatter_"})
local billboards_enabled = pvars.Setup2{
	key = "r_scatter_billboards",
	default = true,
	help = "draw the prototypes that have a billboard as one past their billboard distance",
}
local lod_enabled = pvars.Setup2{
	key = "r_scatter_lod",
	default = true,
	help = "draw the coarse mesh level of detail of the models that have one between the full model and its billboard",
}
local billboard_scale = pvars.Setup2{
	key = "r_scatter_billboard_distance",
	default = 0.75,
	help = "scales the distances of the scatter prototypes that have a billboard: where the model gives way to it, and how far it reaches (4 times this, as a share of max_distance)",
}
local distance_scale = pvars.Setup2{
	key = "r_scatter_distance",
	default = 1,
	help = "scales how far everything scattered reaches, and the distance from which it thins out. what was placed by hand stays",
}
pvars.EndGroup()
local MAX_PROTOTYPES = ScatterSet.MAX_PROTOTYPES
local LAYER_RULES = {
	{"GetTerrainLayerSlopeMin", "slope_min"},
	{"GetTerrainLayerSlopeMax", "slope_max"},
	{"GetTerrainLayerSlopeBlend", "slope_blend"},
	{"GetTerrainLayerCoverSlope", "cover_slope"},
	{"GetTerrainLayerCoverStart", "cover_start"},
	{"GetTerrainLayerCoverRange", "cover_range"},
	{"GetTerrainLayerCoverPower", "cover_power"},
	{"GetTerrainLayerCoverBlend", "cover_blend"},
}
local ScatterSurface = ffi.typeof([[struct {
	float world[16];
	uint32_t addresses[4];
	uint32_t extras[4];
	uint32_t info[4];
	float layers[4];
	float slope_min[4];
	float slope_max[4];
	float slope_blend[4];
	float cover_slope[4];
	float cover_start[4];
	float cover_range[4];
	float cover_power[4];
	float cover_blend[4];
	int32_t blend[4];
	int32_t set[4];
	float params[4];
	float weathering[4];
	int32_t cavity[4];
}]])
local ScatterPrototype = ffi.typeof([[struct {
	float placement[4];
	float cluster[4];
	float slope[4];
	float altitude[4];
	float scale[4];
	float sink[4];
	float layers[4];
	float bounds[4];
	uint32_t info[4];
	uint32_t info2[4];
	float limits[4];
	float weathering[4];
	float weathering2[4];
}]])
local uint64_ptr = ffi.typeof("uint64_t *")
local int32_ptr = ffi.typeof("int32_t *")
local NO_STREAM = 0xFFFFFFFF
local buffers = nil

local function get_buffers()
	if buffers then return buffers end

	buffers = {
		surfaces = render.CreateBuffer{
			byte_size = ffi.sizeof(ScatterSurface) * scatter.MAX_SURFACES * scatter.SURFACE_RING,
			buffer_usage = {"storage_buffer"},
			memory_property = {"host_visible", "host_coherent"},
			label = "scatter surfaces",
		},
		prototypes = render.CreateBuffer{
			byte_size = ffi.sizeof(ScatterPrototype) * MAX_PROTOTYPES,
			buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
			memory_property = {"device_local"},
			label = "scatter prototypes",
		},
		jobs = render.CreateBuffer{
			byte_size = 16 * scatter.MAX_JOBS,
			buffer_usage = {"storage_buffer"},
			memory_property = {"device_local"},
			label = "scatter jobs",
		},
		baked = render.CreateBuffer{
			byte_size = 64 * scatter.MAX_BAKED,
			buffer_usage = {"storage_buffer", "transfer_src", "transfer_dst"},
			memory_property = {"device_local"},
			label = "scatter baked",
		},
		unit_counts = render.CreateBuffer{
			byte_size = 4 * scatter.MAX_UNITS,
			buffer_usage = {"storage_buffer", "transfer_dst", "transfer_src"},
			memory_property = {"device_local"},
			label = "scatter unit counts",
		},
		unit_counts_readback = render.CreateBuffer{
			byte_size = 4 * scatter.MAX_UNITS * scatter.SURFACE_RING,
			buffer_usage = {"transfer_dst"},
			memory_property = {"host_visible", "host_coherent", "host_cached"},
			label = "scatter unit counts readback",
		},
		units = render.CreateBuffer{
			byte_size = 16 * scatter.MAX_UNITS * scatter.SURFACE_RING,
			buffer_usage = {"storage_buffer"},
			memory_property = {"host_visible", "host_coherent"},
			label = "scatter units",
		},
		blocks = render.CreateBuffer{
			byte_size = 8 * (scatter.MAX_BAKED / 64) * scatter.SURFACE_RING,
			buffer_usage = {"storage_buffer"},
			memory_property = {"host_visible", "host_coherent"},
			label = "scatter blocks",
		},
		args = render.CreateBuffer{
			byte_size = 16,
			buffer_usage = {"storage_buffer", "indirect_buffer", "transfer_dst", "transfer_src"},
			memory_property = {"device_local"},
			label = "scatter args",
		},
	}
	buffers.surface_data = ffi.cast(ffi.typeof("$ *", ScatterSurface), buffers.surfaces:Map())
	buffers.prototype_memory = ffi.new("uint8_t[?]", buffers.prototypes.size)
	buffers.prototype_data = ffi.cast(ffi.typeof("$ *", ScatterPrototype), buffers.prototype_memory)
	buffers.unit_counts_data = ffi.cast("uint32_t *", buffers.unit_counts_readback:Map())
	buffers.units_data = ffi.cast("uint32_t *", buffers.units:Map())
	buffers.blocks_data = ffi.cast("uint32_t *", buffers.blocks:Map())
	return buffers
end

local function storage_buffer(binding_index, name, stage)
	return {
		type = "storage_buffer",
		binding_index = binding_index,
		stageFlags = stage,
		set_index = 0,
		args = function()
			local buffer = get_buffers()[name]
			return {buffer, buffer.size}
		end,
	}
end

local BINDING_SURFACES = 4
local BINDING_JOBS = 5
local BINDING_PROTOTYPES = 6
local BINDING_ARGS = 7
local BINDING_SCENE = 8
local BINDING_INSTANCES = 9
local BINDING_UNITS = 14
local BINDING_BLOCKS = 15
local BINDING_UNIT_COUNTS = 16
local RAY_QUERY = render.GetDevice().ray_query_supported
local COMMON_GLSL = glsl_common.GetNoiseGLSL() .. [[
	#define SCATTER_TILE_CELLS ]] .. scatter.TILE_CELLS .. [[

	#define SCATTER_MAX_LEVEL ]] .. scatter.MAX_LEVEL .. [[

	#define SCATTER_MAX_JOBS ]] .. scatter.MAX_JOBS .. [[u
	#define SCATTER_JOB_ROW ]] .. scatter.JOB_ROW .. [[u
	#define SCATTER_TILE_GROUPS_PER_ROW ]] .. scatter.TILE_GROUPS_PER_ROW .. [[u

	struct ScatterSurface {
		float4x4 world;
		uint4 addresses;
		uint4 extras;
		uint4 info;
		float4 layers;
		float4 slope_min;
		float4 slope_max;
		float4 slope_blend;
		float4 cover_slope;
		float4 cover_start;
		float4 cover_range;
		float4 cover_power;
		float4 cover_blend;
		int4 blend;
		int4 set;
		float4 params;
		float4 weathering;
		int4 cavity;
	};

	struct ScatterPrototype {
		float4 placement;
		float4 cluster;
		float4 slope;
		float4 altitude;
		float4 scale;
		float4 sink;
		float4 layers;
		float4 bounds;
		uint4 info;
		uint4 info2;
		float4 limits;
		float4 weathering;
		float4 weathering2;
	};

	uint scatter_pcg(uint v) {
		uint state = v * 747796405u + 2891336453u;
		uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
		return (word >> 22u) ^ word;
	}

	uint scatter_hash2(int2 c) {
		return scatter_pcg(uint(c.x) ^ scatter_pcg(uint(c.y) + 0x9e3779b9u));
	}

	float scatter_fbm(float2 p) {
		return value_noise2(p) * 0.55 +
			value_noise2(p * 2.13 + float2(17.1, -3.7)) * 0.3 +
			value_noise2(p * 4.37 + float2(-9.3, 21.4)) * 0.15;
	}

	float scatter_range(float x, float lo, float hi, float fade) {
		if (fade <= 0.0) return x >= lo && x <= hi ? 1.0 : 0.0;

		return smoothstep(lo - fade, lo, x) * (1.0 - smoothstep(hi, hi + fade, x));
	}

	int scatter_max_level(float cell_size) {
		return cell_size > 2.0 ? 0 : (cell_size > 0.7 ? 2 : SCATTER_MAX_LEVEL);
	}

	float2 scatter_cell_point(int2 cell, uint proto_index, float cell_size, int max_level, out float priority, out uint h) {
		int lx = cell.x == 0 ? max_level : firstbitlow(cell.x);
		int lz = cell.y == 0 ? max_level : firstbitlow(cell.y);
		int cell_level = min(min(lx, lz), max_level);
		h = scatter_hash2(cell) ^ scatter_pcg(proto_index + 0x51ed270bu);
		float level_scale = exp2(-2.0 * float(cell_level + 1));
		priority = cell_level == max_level ?
			pcg_unorm(h) * level_scale * 4.0 :
			level_scale * (1.0 + 3.0 * pcg_unorm(h));
		h = scatter_pcg(h);
		float2 jitter = float2(pcg_unorm(h), pcg_unorm(scatter_pcg(h ^ 0x68bc21ebu)));
		return (float2(cell) + jitter * float(1 << cell_level)) * cell_size;
	}

	float scatter_keep(ScatterPrototype proto, float d) {
		float r = proto.placement.z / max(d, 0.001);
		return min(r * r, 1.0) * (1.0 - smoothstep(proto.placement.y * 0.7, proto.placement.y, d));
	}
]]
local PROTOTYPES_GLSL = [[
	[vk::binding(]] .. BINDING_PROTOTYPES .. [[, 0)] StructuredBuffer<ScatterPrototype, Std430DataLayout> scatter_prototypes;
]]
local CONFORM_GLSL = RAY_QUERY and
	[[
	float4x4 scatter_conform(ScatterPrototype proto, float4x4 world) {
		if (proto.limits.z <= 0.0) return world;

		float size = length(world[0].xyz);
		float size_y = length(world[1].xyz);
		float3 x_axis = world[0].xyz / size;
		float3 up = world[1].xyz / size_y;
		float3 z_axis = world[2].xyz / size;
		float reach = proto.limits.z * size;
		float window = reach * 1.5;
		float3 sample_directions[4] = float3[4](x_axis, -x_axis, z_axis, -z_axis);
		float heights[4];

		for (int i = 0; i < 4; i++) {
			float3 edge = world[3].xyz + sample_directions[i] * reach;
			RayQuery<RAY_FLAG_NONE> ground;
			ground.TraceRayInline(scatter_scene, RAY_FLAG_FORCE_OPAQUE, 0xFF, ray_desc(edge + up * window, 0.0, -up, window * 2.0));

			while (ground.Proceed()) {}

			heights[i] = 0.0;

			if (ground.CommittedStatus() != COMMITTED_NOTHING) {
				heights[i] = window - ground.CommittedRayT();
			}

			if (abs(heights[i]) > 0.6 * proto.limits.z * size_y) return world;
		}

		float3 conformed_up = normalize(up - x_axis * ((heights[0] - heights[1]) / (2.0 * reach)) - z_axis * ((heights[2] - heights[3]) / (2.0 * reach)));
		float3 conformed_x = normalize(x_axis - conformed_up * dot(x_axis, conformed_up));
		world[0].xyz = conformed_x * size;
		world[1].xyz = conformed_up * size_y;
		world[2].xyz = cross(conformed_x, conformed_up) * size;
		// a rigid model on curved ground floats on one side unless it sinks to the lowest of the two curvatures
		world[3].xyz += up * min(0.0, min(heights[0] + heights[1], heights[2] + heights[3]) * 0.5);
		return world;
	}
]] or
	""
-- how much a weathering prototype grows at a point: how far the surface has weathered past the prototype's start age,
-- times where it is: a nook (horizontal rays at the prototype's wall height find a wall foot or a corner), a low spot (the
-- ground around is higher: the foot of a step or wall, a sunken joint, a gap), a crevice of the texture's relief or
-- anywhere, gated by how much sky it sees; 1 for other prototypes
local WEATHERING_GLSL = [[
	float scatter_weathering(ScatterSurface s, ScatterPrototype proto, float3 root, float3 normal, float2 uv) {
		if (proto.weathering.x < 0.0) return 1.0;

		float age = smoothstep(proto.weathering2.y, min(proto.weathering2.y + 0.3, 1.0), s.weathering.x) * s.weathering.x;

		if (age <= 0.0) return 0.0;

		float place = proto.weathering.z;

		if (proto.weathering.y > 0.0 && s.cavity.x >= 0 && s.weathering.z > 0.0) {
			// only where the relief is a visible crack or joint, so growth comes out of it rather than the surface beside it
			float cavity = TEXTURE(s.cavity.x).SampleLevel(uv, 1.0)[s.cavity.y] * s.weathering.z;
			place = max(place, smoothstep(0.1, 0.3, cavity) * proto.weathering.y);
		}
]] .. (
		RAY_QUERY and
		[[

		float3 b1, b2;
		scatter_basis(normal, b1, b2);

		if (proto.weathering.x > 0.0) {
			const float REACH = 0.45;
			float nearest = 0.0;
			float second = 0.0;

			for (int i = 0; i < 6; i++) {
				float angle = float(i) * 1.0471976;
				float3 dir = b1 * cos(angle) + b2 * sin(angle);
				RayQuery<RAY_FLAG_NONE> side;
				side.TraceRayInline(scatter_scene, RAY_FLAG_FORCE_OPAQUE, 0xFF, ray_desc(root + normal * max(proto.weathering2.w, 0.04), 0.0, dir, REACH));

				while (side.Proceed()) {}

				if (side.CommittedStatus() != COMMITTED_NOTHING) {
					float close = 1.0 - side.CommittedRayT() / REACH;
					close *= close;
					second = max(second, min(nearest, close));
					nearest = max(nearest, close);
				}
			}

			// a wall close by is a nook, a corner (two walls) a deeper one
			place = max(place, clamp(nearest * 0.8 + second * 0.4, 0.0, 1.0) * proto.weathering.x);
		}

		if (proto.weathering2.x > 0.0) {
			// dirt and seeds collect where the ground around is higher: ray down onto a ring around the point, a side is
			// raised when it is more than a centimetre above it; raised on opposite sides is a trough (a gap, a joint)
			const float RING = 0.06;
			const float ABOVE = 0.1;
			float raised[8];

			for (int i = 0; i < 8; i++) {
				float angle = float(i) * 0.7853982;
				float3 from = root + (b1 * cos(angle) + b2 * sin(angle)) * RING + normal * ABOVE;
				RayQuery<RAY_FLAG_NONE> down;
				down.TraceRayInline(scatter_scene, RAY_FLAG_FORCE_OPAQUE, 0xFF, ray_desc(from, 0.0, -normal, ABOVE * 2.0));

				while (down.Proceed()) {}

				bool hit = down.CommittedStatus() != COMMITTED_NOTHING;
				raised[i] = hit ? smoothstep(0.008, 0.03, ABOVE - down.CommittedRayT()) : 0.0;
			}

			float low = 0.0;
			float trough = 0.0;

			for (int i = 0; i < 4; i++) {
				low = max(low, max(raised[i], raised[i + 4]));
				trough = max(trough, min(raised[i], raised[i + 4]));
			}

			place = max(place, max(trough, low * 0.6) * proto.weathering2.x);
		}

		if (proto.weathering2.z > 0.0 && place > 0.0) {
			// plants need light: indoors, under a canopy or a bridge they do not grow
			float open = 0.0;

			for (int i = 0; i < 5; i++) {
				float angle = float(i) * 1.2566371;
				float3 dir = i == 0 ? float3(0.0, 1.0, 0.0) : normalize(float3(cos(angle), 1.4, sin(angle)));
				RayQuery<RAY_FLAG_NONE> sky;
				sky.TraceRayInline(scatter_scene, RAY_FLAG_FORCE_OPAQUE, 0xFF, ray_desc(root + normal * 0.05, 0.0, dir, 40.0));

				while (sky.Proceed()) {}

				open += sky.CommittedStatus() == COMMITTED_NOTHING ? 0.2 : 0.0;
			}

			place *= lerp(1.0, smoothstep(0.15, 0.7, open), proto.weathering2.z);
		}
]] or
		""
	) .. [[

		return age * clamp(place, 0.0, 1.0) * lerp(1.0, min(s.weathering.y * 1.5, 1.0), proto.weathering.w);
	}
]]
local COMPUTE_GLSL = COMMON_GLSL .. PROTOTYPES_GLSL .. [[
	[vk::binding(]] .. BINDING_SURFACES .. [[, 0)] StructuredBuffer<ScatterSurface, Std430DataLayout> scatter_surfaces;

	struct ScatterVertexData_t {
		float v[];
	}; typealias ScatterVertexData = Ptr<ScatterVertexData_t>;

	struct ScatterIndexData_t {
		uint i[];
	}; typealias ScatterIndexData = Ptr<ScatterIndexData_t>;

	[vk::binding(]] .. BINDING_JOBS .. [[, 0)] RWStructuredBuffer<uint4, Std430DataLayout> scatter_jobs;

	struct ScatterArgs {
		uint m_scatter_dispatch[3];
		uint m_scatter_job_counter;
	};
[vk::binding(]] .. BINDING_ARGS .. [[, 0)] RWStructuredBuffer<ScatterArgs, Std430DataLayout> ScatterArgs_block;
#define scatter_dispatch ScatterArgs_block[0].m_scatter_dispatch
#define scatter_job_counter ScatterArgs_block[0].m_scatter_job_counter


	uint scatter_index(ScatterSurface s, uint i) {
		uint64_t address = packUint2x32(s.addresses.zw);

		if (address == 0ul) return i;

		ScatterIndexData data = ScatterIndexData(address);

		if (s.info.y != 0u) return data.i[i];

		uint word = data.i[i >> 1];
		return (i & 1u) != 0u ? word >> 16 : word & 0xFFFFu;
	}

	struct ScatterTriangle {
		float3 p0;
		float3 p1;
		float3 p2;
		float3 n0;
		float3 n1;
		float3 n2;
		float2 uv0;
		float2 uv1;
		float2 uv2;
		float3 blend;
	};

	]] .. vertex_layout.BuildGlslAccessors("scatter_vertex", "ScatterVertexData") .. [[

	ScatterTriangle scatter_load_triangle(ScatterSurface s, uint tri) {
		ScatterVertexData data = ScatterVertexData(packUint2x32(s.addresses.xy));
		uint a = scatter_index(s, tri * 3u);
		uint b = scatter_index(s, tri * 3u + 1u);
		uint c = scatter_index(s, tri * 3u + 2u);
		ScatterTriangle t;
		t.p0 = (mul(float4(scatter_vertex_position(data, a), 1.0), s.world)).xyz;
		t.p1 = (mul(float4(scatter_vertex_position(data, b), 1.0), s.world)).xyz;
		t.p2 = (mul(float4(scatter_vertex_position(data, c), 1.0), s.world)).xyz;
		t.n0 = normalize(mul(scatter_vertex_normal(data, a), float3x3(s.world)));
		t.n1 = normalize(mul(scatter_vertex_normal(data, b), float3x3(s.world)));
		t.n2 = normalize(mul(scatter_vertex_normal(data, c), float3x3(s.world)));
		t.uv0 = scatter_vertex_uv(data, a);
		t.uv1 = scatter_vertex_uv(data, b);
		t.uv2 = scatter_vertex_uv(data, c);
		ScatterVertexData extras = ScatterVertexData(packUint2x32(s.extras.xy));
		t.blend = float3(scatter_vertex_texture_blend(extras, a), scatter_vertex_texture_blend(extras, b), scatter_vertex_texture_blend(extras, c));
		return t;
	}

	]] .. terrain_layer_rules .. [[

	float4 scatter_layer_weights(ScatterSurface s, int mask_texture, float2 uv, float3 normal, float height) {
		float4 weights = max(TEXTURE(mask_texture).SampleLevel(uv, 0.0), float4(0.0));
		float steepness = 1.0 - (normal.y * 0.5 + 0.5);
		return apply_terrain_layer_rules(weights, steepness, height, s.slope_min, s.slope_max, s.slope_blend, s.cover_slope, s.cover_start, s.cover_range, s.cover_power, s.cover_blend);
	}

	float scatter_blend_amount(ScatterSurface s, float2 uv, float blend) {
		if (s.blend.x == 0) return 1.0;

		if (s.blend.y >= 0) {
			float2 modulate = TEXTURE(s.blend.y).SampleLevel(uv, 0.0).rg;
			blend = smoothstep(clamp(modulate.g - modulate.r, 0.0, 1.0), clamp(modulate.g + modulate.r, 0.0, 1.0), blend);
		}

		return 1.0 - smoothstep(0.1, 0.6, blend);
	}

	void scatter_basis(float3 n, out float3 b1, out float3 b2) {
		float sign_z = n.z >= 0.0 ? 1.0 : -1.0;
		float a = -1.0 / (sign_z + n.z);
		float b = n.x * n.y * a;
		b1 = float3(1.0 + sign_z * n.x * n.x * a, sign_z * b, -sign_z * n.x);
		b2 = float3(b, sign_z + n.y * n.y * a, -n.y);
	}
]]
local bake_block = {
	{"surface_index", "int"},
	{"triangle_count", "int"},
	{"mask_texture", "int"},
	{"unit_slot", "int"},
	{"unit_offset", "int"},
	{"unit_capacity", "int"},
	{"unit_min", "vec2"},
	{"unit_max", "vec2"},
	{"band_distance", "float"},
}
local cull_block = {
	{"streams", "uint64_t"},
	{"camera_position", "vec3"},
	{"block_count", "int"},
	{"unit_base", "int"},
	{"block_base", "int"},
}
local conform_block = {
	{"source", "uint64_t"},
	{"unit_offset", "int"},
	{"unit_count", "int"},
}

local function write_conform_block(self, block)
	block.source = self.source or 0
	block.unit_offset = self.unit_offset or 0
	block.unit_count = self.unit_count or 0
	return block
end

local function write_bake_block(self, block)
	block.surface_index = self.surface_index or 0
	block.triangle_count = self.triangle_count or 0
	block.mask_texture = self.mask_texture or -1
	block.unit_slot = self.unit_slot or 0
	block.unit_offset = self.unit_offset or 0
	block.unit_capacity = self.unit_capacity or 0
	block.unit_min[0] = self.unit_min_x or 0
	block.unit_min[1] = self.unit_min_z or 0
	block.unit_max[0] = self.unit_max_x or 0
	block.unit_max[1] = self.unit_max_z or 0
	block.band_distance = self.band_distance or 0
	return block
end

local function write_cull_block(self, block)
	block.streams = self.streams
	local position = render3d.GetCamera():GetPosition()
	block.camera_position[0] = position.x
	block.camera_position[1] = position.y
	block.camera_position[2] = position.z
	block.block_count = self.block_count or 0
	block.unit_base = self.unit_base or 0
	block.block_base = self.block_base or 0
	return block
end

local compute_passes = nil
local create_compute_passes

local function get_compute_passes()
	if compute_passes then return compute_passes end

	return create_compute_passes()
end

function create_compute_passes()
	local descriptor_sets = {
		storage_buffer(BINDING_SURFACES, "surfaces", "compute"),
		storage_buffer(BINDING_JOBS, "jobs", "compute"),
		storage_buffer(BINDING_PROTOTYPES, "prototypes", "compute"),
		storage_buffer(BINDING_ARGS, "args", "compute"),
	}
	local instance_descriptor_sets = {unpack(descriptor_sets)}
	instance_descriptor_sets[#instance_descriptor_sets + 1] = storage_buffer(BINDING_INSTANCES, "baked", "compute")
	instance_descriptor_sets[#instance_descriptor_sets + 1] = storage_buffer(BINDING_UNIT_COUNTS, "unit_counts", "compute")

	if RAY_QUERY then
		instance_descriptor_sets[#instance_descriptor_sets + 1] = {
			type = "acceleration_structure_khr",
			binding_index = BINDING_SCENE,
			stageFlags = "compute",
			set_index = 0,
		}
	end

	compute_passes = {
		tiles = EasyPipelineCompute.New{
			Name = "scatter_tiles",
			DescriptorSetCount = 1,
			LocalSize = {x = 64, y = 1, z = 1},
			DescriptorSets = descriptor_sets,
			Block = bake_block,
			Write = write_bake_block,
			Shader = COMPUTE_GLSL .. [[
				groupshared uint scatter_hit;

				void main() {
					uint tri = workgroup_id.y * SCATTER_TILE_GROUPS_PER_ROW + workgroup_id.x;

					if (tri >= uint(compute.triangle_count)) return;

					uint surface_index = uint(compute.surface_index);
					ScatterSurface s = scatter_surfaces[surface_index];
					ScatterTriangle t = scatter_load_triangle(s, tri);

					if (s.blend.x != 0 && s.blend.y < 0 && scatter_blend_amount(s, t.uv0, min(min(t.blend.x, t.blend.y), t.blend.z)) <= 0.0) return;

					bool masked = compute.mask_texture >= 0;

					if (masked) {
						float3 face = cross(t.p1 - t.p0, t.p2 - t.p0);

						if (abs(face.y) <= 0.02 * length(face)) return;
					}

					float4 weights[7];

					if (masked) {
						weights[0] = scatter_layer_weights(s, compute.mask_texture, t.uv0, t.n0, t.p0.y);
						weights[1] = scatter_layer_weights(s, compute.mask_texture, t.uv1, t.n1, t.p1.y);
						weights[2] = scatter_layer_weights(s, compute.mask_texture, t.uv2, t.n2, t.p2.y);
						weights[3] = scatter_layer_weights(s, compute.mask_texture, (t.uv0 + t.uv1 + t.uv2) / 3.0, normalize(t.n0 + t.n1 + t.n2), (t.p0.y + t.p1.y + t.p2.y) / 3.0);
						weights[4] = scatter_layer_weights(s, compute.mask_texture, (t.uv0 + t.uv1) * 0.5, normalize(t.n0 + t.n1), (t.p0.y + t.p1.y) * 0.5);
						weights[5] = scatter_layer_weights(s, compute.mask_texture, (t.uv1 + t.uv2) * 0.5, normalize(t.n1 + t.n2), (t.p1.y + t.p2.y) * 0.5);
						weights[6] = scatter_layer_weights(s, compute.mask_texture, (t.uv2 + t.uv0) * 0.5, normalize(t.n2 + t.n0), (t.p2.y + t.p0.y) * 0.5);
					}

					float flattest = acos(clamp(max(max(t.n0.y, t.n1.y), t.n2.y), -1.0, 1.0));
					float steepest = acos(clamp(min(min(t.n0.y, t.n1.y), t.n2.y), -1.0, 1.0));
					float3 bmin = min(min(t.p0, t.p1), t.p2);
					float3 bmax = max(max(t.p0, t.p1), t.p2);

					for (int p = 0; p < s.set.y; p++) {
						uint proto_index = uint(s.set.x + p);
						ScatterPrototype proto = scatter_prototypes[proto_index];

						if (proto.info.z == 0u) continue;

						if (flattest > proto.slope.y + proto.slope.z || steepest < proto.slope.x - proto.slope.z) continue;

						if (bmax.y < proto.altitude.x - proto.altitude.z || bmin.y > proto.altitude.y + proto.altitude.z) continue;

						if (masked) {
							float4 amounts = s.layers * proto.layers;
							float amount = 0.0;

							for (int i = 0; i < 7; i++) {
								amount = max(amount, dot(weights[i], amounts));
							}

							if (amount <= 0.0) continue;
						}

						float cell = 1.0 / sqrt(proto.placement.x * s.params.x);
						float tile_size = cell * float(SCATTER_TILE_CELLS);
						int max_level = scatter_max_level(cell);
						float reach = cell * float(1 << max_level);
						float keep = scatter_keep(proto, compute.band_distance);

						if (keep <= 0.0 || (proto.weathering.x >= 0.0 && s.weathering.x <= 0.0)) continue;

						float2 lo = max(bmin.xz - reach, compute.unit_min);
						float2 hi = min(bmax.xz, compute.unit_max);

						if (any((lo > hi))) continue;

						if (max_level == 0) {
							float2 a = t.p0.xz;
							float2 e0 = t.p1.xz - a;
							float2 e1 = t.p2.xz - a;
							float det = e0.x * e1.y - e1.x * e0.y;

							if (abs(det) < 1e-10) continue;

							GroupMemoryBarrierWithGroupSync();

							if (workgroup_thread_id.x == 0u) scatter_hit = 0u;

							GroupMemoryBarrierWithGroupSync();
							int2 c0 = int2(floor(max(bmin.xz, compute.unit_min) / cell));
							int2 c1 = int2(floor(min(bmax.xz, compute.unit_max) / cell));
							int cell_width = c1.x - c0.x + 1;
							int cell_count = (c1.y - c0.y + 1) * cell_width;

							for (int n = int(workgroup_thread_id.x); n < cell_count; n += int(workgroup_size.x)) {
								float candidate_priority;
								uint candidate_hash;
								float2 q = scatter_cell_point(c0 + int2(n % cell_width, n / cell_width), proto_index, cell, 0, candidate_priority, candidate_hash) - a;
								float w1 = (q.x * e1.y - e1.x * q.y) / det;
								float w2 = (e0.x * q.y - q.x * e0.y) / det;

								if (w1 >= 0.0 && w2 >= 0.0 && w1 + w2 <= 1.0) atomic_or(scatter_hit, 1u);
							}

							GroupMemoryBarrierWithGroupSync();

							if (scatter_hit == 0u) continue;
						}

						int2 t0 = int2(floor(lo / tile_size));
						int2 t1 = int2(floor(hi / tile_size));
						int level = min(int(floor(0.5 * log2(1.0 / keep))), max_level);
						int width = t1.x - t0.x + 1;
						int count = (t1.y - t0.y + 1) * width;

						for (int n = int(workgroup_thread_id.x); n < count; n += int(workgroup_size.x)) {
							int x = t0.x + n % width;
							int z = t0.y + n / width;
							uint slot = atomic_add(scatter_job_counter, 1u);

							if (slot >= SCATTER_MAX_JOBS) break;

							scatter_jobs[slot] = uint4(surface_index | (proto_index << 12) | (uint(level) << 24), tri, uint(x), uint(z));
							atomic_max(scatter_dispatch[0], min(slot + 1u, SCATTER_JOB_ROW));
							atomic_max(scatter_dispatch[1], slot / SCATTER_JOB_ROW + 1u);
						}
					}
				}
			]],
		},
		instances = EasyPipelineCompute.New{
			Name = "scatter_instances",
			DescriptorSetCount = render.GetSwapchainImageCount(),
			LocalSize = {x = 64, y = 1, z = 1},
			DescriptorSets = instance_descriptor_sets,
			Block = bake_block,
			Write = write_bake_block,
			Shader = (
					RAY_QUERY and
					[[

				[vk::binding(]] .. BINDING_SCENE .. [[, 0)] RaytracingAccelerationStructure scatter_scene;
			]] or
					""
				) .. COMPUTE_GLSL .. CONFORM_GLSL .. WEATHERING_GLSL .. [[

				[vk::binding(]] .. BINDING_INSTANCES .. [[, 0)] RWStructuredBuffer<float4x4, Std430DataLayout> scatter_baked;

				[vk::binding(]] .. BINDING_UNIT_COUNTS .. [[, 0)] RWStructuredBuffer<uint, Std430DataLayout> scatter_unit_counts;

				void main() {
					uint job_index = workgroup_id.y * SCATTER_JOB_ROW + workgroup_id.x;

					if (job_index >= min(scatter_job_counter, SCATTER_MAX_JOBS)) return;

					uint4 job = scatter_jobs[job_index];
					uint surface_index = job.x & 0xFFFu;
					uint proto_index = (job.x >> 12) & 0xFFFu;
					int level = int(job.x >> 24);
					ScatterSurface s = scatter_surfaces[surface_index];
					ScatterPrototype proto = scatter_prototypes[proto_index];
					ScatterTriangle t = scatter_load_triangle(s, job.y);
					int2 tile = int2(job.zw);
					float cell_size = 1.0 / sqrt(proto.placement.x * s.params.x);
					float2 a = t.p0.xz;
					float2 e0 = t.p1.xz - a;
					float2 e1 = t.p2.xz - a;
					float det = e0.x * e1.y - e1.x * e0.y;

					if (abs(det) < 1e-10) return;

					float inv_det = 1.0 / det;
					int max_level = scatter_max_level(cell_size);
					int step_cells = 1 << level;
					int per_axis = SCATTER_TILE_CELLS >> level;
					int mask_texture = int(s.info.w);
					float4 layer_amounts = s.layers * proto.layers;

					for (int n = int(workgroup_thread_id.x); n < per_axis * per_axis; n += 64) {
						int2 cell = tile * SCATTER_TILE_CELLS + int2(n % per_axis, n / per_axis) * step_cells;
						float priority;
						uint h;
						float2 xz = scatter_cell_point(cell, proto_index, cell_size, max_level, priority, h);

						if (any((xz < compute.unit_min)) || any((xz >= compute.unit_max))) continue;
						float2 q = xz - a;
						float w1 = (q.x * e1.y - e1.x * q.y) * inv_det;
						float w2 = (e0.x * q.y - q.x * e0.y) * inv_det;
						float w0 = 1.0 - w1 - w2;

						if (w0 < 0.0 || w1 < 0.0 || w2 < 0.0) continue;

						float3 root = t.p0 * w0 + t.p1 * w1 + t.p2 * w2;
						float lod_keep = scatter_keep(proto, compute.band_distance);

						if (lod_keep <= 0.0 || priority >= lod_keep) continue;

						float patches = scatter_fbm(xz / max(proto.cluster.x, 0.01));
						float clustering = lerp(1.0, smoothstep(0.25, 0.65, patches), proto.cluster.y);

						if (priority >= lod_keep * clustering) continue;

						float3 ground_normal = normalize(t.n0 * w0 + t.n1 * w1 + t.n2 * w2);
						float slope = acos(clamp(ground_normal.y, -1.0, 1.0));
						float terrain_amount = scatter_range(slope, proto.slope.x, proto.slope.y, proto.slope.z) *
							scatter_range(root.y, proto.altitude.x, proto.altitude.y, proto.altitude.z);

						if (priority >= lod_keep * clustering * terrain_amount) continue;

						float2 uv = t.uv0 * w0 + t.uv1 * w1 + t.uv2 * w2;
						float4 layer_weights = mask_texture >= 0 ? scatter_layer_weights(s, mask_texture, uv, ground_normal, root.y) : float4(0.0);
						float amount = (mask_texture >= 0 ? dot(layer_weights, layer_amounts) : 1.0) * scatter_blend_amount(s, uv, dot(t.blend, float3(w0, w1, w2)));
						float ground_amount = clustering * terrain_amount * amount * scatter_weathering(s, proto, root, ground_normal, uv);
						float keep = lod_keep * ground_amount;

						if (priority >= keep) continue;

						h = scatter_pcg(h + 0x2545f491u);
						float r_size = pcg_unorm(h);
						h = scatter_pcg(h);
						float r_stretch = pcg_unorm(h);
						h = scatter_pcg(h);
						float r_yaw = pcg_unorm(h);
						h = scatter_pcg(h);
						float r_tilt = pcg_unorm(h);
						h = scatter_pcg(h);
						float r_tilt_direction = pcg_unorm(h);
						h = scatter_pcg(h);
						float r_sink = pcg_unorm(h);
						float size = lerp(proto.scale.x, proto.scale.y, r_size);
						float size_y = size * lerp(proto.scale.z, proto.scale.w, r_stretch);

						]] .. (
					RAY_QUERY and
					[[

						if (mask_texture < 0) {
							RayQuery<RAY_FLAG_NONE> cover;
							cover.TraceRayInline(scatter_scene, RAY_FLAG_FORCE_OPAQUE, 0xFF, ray_desc(root + float3(0.0, 0.005, 0.0), 0.0, float3(0.0, 1.0, 0.0), proto.bounds.y * size_y));

							while (cover.Proceed()) {}

							if (cover.CommittedStatus() != COMMITTED_NOTHING) continue;
						}
						]] or
					""
				) .. [[

						float3 up = normalize(lerp(float3(0.0, 1.0, 0.0), ground_normal, proto.slope.w * lerp(1.0, proto.limits.w, smoothstep(0.5236, 0.9599, slope))));
						float3 b1, b2;
						scatter_basis(up, b1, b2);
						float tilt_direction = r_tilt_direction * 6.2831853;
						up = normalize(up + (b1 * cos(tilt_direction) + b2 * sin(tilt_direction)) * tan(proto.altitude.w * r_tilt));
						scatter_basis(up, b1, b2);
						float yaw = r_yaw * proto.sink.z;
						float3 x_axis = b1 * cos(yaw) + b2 * sin(yaw);
						float3 z_axis = cross(x_axis, up);
						float3 position = root - up * lerp(proto.sink.x, proto.sink.y, r_sink) * size;
						uint slot = atomic_add(scatter_unit_counts[uint(compute.unit_slot)], 1u);

						if (slot < uint(compute.unit_capacity)) {
							float4x4 world = float4x4(
								float4(x_axis * size, priority / ground_amount),
								float4(up * size_y, 0.0),
								float4(z_axis * size, asfloat(proto_index)),
								float4(position, 1.0)
							);
							scatter_baked[uint(compute.unit_offset) + slot] = ]] .. (
					RAY_QUERY and
					"scatter_conform(proto, world)" or
					"world"
				) .. [[;
						}
					}
				}
			]],
		},
		conform = RAY_QUERY and
			EasyPipelineCompute.New{
				Name = "scatter_conform",
				DescriptorSetCount = render.GetSwapchainImageCount(),
				LocalSize = {x = 64, y = 1, z = 1},
				DescriptorSets = {
					storage_buffer(BINDING_PROTOTYPES, "prototypes", "compute"),
					storage_buffer(BINDING_INSTANCES, "baked", "compute"),
					{
						type = "acceleration_structure_khr",
						binding_index = BINDING_SCENE,
						stageFlags = "compute",
						set_index = 0,
					},
				},
				Block = conform_block,
				Write = write_conform_block,
				Shader = [[
				[vk::binding(]] .. BINDING_SCENE .. [[, 0)] RaytracingAccelerationStructure scatter_scene;
			]] .. COMMON_GLSL .. PROTOTYPES_GLSL .. CONFORM_GLSL .. [[
				[vk::binding(]] .. BINDING_INSTANCES .. [[, 0)] RWStructuredBuffer<float4x4, Std430DataLayout> scatter_baked;

				struct ScatterPlacedSource_t { float4x4 w[]; }; typealias ScatterPlacedSource = Ptr<ScatterPlacedSource_t>;

				void main() {
					uint i = thread_id.x;

					if (i >= uint(compute.unit_count)) return;

					float4x4 world = ScatterPlacedSource(compute.source).w[i];
					scatter_baked[uint(compute.unit_offset) + i] = scatter_conform(scatter_prototypes[asuint(world[2][3])], world);
				}
			]],
			} or
			nil,
		cull = EasyPipelineCompute.New{
			Name = "scatter_cull",
			DescriptorSetCount = 1,
			LocalSize = {x = 64, y = 1, z = 1},
			DescriptorSets = {
				storage_buffer(BINDING_PROTOTYPES, "prototypes", "compute"),
				storage_buffer(BINDING_INSTANCES, "baked", "compute"),
				storage_buffer(BINDING_UNITS, "units", "compute"),
				storage_buffer(BINDING_BLOCKS, "blocks", "compute"),
				storage_buffer(BINDING_UNIT_COUNTS, "unit_counts", "compute"),
			},
			Block = cull_block,
			Write = write_cull_block,
			Shader = COMMON_GLSL .. PROTOTYPES_GLSL .. scene_draw.STREAM_GLSL .. [[
				[vk::binding(]] .. BINDING_INSTANCES .. [[, 0)] StructuredBuffer<float4x4, Std430DataLayout> scatter_baked;

				[vk::binding(]] .. BINDING_UNITS .. [[, 0)] StructuredBuffer<uint4, Std430DataLayout> scatter_units;

				[vk::binding(]] .. BINDING_BLOCKS .. [[, 0)] StructuredBuffer<uint2, Std430DataLayout> scatter_blocks;

				[vk::binding(]] .. BINDING_UNIT_COUNTS .. [[, 0)] StructuredBuffer<uint, Std430DataLayout> scatter_unit_counts;

				void main() {
					uint block = workgroup_id.x;

					if (block >= uint(compute.block_count)) return;

					uint2 b = scatter_blocks[uint(compute.block_base) + block];
					uint4 unit = scatter_units[uint(compute.unit_base) + b.x];
					uint i = b.y * 64u + workgroup_thread_id.x;

					if (i >= min(scatter_unit_counts[unit.z], unit.y)) return;

					float4x4 world = scatter_baked[unit.x + i];
					float need = world[0][3];
					uint proto_index = asuint(world[2][3]);
					ScatterPrototype proto = scatter_prototypes[proto_index];

					if (proto.info.z == 0u) return;

					float3 position = world[3].xyz;
					float d = distance(position, compute.camera_position);
					float lod_keep = scatter_keep(proto, d);

					if (lod_keep <= need) return;

					float widen = lerp(1.0, clamp(rsqrt(lod_keep), 1.0, 4.0), proto.placement.w);
					world[0].xyz *= widen;
					world[2].xyz *= widen;
					world[0][3] = 0.0;
					world[2][3] = 0.0;
					float lod_fade = lod_keep >= 0.999 ? 0.0 : 1.0 - clamp((lod_keep - need) / (lod_keep * 0.3), 0.0, 1.0);
					float switch_distance = proto.bounds.z;
					float band = proto.bounds.w;
					float blend = switch_distance > 0.0 ? clamp((d - switch_distance * (1.0 - band)) / (2.0 * switch_distance * band), 0.0, 1.0) : 0.0;
					uint mid_index = proto.info2.z;
					float mid_distance = mid_index != 0u ? proto.limits.x : 0.0;
					float mid_blend = mid_distance > 0.0 ? clamp((d - mid_distance * (1.0 - band)) / (2.0 * mid_distance * band), 0.0, 1.0) : 0.0;

					if (proto.info.w != 0u) {
						if (switch_distance > 0.0 && d >= switch_distance) {
							scene_stream_append(compute.streams, proto.info2.x, 1u, world);
						} else if (mid_distance > 0.0 && d >= mid_distance) {
							scene_stream_append(compute.streams, scatter_prototypes[mid_index - 1u].info.x, 1u, world);
						} else {
							scene_stream_append(compute.streams, proto.info.x, 1u, world);
						}
					}

					if (mid_distance > 0.0) {
						if (mid_blend < 1.0) {
							world[0][3] = mid_blend;
							scene_stream_append(compute.streams, proto.info.x, 0u, world);
						}

						if (mid_blend > 0.0 && (switch_distance == 0.0 || blend < 1.0)) {
							world[0][3] = mid_blend < 1.0 ? mid_blend - 1.0 : (switch_distance > 0.0 ? blend : lod_fade);
							scene_stream_append(compute.streams, scatter_prototypes[mid_index - 1u].info.x, 0u, world);
						}
					} else if (switch_distance == 0.0 || blend < 1.0) {
						world[0][3] = switch_distance > 0.0 ? blend : lod_fade;
						scene_stream_append(compute.streams, proto.info.x, 0u, world);
					}

					if (switch_distance > 0.0 && blend > 0.0) {
						world[0][3] = blend < 1.0 ? blend - 1.0 : lod_fade;
						scene_stream_append(compute.streams, proto.info2.x, 0u, world);
					}
				}
			]],
		},
	}
	return compute_passes
end

local surfaces = {}
local surfaces_key = nil
local surface_count = 0
scatter.preloaded = setmetatable({}, {__mode = "k"})
scatter.preload_version = 0
scatter.retiring = setmetatable({}, {__mode = "k"})

function scatter.SetRetiring(component, retiring)
	scatter.retiring[component] = retiring or nil
end

function scatter.Preload(component)
	if scatter.preloaded[component] then return end

	scatter.preloaded[component] = true
	scatter.preload_version = scatter.preload_version + 1
end

-- the scene changes almost every frame while things stream in, so a surface keeps its record between collections
local surface_records = setmetatable({}, {__mode = "k"})

local function new_surface(component, entry, material, set)
	return {
		component = component,
		entry = entry,
		material = material,
		set = set,
		index = false,
		index_frame = false,
		refreshed = false,
		live = false,
		visible = false,
		min_x = 0,
		min_y = 0,
		min_z = 0,
		max_x = 0,
		max_y = 0,
		max_z = 0,
		signature = 0,
	}
end

local function collect_surfaces()
	local out = {}
	local have = {}

	for material, components in pairs(Visual.Library.GetSceneMaterialUsers()) do
		local set = material:GetScatterSet() or
			(
				material:GetGrime() > 0 and
				ScatterSet.GetWeathering() or
				nil
			)

		if set then
			set:Use()

			for component in pairs(components) do
				for _, entry in ipairs(component:GetRenderEntries()) do
					if component:GetResolvedMaterial(entry) == material then
						have[entry] = true
						local record = surface_records[entry]

						if
							not record or
							record.component ~= component or
							record.material ~= material or
							record.set ~= set
						then
							record = new_surface(component, entry, material, set)
							surface_records[entry] = record
						end

						out[#out + 1] = record
					end
				end
			end
		end
	end

	for component in pairs(scatter.preloaded) do
		if component:IsValid() then
			for _, entry in ipairs(component:GetRenderEntries()) do
				local material = component:GetResolvedMaterial(entry)
				local set = material:GetScatterSet()

				if set and not have[entry] then
					set:Use()
					have[entry] = true
					out[#out + 1] = new_surface(component, entry, material, set)
				end
			end
		end
	end

	return out
end

local function get_surfaces()
	local key = Visual.Library.GetMaterialUsersVersion() .. ":" .. Material.flags_generation .. ":" .. ScatterSet.version .. ":" .. scatter.preload_version

	if key ~= surfaces_key then
		surfaces = collect_surfaces()
		surfaces_key = key
	end

	return surfaces
end

-- how weathered a surface is: its material's Grime times its visual's weathering age (or grime_age for all)
function scatter.GetSurfaceWeathering(surface)
	local grime = surface.material:GetGrime()

	if grime <= 0 then return 0 end

	local age = grime_cache.age:Get()

	if age < 0 then
		local component = surface.component
		age = component:GetWeathering() or component.ModelWeathering or 0
	end

	return grime * math.min(age, 1)
end

local function write_surface(out, surface, pipeline)
	local component = surface.component
	local entry = surface.entry
	local material = surface.material
	local mesh = entry.polygon3d:GetMesh()
	local transform = entry.transform
	local world = transform and transform:GetWorldMatrix() or component:GetWorldMatrix()
	world:CopyToFloatPointer(out.world)
	local index_buffer = mesh.index_buffer
	ffi.cast(uint64_ptr, out.addresses)[0] = mesh:GetVertexBufferAddress()
	ffi.cast(uint64_ptr, out.addresses + 2)[0] = mesh:GetIndexBufferAddress()
	ffi.cast(uint64_ptr, out.extras)[0] = mesh:GetExtrasBufferAddress()

	if index_buffer then
		out.info[0] = index_buffer:GetIndexCount() / 3
		out.info[1] = index_buffer:GetIndexType() == "uint32" and 1 or 0
	else
		out.info[0] = mesh:GetVertexCount() / 3
		out.info[1] = 0
	end

	ffi.cast(int32_ptr, out.info + 3)[0] = pipeline:GetTextureIndex(material:GetTerrainMaterialTexture())
	local layers = material:GetTerrainLayerScatter()
	out.layers[0] = layers.r
	out.layers[1] = layers.g
	out.layers[2] = layers.b
	out.layers[3] = layers.a

	for _, rule in ipairs(LAYER_RULES) do
		local value = material[rule[1]](material)
		out[rule[2]][0] = value.r
		out[rule[2]][1] = value.g
		out[rule[2]][2] = value.b
		out[rule[2]][3] = value.a
	end

	local albedo2 = material:GetAlbedo2Texture()
	out.blend[0] = albedo2 and not Material.IsGrassTexture(albedo2) and 1 or 0
	out.blend[1] = pipeline:GetTextureIndex(material:GetBlendTexture())
	out.set[0] = surface.set.protos[1].index
	out.set[1] = #surface.set.protos
	out.params[0] = material:GetScatterDensity()
	out.weathering[0] = scatter.GetSurfaceWeathering(surface)
	out.weathering[1] = material:GetMoss()
	out.weathering[2] = material:GetTextureCavity()
	local cavity_texture = material:GetCavityTexture() or material:GetRoughnessTexture()
	out.cavity[0] = cavity_texture and pipeline:GetTextureIndex(cavity_texture) or -1
	out.cavity[1] = material:GetCavityTexture() and 0 or 1
end

local function write_prototype(out, proto)
	out.placement[0] = proto.density * proto.density_multiplier
	out.placement[1] = proto.max_distance * proto.distance_multiplier * proto.reach
	out.placement[2] = proto.full_density_distance * proto.distance_multiplier * proto.reach
	out.placement[3] = proto.distance_scale
	out.cluster[0] = proto.cluster_scale
	out.cluster[1] = proto.cluster_amount
	out.slope[0] = proto.slope_min
	out.slope[1] = proto.slope_max
	out.slope[2] = proto.slope_fade
	out.slope[3] = proto.align
	out.altitude[0] = proto.altitude_min
	out.altitude[1] = proto.altitude_max
	out.altitude[2] = proto.altitude_fade
	out.altitude[3] = proto.tilt
	out.scale[0] = proto.scale_min
	out.scale[1] = proto.scale_max
	out.scale[2] = proto.height_min
	out.scale[3] = proto.height_max
	out.sink[0] = proto.sink_min
	out.sink[1] = proto.sink_max
	out.sink[2] = proto.yaw

	for i = 0, 3 do
		out.layers[i] = proto.layers[i + 1]
	end

	local model, billboard = proto.model_stream, proto.billboard_stream
	out.bounds[0] = proto.radius or 0
	out.bounds[1] = proto.height or 0
	out.info[0] = model and model.index or NO_STREAM
	out.bounds[2] = billboard and proto.sized_switch or 0
	out.bounds[3] = proto.billboard_fade
	out.info2[0] = billboard and billboard.index or NO_STREAM
	out.limits[3] = proto.align_steep
	local mid = proto.mid
	local has_mid = mid and mid.model_stream and proto.sized_mid > 0
	out.info2[2] = has_mid and mid.index + 1 or 0
	out.limits[0] = has_mid and proto.sized_mid or 0
	out.limits[2] = RAY_QUERY and
		proto.conform and
		proto.state == "ready" and
		proto.footprint > 0.02 and
		proto.footprint or
		0
	out.info[2] = model and 1 or 0
	out.info[3] = proto.shadow and 1 or 0
	local weathering = proto.weathering
	out.weathering[0] = weathering and weathering.nook or -1
	out.weathering[1] = weathering and weathering.crevice or 0
	out.weathering[2] = weathering and weathering.open or 0
	out.weathering[3] = weathering and weathering.moss or 0
	out.weathering2[0] = weathering and weathering.gap or 0
	out.weathering2[1] = weathering and weathering.age or 0
	out.weathering2[2] = weathering and weathering.sky or 0
	out.weathering2[3] = weathering and weathering.wall or 0
end

local draw_version = nil
local layout_dirty = false
local BufferCopy = ffi.typeof("$[1]", vk.VkBufferCopy)
local demand_copy = BufferCopy()

local function get_reach(proto)
	if proto.placed then return 1 end

	if not (billboards_enabled:Get() and proto.billboard_part) then
		return distance_scale:Get()
	end

	return distance_scale:Get() * billboard_scale:Get() / scatter.BILLBOARD_REACH_UNIT
end

local function get_switch(proto)
	if not (billboards_enabled:Get() and proto.billboard_part) then return 0 end

	return math.min(
		proto.billboard_distance * billboard_scale:Get() * proto.distance_multiplier,
		proto.max_distance * proto.distance_multiplier * get_reach(proto) * 0.95
	)
end

local function get_mid_switch(proto)
	local mid = proto.mid

	if not (mid and mid.state == "ready" and lod_enabled:Get()) then return 0 end

	local switch = get_switch(proto)
	local far = proto.max_distance * proto.distance_multiplier * get_reach(proto)
	return math.min(
		proto.lod_distance * proto.distance_multiplier * (
				switch > 0 and
				billboard_scale:Get() or
				1
			),
		(switch > 0 and switch or far) * 0.5
	)
end

local function estimate_room(proto, from, to, view)
	local set = proto.set
	local far = proto.max_distance * proto.distance_multiplier * proto.reach
	local full = proto.full_density_distance * proto.distance_multiplier * proto.reach
	local steps = 64
	local area = 0

	for i = 1, steps do
		local d = from + (i - 0.5) / steps * (to - from)
		local ratio = full / d
		local fade = math.clamp((d - far * 0.7) / (far * 0.3), 0, 1)
		area = area + math.min(ratio * ratio, 1) * (
				1 - fade * fade * (
					3 - 2 * fade
				)
			) * 2 * math.pi * d * (
				to - from
			) / steps
	end

	local count = area * view * proto.density * proto.density_multiplier * (
			1 - 0.5 * proto.cluster_amount
		)
	return math.max(math.ceil(count * scatter.GROW_MARGIN), scatter.MIN_ROOM)
end

local function size_mid(mid)
	local proto = mid.parent
	mid.reach = 1
	mid.sized_density = mid.density_multiplier
	mid.sized_distance = mid.distance_multiplier
	mid.sized_reach = 1
	mid.sized_scale = billboard_scale:Get()
	mid.sized_switch = 0
	mid.sized_mid = 0
	mid.capacity = scatter.MIN_ROOM
	mid.shadow_capacity = scatter.MIN_ROOM
	local from = proto.sized_mid

	if from > 0 then
		local far = proto.max_distance * proto.distance_multiplier * proto.reach
		local switch = proto.sized_switch
		local last = switch > 0 and switch or far
		mid.capacity = estimate_room(
			proto,
			from * (1 - proto.billboard_fade),
			math.min(last * (switch > 0 and 1 + proto.billboard_fade or 1), far),
			proto.shadow and 1 or 0.5
		)

		if proto.shadow then
			mid.shadow_capacity = estimate_room(proto, from, last, 1)
		end
	end

	mid.peak = mid.capacity / scatter.GROW_MARGIN
	mid.far_capacity = scatter.MIN_ROOM
	mid.far_peak = mid.far_capacity / scatter.GROW_MARGIN
	mid.shadow_peak = mid.shadow_capacity / scatter.GROW_MARGIN
	mid.shadow_billboard_capacity = scatter.MIN_ROOM
	mid.shadow_billboard_peak = mid.shadow_billboard_capacity / scatter.GROW_MARGIN
	layout_dirty = true
end

local function size_prototype(proto)
	if proto.parent then return size_mid(proto) end

	local set = proto.set
	proto.reach = get_reach(proto)
	local far = proto.max_distance * proto.distance_multiplier * proto.reach
	local switch = get_switch(proto)
	proto.sized_density = proto.density_multiplier
	proto.sized_distance = proto.distance_multiplier
	proto.sized_reach = proto.reach
	proto.sized_scale = billboard_scale:Get()
	proto.sized_switch = switch
	proto.sized_mid = get_mid_switch(proto)
	local first = proto.sized_mid > 0 and proto.sized_mid or switch
	local model_end = first > 0 and math.min(first * (1 + proto.billboard_fade), far) or far
	local placed_room = proto.placed and math.max(proto.placed_count or 0, scatter.MIN_ROOM)

	if proto.max_instances then
		proto.capacity = proto.max_instances
	else
		proto.capacity = placed_room or estimate_room(proto, 0, model_end, proto.shadow and 1 or 0.5)
		proto.peak = proto.capacity / scatter.GROW_MARGIN
	end

	proto.far_capacity = scatter.MIN_ROOM

	if switch > 0 then
		proto.far_capacity = placed_room or
			estimate_room(proto, switch * (1 - proto.billboard_fade), far, 0.5)
	end

	proto.far_peak = proto.far_capacity / scatter.GROW_MARGIN
	proto.shadow_capacity = scatter.MIN_ROOM

	if proto.shadow then
		proto.shadow_capacity = placed_room or estimate_room(proto, 0, first > 0 and first or far, 1)
	end

	proto.shadow_peak = proto.shadow_capacity / scatter.GROW_MARGIN
	proto.shadow_billboard_capacity = scatter.MIN_ROOM

	if proto.shadow and switch > 0 then
		proto.shadow_billboard_capacity = placed_room or estimate_room(proto, switch, far, 1)
	end

	proto.shadow_billboard_peak = proto.shadow_billboard_capacity / scatter.GROW_MARGIN
	layout_dirty = true

	if proto.mid then size_mid(proto.mid) end
end

local live_streams = {}

local function sync_stream(proto, key, source, parts, room, shadow_room)
	local stream = proto[key]

	if stream and stream.source ~= source then
		scene_draw.RemoveStream(stream)
		live_streams[stream] = nil
		stream = nil
	end

	if stream then
		scene_draw.ResizeStream(stream, room, shadow_room)
	elseif source then
		local stream_parts = {}

		for i, part in ipairs(parts) do
			local mesh_row = assert(meshes.Get(part.mesh), proto.name .. " has a mesh the scene cannot draw")
			meshes.EnsureRaster(mesh_row)
			stream_parts[i] = {
				mesh = part.mesh,
				material = part.material,
				polygon3d = part.polygon,
				mesh_row = mesh_row,
			}
		end

		stream = scene_draw.CreateStream{
			parts = stream_parts,
			bounds = proto.sphere,
			room = room,
			shadow_room = shadow_room,
			traced = proto.shadow and proto.bvh,
		}
		stream.source = source
		live_streams[stream] = {proto = proto, key = key}
	end

	proto[key] = stream
	return stream
end

local function assign_streams()
	local seen = {}

	for _, proto in ipairs(ScatterSet.GetPrototypes()) do
		local ready = proto.state == "ready"
		local model = sync_stream(
			proto,
			"model_stream",
			ready and proto.parts or nil,
			proto.parts,
			proto.capacity,
			proto.shadow and proto.shadow_capacity or 0
		)
		local billboard_part = ready and proto.sized_switch > 0 and proto.billboard_part or nil
		local billboard = sync_stream(
			proto,
			"billboard_stream",
			billboard_part,
			{billboard_part},
			proto.far_capacity,
			proto.shadow and proto.shadow_billboard_capacity or 0
		)

		if model then seen[model] = true end

		if billboard then seen[billboard] = true end
	end

	for stream, owner in pairs(live_streams) do
		if not seen[stream] then
			scene_draw.RemoveStream(stream)
			live_streams[stream] = nil
			owner.proto[owner.key] = nil
		end
	end

	layout_dirty = false
end

local function fit_room(capacity, peak)
	local target = math.max(math.ceil(peak * scatter.GROW_MARGIN), scatter.MIN_ROOM)

	if target > capacity or target * 3 < capacity then
		layout_dirty = true
		return target
	end

	return capacity
end

local function adjust_rooms()
	for _, proto in ipairs(ScatterSet.GetPrototypes()) do
		local model, billboard = proto.model_stream, proto.billboard_stream
		local view, shadow = nil, nil

		if model then view, shadow = scene_draw.GetStreamDemand(model) end

		if view then
			if not proto.max_instances then
				proto.peak = math.max(view, proto.peak * 0.995)
				proto.capacity = fit_room(proto.capacity, proto.peak)
			end

			proto.shadow_peak = math.max(shadow, proto.shadow_peak * 0.995)
			proto.shadow_capacity = fit_room(proto.shadow_capacity, proto.shadow_peak)
		end

		view, shadow = nil, nil

		if billboard then view, shadow = scene_draw.GetStreamDemand(billboard) end

		if view then
			proto.far_peak = math.max(view, proto.far_peak * 0.995)
			proto.far_capacity = fit_room(proto.far_capacity, proto.far_peak)
			proto.shadow_billboard_peak = math.max(shadow, proto.shadow_billboard_peak * 0.995)
			proto.shadow_billboard_capacity = fit_room(proto.shadow_billboard_capacity, proto.shadow_billboard_peak)
		end
	end
end

local function rebuild_streams()
	for _, proto in ipairs(ScatterSet.GetPrototypes()) do
		if not proto.capacity then size_prototype(proto) end
	end

	draw_version = ScatterSet.version
	layout_dirty = true
end

local function barrier(cmd, buffer, src_stage, dst_stage, src_access, dst_access)
	cmd:PipelineBarrier{
		srcStage = src_stage,
		dstStage = dst_stage,
		bufferBarriers = {
			{
				buffer = buffer,
				size = buffer.size,
				srcAccessMask = src_access,
				dstAccessMask = dst_access,
			},
		},
	}
end

-- vkCmdUpdateBuffer takes the data when the command is recorded, so a frame still running reads what it was recorded with where a host write would reach it
local UPDATE_BUFFER_LIMIT = 65536

local function upload(cmd, buffer, source, bytes)
	local data = ffi.cast("uint8_t *", source)

	for offset = 0, bytes - 1, UPDATE_BUFFER_LIMIT do
		local size = math.min(UPDATE_BUFFER_LIMIT, bytes - offset)
		cmd:UpdateBuffer(buffer, offset, size, data + offset)
	end
end

local units = {}
local surface_states = setmetatable({}, {__mode = "k"})
local bake_epoch = 1
local free_slots = {}
local next_slot = 0
local pool_pending = {}
local bake = {top = {}, count = 0, total = 0, new = 0, nearer = 0, farther = 0}
local unit_readback_frames = {}
local ZERO_WORD = ffi.new("uint32_t[1]")
local JOB_RESET = ffi.new("uint32_t[4]", {0, 1, 1, 0})
local MIN_CLASS = 6
local MAX_CLASS = 17
local last_signature = nil
local pool_warned = 0
local pool = BuddyPool.New(scatter.MAX_BAKED, MIN_CLASS, MAX_CLASS)

local function next_class(count)
	local class = MIN_CLASS

	while 2 ^ class < count and class < MAX_CLASS do
		class = class + 1
	end

	return class
end

local function pool_release(unit)
	if not unit.offset then return end

	pool_pending[#pool_pending + 1] = {offset = unit.offset, class = unit.class, frame = system.GetFrameNumber()}
	free_slots[#free_slots + 1] = unit.slot
	unit.offset = nil
	unit.slot = nil
end

local function pool_collect()
	local frame = system.GetFrameNumber()

	while pool_pending[1] and frame - pool_pending[1].frame > scatter.SURFACE_RING + 1 do
		local entry = table.remove(pool_pending, 1)
		pool:Free(entry.offset, entry.class)
	end
end

local function band_of(distance)
	if distance < scatter.BAND_FIRST then return 0 end

	return math.floor(math.log(distance / scatter.BAND_FIRST) / math.log(scatter.BAND_RATIO)) + 1
end

local function band_distance(band)
	if band == 0 then return 0 end

	return scatter.BAND_FIRST * scatter.BAND_RATIO ^ (band - 1)
end

local function cpu_keep(proto, distance)
	local set = proto.set
	local far = proto.max_distance * proto.distance_multiplier * proto.reach
	local full = proto.full_density_distance * proto.distance_multiplier * proto.reach

	if distance >= far then return 0 end

	local ratio = full / math.max(distance, 0.001)
	local fade = math.clamp((distance - far * 0.7) / (far * 0.3), 0, 1)
	return math.min(ratio * ratio, 1) * (1 - fade * fade * (3 - 2 * fade))
end

local function estimate_unit(set, material_density, distance, size)
	local total = 0

	for _, proto in ipairs(set.protos) do
		if proto.state == "ready" then
			total = total + proto.density * proto.density_multiplier * material_density * cpu_keep(proto, distance) * (
					1 - 0.5 * proto.cluster_amount
				) * size ^ 2
		end
	end

	return total * 1.3
end

local function release_unit(unit)
	pool_release(unit)
	unit.state.units[unit.key] = nil
	unit.dead = true
end

local function acquire_slot()
	if free_slots[1] then return table.remove(free_slots) end

	assert(next_slot < scatter.MAX_UNITS, "too many scatter units")
	next_slot = next_slot + 1
	return next_slot - 1
end

local function apply_unit_counts(b, slot)
	local frame = unit_readback_frames[slot]

	if not frame then return end

	local counts = b.unit_counts_data + slot * scatter.MAX_UNITS

	for _, unit in ipairs(units) do
		if unit.offset and unit.bake_frame <= frame and unit.count_for ~= unit.bake_frame then
			unit.count_for = unit.bake_frame
			unit.count = counts[unit.slot]

			if unit.count == 0 then
				pool_release(unit)
			elseif unit.count > 2 ^ unit.class then
				unit.hint = unit.class < MAX_CLASS and unit.count * 1.25 or nil
			elseif unit.class > 8 and unit.count * 4 < 2 ^ unit.class then
				unit.hint = math.max(unit.count * 1.5, 64)
			end
		end
	end
end

local function bake_unit(cmd, b, passes, unit, surface, surface_index, band)
	local distance = band_distance(band)
	local material_density = surface.material:GetScatterDensity()
	local wanted = unit.hint

	if not wanted and unit.count then
		wanted = unit.count * 2
	elseif not wanted then
		wanted = estimate_unit(surface.set, material_density, distance, unit.size)

		if unit.tier > 1 and wanted > scatter.PROBE_ABOVE then
			wanted = scatter.PROBE_ROOM
		end
	end

	local class = next_class(math.max(wanted, 1))
	local offset = pool:Alloc(class)

	if not unit.hint then
		local probe_class = next_class(scatter.PROBE_ROOM)

		while not offset and class > probe_class do
			class = class - 1
			offset = pool:Alloc(class)
		end
	end

	if not offset then pool_release(unit) end

	while not offset do
		local farthest

		for _, other in ipairs(units) do
			if
				other.offset and
				other.bake_frame ~= system.GetFrameNumber()
				and
				(
					not farthest or
					other.dist > farthest.dist
				)
			then
				farthest = other
			end
		end

		if not farthest or farthest.dist <= unit.dist then
			if system.GetFrameNumber() - pool_warned > 600 then
				pool_warned = system.GetFrameNumber()
				logf("scatter: the baked pool is full, units far away stay empty\n")
			end

			return false
		end

		pool_release(farthest)
		pool_collect()
		offset = pool:Alloc(class)

		if not offset then return false end
	end

	pool_release(unit)
	unit.offset = offset
	unit.slot = acquire_slot()
	unit.class = class
	unit.hint = nil
	unit.baked_band = band
	unit.set = surface.set
	unit.epoch = bake_epoch
	unit.stamp = unit.state.stamp
	unit.bake_frame = system.GetFrameNumber()
	unit.count = nil
	unit.count_for = nil

	for _, pass in ipairs{passes.tiles, passes.instances} do
		pass.surface_index = surface_index
		pass.mask_texture = pass:GetTextureIndex(surface.material:GetTerrainMaterialTexture())
		pass.triangle_count = b.surface_data[surface_index].info[0]
		pass.unit_slot = unit.slot
		pass.unit_offset = offset
		pass.unit_capacity = 2 ^ class
		pass.unit_min_x = unit.min_x
		pass.unit_min_z = unit.min_z
		pass.unit_max_x = unit.min_x + unit.size
		pass.unit_max_z = unit.min_z + unit.size
		pass.band_distance = distance
	end

	barrier(
		cmd,
		b.args,
		"compute",
		"transfer",
		{"shader_read", "shader_write"},
		"transfer_write"
	)
	barrier(
		cmd,
		b.unit_counts,
		"compute",
		"transfer",
		{"shader_read", "shader_write"},
		"transfer_write"
	)
	cmd:UpdateBuffer(b.args, 0, 16, JOB_RESET)
	cmd:UpdateBuffer(b.unit_counts, unit.slot * 4, 4, ZERO_WORD)
	barrier(
		cmd,
		b.args,
		"transfer",
		"compute",
		"transfer_write",
		{"shader_read", "shader_write"}
	)
	barrier(
		cmd,
		b.unit_counts,
		"transfer",
		"compute",
		"transfer_write",
		{"shader_read", "shader_write"}
	)

	if passes.tiles.triangle_count > 0 then
		passes.tiles:Dispatch(
			cmd,
			math.min(passes.tiles.triangle_count, scatter.TILE_GROUPS_PER_ROW),
			math.ceil(passes.tiles.triangle_count / scatter.TILE_GROUPS_PER_ROW),
			1,
			1
		)
	end

	barrier(cmd, b.jobs, "compute", "compute", "shader_write", "shader_read")
	barrier(
		cmd,
		b.args,
		"compute",
		{"draw_indirect", "compute"},
		"shader_write",
		{"indirect_command_read", "shader_read", "shader_write"}
	)
	passes.instances:DispatchIndirect(cmd, b.args, 0, render.GetCurrentFrame())
	return true
end

local visit_surface, visit_state, visit_frame, visit_dy, visit_camera_x, visit_camera_z, visit_reach
local visit_min_x, visit_max_x, visit_min_z, visit_max_z

local function unit_key(tier, cx, cz)
	return tier * 2 ^ 41 + (cx + 524288) * 1048576 + cz + 524288
end

local visit_cell

do
	-- only the first BAKE_BUDGET by priority are baked in a frame, so only those are kept and the rest are counted
	local function offer_bake(unit, surface, band, priority)
		bake.total = bake.total + 1

		if priority >= 3e6 then
			bake.farther = bake.farther + 1
		elseif priority >= 2e6 then
			bake.nearer = bake.nearer + 1
		else
			bake.new = bake.new + 1
		end

		local top = bake.top
		local count = bake.count

		if count == scatter.BAKE_BUDGET then
			if priority >= top[count].priority then return end
		else
			count = count + 1
			bake.count = count
			top[count] = top[count] or {}
		end

		local at = count

		while at > 1 and top[at - 1].priority > priority do
			at = at - 1
		end

		local entry = top[count]

		for i = count, at + 1, -1 do
			top[i] = top[i - 1]
		end

		top[at] = entry
		entry.unit, entry.surface, entry.band, entry.priority = unit, surface, band, priority
	end

	local function cell_distance(tier, cx, cz)
		local size = scatter.BAKE_CELLS[tier]
		local x0, z0 = cx * size, cz * size

		if
			x0 > visit_max_x or
			x0 + size <= visit_min_x or
			z0 > visit_max_z or
			z0 + size <= visit_min_z
		then
			return nil
		end

		local dx = math.max(x0 - visit_camera_x, 0, visit_camera_x - (x0 + size))
		local dz = math.max(z0 - visit_camera_z, 0, visit_camera_z - (z0 + size))
		local distance = math.sqrt(dx * dx + visit_dy * visit_dy + dz * dz)

		if distance > visit_reach then return nil end

		return distance
	end

	local function visit_leaf(tier, cx, cz, distance)
		local size = scatter.BAKE_CELLS[tier]
		local x0, z0 = cx * size, cz * size
		local state = visit_state
		local key = unit_key(tier, cx, cz)
		local unit = state.units[key]

		if not unit then
			unit = {
				state = state,
				key = key,
				tier = tier,
				size = size,
				min_x = x0,
				min_z = z0,
			}
			scatter.units_created = (scatter.units_created or 0) + 1
			state.units[key] = unit
			units[#units + 1] = unit
			local fallbacks = {}

			for t = tier + 1, #scatter.BAKE_CELLS do
				local f = 4 ^ (t - tier)
				local other = state.units[unit_key(t, math.floor(cx / f), math.floor(cz / f))]

				if other then fallbacks[#fallbacks + 1] = other end
			end

			for t = tier - 1, 1, -1 do
				local f = 4 ^ (tier - t)

				for i = 0, f - 1 do
					for j = 0, f - 1 do
						local other = state.units[unit_key(t, cx * f + i, cz * f + j)]

						if other then fallbacks[#fallbacks + 1] = other end
					end
				end
			end

			unit.fallbacks = fallbacks
		end

		unit.seen = visit_frame
		unit.dist = distance
		state.wanted = state.wanted + 1
		local baked = unit.offset or unit.count == 0

		if baked then state.baked = state.baked + 1 end

		if not baked then
			for _, other in ipairs(unit.fallbacks) do
				if other.offset and not other.dead then other.seen = visit_frame end
			end
		end

		local band = band_of(distance)
		local priority
		local rank = scatter.view_priority:Rank(x0, state.min_y, z0, x0 + size, state.max_y, z0 + size)

		if
			not baked or
			unit.epoch ~= bake_epoch or
			unit.stamp ~= state.stamp or
			unit.hint
		then
			priority = state.retiring and 1e6 + rank or rank
		elseif band < unit.baked_band then
			priority = 2e6 + rank
		elseif band > unit.baked_band + 1 then
			priority = 3e6 + rank
		end

		if priority then offer_bake(unit, visit_surface, band, priority) end
	end

	function visit_cell(tier, cx, cz)
		local distance = cell_distance(tier, cx, cz)

		if not distance then return end

		if tier > 1 and distance < scatter.BAKE_CELLS[tier] * scatter.BAKE_SPLIT then
			for i = 0, 3 do
				for j = 0, 3 do
					visit_cell(tier - 1, cx * 4 + i, cz * 4 + j)
				end
			end

			return
		end

		visit_leaf(tier, cx, cz, distance)
	end
end

function scatter.GetSurfaceStatus(entry)
	local state = surface_states[entry]

	if not state or system.GetFrameNumber() - state.frame > 1 then return nil end

	return state.wanted, state.baked
end

function scatter.IsSurfaceReady(entry)
	if not enabled:Get() then return true end

	local state = surface_states[entry]

	if not state or system.GetFrameNumber() - state.frame > 1 then return false end

	return state.baked == state.wanted
end

local placed_units = {}
local active_placed = {}
local placed_copy = BufferCopy()
local COUNT_WORD = ffi.new("uint32_t[1]")
scatter.PLACED_CELL = 512
scatter.PLACED_UPLOADS = 4
scatter.PLACED_CONFORMS = 2
scatter.PLACED_CONFORM_INTERVAL = 300

do
	function scatter.WritePlacement(out, at, x, y, z, scale, yaw, nx, ny, nz)
		local sign = nz >= 0 and 1 or -1
		local a = -1 / (sign + nz)
		local b = nx * ny * a
		local b1x, b1y, b1z = 1 + sign * nx * nx * a, sign * b, -sign * nx
		local b2x, b2y, b2z = b, sign + ny * ny * a, -ny
		local c, s = math.cos(yaw), math.sin(yaw)
		local xx, xy, xz = b1x * c + b2x * s, b1y * c + b2y * s, b1z * c + b2z * s
		local zx, zy, zz = xy * nz - xz * ny, xz * nx - xx * nz, xx * ny - xy * nx
		out[at], out[at + 1], out[at + 2], out[at + 3] = xx * scale, xy * scale, xz * scale, 0
		out[at + 4], out[at + 5], out[at + 6] = nx * scale, ny * scale, nz * scale
		out[at + 7] = 0
		out[at + 8], out[at + 9], out[at + 10], out[at + 11] = zx * scale, zy * scale, zz * scale, 0
		out[at + 12], out[at + 13], out[at + 14], out[at + 15] = x, y, z, 1
	end
end

function scatter.AddPlacements(proto, matrices, count)
	assert(proto.placed, proto.name .. " is not a placed prototype")
	local cell = scatter.PLACED_CELL
	local groups, order = {}, {}

	for i = 0, count - 1 do
		local key = (
				math.floor(matrices[i * 16 + 12] / cell) + 32768
			) * 65536 + math.floor(matrices[i * 16 + 14] / cell) + 32768
		local group = groups[key]

		if not group then
			group = {n = 0}
			groups[key] = group
			order[#order + 1] = group
		end

		group.n = group.n + 1
		group[group.n] = i
	end

	local handle = {proto = proto, units = {}, count = count, hidden = false}

	for _, group in ipairs(order) do
		assert(group.n <= 2 ^ MAX_CLASS, "too many placed instances in a cell")
		local data = ffi.new("float[?]", group.n * 16)
		local unit = {
			handle = handle,
			proto = proto,
			data = data,
			words = ffi.cast("uint32_t *", data),
			n = group.n,
			min_x = math.huge,
			min_y = math.huge,
			min_z = math.huge,
			max_x = -math.huge,
			max_y = -math.huge,
			max_z = -math.huge,
		}

		for k = 1, group.n do
			local at = (k - 1) * 16
			ffi.copy(data + at, matrices + group[k] * 16, 64)
			local x, y, z = data[at + 12], data[at + 13], data[at + 14]
			unit.min_x, unit.max_x = math.min(unit.min_x, x), math.max(unit.max_x, x)
			unit.min_y, unit.max_y = math.min(unit.min_y, y), math.max(unit.max_y, y)
			unit.min_z, unit.max_z = math.min(unit.min_z, z), math.max(unit.max_z, z)
		end

		handle.units[#handle.units + 1] = unit
		placed_units[#placed_units + 1] = unit
	end

	proto.placed_count = (proto.placed_count or 0) + count
	proto.sized_density = nil
	return handle
end

function scatter.RemovePlacements(handle)
	local proto = handle.proto
	proto.placed_count = math.max((proto.placed_count or 0) - handle.count, 0)
	proto.sized_density = nil

	for _, unit in ipairs(handle.units) do
		unit.dead = true

		if unit.source then unit.source:Remove() end

		pool_release(unit)
	end

	local kept = 0

	for _, unit in ipairs(placed_units) do
		if not unit.dead then
			kept = kept + 1
			placed_units[kept] = unit
		end
	end

	for i = kept + 1, #placed_units do
		placed_units[i] = nil
	end
end

function scatter.GetPlacedStatus()
	local uploaded = 0

	for _, unit in ipairs(placed_units) do
		if unit.offset and unit.index_written == unit.proto.index then
			uploaded = uploaded + 1
		end
	end

	return #placed_units, uploaded, #active_placed
end

function scatter.GetPoolStatus()
	local live, used, rooms = 0, 0, 0
	local free, free_by_class = pool:GetFree()
	local pending = 0

	for _, unit in ipairs(units) do
		if unit.offset then
			rooms = rooms + 1
			live = live + 2 ^ unit.class
			used = used + math.min(unit.count or 2 ^ unit.class, 2 ^ unit.class)
		end
	end

	for _, unit in ipairs(placed_units) do
		if unit.offset then
			rooms = rooms + 1
			live = live + 2 ^ unit.class
			used = used + unit.n
		end
	end

	for _, entry in ipairs(pool_pending) do
		pending = pending + 2 ^ entry.class
	end

	return {
		top = pool.Top,
		size = pool.Size,
		rooms = rooms,
		live = live,
		used = used,
		free = free,
		free_by_class = free_by_class,
		pending = pending,
	}
end

function scatter.SetPlacementsHidden(handle, hidden)
	handle.hidden = hidden
end

local function upload_placed(cmd, b, unit, proto, frame)
	if not unit.offset then
		local class = next_class(unit.n)
		local offset = pool:Alloc(class)

		if not offset then
			if frame - pool_warned > 600 then
				pool_warned = frame
				logf("scatter: the baked pool is full, placed instances far away stay out\n")
			end

			return false
		end

		unit.offset = offset
		unit.class = class
		unit.slot = acquire_slot()
	end

	for i = 0, unit.n - 1 do
		unit.words[i * 16 + 11] = proto.index
	end

	unit.index_written = proto.index
	local size = unit.n * 64

	if unit.source then unit.source:Remove() end

	unit.source = render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"transfer_src", "storage_buffer", "shader_device_address"},
		memory_property = {"host_visible", "host_coherent"},
		data = unit.data,
		label = "scatter placements",
	}
	placed_copy[0].srcOffset = 0
	placed_copy[0].dstOffset = unit.offset * 64
	placed_copy[0].size = size
	barrier(
		cmd,
		b.baked,
		"compute",
		"transfer",
		{"shader_read", "shader_write"},
		"transfer_write"
	)
	cmd:CopyBuffer(unit.source, b.baked, placed_copy, 1)
	barrier(
		cmd,
		b.baked,
		"transfer",
		"compute",
		"transfer_write",
		{"shader_read", "shader_write"}
	)
	COUNT_WORD[0] = unit.n
	barrier(
		cmd,
		b.unit_counts,
		"compute",
		"transfer",
		{"shader_read", "shader_write"},
		"transfer_write"
	)
	cmd:UpdateBuffer(b.unit_counts, unit.slot * 4, 4, COUNT_WORD)
	barrier(
		cmd,
		b.unit_counts,
		"transfer",
		"compute",
		"transfer_write",
		{"shader_read", "shader_write"}
	)
	unit.conform_epoch = nil
	return true
end

-- weathering prototypes look around with rays at bake time (nooks, low spots, sky) and conforming ones find the ground
-- with rays, so both are stale once the static scene around them changed, or were made before that geometry reached the
-- ray traced scene; they are made again half a second after the static scene stops changing
local static_epoch = 0

local function update_placed(cmd, b, passes, frame, camera)
	list.clear(active_placed)
	local uploads, conforms = 0, 0
	local tlas_set = false

	for pass = 1, scatter.PLACED_UPLOADS + 1 do
		local nearest, nearest_distance

		for _, unit in ipairs(placed_units) do
			local proto = unit.proto

			if
				not unit.handle.hidden and
				proto.state == "ready" and
				proto.index and
				unit.index_written ~= proto.index and
				unit.upload_frame ~= frame
			then
				local dx = math.max(unit.min_x - camera.x, 0, camera.x - unit.max_x)
				local dy = math.max(unit.min_y - camera.y, 0, camera.y - unit.max_y)
				local dz = math.max(unit.min_z - camera.z, 0, camera.z - unit.max_z)
				local d = dx * dx + dy * dy + dz * dz
				local far = proto.max_distance * proto.distance_multiplier

				if d <= far * far and (not nearest or d < nearest_distance) then
					nearest, nearest_distance = unit, d
				end
			end
		end

		if not nearest or uploads >= scatter.PLACED_UPLOADS then break end

		nearest.upload_frame = frame
		uploads = uploads + 1
		upload_placed(cmd, b, nearest, nearest.proto, frame)
	end

	for _, unit in ipairs(placed_units) do
		local proto = unit.proto

		if
			not unit.handle.hidden and
			unit.offset and
			proto.index and
			unit.index_written == proto.index
		then
			local dx = math.max(unit.min_x - camera.x, 0, camera.x - unit.max_x)
			local dy = math.max(unit.min_y - camera.y, 0, camera.y - unit.max_y)
			local dz = math.max(unit.min_z - camera.z, 0, camera.z - unit.max_z)
			local far = proto.max_distance * proto.distance_multiplier

			if dx * dx + dy * dy + dz * dz <= far * far then
				active_placed[#active_placed + 1] = unit

				if
					passes.conform and
					proto.conform and
					conforms < scatter.PLACED_CONFORMS and
					(
						unit.conform_epoch ~= static_epoch or
						frame - unit.conform_frame > scatter.PLACED_CONFORM_INTERVAL
					)
				then
					if not tlas_set then
						tlas_set = true
						passes.conform:UpdateDescriptorSet(
							"acceleration_structure_khr",
							render.GetCurrentFrame(),
							BINDING_SCENE,
							0,
							scene_rt.GetBuiltTLAS(cmd)
						)
					end

					conforms = conforms + 1
					unit.conform_frame = frame
					unit.conform_epoch = static_epoch
					passes.conform.source = unit.source:GetDeviceAddress()
					passes.conform.unit_offset = unit.offset
					passes.conform.unit_count = unit.n
					passes.conform:Dispatch(cmd, math.ceil(unit.n / 64), 1, 1, render.GetCurrentFrame())
					barrier(
						cmd,
						b.baked,
						"compute",
						"compute",
						"shader_write",
						{"shader_read", "shader_write"}
					)
				end
			end
		end
	end
end

do
	local dirty_queue
	local changed_at

	function scatter.UpdateStaticEpoch()
		dirty_queue = dirty_queue or bridge.CreateDirtyQueue(true)
		local all, boxes = bridge.ConsumeDirty(dirty_queue)

		if all or boxes[1] then changed_at = system.GetElapsedTime() end

		if
			changed_at and
			system.GetElapsedTime() - changed_at > 0.5 and
			meshes.GetPendingCount() == 0
		then
			changed_at = nil
			static_epoch = static_epoch + 1
		end
	end
end

-- what a surface needs from its visual (alive, box, signature) is read again only when the scene bridge replaced the
-- visual's scene box (added, removed, hidden, moved), plus a rotating slice per frame for changes the bridge does not see
-- (material and weathering edits)
local SURFACE_REFRESH_SLICES = 16
local changed_visuals

local function refresh_surface(surface)
	local component = surface.component
	local visible = component:GetVisible()
	local aabb = component:GetWorldAABB()
	surface.refreshed = true
	surface.visible = visible
	surface.live = aabb ~= nil and
		surface.entry.polygon3d:GetMesh():IsValid() and
		(
			visible or
			scatter.preloaded[component] ~= nil
		)

	if not aabb then return end

	surface.min_x, surface.min_y, surface.min_z = aabb.min_x, aabb.min_y, aabb.min_z
	surface.max_x, surface.max_y, surface.max_z = aabb.max_x, aabb.max_y, aabb.max_z

	if surface.live then
		surface.signature = aabb.min_x + aabb.max_x * 3 + aabb.min_z * 7 + aabb.max_z * 11 + aabb.min_y * 13 + aabb.max_y * 17 + surface.material:GetScatterDensity() * 19 + scatter.GetSurfaceWeathering(surface) * 23
	end
end

local function collect_bakes(candidates, camera, reach, frame)
	bake.count, bake.total, bake.new, bake.nearer, bake.farther = 0, 0, 0, 0, 0
	changed_visuals = changed_visuals or bridge.CreateVisualQueue()
	local any_changed = next(changed_visuals) ~= nil
	local slice = frame % SURFACE_REFRESH_SLICES

	for i, surface in ipairs(candidates) do
		if
			not surface.refreshed or
			(
				any_changed and
				changed_visuals[surface.component]
			)
			or
			i % SURFACE_REFRESH_SLICES == slice
		then
			refresh_surface(surface)
		end

		if surface.live then
			local min_x, max_x = math.max(surface.min_x, camera.x - reach), math.min(surface.max_x, camera.x + reach)
			local min_z, max_z = math.max(surface.min_z, camera.z - reach), math.min(surface.max_z, camera.z + reach)

			if
				min_x <= max_x and
				min_z <= max_z and
				camera.y > surface.min_y - reach and
				camera.y < surface.max_y + reach
			then
				local state = surface_states[surface.entry]

				if not state then
					state = {units = {}, stamp = 0}
					surface_states[surface.entry] = state
				end

				state.wanted, state.baked, state.frame = 0, 0, frame
				state.preload = not surface.visible
				state.retiring = scatter.retiring[surface.component]
				state.min_y, state.max_y = surface.min_y, surface.max_y
				local signature = surface.signature + (
						surface.set.has_weathering and
						static_epoch * 29 or
						0
					)

				if state.signature ~= signature then
					state.signature = signature
					state.stamp = state.stamp + 1
				end

				visit_surface, visit_state, visit_frame = surface, state, frame
				visit_dy = math.max(surface.min_y - camera.y, 0, camera.y - surface.max_y)
				visit_camera_x, visit_camera_z, visit_reach = camera.x, camera.z, reach
				visit_min_x, visit_max_x, visit_min_z, visit_max_z = min_x, max_x, min_z, max_z
				local top = scatter.BAKE_CELLS[#scatter.BAKE_CELLS]

				-- nothing of a weathering set grows on a surface that isn't weathered, so it takes no rooms in the pool
				if not surface.set.only_weathering or scatter.GetSurfaceWeathering(surface) > 0 then
					for cx = math.floor(min_x / top), math.floor(max_x / top) do
						for cz = math.floor(min_z / top), math.floor(max_z / top) do
							visit_cell(#scatter.BAKE_CELLS, cx, cz)
						end
					end
				end
			end
		end
	end

	if any_changed then table.clear(changed_visuals) end
end

local function write_cull_tables(b, ring, frame)
	local unit_base = ring * scatter.MAX_UNITS
	local block_base = ring * (scatter.MAX_BAKED / 64)
	local unit_count, block_count = 0, 0

	for _, unit in ipairs(units) do
		if unit.offset and unit.seen == frame and not unit.state.preload then
			local capacity = 2 ^ unit.class
			local blocks = math.ceil((unit.count and math.min(unit.count, capacity) or capacity) / 64)
			local entry = (unit_base + unit_count) * 4
			b.units_data[entry] = unit.offset
			b.units_data[entry + 1] = capacity
			b.units_data[entry + 2] = unit.slot
			b.units_data[entry + 3] = 0

			for block = 0, blocks - 1 do
				local at = (block_base + block_count) * 2
				b.blocks_data[at] = unit_count
				b.blocks_data[at + 1] = block
				block_count = block_count + 1
			end

			unit_count = unit_count + 1
		end
	end

	for _, unit in ipairs(active_placed) do
		local entry = (unit_base + unit_count) * 4
		b.units_data[entry] = unit.offset
		b.units_data[entry + 1] = unit.n
		b.units_data[entry + 2] = unit.slot
		b.units_data[entry + 3] = 0

		for block = 0, math.ceil(unit.n / 64) - 1 do
			local at = (block_base + block_count) * 2
			b.blocks_data[at] = unit_count
			b.blocks_data[at + 1] = block
			block_count = block_count + 1
		end

		unit_count = unit_count + 1
	end

	return unit_base, block_base, block_count
end

local function pre_draw(cmd)
	surface_count = 0

	if not enabled:Get() then return end

	local candidates = get_surfaces()

	if not candidates[1] and not placed_units[1] then return end

	local b = get_buffers()
	local passes = get_compute_passes()

	if draw_version ~= ScatterSet.version then
		rebuild_streams()
		local signature = {}

		for i, proto in ipairs(ScatterSet.GetPrototypes()) do
			signature[i] = proto.uid .. (proto.state == "ready" and "r" or "n")
		end

		signature = table.concat(signature, ",")

		if signature ~= last_signature then
			last_signature = signature
			bake_epoch = bake_epoch + 1
		end
	end

	local protos = ScatterSet.GetPrototypes()
	local ring = (render.GetCurrentFrame() - 1) % scatter.SURFACE_RING
	adjust_rooms()
	apply_unit_counts(b, ring)

	for _, proto in ipairs(protos) do
		if not proto.parent then
			local wanted_reach = get_reach(proto)

			if
				proto.sized_density ~= proto.density_multiplier or
				proto.sized_distance ~= proto.distance_multiplier or
				proto.sized_reach ~= wanted_reach
			then
				bake_epoch = bake_epoch + 1
			end

			if
				proto.sized_density ~= proto.density_multiplier or
				proto.sized_distance ~= proto.distance_multiplier or
				proto.sized_reach ~= wanted_reach or
				proto.sized_scale ~= billboard_scale:Get()
				or
				proto.sized_switch ~= get_switch(proto)
				or
				proto.sized_mid ~= get_mid_switch(proto)
			then
				size_prototype(proto)
			end
		end
	end

	if layout_dirty then assign_streams() end

	for i, proto in ipairs(protos) do
		write_prototype(b.prototype_data[i - 1], proto)
	end

	upload(cmd, b.prototypes, b.prototype_memory, ffi.sizeof(ScatterPrototype) * #protos)
	barrier(cmd, b.prototypes, "transfer", "compute", "transfer_write", "shader_read")
	pool_collect()
	local frame = system.GetFrameNumber()
	local camera_object = render3d.GetCamera()
	local camera = camera_object:GetPosition()
	scatter.view_priority:Update(
		camera,
		camera_object:GetRotation():GetForward(),
		scatter.view_priority.GetHalfAngle(camera_object)
	)
	local surface_base = ring * scatter.MAX_SURFACES
	local reach = 0

	for _, proto in ipairs(protos) do
		if not proto.placed then
			reach = math.max(reach, proto.max_distance * proto.distance_multiplier * proto.reach)
		end
	end

	collect_bakes(candidates, camera, reach, frame)
	scatter.pending_new, scatter.pending_nearer, scatter.pending_farther = bake.new, bake.nearer, bake.farther
	scatter.pending_bakes = bake.total
	scatter.unit_count = #units
	scatter.pool_top = pool.Top

	if bake.count > 0 then
		if RAY_QUERY then
			passes.instances:UpdateDescriptorSet(
				"acceleration_structure_khr",
				render.GetCurrentFrame(),
				BINDING_SCENE,
				0,
				scene_rt.GetBuiltTLAS(cmd)
			)
		end

		for i = 1, bake.count do
			local entry = bake.top[i]
			local surface = entry.surface

			if not surface.index_frame or surface.index_frame ~= frame then
				if surface_count < scatter.MAX_SURFACES then
					surface.index = surface_base + surface_count
					surface.index_frame = frame
					write_surface(b.surface_data[surface.index], surface, passes.instances)
					surface_count = surface_count + 1
				end
			end

			if surface.index_frame == frame then
				bake_unit(cmd, b, passes, entry.unit, surface, surface.index, entry.band)
				scatter.bakes_done = (scatter.bakes_done or 0) + 1
			end
		end

		barrier(cmd, b.baked, "compute", "compute", "shader_write", "shader_read")
		barrier(cmd, b.unit_counts, "compute", "compute", "shader_write", "shader_read")
	end

	update_placed(cmd, b, passes, frame, camera)
	local kept = 0

	for _, unit in ipairs(units) do
		if frame - unit.seen > 30 then
			release_unit(unit)
		else
			kept = kept + 1
			units[kept] = unit
		end
	end

	for i = kept + 1, #units do
		units[i] = nil
	end

	local unit_base, block_base, block_count = write_cull_tables(b, ring, frame)
	local streams = scene_draw.BeginStreams(cmd)

	if block_count > 0 then
		passes.cull.streams = streams
		passes.cull.block_count = block_count
		passes.cull.unit_base = unit_base
		passes.cull.block_base = block_base
		passes.cull:Dispatch(cmd, block_count, 1, 1, 1)
	end

	scene_draw.EndStreams(cmd)
	barrier(cmd, b.unit_counts, "compute", "transfer", "shader_write", "transfer_read")
	demand_copy[0].srcOffset = 0
	demand_copy[0].dstOffset = ring * scatter.MAX_UNITS * 4
	demand_copy[0].size = scatter.MAX_UNITS * 4
	cmd:CopyBuffer(b.unit_counts, b.unit_counts_readback, demand_copy, 1)
	unit_readback_frames[ring] = frame
end

event.AddListener("PreSceneBuild", "scatter", function(cmd)
	if render3d.HasPipelineVariants("gbuffer_multi_draw") then
		scatter.UpdateStaticEpoch()
		gpu_timing.BeginScope(cmd, "scatter")
		pre_draw(cmd)
		gpu_timing.EndScope(cmd, "scatter")
	end
end)

return scatter
