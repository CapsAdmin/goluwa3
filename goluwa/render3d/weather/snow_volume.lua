local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local VertexBuffer = import("goluwa/render/vertex_buffer.lua")
local IndexBuffer = import("goluwa/render/index_buffer.lua")
local index_pool = import("goluwa/render3d/model/index_pool.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Entity = import("goluwa/entities/entity.lua")
local AABB = import("goluwa/structs/aabb.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local sky_columns = import("goluwa/render3d/weather/sky_columns.lua")
local snow_press = import("goluwa/render3d/weather/snow_press.lua")
local bridge = import("goluwa/render3d/scene/bridge.lua")
local snow_volume = {}
-- snow as a volume in cascades of cells around the camera, sheared so its columns lean with the fall: the vegetation in
-- each column and the first solid surface down it catch what reaches them along the fall (traced through the scene),
-- and it piles up along the fall over what caught it, is blurred into soft masses (wide across, short up and down) and its surface is drawn as a mesh, so it
-- gathers on anything (ground, rails, crowns) at the scale of snow rather than of a texel; each cascade is SIZE cells
-- on a side, finest first, and draws only where no finer one does
snow_volume.SIZE = 256
snow_volume.CASCADES = {0.05, 0.1, 0.4, 1.6}
-- the widest the cone of directions snow reaches a point from (horizontal over vertical): the fall's spread grows
-- with wind turbulence, but lying snow settled over hours and only drifts this far in under a shelter
snow_volume.MAX_SPREAD = 0.5
-- snow thinner than this (metres, the same in every cascade, or a boundary sweeping past turns it on and off) is left
-- to the surface's own snow, or the mesh would fight with it; above it the mesh carries how thick it is and thins out
-- through a ragged edge (the snow surface material)
snow_volume.THINNEST = 0.02
-- how thick (in cells) a solid counts at least below where snow lands on it: more than the blur up and down thins
snow_volume.MIN_SOLID_CELLS = 3
-- past where snow lies the mesh runs on as far as the blur spread it and sinks up to this many cells into what it lies
-- on, so it ends where it meets the surface rather than in a cut along the cells
snow_volume.RIM_SINK = 2
-- what is pressed into the snow (snow_press) is put into cascades with cells up to this size
snow_volume.PRESS_CELL = 0.1
-- the columns are traced from at least this far above the camera
snow_volume.ABOVE_CAMERA = 100
-- a cascade moves in steps of this many of its cells
snow_volume.SNAP = 8
-- the share of the snow still falling a cell of vegetation catches
snow_volume.CATCH = 0.45
-- how much higher snow piles in a canopy than the share it caught: it lies loose over the leaves
snow_volume.CANOPY_LOFT = 2
-- the blur across, as a share of the snow's depth (so relief smaller than the snow is buried under a swell, at any
-- cell size) and at least this many cells, and up and down in cells
snow_volume.BLUR_ACROSS_DEPTH = 0.7
snow_volume.BLUR_ACROSS_CELLS = 2
snow_volume.BLUR_UP = 1
-- vertices and triangles a cascade's surface can hold: vertices must fit the largest tier of shared vertex extras
-- (2^20) and triangles the visibility buffer's index bits (2^21)
snow_volume.VERTEX_CAPACITY = 1040000
snow_volume.CAPACITY = 1000000
pvars.StartGroup("Rendering", "Weather", {store = false})
snow_volume.enabled = pvars.Setup2{
	key = "r_snow_volume",
	default = true,
	help = "lying snow as a volume (piled up each column and blurred into masses); off leaves only the snow look on surfaces",
}
pvars.EndGroup()
local CELLS = snow_volume.SIZE ^ 3
local state = {cascades = {}, next_cascade = 1}
snow_volume.state = state
local params = {}

local function get_block()
	return {
		{"field_a", "uint64_t"},
		{"field_b", "uint64_t"},
		{"vertices", "uint64_t"},
		{"counter", "uint64_t"},
		{"indices", "uint64_t"},
		{"pool_indices", "uint64_t"},
		{"columns", "uint64_t"},
		{"vegetation", "uint64_t"},
		{"instances", "uint64_t"},
		{"origin", "ivec4"},
		{"sky", "vec4"},
		{"cell", "float"},
		{"top", "float"},
		{"base", "float"},
		{"spread", "float"},
		{"depth_cells", "float"},
		{"catch", "float"},
		{"loft", "float"},
		{"hold_up", "float"},
		{"full_up", "float"},
		{"rise", "float"},
		{"pass", "int"},
		{"level", "int"},
		{"blur_across", "int"},
		{"capacity", "int"},
		{"vertex_capacity", "int"},
		{"snow", "int"},
		unpack(snow_press.BLOCK),
	}
end

local function write_block(self, block)
	local cascade = params.cascade
	block.snow = params.snow and 1 or 0
	block.columns = cascade.columns_address
	block.instances = instances.GetDataTable():GetAddress()

	if params.snow then
		block.field_a = state.field_a_address
		block.field_b = state.field_b_address
		block.vertices = cascade.vertex_buffer.buffer:GetDeviceAddress()
		block.counter = state.counter_address
		block.indices = cascade.index_buffer.buffer:GetDeviceAddress()
		block.pool_indices = index_pool.GetBuffer():GetDeviceAddress() + index_pool.GetFirstIndex(cascade.index_buffer) * 4
		block.vegetation = state.vegetation_address
	end

	block.origin[0], block.origin[1], block.origin[2] = cascade.origin[1], cascade.origin[2], cascade.origin[3]
	surface_weather.precipitation_direction:CopyToFloatPointer(block.sky)
	block.cell = cascade.cell
	block.top = params.top
	block.base = params.base
	block.spread = math.min(surface_weather.precipitation_spread, snow_volume.MAX_SPREAD)
	block.depth_cells = surface_weather.snow_depth / cascade.cell
	block.catch = snow_volume.CATCH
	block.loft = snow_volume.CANOPY_LOFT
	local hold_slope = surface_weather.GetSnowHoldSlope()
	block.hold_up = math.cos(hold_slope)
	block.full_up = math.cos(hold_slope - surface_weather.SNOW_HOLD_FADE)
	block.rise = surface_weather.GetSnowRise()
	block.pass = params.pass
	block.level = cascade.index - 1
	block.blur_across = math.max(
		snow_volume.BLUR_ACROSS_CELLS,
		math.ceil(snow_volume.BLUR_ACROSS_DEPTH * surface_weather.snow_depth / cascade.cell)
	)
	block.capacity = snow_volume.CAPACITY
	block.vertex_capacity = snow_volume.VERTEX_CAPACITY
	snow_press.WriteBlock(block)
	return block
end

local COMMON_GLSL = [[
	// a cell holds how full it is of snow or what it lies on and of what it lies on alone (half floats), blurred alike,
	// so the snow is where the first exceeds the second and the cells' steps are smoothed away in both
	struct SnowField_t { uint v[]; }; typealias SnowField = Ptr<SnowField_t>;
	// vertices and triangles extracted
	struct SnowCounter_t { uint n[2]; }; typealias SnowCounter = Ptr<SnowCounter_t>;
	// down each column (world heights, -1e9 where there is none): the first solid surfaces the fall lands on, the
	// share of the fall that reaches each and the first pieces of vegetation the fall crosses (sky_columns.lua)
	#define SNOW_CROSSINGS ]] .. sky_columns.CROSSINGS .. [[

	#define SNOW_SURFACES ]] .. sky_columns.SURFACES .. [[

	struct SnowColumn { float surface[SNOW_SURFACES]; float exposure[SNOW_SURFACES]; float crossing[SNOW_CROSSINGS]; };
	struct SnowColumns_t { SnowColumn c[]; }; typealias SnowColumns = Ptr<SnowColumns_t>;
	// whether the cascade's part of a column holds any vegetation
	struct SnowVegetation_t { uint column[]; }; typealias SnowVegetation = Ptr<SnowVegetation_t>;
	#define N ]] .. snow_volume.SIZE .. [[

	uint field_index(int3 c) {
		return uint((c.z * N + c.y) * N + c.x);
	}

	// the grid is sheared along the fall: its columns lean with the wind (each cell's x and z move by the fall's lean
	// times its height over base) so snow stacks along the fall, out from a windward side, while its horizontal axes
	// stay on the world's
	float2 fall_lean() {
		return volume.sky.xz / volume.sky.y;
	}

	float3 unshear(float3 p) {
		float2 lean = fall_lean() * (p.y - volume.base);
		return float3(p.x + lean.x, p.y, p.z + lean.y);
	}
]]
-- the first hit along a ray that stays still: things that move (FLAG_MOVING, which stays on creatures standing
-- still) are passed through, so they neither catch snow nor shelter what is under them from rain and snow
local TRACE_GLSL = [[
	struct SnowInstances_t { uint w[]; }; typealias SnowInstances = Ptr<SnowInstances_t>;

	bool snow_trace(uint flags, uint mask, float3 origin, float tmin, float3 dir, float tmax, out float t, out bool front_face) {
		t = tmax;
		front_face = false;

		for (int k = 0; k < 4; k++) {
			RayQuery<RAY_FLAG_NONE> query;
			query.TraceRayInline(snow_tlas, flags, mask, ray_desc(origin, tmin, dir, tmax));

			while (query.Proceed()) {}

			if (query.CommittedStatus() == COMMITTED_NOTHING) return false;

			t = query.CommittedRayT();
			front_face = query.CommittedTriangleFrontFace();
			uint id = uint(int(query.CommittedInstanceID()));

			if ((SnowInstances(volume.instances).w[id * ]] .. ffi.sizeof(instances.InstanceData) / 4 .. [[u + ]] .. ffi.offsetof(instances.InstanceData, "flags") / 4 .. [[u] & ]] .. instances.FLAG_MOVING .. [[u) == 0u) return true;

			tmin = t + 1e-3;
		}

		return false;
	}
]]

local function get_frame_span()
	return math.max(render.GetSwapchainImageCount() or 1, 1)
end

local function new_pipeline(name, local_size, shader, traces, presses)
	return EasyPipelineCompute.New{
		Name = name,
		DescriptorSetCount = get_frame_span(),
		LocalSize = local_size,
		StorageImages = presses and
			{{Name = "press_map", Format = "r32ui", Access = "readonly", Type = "uimage2D"}} or
			nil,
		DescriptorSets = traces and
			{
				{type = "acceleration_structure_khr", binding_index = 0, stageFlags = "compute"},
			} or
			nil,
		UniformBuffers = {{Name = "volume", Block = get_block(), Write = write_block}},
		CustomDeclarations = (
				traces and
				[[
			[vk::binding(0, 0)] RaytracingAccelerationStructure snow_tlas;
			#define SOLID_MASK ]] .. instances.MASK_GI_SOLID .. [[u
			#define VEGETATION_MASK ]] .. instances.MASK_SEE_THROUGH .. [[u
			]] or
				""
			) .. [[
			struct SnowVertices_t { float v[]; }; typealias SnowVertices = Ptr<SnowVertices_t>;
			]] .. vertex_layout.BuildGlslAccessors("snow_vertices", "SnowVertices", true),
		Shader = COMMON_GLSL .. (
				traces and
				TRACE_GLSL or
				""
			) .. (
				presses and
				snow_press.GetGLSL("press_map", "volume") or
				""
			) .. shader,
	}
end

local pipelines_entry = pipeline_registry.Register{
	Name = "snow_volume",
	Group = "weather",
	Create = function()
		local pipelines = {}
		-- one thread a column: the first solid surface down it, traced along the fall from above every cascade
		pipelines.surface = new_pipeline(
			"snow_volume_surface",
			{x = 8, y = 8, z = 1},
			[[
			void main() {
				int2 column = int2(thread_id.xy);

				if (column.x >= N || column.y >= N) return;

				float2 xz = (float2(volume.origin.xz + column) + 0.5) * volume.cell;
				float t;
				bool front;
				bool hit = snow_trace(RAY_FLAG_FORCE_OPAQUE, SOLID_MASK, unshear(float3(xz.x, volume.top, xz.y)), 0.0, -volume.sky.xyz, 1e5, t, front);
				uint i = uint(column.y * N + column.x);
				SnowColumns columns = SnowColumns(volume.columns);
				columns.c[i].surface[0] = hit ? volume.top - t * volume.sky.y : -1e9;

				for (int k = 1; k < SNOW_SURFACES; k++) columns.c[i].surface[k] = -1e9;

				for (int k = 0; k < SNOW_SURFACES; k++) columns.c[i].exposure[k] = 0.0;

				for (int k = 0; k < SNOW_CROSSINGS; k++) columns.c[i].crossing[k] = -1e9;
			}
		]],
			true
		)
		-- one thread a column: each cell of vegetation in it and each surface the fall lands on (where the column enters a
		-- solid; the ground under a roof too) catch the snow that reaches them along the fall (vegetation a share, a surface
		-- as much as its slope holds), and it piles up over what caught it; each cell holds how full it is of snow or what
		-- it lies on, and what the column is inside of is full (all below where it never leaves: a sheet, an open mesh)
		pipelines.pile = new_pipeline(
			"snow_volume_pile",
			{x = 8, y = 8, z = 1},
			[[
			void pile(SnowField field, int3 at, float height) {
				if (volume.snow == 0) return;

				for (int k = 0; float(k) < height && at.y + k < N; k++) {
					uint i = field_index(at + int3(0, k, 0));
					float2 v = unpackHalf2x16ToFloat(field.v[i]);
					field.v[i] = packHalf2x16(float2(max(v.x, clamp(height - float(k), 0.0, 1.0)), v.y));
				}
			}

			static const int SLOPE_REACH = 2;

			float height_at(int2 column, float fallback) {
				if (any((column < int2(0))) || any((column >= int2(N)))) return fallback;

				float h = SnowColumns(volume.columns).c[column.y * N + column.x].surface[0];
				return h < -1e8 ? fallback : h;
			}

			// how much the surface rises over SLOPE_REACH columns along one axis, from the columns on either side; where
			// they disagree (an edge dropping away, a ridge) the gentler side, so the tops of rails and the brims of boxes
			// hold snow
			float rise_along(int2 column, float here, int2 axis) {
				float a = height_at(column + axis * SLOPE_REACH, here) - here;
				float b = here - height_at(column - axis * SLOPE_REACH, here);
				return a * b <= 0.0 ? 0.0 : (abs(a) < abs(b) ? a : b);
			}

			static const int EDGE_REACH = 32;

			// how far the surface runs on from a column before it drops away (in cells, the nearest way): snow stacks
			// no higher than the snow's rise times that, so it rounds off over a brim and stays a ridge on a rail; a drop
			// shallower than the snow is filled by the snow below it, so relief that small is buried
			float edge_distance(int2 column, float here, int reach) {
				const int2 WAYS[4] = int2[4](int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1));
				float nearest = float(reach);
				here -= volume.depth_cells * volume.cell;

				for (int w = 0; w < 4; w++) {
					for (int k = 1; k <= reach && float(k) < nearest; k++) {
						int2 next = column + WAYS[w] * k;

						if (any((next < int2(0))) || any((next >= int2(N)))) break;

						if (height_at(next, -1e9) < here - float(k) * volume.cell * 1.5) {
							nearest = float(k) - 0.5;
							break;
						}
					}
				}

				return nearest;
			}

			// the column (world heights) is inside something from hi down to lo: those cells are full of it, partly
			// where it starts or ends inside one
			void fill_solid(SnowField field, int2 column, float hi, float lo) {
				if (volume.snow == 0) return;

				int top = min(int(floor(hi / volume.cell)) - volume.origin.y, N - 1);
				int low = max(int(floor(lo / volume.cell)) - volume.origin.y, 0);

				for (int y = low; y <= top; y++) {
					float cell_bottom = float(y + volume.origin.y) * volume.cell;
					float solid = clamp((min(hi, cell_bottom + volume.cell) - max(lo, cell_bottom)) / volume.cell, 0.0, 1.0);
					uint i = field_index(int3(column.x, y, column.y));
					float2 v = unpackHalf2x16ToFloat(field.v[i]);
					v.y = max(v.y, solid);
					v.x = max(v.x, v.y);
					field.v[i] = packHalf2x16(v);
				}
			}

			static const int EXPOSURE_CROSSINGS = 16;
			static const int SPREAD_RAYS = 8;

			// the share of the falling snow that reaches a point, traced back up the fall (leaning with the wind) to
			// above every cascade: the share of a cone as wide as the fall spreads that nothing solid blocks (so a
			// shelter's edge is soft, the softer the further below it), each piece of vegetation on the way catching
			// its share, except within buried of the point (low vegetation the snow buries: grass, shrubs)
			float exposure(float3 point, float buried) {
				float3 sky = volume.sky.xyz;
				float reach = (volume.top - point.y) / sky.y;

				if (reach <= 0.0) return 1.0;

				float3 across = normalize(cross(sky, abs(sky.z) < 0.9 ? float3(0.0, 0.0, 1.0) : float3(1.0, 0.0, 0.0)));
				float3 along = cross(sky, across);
				// a turn of the cone per point, so its few rays leave noise the blur takes out rather than bands
				float turn = frac(sin(dot(floor(point.xz / volume.cell), float2(12.9898, 78.233))) * 43758.5453) * 6.2831853;
				float sky_share = 0.0;
				float hit_t;
				bool front;

				for (int i = 0; i < SPREAD_RAYS; i++) {
					float angle = float(i) * 2.3999632 + turn;
					float3 dir = normalize(sky + (across * cos(angle) + along * sin(angle)) * volume.spread * sqrt((float(i) + 0.5) / float(SPREAD_RAYS)));
					if (!snow_trace(RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH, SOLID_MASK, point, 1e-3, dir, (volume.top - point.y) / dir.y, hit_t, front)) sky_share += 1.0 / float(SPREAD_RAYS);
				}

				if (sky_share <= 0.0) return 0.0;

				float open = sky_share;
				// past the cell the point is in, so vegetation does not shelter itself, and a cell at a time after that
				float skip = volume.cell / sky.y;
				float t = max(skip, buried / sky.y);

				for (int k = 0; k < EXPOSURE_CROSSINGS && t < reach && open > 0.02; k++) {
					if (!snow_trace(RAY_FLAG_FORCE_OPAQUE, VEGETATION_MASK, point, t, sky, reach, hit_t, front)) break;

					open *= 1.0 - volume.catch;
					t = hit_t + skip;
				}

				return open;
			}

			// snow lands on a surface at height here in the column with the share reaching it: as much as its slope holds,
			// judged in the world from the leaning columns either side, against gravity or, turned toward the falling
			// snow, against the fall (wind packs snow onto a windward side), and no more than rises from its edge
			void land(SnowField field, int2 column, float here, float reaching) {
				if (volume.snow == 0) return;

				float in_cells = here / volume.cell - float(volume.origin.y);
				int y_surface = int(floor(in_cells));

				if (y_surface < 0 || y_surface >= N) return;

				float2 lean = fall_lean();
				float run = float(SLOPE_REACH) * volume.cell;
				float rise_x = rise_along(column, here, int2(1, 0));
				float rise_z = rise_along(column, here, int2(0, 1));
				float3 across_x = float3(run + lean.x * rise_x, rise_x, lean.y * rise_x);
				float3 across_z = float3(lean.x * rise_z, rise_z, run + lean.y * rise_z);
				float3 normal = normalize(cross(across_z, across_x));
				float hold = smoothstep(volume.hold_up, volume.full_up, max(normal.y, dot(normal, volume.sky.xyz)));
				float amount = volume.depth_cells * reaching * hold;
				int reach = min(int(ceil(amount / volume.rise)) + 1, EDGE_REACH);
				amount = min(amount, volume.rise * edge_distance(column, here, reach));
				pile(field, int3(column.x, y_surface, column.y), frac(in_cells) + amount);
			}

			void main() {
				int2 column = int2(thread_id.xy);

				if (column.x >= N || column.y >= N) return;

				SnowField field = SnowField(volume.field_a);
				SnowVegetation vegetation = SnowVegetation(volume.vegetation);
				uint column_index = uint(column.y * N + column.x);

				if (volume.snow != 0) {
					for (int y = 0; y < N; y++) field.v[field_index(int3(column.x, y, column.y))] = 0u;

					vegetation.column[column_index] = 0u;
				}

				float surface = height_at(column, -1e9);
				float2 xz = (float2(volume.origin.xz + column) + 0.5) * volume.cell;
				float bottom = float(volume.origin.y) * volume.cell;
				float y_world = volume.top;
				SnowColumns columns = SnowColumns(volume.columns);

				for (int k = 0; k < 64; k++) {
					// vegetation lower than the snow is deep is buried in it: it neither catches snow nor shelters the ground
					float reach = y_world - max(surface + volume.depth_cells * volume.cell, bottom - volume.cell);

					if (reach <= 0.0) break;

					float t;
					bool front_face;

					if (!snow_trace(RAY_FLAG_FORCE_OPAQUE, VEGETATION_MASK, unshear(float3(xz.x, y_world, xz.y)), 0.0, -volume.sky.xyz, reach / volume.sky.y, t, front_face)) break;

					float hit = y_world - t * volume.sky.y;
					int y = int(floor(hit / volume.cell)) - volume.origin.y;

					if (k < SNOW_CROSSINGS) columns.c[column_index].crossing[k] = hit;

					if (volume.snow != 0 && y >= 0 && y < N) {
						int3 local_cell = int3(column.x, y, column.y);
						float caught = exposure(unshear(float3(xz.x, hit, xz.y)), 0.0) * volume.catch;
						pile(field, local_cell, volume.depth_cells * caught * volume.loft);
						vegetation.column[column_index] = 1u;
					}

					// on from the bottom of the cell it caught in, so one card catches once a cell
					y_world = float(y + volume.origin.y) * volume.cell - 1e-4;
				}

				if (surface < -1e8) return;

				// on to the bottom of everything, not of this cascade: what is below it still gets its share recorded
				float bottom_world = volume.top - 1e5;
				float y_from = volume.top;
				float entered = 0.0;
				bool inside = false;
				int landed = 0;

				for (int k = 0; k < 16; k++) {
					float reach = y_from - bottom_world;

					if (reach <= 0.0) break;

					float t;
					bool front_face;

					if (!snow_trace(RAY_FLAG_FORCE_OPAQUE, SOLID_MASK, unshear(float3(xz.x, y_from, xz.y)), 0.0, -volume.sky.xyz, reach / volume.sky.y, t, front_face)) break;

					float hit = y_from - t * volume.sky.y;
					// the scene is wound clockwise, so a ray entering a solid hits what ray queries call its back face
					bool front = !front_face;

					if (front && !inside) {
						float reaching = exposure(unshear(float3(xz.x, hit, xz.y)) + volume.sky.xyz * 1e-3, volume.depth_cells * volume.cell);

						if (landed < SNOW_SURFACES) {
							columns.c[column_index].surface[landed] = hit;
							columns.c[column_index].exposure[landed] = reaching;
						}

						land(field, column, hit, reaching);
						landed++;
						inside = true;
						entered = hit;
					} else if (!front && inside) {
						// at least MIN_SOLID_CELLS thick, or a sheet thinner than that (a slab, the ground in a coarse
						// cascade) blurs below half full and the snow on it has no surface to lie on
						fill_solid(field, column, entered, min(hit, entered - volume.cell * ]] .. string.format("%.1f", snow_volume.MIN_SOLID_CELLS) .. [[));
						inside = false;
					}

					y_from = hit - 1e-3;
				}

				if (inside) fill_solid(field, column, entered, bottom_world);
			}
		]],
			true
		)
		-- separable blur, one axis a dispatch (pass 0 x, 1 z, 2 y), ping-ponging between the two fields
		pipelines.blur = new_pipeline(
			"snow_volume_blur",
			{x = 64, y = 1, z = 1},
			[[
			void main() {
				uint i = thread_id.x;

				if (i >= uint(N * N * N)) return;

				int3 c = int3(int(i % uint(N)), int((i / uint(N)) % uint(N)), int(i / uint(N * N)));
				int3 axis = volume.pass == 0 ? int3(1, 0, 0) : volume.pass == 1 ? int3(0, 0, 1) : int3(0, 1, 0);
				int radius = volume.pass == 2 ? ]] .. snow_volume.BLUR_UP .. [[ : volume.blur_across;
				SnowField source = SnowField(volume.pass == 1 ? volume.field_b : volume.field_a);
				SnowField target = SnowField(volume.pass == 1 ? volume.field_a : volume.field_b);
				float sigma = float(radius) * 0.6 + 0.4;
				float2 sum = float2(0.0);
				float weights = 0.0;

				for (int k = -radius; k <= radius; k++) {
					int3 q = clamp(c + axis * k, int3(0), int3(N - 1));
					float w = exp(-float(k * k) / (2.0 * sigma * sigma));
					sum += unpackHalf2x16ToFloat(source.v[field_index(q)]) * w;
					weights += w;
				}

				target.v[i] = packHalf2x16(sum / weights);
			}
		]]
		)
		-- one thread a column, from the bottom up: a cell is no fuller of snow than the cell under it is of snow or what
		-- it lies on, so the blur rounds the snow off over what it lies on but never hangs it out past its edges or over a
		-- slope too steep for it; not within the blur's reach of vegetation, where snow hangs over its edges and a cut
		-- column by column would stand it in pillars
		pipelines.support = new_pipeline(
			"snow_volume_support",
			{x = 8, y = 8, z = 1},
			[[
			void main() {
				int2 column = int2(thread_id.xy);

				if (column.x >= N || column.y >= N) return;

				SnowVegetation vegetation = SnowVegetation(volume.vegetation);
				int reach = volume.blur_across + 2;
				bool near_vegetation = false;

				for (int z = max(column.y - reach, 0); z <= min(column.y + reach, N - 1) && !near_vegetation; z++) {
					for (int x = max(column.x - reach, 0); x <= min(column.x + reach, N - 1); x++) {
						if (vegetation.column[z * N + x] != 0u) near_vegetation = true;
					}
				}

				// what went through the snow pressed it straight down to the pressed height, after the blur so a print
				// keeps its shape, packed to no less than a share of the snow's depth; a press far below the column's first
				// surface is one on another layer (the ground under a roof) and leaves it alone
				float surface = SnowColumns(volume.columns).c[column.y * N + column.x].surface[0];
				float depth = volume.depth_cells * volume.cell;
				float pressed = snow_pressed_height(unshear(float3((float2(volume.origin.xz + column) + 0.5) * volume.cell, surface).xzy), 1e9);
				float cap = pressed < 1e8 && pressed >= surface - depth ? max(pressed, surface + depth * volume.press_packed) / volume.cell - float(volume.origin.y) : 1e9;
				SnowField field = SnowField(volume.field_b);
				float support = 1.0;

				for (int y = 0; y < N; y++) {
					uint i = field_index(int3(column.x, y, column.y));
					float2 v = unpackHalf2x16ToFloat(field.v[i]);
					v.x = max(min(min(v.x, near_vegetation ? 1.0 : support), clamp(cap - float(y), 0.0, 1.0)), v.y);
					field.v[i] = packHalf2x16(v);
					support = v.x;
				}
			}
		]],
			false,
			true
		)
		-- the surface where the blurred snow is half full, by surface nets, as an indexed mesh: a vertex in each cell the
		-- surface crosses (the mean of where it crosses the cell's edges), shared by the quads across the crossed edges
		-- around it; normals from the field's gradient, so it shades smoothly. Three passes over the cells: which need a
		-- vertex (marked in the first field, free after the blur), the vertices, then the quads; and one clearing the
		-- indices, so what the last build left past this one's quads draws nothing
		local extract_glsl = [[
			static const float ISO = 0.5;
			static const int3 CORNERS[8] = int3[8](int3(0, 0, 0), int3(1, 0, 0), int3(0, 1, 0), int3(1, 1, 0), int3(0, 0, 1), int3(1, 0, 1), int3(0, 1, 1), int3(1, 1, 1));
			static const int2 EDGES[12] = int2[12](int2(0, 1), int2(2, 3), int2(4, 5), int2(6, 7), int2(0, 2), int2(1, 3), int2(4, 6), int2(5, 7), int2(0, 4), int2(1, 5), int2(2, 6), int2(3, 7));

			// the surface is of the snow and what it lies on together, so the snow's rim runs down onto the surface
			// instead of ending over it, but faces are only drawn where the snow is what fills the cell inside
			float2 cell_value(SnowField field, int3 c) {
				return unpackHalf2x16ToFloat(field.v[field_index(clamp(c, int3(0), int3(N - 1)))]);
			}

			float value(SnowField field, int3 c) {
				return cell_value(field, c).x;
			}


			static const int THICKNESS_REACH = 16;

			// where the surface crosses cell c (corners c to c + 1), in cells, the field's gradient there and how
			// thick the snow is under it (in cells, the four columns through it summed down to where the snow ends)
			void net_vertex(SnowField field, int3 c, out float3 position, out float3 normal, out float thickness) {
				float v[8];

				for (int k = 0; k < 8; k++) v[k] = value(field, c + CORNERS[k]);

				thickness = 0.0;

				for (int k = 0; k < 4; k++) {
					int3 column = c + int3(k & 1, 1, k >> 1);

					for (int y = 0; y < THICKNESS_REACH; y++) {
						float2 cv = cell_value(field, column - int3(0, y, 0));

						if (cv.y >= 0.999) break;

						thickness += max(cv.x - cv.y, 0.0) * 0.25;
					}
				}

				float3 sum = float3(0.0);
				float count = 0.0;

				for (int e = 0; e < 12; e++) {
					float a = v[EDGES[e].x];
					float b = v[EDGES[e].y];

					if ((a > ISO) == (b > ISO)) continue;

					sum += lerp(float3(CORNERS[EDGES[e].x]), float3(CORNERS[EDGES[e].y]), clamp((ISO - a) / (b - a), 0.0, 1.0));
					count += 1.0;
				}

				position = float3(c) + (count > 0.0 ? sum / count : float3(0.5));
				float3 gradient = float3(
					(v[1] + v[3] + v[5] + v[7]) - (v[0] + v[2] + v[4] + v[6]),
					(v[2] + v[3] + v[6] + v[7]) - (v[0] + v[1] + v[4] + v[5]),
					(v[4] + v[5] + v[6] + v[7]) - (v[0] + v[1] + v[2] + v[3])
				);
				normal = -normalize(gradient + float3(0.0, 1e-6, 0.0));
			}

			void emit(SnowVertices vertices, uint vertex, float3 position, float3 normal, float thickness, float packed) {
				snow_vertices_set_position(vertices, vertex, position);
				snow_vertices_set_normal(vertices, vertex, normal);
				// the cascade in the middle of its unit, so it reads the same however the uv is interpolated
				snow_vertices_set_uv(vertices, vertex, float2(thickness, float(volume.level) + 0.25 + packed * 0.5));
				snow_vertices_set_tangent(vertices, vertex, float4(normalize(cross(normal, abs(normal.y) < 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0))), 1.0));
			}


			// whether the face across the edge from c along axis is drawn: the surface crosses it and any snow is in the
			// cell inside, so the mesh runs on past the snow's rim as far as the blur spread it (where its vertices sink,
			// RIM_SINK) and its edge, the cells' outline, lies inside what the snow lies on
			bool snow_face(SnowField field, int3 c, int axis, out bool inside) {
				int3 step = axis == 0 ? int3(1, 0, 0) : axis == 1 ? int3(0, 1, 0) : int3(0, 0, 1);
				inside = value(field, c) > ISO;
				float2 v = unpackHalf2x16ToFloat(field.v[field_index(inside ? c : c + step)]);
				return inside != (value(field, c + step) > ISO) && v.x > v.y + 1e-3;
			}

			int3 cell_of(uint i) {
				return int3(int(i % uint(N)), int((i / uint(N)) % uint(N)), int(i / uint(N * N)));
			}

			bool interior(int3 c) {
				return all((c >= int3(1))) && all((c < int3(N - 1)));
			}
	]]
		pipelines.clear = new_pipeline(
			"snow_volume_clear",
			{x = 64, y = 1, z = 1},
			[[
			struct SnowIndices_t { uint i[]; }; typealias SnowIndices = Ptr<SnowIndices_t>;

			void main() {
				uint index = thread_id.x;

				if (index >= uint(volume.capacity) * 3u) return;

				SnowIndices(volume.indices).i[index] = 0u;
				SnowIndices(volume.pool_indices).i[index] = 0u;
			}
		]]
		)
		-- a cell needs a vertex when a drawn face crosses one of its cube's edges, the edges of the faces it is a corner of
		pipelines.mark = new_pipeline(
			"snow_volume_mark",
			{x = 64, y = 1, z = 1},
			extract_glsl .. [[
			void main() {
				uint i = thread_id.x;

				if (i >= uint(N * N * N)) return;

				int3 c = cell_of(i);
				SnowField field = SnowField(volume.field_b);
				uint needed = 0u;

				if (all((c < int3(N - 1)))) {
					for (int axis = 0; axis < 3 && needed == 0u; axis++) {
						int3 u = axis == 0 ? int3(0, 1, 0) : int3(1, 0, 0);
						int3 w = axis == 2 ? int3(0, 1, 0) : int3(0, 0, 1);

						for (int k = 0; k < 4; k++) {
							int3 edge = c + ((k & 1) != 0 ? u : int3(0)) + ((k & 2) != 0 ? w : int3(0));
							bool inside;

							if (interior(edge) && snow_face(field, edge, axis, inside)) needed = 1u;
						}
					}
				}

				SnowField(volume.field_a).v[i] = needed;
			}
		]]
		)
		pipelines.vertices = new_pipeline(
			"snow_volume_vertices",
			{x = 64, y = 1, z = 1},
			extract_glsl .. [[
			void main() {
				uint i = thread_id.x;

				if (i >= uint(N * N * N)) return;

				SnowField map = SnowField(volume.field_a);

				if (map.v[i] == 0u) return;

				uint vertex = atomic_add(SnowCounter(volume.counter).n[0], 1u);

				if (vertex >= uint(volume.vertex_capacity)) {
					map.v[i] = 0u;
					return;
				}

				map.v[i] = vertex + 1u;
				float3 p;
				float3 n;
				float t;
				int3 c = cell_of(i);
				SnowField field = SnowField(volume.field_b);
				net_vertex(field, c, p, n, t);
				float2 lean = fall_lean();
				p = unshear(float3(volume.origin.xyz) * volume.cell + (p + 0.5) * volume.cell);
				n = normalize(float3(n.x, n.y - lean.x * n.x - lean.y * n.z, n.z));
				// how much snow is around the vertex: none past the rim, where it sinks into what the snow lies on
				float snow = 0.0;

				for (int k = 0; k < 8; k++) {
					float2 v = cell_value(field, c + CORNERS[k]);
					snow = max(snow, (v.x - v.y) * volume.cell);
				}

				p -= n * (1.0 - smoothstep(0.5, 2.0, snow / ]] .. string.format("%.3f", snow_volume.THINNEST) .. [[)) * volume.cell * ]] .. string.format("%.1f", snow_volume.RIM_SINK) .. [[;
				// pressed snow (where its top is at the pressed height) is packed: denser, smoother, a little grey
				float pressed = snow_pressed_height(p, 1e9);
				float packed = pressed < 1e8 ? 1.0 - smoothstep(volume.cell, 3.0 * volume.cell, abs(p.y - pressed)) : 0.0;
				emit(SnowVertices(volume.vertices), vertex, p, n, t * volume.cell, packed);
			}
		]],
			false,
			true
		)
		pipelines.quads = new_pipeline(
			"snow_volume_quads",
			{x = 64, y = 1, z = 1},
			extract_glsl .. [[
			struct SnowIndices_t { uint i[]; }; typealias SnowIndices = Ptr<SnowIndices_t>;

			void main() {
				uint i = thread_id.x;

				if (i >= uint(N * N * N)) return;

				int3 c = cell_of(i);

				if (!interior(c)) return;

				SnowField field = SnowField(volume.field_b);
				SnowField map = SnowField(volume.field_a);
				SnowIndices indices = SnowIndices(volume.indices);
				SnowIndices pool = SnowIndices(volume.pool_indices);

				for (int axis = 0; axis < 3; axis++) {
					bool inside;

					if (!snow_face(field, c, axis, inside)) continue;

					// the four cells around the edge from c along the axis
					int3 u = axis == 0 ? int3(0, 1, 0) : int3(1, 0, 0);
					int3 w = axis == 2 ? int3(0, 1, 0) : int3(0, 0, 1);
					uint v[4] = uint[4](map.v[field_index(c)], map.v[field_index(c - u)], map.v[field_index(c - u - w)], map.v[field_index(c - w)]);

					if (v[0] == 0u || v[1] == 0u || v[2] == 0u || v[3] == 0u) continue;

					uint first = atomic_add(SnowCounter(volume.counter).n[1], 2u);

					if (first + 2u > uint(volume.capacity)) return;

					// wound so the side facing out of the snow is the front (u, w around y turn the other way than around x and z)
					int b = inside == (axis == 1) ? 1 : 3;
					int d = 4 - b;
					uint o = first * 3u;
					uint quad[6] = uint[6](v[0] - 1u, v[b] - 1u, v[2] - 1u, v[0] - 1u, v[2] - 1u, v[d] - 1u);

					// the mesh's own indices (read through its row) and its range of the index pool raster draws from
					for (int k = 0; k < 6; k++) {
						indices.i[o + uint(k)] = quad[k];
						pool.i[o + uint(k)] = quad[k];
					}
				}
			}
		]]
		)
		return pipelines
	end,
}

local function get_pipelines()
	if state.pile then return state end

	for key, pipeline in pairs(pipelines_entry:Create()) do
		state[key] = pipeline
	end

	return state
end

local function get_buffers()
	if state.field_a then return end

	local function storage(byte_size, label, extra)
		local usage = {"storage_buffer", "shader_device_address"}

		if extra then usage[#usage + 1] = extra end

		return render.CreateBuffer{
			byte_size = byte_size,
			buffer_usage = usage,
			memory_property = {"device_local"},
			label = label,
		}
	end

	state.field_a = storage(CELLS * 4, "snow_volume_field_a")
	state.field_b = storage(CELLS * 4, "snow_volume_field_b")
	state.counter = storage(16, "snow_volume_counter", "transfer_dst")
	state.vegetation = storage(snow_volume.SIZE ^ 2 * 4, "snow_volume_vegetation")
	state.field_a_address = state.field_a:GetDeviceAddress()
	state.field_b_address = state.field_b:GetDeviceAddress()
	state.counter_address = state.counter:GetDeviceAddress()
	state.vegetation_address = state.vegetation:GetDeviceAddress()
	state.material = Material.New{
		Name = "snow_volume",
		SnowSurface = true,
		DoubleSided = true,
		Roughness = 0.75,
		Metallic = 0,
	}
end

local function get_cascade(index)
	if state.cascades[index] then return state.cascades[index] end

	local cascade = {
		index = index,
		cell = snow_volume.CASCADES[index],
		origin = {0, 0, 0},
	}
	cascade.columns = render.CreateBuffer{
		byte_size = snow_volume.SIZE ^ 2 * ffi.sizeof(sky_columns.COLUMN_TYPE),
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_src"},
		memory_property = {"device_local"},
		label = "snow_volume_columns",
	}
	cascade.columns_address = cascade.columns:GetDeviceAddress()
	state.cascades[index] = cascade
	return cascade
end

-- the field and the mesh, made the first time snow lies
local function get_mesh(cascade)
	if cascade.vertex_buffer then return end

	get_buffers()
	local reference = Polygon3D.VertexType(1)
	reference[0].normal[1] = 1
	reference[0].tangent[0] = 1
	reference[0].tangent[3] = 1
	cascade.vertex_buffer = VertexBuffer.New(
		snow_volume.VERTEX_CAPACITY,
		vertex_layout.GetAttributes(0, "core"),
		"snow volume vertices",
		"device"
	)
	cascade.index_buffer = IndexBuffer.FromPointer(
		ffi.new("uint32_t[?]", snow_volume.CAPACITY * 3),
		snow_volume.CAPACITY * 3,
		"uint32_t",
		"snow volume indices",
		false
	)
	cascade.polygon = Polygon3D.New()
	cascade.polygon:UseVertexBuffer(
		cascade.vertex_buffer,
		cascade.index_buffer,
		AABB(0, 0, 0, 0, 0, 0),
		vertex_layout.GetUniformExtras(reference, 1)
	)
	cascade.entity = Entity.New{Name = "snow_volume_" .. cascade.index, Parent = Entity.World}
	cascade.entity:AddComponent("transform")
	cascade.visual = cascade.entity:AddComponent("visual")
	cascade.visual:SetCastShadows(false)
	cascade.visual:SetInSceneBVH(false)
	cascade.visual:SetUseOcclusionCulling(false)
	cascade.visual:SetCullDistance(1e8)
	local primitive_entity = Entity.New{Name = "snow_volume_primitive", Parent = cascade.entity}
	primitive_entity:AddComponent("transform")
	cascade.primitive = primitive_entity:AddComponent("visual_primitive")
end

function snow_volume.ReleaseMeshes()
	for _, cascade in ipairs(state.cascades) do
		if cascade.entity then
			cascade.entity:Remove()
			cascade.entity, cascade.visual, cascade.primitive = nil, nil, nil
			cascade.polygon, cascade.vertex_buffer, cascade.index_buffer = nil, nil, nil
			cascade.key = nil
		end
	end
end

-- the height of the ground under the camera, read back from the coarsest cascade's columns a few frames after it is
-- built (the middle of five around the camera, so a roof or a pole under it does not count), so the cascades sit
-- around the ground rather than the camera, which may be far above it
local request_ground, get_ground

do
	local GROUND_SAMPLES = 5
	local copies = ffi.typeof("$[?]", import("goluwa/render/vulkan/internal/vulkan.lua").vk.VkBufferCopy)(GROUND_SAMPLES)
	local OFFSETS = {{0, 0}, {1, 0}, {-1, 0}, {0, 1}, {0, -1}}

	function request_ground(cmd, cascade, frame)
		if not state.ground_buffer then
			state.ground_buffer = render.CreateBuffer{
				byte_size = GROUND_SAMPLES * 4,
				buffer_usage = {"transfer_dst"},
				memory_property = {"host_visible", "host_coherent", "host_cached"},
				label = "snow_volume_ground",
			}
			state.ground_samples = ffi.cast("float *", state.ground_buffer:Map())
		end

		local stride = ffi.sizeof(sky_columns.COLUMN_TYPE)
		local middle = snow_volume.SIZE / 2
		local spread = snow_volume.SIZE / 16

		for i, offset in ipairs(OFFSETS) do
			local x = middle + offset[1] * spread
			local z = middle + offset[2] * spread
			copies[i - 1].srcOffset = (z * snow_volume.SIZE + x) * stride
			copies[i - 1].dstOffset = (i - 1) * 4
			copies[i - 1].size = 4
		end

		cmd:CopyBuffer(cascade.columns, state.ground_buffer, copies, GROUND_SAMPLES)
		state.ground_frame = frame
	end

	function get_ground(frame)
		if state.ground_frame and frame - state.ground_frame >= 4 then
			local heights = {}

			for i = 0, GROUND_SAMPLES - 1 do
				if state.ground_samples[i] > -1e8 then
					heights[#heights + 1] = state.ground_samples[i]
				end
			end

			table.sort(heights)
			state.ground = heights[math.ceil(#heights / 2)] or state.ground
			state.ground_frame = nil
		end

		return state.ground
	end
end

local function cascade_origin(cell, axis_position)
	return math.floor(axis_position / cell / snow_volume.SNAP + 0.5) * snow_volume.SNAP - snow_volume.SIZE / 2
end

local function dispatch(cmd, pipeline, x, y)
	pipeline:UploadConstants()
	pipeline.pipeline:Dispatch(cmd, x, y, 1, params.slot, pipeline.dynamic_offsets)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
end

-- the columns, and with snow the field and the mesh from them
local function build(cmd, tlas, cascade, snow)
	local pipelines = get_pipelines()
	-- earlier frames may still be drawing the vertices this clears and fills
	cmd:PipelineBarrier{
		srcStage = "all_commands",
		dstStage = {"compute", "transfer"},
		memoryBarrier = true,
	}
	params.cascade = cascade
	params.snow = snow
	params.pass = 0
	params.slot = ((render.GetCurrentFrame() or 1) - 1) % get_frame_span() + 1
	local columns = math.ceil(snow_volume.SIZE / 8)
	local cells = math.ceil(CELLS / 64)
	gpu_timing.BeginScope(cmd, "snow_volume", "lighting")
	pipelines.surface:UpdateDescriptorSet("acceleration_structure_khr", params.slot, 0, 0, tlas)
	pipelines.pile:UpdateDescriptorSet("acceleration_structure_khr", params.slot, 0, 0, tlas)
	dispatch(cmd, pipelines.surface, columns, columns)
	dispatch(cmd, pipelines.pile, columns, columns)
	local sky = surface_weather.precipitation_direction

	if not snow then
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
		gpu_timing.EndScope(cmd, "snow_volume")

		if cascade.visual then cascade.visual:SetVisible(false) end

		sky_columns.SetCascade(
			cascade.index,
			cascade.columns_address,
			cascade.origin,
			cascade.cell,
			sky.x / sky.y,
			sky.z / sky.y,
			params.base
		)
		return
	end

	pipelines.support:BindStorageImage(cmd, params.slot, "press_map", snow_press.GetTexture())
	pipelines.vertices:BindStorageImage(cmd, params.slot, "press_map", snow_press.GetTexture())

	for pass = 0, 2 do
		params.pass = pass
		dispatch(cmd, pipelines.blur, cells, 1)
	end

	dispatch(cmd, pipelines.support, columns, columns)
	dispatch(cmd, pipelines.mark, cells, 1)
	dispatch(cmd, pipelines.clear, math.ceil(snow_volume.CAPACITY * 3 / 64), 1)
	cmd:FillBuffer(state.counter, 0, 16, 0)
	cmd:PipelineBarrier{srcStage = {"transfer", "compute"}, dstStage = "compute", memoryBarrier = true}
	dispatch(cmd, pipelines.vertices, cells, 1)
	pipelines.quads:UploadConstants()
	pipelines.quads.pipeline:Dispatch(cmd, cells, 1, 1, params.slot, pipelines.quads.dynamic_offsets)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	gpu_timing.EndScope(cmd, "snow_volume")
	local cell = cascade.cell
	local size = snow_volume.SIZE * cell
	local aabb = cascade.polygon:GetAABB()
	aabb.min_x, aabb.min_y, aabb.min_z = cascade.origin[1] * cell, cascade.origin[2] * cell, cascade.origin[3] * cell
	aabb.max_x, aabb.max_y, aabb.max_z = aabb.min_x + size, aabb.min_y + size, aabb.min_z + size
	local lean_x = math.abs(sky.x / sky.y) * math.max(math.abs(aabb.min_y - params.base), math.abs(aabb.max_y - params.base))
	local lean_z = math.abs(sky.z / sky.y) * math.max(math.abs(aabb.min_y - params.base), math.abs(aabb.max_y - params.base))
	aabb.min_x, aabb.max_x = aabb.min_x - lean_x, aabb.max_x + lean_x
	aabb.min_z, aabb.max_z = aabb.min_z - lean_z, aabb.max_z + lean_z

	if cascade.primitive:GetPolygon3D() ~= cascade.polygon then
		cascade.primitive:SetPolygon3D(cascade.polygon)
		cascade.primitive:SetMaterial(state.material)
	end

	cascade.visual:BuildAABB()
	cascade.visual:SetVisible(true)
	sky_columns.SetCascade(
		cascade.index,
		cascade.columns_address,
		cascade.origin,
		cell,
		sky.x / sky.y,
		sky.z / sky.y,
		params.base
	)
end

-- whether snow lies as a mesh; the columns run whenever the weather wants them (sky_columns.SetWanted)
function snow_volume.IsActive()
	return snow_volume.enabled:Get() and
		render.GetDevice().ray_query_supported and
		surface_weather.snow_depth > 0
end

-- each cascade is rebuilt when it moves, the snow's depth or the fall changes, or what stays still changed within it
-- (the shelter dirty queue, which leaves out what moves); one cascade a frame, each at most every few frames
snow_volume.MIN_FRAMES = 15

local function update()
	local snow = snow_volume.IsActive()
	local active = snow or sky_columns.IsWanted() and render.GetDevice().ray_query_supported
	sky_columns.SetActive(active)

	if not snow then
		for _, cascade in ipairs(state.cascades) do
			if cascade.visual then cascade.visual:SetVisible(false) end
		end
	end

	if not active then return end

	state.dirty_queue = state.dirty_queue or bridge.CreateDirtyQueue(false, true)
	local all, boxes = bridge.ConsumeDirty(state.dirty_queue)
	sky_columns.SetLayout(#snow_volume.CASCADES, snow_volume.SIZE, 1 - snow_volume.CATCH)
	local camera = render3d.GetCamera():GetPosition()
	local frame = render.frame_serial
	local count = #snow_volume.CASCADES
	local coarsest = snow_volume.CASCADES[count]
	local finest = snow_volume.CASCADES[1]
	params.base = (cascade_origin(finest, camera.y) + snow_volume.SIZE / 2) * finest
	local ground = get_ground(frame)

	for index = 1, count do
		local cascade = get_cascade(index)
		local cell = cascade.cell
		local size = snow_volume.SIZE * cell
		cascade.origin[1] = cascade_origin(cell, camera.x)
		cascade.origin[2] = cascade_origin(cell, ground and math.min(camera.y, ground + size * 0.25) or camera.y)
		cascade.origin[3] = cascade_origin(cell, camera.z)

		if all then cascade.stale = true end

		for _, box in ipairs(boxes) do
			local lean = size
			local x0, z0 = cascade.origin[1] * cell - lean, cascade.origin[3] * cell - lean

			if
				box[1] < x0 + size + lean * 2 and
				box[4] > x0 and
				box[3] < z0 + size + lean * 2 and
				box[6] > z0
			then
				cascade.stale = true
			end
		end
	end

	params.top = math.max((state.cascades[count].origin[2] + snow_volume.SIZE) * coarsest, camera.y + snow_volume.ABOVE_CAMERA)

	if snow then
		if not snow_press.GetTexture() then return end

		snow_press.Flush(render.GetCommandBuffer())

		-- what was pressed is put into the cascades fine enough to show a print (in coarser cells it is smaller than one)
		if snow_press.ConsumeDirty() then
			for _, cascade in ipairs(state.cascades) do
				if cascade.cell <= snow_volume.PRESS_CELL then cascade.stale = true end
			end
		end
	end

	for step = 0, count - 1 do
		local index = (state.next_cascade + step - 1) % count + 1
		local cascade = state.cascades[index]
		local sky = surface_weather.precipitation_direction
		-- the index pool copies only its cpu side when it grows, so the indices written into it are rewritten then
		local key = table.concat(cascade.origin, " ") .. string.format(" %.2f %.2f ", sky.x, sky.z) .. (
				snow and
				surface_weather.snow_depth .. " " .. tostring(index_pool.GetBuffer():GetDeviceAddress())
				or
				"columns"
			)

		if
			not (
				cascade.frame and
				frame - cascade.frame < snow_volume.MIN_FRAMES
			) and
			(
				key ~= cascade.key or
				cascade.stale
			)
		then
			local cmd = render.GetCommandBuffer()
			local tlas = scene_rt.GetTLAS(cmd)

			if not tlas then return end

			if snow then get_mesh(cascade) end

			cascade.key = key
			cascade.frame = frame
			cascade.stale = nil
			build(cmd, tlas, cascade, snow)

			if index == count then request_ground(cmd, cascade, frame) end

			state.next_cascade = index % count + 1
			return
		end
	end
end

event.AddListener("PreRenderPass", "snow_volume", function()
	update()
	sky_columns.Publish()
end)

return snow_volume
