local ffi = require("ffi")
local event = import("goluwa/event.lua")
local commands = import("goluwa/cli/commands.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local scene_materials = import("goluwa/render3d/scene/materials.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local hit = import("goluwa/render3d/scene/hit.lua")
local Material = import("goluwa/render3d/material/material.lua")
local raycast = import("goluwa/render3d/core/raycast.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local surface_cache = import("goluwa/render3d/surfaces/surface_cache.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local shader_features = import("goluwa/render3d/gbuffer/shader_features.lua")
local vfs = import("goluwa/vfs.lua")
local surface_conditions = {}
surface_conditions.TICK = 1 / 15
surface_conditions.MAX_CELLS = 2 ^ 18
surface_conditions.SITES_PER_KIND = 2048
surface_conditions.MAX_OPS = 64
surface_conditions.LIGHT_COUNT = 8
surface_conditions.LIGHT_CLUSTER_SIZE = 4
surface_conditions.WEATHER_WETNESS = 0.8
surface_conditions.kinds = {
	import("goluwa/render3d/surfaces/conditions/fire.lua"),
	import("goluwa/render3d/surfaces/conditions/frost.lua"),
	import("goluwa/render3d/surfaces/conditions/water.lua"),
}

for _, file in ipairs(vfs.Find("lua/surface_conditions/%.lua$")) do
	surface_conditions.kinds[#surface_conditions.kinds + 1] = import("lua/surface_conditions/" .. file)
end

local MAX_KINDS = 16
local GROUP = 64
local RING = 4
local SYNC_SLOT = RING
-- whether the record is ready (its cache slot + 1), its position, its normal, flags (thin fuel, open to the sky, the
-- sky direction that was traced) and flammability; the kinds' channels and state follow
local RECORD_HEADER = 7
local HEADER_BYTES = 352
local SITE_HEADER_OFFSET = 32
local BOUNDS_OFFSET = 2 ^ 30
local OP_FLOATS = 16
local FIXED = 65536
local kinds = surface_conditions.kinds
local kinds_by_name = {}
local channels = {}
local fields = {}
local field_word = {}
local inbox_fields = {}
local inbox_word = {}
assert(
	#kinds <= MAX_KINDS,
	"there are more than " .. MAX_KINDS .. " surface condition kinds"
)

for i, kind in ipairs(kinds) do
	kind.index = i - 1
	kinds_by_name[kind.name] = kind

	for _, name in ipairs(kind.channels) do
		channels[#channels + 1] = name
		fields[#fields + 1] = name
	end
end

for _, kind in ipairs(kinds) do
	for _, name in ipairs(kind.state or {}) do
		fields[#fields + 1] = name
	end
end

for i, name in ipairs(fields) do
	assert(not field_word[name], "two surface condition kinds use the field " .. name)
	field_word[name] = RECORD_HEADER + i - 1
end

for _, kind in ipairs(kinds) do
	inbox_fields[#inbox_fields + 1] = {name = "apply_" .. kind.name, op = "max"}
end

for _, kind in ipairs(kinds) do
	local names = {}

	for name in pairs(kind.inbox or {}) do
		names[#names + 1] = name
	end

	table.sort(names)

	for _, name in ipairs(names) do
		inbox_fields[#inbox_fields + 1] = {name = name, op = kind.inbox[name]}
	end
end

for i, field in ipairs(inbox_fields) do
	assert(
		not inbox_word[field.name],
		"two surface condition kinds use the message " .. field.name
	)
	inbox_word[field.name] = i - 1
end

local RECORD_WORDS = RECORD_HEADER + #fields
local INBOX_WORDS = #inbox_fields
local RECORD_BYTES = RECORD_WORDS * 4
surface_conditions.channels = channels
surface_conditions.weather_wetness = 0
local light_kinds = {}

for _, kind in ipairs(kinds) do
	if kind.light then light_kinds[#light_kinds + 1] = kind end
end

local SITE_BYTES = 48
local READBACK_BYTES = HEADER_BYTES + #light_kinds * surface_conditions.SITES_PER_KIND * SITE_BYTES

function surface_conditions.SetExposure(kind_name, entries)
	kinds_by_name[kind_name].exposure = entries
end

function surface_conditions.GetCellSize()
	return surface_cache.GetCellSize(surface_cache.PIN_LEVEL)
end

function surface_conditions.GetTime()
	return system.GetElapsedTime() % 3600
end

-- what the cpu knows of the field, from readbacks a few frames old (or at once after Step and Simulate)
local known = {
	content = false,
	count = 0,
	site_count = {},
	site_sums = {},
	bounds_min = Vec3(math.huge, math.huge, math.huge),
	bounds_max = Vec3(-math.huge, -math.huge, -math.huge),
	mirror = nil,
	mirror_count = 0,
	mirror_serial = 0,
	clear_serial = 0,
	query_until = -math.huge,
}

for _, kind in ipairs(kinds) do
	known.site_count[kind.index] = 0
	known.site_sums[kind.index] = {0, 0, 0, 0}
end

local pending_ops = {}

function surface_conditions.HasContent()
	return known.content
end

function surface_conditions.GetCellCount()
	return known.count
end

local function grow_bounds(x, y, z, radius)
	local b0, b1 = known.bounds_min, known.bounds_max
	b0.x, b0.y, b0.z = math.min(b0.x, x - radius), math.min(b0.y, y - radius), math.min(b0.z, z - radius)
	b1.x, b1.y, b1.z = math.max(b1.x, x + radius), math.max(b1.y, y + radius), math.max(b1.z, z + radius)
end

local function queue_op(mode, word, position, radius, amount, normal)
	normal = normal or Vec3(0, 1, 0)
	local spacing = surface_conditions.GetCellSize() * 0.75
	pending_ops[#pending_ops + 1] = {
		mode = mode,
		word = word,
		x = position.x,
		y = position.y,
		z = position.z,
		radius = radius,
		nx = normal.x,
		ny = normal.y,
		nz = normal.z,
		amount = amount,
		spacing = spacing,
		steps = math.min(math.ceil(radius / spacing), 64),
		reach = math.max(radius, 1),
		seed = math.random(0, 2 ^ 20),
	}
	known.content = true
	grow_bounds(position.x, position.y, position.z, radius + surface_conditions.GetCellSize() * 2)
end

-- the surfaces within radius of position, found with rays along -normal and around it, get amount of a kind (falling
-- off toward the edge); it takes hold on the gpu at the next step
function surface_conditions.Apply(kind_name, position, radius, amount, normal)
	local kind = assert(kinds_by_name[kind_name], "unknown surface condition " .. tostring(kind_name))
	queue_op(0, inbox_word["apply_" .. kind.name], position, radius, amount, normal)
end

-- sets a channel or state field of every surface within radius to value as it is, for tools and tests
function surface_conditions.Set(field, position, radius, value, normal)
	queue_op(
		1,
		assert(field_word[field], "unknown surface condition field " .. tostring(field)),
		position,
		radius,
		value,
		normal
	)
end

-- the highest value of a channel on the surfaces within a box of radius around position, as of the last readback;
-- asking keeps readbacks running for a while
function surface_conditions.Query(position, radius, channel)
	known.query_until = system.GetElapsedTime() + 2
	local mirror = known.mirror

	if not mirror then return 0 end

	local word = field_word[channel]
	local grid = known.grid
	local result = 0
	local x0, x1 = math.floor(position.x - radius), math.floor(position.x + radius)
	local y0, y1 = math.floor(position.y - radius), math.floor(position.y + radius)
	local z0, z1 = math.floor(position.z - radius), math.floor(position.z + radius)

	for x = x0, x1 do
		for y = y0, y1 do
			for z = z0, z1 do
				local list = grid[(x * 2048 + y) * 2048 + z]

				if list then
					for i = 1, #list do
						local base = list[i] * RECORD_WORDS
						local px, py, pz = mirror[base + 1], mirror[base + 2], mirror[base + 3]

						if
							math.abs(px - position.x) <= radius and
							math.abs(py - position.y) <= radius and
							math.abs(pz - position.z) <= radius
						then
							local value = mirror[base + word]

							if value > result then result = value end
						end
					end
				end
			end
		end
	end

	return result
end

local update_light_targets

local function read_mirror(source, count)
	local mirror = ffi.new("float[?]", math.max(count * RECORD_WORDS, 1))
	ffi.copy(mirror, source, count * RECORD_BYTES)
	local words = ffi.cast("uint32_t *", mirror)
	local grid = {}

	for i = 0, count - 1 do
		local base = i * RECORD_WORDS

		if words[base] ~= 0 then
			local key = (
					math.floor(mirror[base + 1]) * 2048 + math.floor(mirror[base + 2])
				) * 2048 + math.floor(mirror[base + 3])
			local list = grid[key]

			if not list then
				list = {}
				grid[key] = list
			end

			list[#list + 1] = i
		end
	end

	known.mirror = mirror
	known.mirror_count = count
	known.grid = grid
	known.mirror_serial = known.mirror_serial + 1
end

local function read_header(ptr)
	local words = ffi.cast("uint32_t *", ptr)
	known.count = math.min(words[0], surface_conditions.MAX_CELLS)

	if known.count > 0 then
		local cs = surface_conditions.GetCellSize()
		grow_bounds(
			(BOUNDS_OFFSET - words[1]) * cs,
			(BOUNDS_OFFSET - words[2]) * cs,
			(BOUNDS_OFFSET - words[3]) * cs,
			cs * 3
		)
		grow_bounds(
			(words[4] - BOUNDS_OFFSET + 1) * cs,
			(words[5] - BOUNDS_OFFSET + 1) * cs,
			(words[6] - BOUNDS_OFFSET + 1) * cs,
			cs * 3
		)
	end

	for _, kind in ipairs(kinds) do
		known.site_count[kind.index] = math.min(words[8 + kind.index], surface_conditions.SITES_PER_KIND)
		local sums = known.site_sums[kind.index]

		for k = 1, 4 do
			sums[k] = words[8 + MAX_KINDS + kind.index * 4 + k - 1] / 256
		end
	end

	local sites = ffi.cast("const float *", ffi.cast("uint8_t *", ptr) + HEADER_BYTES)
	update_light_targets(sites)
end

function surface_conditions.GetSiteCount()
	local count = 0

	for _, kind in ipairs(kinds) do
		count = count + known.site_count[kind.index]
	end

	return count
end

function surface_conditions.GetKindSites(kind)
	return kind.index * surface_conditions.SITES_PER_KIND,
	known.site_count[kind.index],
	known.site_sums[kind.index]
end

function surface_conditions.GetSitesGLSL()
	return [[
		#ifndef SURFACE_CONDITION_SITES
		#define SURFACE_CONDITION_SITES
		#define SURFACE_CONDITION_SITES_PER_KIND ]] .. surface_conditions.SITES_PER_KIND .. [[u
		struct SurfaceConditionSite {
			float3 position;
			uint kind_seed;
			float3 normal;
			float spare0;
			float4 values;
		};

		struct SurfaceConditionSites_t { SurfaceConditionSite s[]; }; typealias SurfaceConditionSites = Ptr<SurfaceConditionSites_t>;
		struct SurfaceConditionHeader_t {
			uint count;
			uint bounds[7];
			uint site_count[]] .. MAX_KINDS .. [[];
			uint site_sum[]] .. MAX_KINDS * 4 .. [[];
		}; typealias SurfaceConditionHeader = Ptr<SurfaceConditionHeader_t>;

		// how many sites of a kind the last step wrote
		uint surface_condition_site_count(uint64_t header, uint kind) {
			return min(SurfaceConditionHeader(header).site_count[kind], SURFACE_CONDITION_SITES_PER_KIND);
		}
		#endif
	]]
end

local function kind_function(kind, name, signature, body, fallback)
	return string.format(
		"%s %s_%s(%s) {\n%s\n%s\n}\n",
		signature[1],
		kind.name,
		name,
		signature[2],
		body or "",
		fallback or ""
	)
end

-- the cell the simulation sees, its kinds' functions and what they call: sim_random, sim_random_tangent, sim_reach
-- (a neighbouring surface along a tangent, made a cell when it is not one), sim_above, sim_load (another cell, as it is
-- while it may be stepping), sim_weather_wetness and send_<message>(cell, value) for each kind's inbox
local function get_sim_glsl()
	local members = {}
	local loads = {}
	local stores = {}
	local zeros = {}
	local inbox_members = {}
	local inbox_reads = {}
	local senders = {}
	local functions = {}
	local applies = {}
	local receives = {}
	local steps = {}
	local site_calls = {}
	local inits = {}

	for _, name in ipairs(fields) do
		members[#members + 1] = "float " .. name .. ";"
		loads[#loads + 1] = string.format("c.%s = asfloat(r.w[base + %du]);", name, field_word[name])
		stores[#stores + 1] = string.format("r.w[base + %du] = asuint(c.%s);", field_word[name], name)
		zeros[#zeros + 1] = "c." .. name .. " = 0.0;"
	end

	for i, field in ipairs(inbox_fields) do
		inbox_members[#inbox_members + 1] = "float " .. field.name .. ";"
		inbox_reads[#inbox_reads + 1] = string.format(
			"m.%s = float(atomic_exchange(inbox.w[index * SIM_IW + %du], 0u)) / %d.0;",
			field.name,
			i - 1,
			FIXED
		)

		if not field.name:find("^apply_") then
			senders[#senders + 1] = string.format(
				"void send_%s(int cell, float value) {\n if (cell >= 0 && value > 0.0) %s(SimInbox(compute.inbox).w[uint(cell) * SIM_IW + %du], uint(value * %d.0 + 0.5));\n}\n",
				field.name,
				field.op == "max" and "atomic_max" or "atomic_add",
				i - 1,
				FIXED
			)
		end
	end

	for _, kind in ipairs(kinds) do
		inits[#inits + 1] = "{\n" .. (kind.init or "") .. "\n}"
		functions[#functions + 1] = kind_function(kind, "apply", {"void", "inout SurfaceCell c, float amount"}, kind.apply)
		applies[#applies + 1] = string.format("if (m.apply_%s > 0.0) %s_apply(c, m.apply_%s);", kind.name, kind.name, kind.name)

		if kind.receive then
			functions[#functions + 1] = kind_function(kind, "receive", {"void", "inout SurfaceCell c, SurfaceInbox m"}, kind.receive)
			receives[#receives + 1] = kind.name .. "_receive(c, m);"
		end

		if kind.step then
			functions[#functions + 1] = kind_function(
				kind,
				"step",
				{"bool", "inout SurfaceCell c, float dt"},
				kind.step,
				"return false;"
			)
			steps[#steps + 1] = kind.name .. "_step(c, dt);"
		end

		if kind.site then
			functions[#functions + 1] = kind_function(kind, "site", {"float4", "SurfaceCell c"}, kind.site, "return float4(0.0);")
			site_calls[#site_calls + 1] = string.format(
				"{ float4 v = %s_site(c); if (any((v > float4(0.0)))) sim_site(c, %du, v); }",
				kind.name,
				kind.index
			)
		end
	end

	return glsl_common.GetHashGLSL() .. glsl_common.GetOctahedralGLSL() .. surface_cache.GetPinGLSL("compute") .. surface_conditions.GetSitesGLSL() .. [[
		#define SIM_RW ]] .. RECORD_WORDS .. [[u
		#define SIM_IW ]] .. INBOX_WORDS .. [[u
		#define SIM_MAX ]] .. surface_conditions.MAX_CELLS .. [[u
		#define SIM_BOUNDS_OFFSET ]] .. BOUNDS_OFFSET .. [[

		#define SIM_MASK ]] .. string.format("0x%02Xu", bit.bor(instances.MASK_SOLID, instances.MASK_SEE_THROUGH)) .. [[

		#define sim_wind compute.wind.xyz
		#define sim_temperature compute.temperature
		struct SimRecords_t { uint w[]; }; typealias SimRecords = Ptr<SimRecords_t>;
		struct SimInbox_t { uint w[]; }; typealias SimInbox = Ptr<SimInbox_t>;
		struct SimHeader_t {
			uint count;
			uint bounds_min[3];
			uint bounds_max[3];
			uint pad;
			uint site_count[]] .. MAX_KINDS .. [[];
			uint site_sum[]] .. MAX_KINDS * 4 .. [[];
		}; typealias SimHeader = Ptr<SimHeader_t>;
		struct SimMaterials_t { float2 m[]; }; typealias SimMaterials = Ptr<SimMaterials_t>;
		struct SimOps_t { float f[]; }; typealias SimOps = Ptr<SimOps_t>;
		struct SimSites_t { SurfaceConditionSite s[]; }; typealias SimSites = Ptr<SimSites_t>;

		struct SurfaceCell {
			uint index;
			float3 position;
			float3 normal;
			float flammability;
			bool thin;
			uint flags;
			]] .. table.concat(members, "\n") .. [[
		};

		struct SurfaceInbox {
			]] .. table.concat(inbox_members, "\n") .. [[
		};

		static uint sim_rng;

		float sim_random() {
			sim_rng = sim_rng * 747796405u + 2891336453u;
			uint w = ((sim_rng >> ((sim_rng >> 28u) + 4u)) ^ sim_rng) * 277803737u;
			return float((w >> 22u) ^ w) / 4294967296.0;
		}

		float3 sim_random_tangent(SurfaceCell c, float3 bias) {
			float3 n = c.normal;
			float3 r = float3(sim_random(), sim_random(), sim_random()) * 2.0 - 1.0 + bias;
			r -= n * dot(r, n);
			float l = length(r);

			if (l < 1e-4) {
				r = abs(n.y) < 0.9 ? float3(n.z, 0.0, -n.x) : float3(1.0, 0.0, 0.0);
				l = length(r);
			}

			return r / l;
		}

		SurfaceCell sim_load(uint index) {
			SimRecords r = SimRecords(compute.records);
			uint base = index * SIM_RW;
			SurfaceCell c;
			c.index = index;
			c.position = float3(asfloat(r.w[base + 1u]), asfloat(r.w[base + 2u]), asfloat(r.w[base + 3u]));
			c.normal = oct_decode(unpackSnorm2x16ToFloat(r.w[base + 4u]));
			c.flags = r.w[base + 5u];
			c.thin = (c.flags & 1u) != 0u;
			c.flammability = asfloat(r.w[base + 6u]);
			]] .. table.concat(loads, "\n") .. [[
			return c;
		}

		void sim_store(SurfaceCell c) {
			SimRecords r = SimRecords(compute.records);
			uint base = c.index * SIM_RW;
			r.w[base + 5u] = c.flags;
			]] .. table.concat(stores, "\n") .. [[
		}

		// the first static surface along a ray: things that move are passed through, so the field only lies on the
		// static world
		bool sim_trace(float3 origin, float3 dir, float reach, out float3 P, out float3 N, out uint instance) {
			P = float3(0.0);
			N = float3(0.0, 1.0, 0.0);
			instance = 0u;
			RayQuery<RAY_FLAG_NONE> q;
			q.TraceRayInline(sim_tlas, RAY_FLAG_FORCE_NON_OPAQUE, SIM_MASK, ray_desc(origin, 0.0, dir, reach));

			while (q.Proceed()) {
				if (q.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE) continue;

				uint id = uint(int(q.CandidateInstanceID()));

				if (scene_hit_exists(id, scene_query_primitive(q, false)) && fmod(scene_instances[id].dynamic, 2.0) < 0.5) q.CommitNonOpaqueTriangleHit();
			}

			if (q.CommittedStatus() == COMMITTED_NOTHING) return false;

			instance = uint(int(q.CommittedInstanceID()));
			P = origin + dir * q.CommittedRayT();
			N = scene_hit_tri(instance, scene_query_primitive(q, true)).normal;

			if (dot(N, dir) > 0.0) N = -N;

			return true;
		}

		// the cell of the surface at P facing N, made and pinned in the surface cache when it is not one yet; -1 when it
		// cannot be had this step
		int sim_cell(float3 P, float3 N, uint instance) {
			uint slot;
			int pinned = surface_cache_pin(P, N, slot);

			if (pinned != -2) return pinned;

			SimHeader header = SimHeader(compute.header);
			uint index = atomic_add(header.count, 1u);

			if (index >= SIM_MAX) {
				surface_cache_release(slot);
				return -1;
			}

			float2 material = SimMaterials(compute.materials).m[min(scene_instances[instance].material_row, uint(compute.material_count) - 1u)];
			SurfaceCell c;
			c.index = index;
			c.position = P;
			c.normal = N;
			c.flammability = material.x;
			c.thin = material.y > 0.5;
			c.flags = c.thin ? 1u : 0u;
			]] .. table.concat(zeros, "\n") .. [[
			]] .. table.concat(inits, "\n") .. [[
			SimRecords r = SimRecords(compute.records);
			uint base = index * SIM_RW;
			r.w[base + 1u] = asuint(P.x);
			r.w[base + 2u] = asuint(P.y);
			r.w[base + 3u] = asuint(P.z);
			r.w[base + 4u] = packSnorm2x16(oct_encode(N));
			r.w[base + 6u] = asuint(c.flammability);
			sim_store(c);
			SimInbox inbox = SimInbox(compute.inbox);

			for (uint i = 0u; i < SIM_IW; i++) inbox.w[index * SIM_IW + i] = 0u;

			int3 q = int3(floor(P / compute.cell));

			for (int k = 0; k < 3; k++) {
				atomic_max(header.bounds_min[k], uint(SIM_BOUNDS_OFFSET - q[k]));
				atomic_max(header.bounds_max[k], uint(SIM_BOUNDS_OFFSET + q[k]));
			}

			DeviceMemoryBarrier();
			r.w[base] = slot + 1u;
			surface_cache_publish(slot, index);
			return int(index);
		}

		// a neighbouring surface a step along t: straight ahead, over an edge down the far side, or back under a lip
		int sim_reach(SurfaceCell c, float3 t) {
			float step = compute.cell * 1.5;
			float lift = compute.cell * 0.4;
			float3 o = c.position + c.normal * lift;
			float3 P;
			float3 N;
			uint instance;
			bool found = sim_trace(o, t, step, P, N, instance);

			if (!found) {
				float3 s = o + t * step;
				found = sim_trace(s, -c.normal, lift + compute.cell, P, N, instance);

				if (!found) found = sim_trace(s - c.normal * (lift + compute.cell * 0.5), -t, step, P, N, instance);
			}

			if (!found) return -1;

			int index = sim_cell(P, N, instance);
			return index == int(c.index) ? -1 : index;
		}

		int sim_above(SurfaceCell c, float height) {
			float3 P;
			float3 N;
			uint instance;

			if (!sim_trace(c.position + float3(0.0, compute.cell * 0.5, 0.0), float3(0.0, 1.0, 0.0), height, P, N, instance)) return -1;

			return sim_cell(P, N, instance);
		}

		// the weather's wetness where the cell is open to the sky along the precipitation, traced again when that turns
		float sim_weather_wetness(inout SurfaceCell c) {
			if (compute.weather <= 0.0) return 0.0;

			if (dot(c.normal, compute.sky.xyz) < -0.3) return 0.0;

			uint serial = uint(compute.sky_serial) & 0xFFFFFFu;

			if ((c.flags >> 8u) != serial) {
				float3 P;
				float3 N;
				uint instance;
				bool blocked = sim_trace(c.position + c.normal * 0.1, compute.sky.xyz, 60.0, P, N, instance);
				c.flags = (c.flags & 1u) | (blocked ? 0u : 2u) | (serial << 8u);
			}

			return (c.flags & 2u) != 0u ? compute.weather : 0.0;
		}

		void sim_site(SurfaceCell c, uint kind, float4 v) {
			SimHeader header = SimHeader(compute.header);
			uint i = atomic_add(header.site_count[kind], 1u);

			if (i >= SURFACE_CONDITION_SITES_PER_KIND) return;

			SurfaceConditionSite site;
			site.position = c.position;
			site.kind_seed = (surface_cache_mix(c.index + 1u) << 4u) | kind;
			site.normal = c.normal;
			site.spare0 = 0.0;
			site.values = v;
			SimSites(compute.sites).s[kind * SURFACE_CONDITION_SITES_PER_KIND + i] = site;

			for (int k = 0; k < 4; k++) atomic_add(header.site_sum[kind * 4u + uint(k)], uint(v[k] * 256.0 + 0.5));
		}

		SurfaceInbox sim_receive(uint index) {
			SimInbox inbox = SimInbox(compute.inbox);
			SurfaceInbox m;
			]] .. table.concat(inbox_reads, "\n") .. [[
			return m;
		}

		]] .. table.concat(senders, "\n") .. table.concat(functions, "\n") .. [[

		void sim_step_cell(uint index) {
			float dt = compute.dt;
			SurfaceCell c = sim_load(index);
			SurfaceInbox m = sim_receive(index);
			]] .. table.concat(applies, "\n") .. [[
			]] .. table.concat(receives, "\n") .. [[
			]] .. table.concat(steps, "\n") .. [[
			sim_store(c);
			]] .. table.concat(site_calls, "\n") .. [[
		}
	]]
end

local sim_block = {
	{"records", "uint64_t"},
	{"inbox", "uint64_t"},
	{"header", "uint64_t"},
	{"sites", "uint64_t"},
	{"materials", "uint64_t"},
	{"ops", "uint64_t"},
	{"wind", "vec4"},
	{"sky", "vec4"},
	{"dt", "float"},
	{"temperature", "float"},
	{"weather", "float"},
	{"cell", "float"},
	{"tick", "int"},
	{"sky_serial", "int"},
	{"op_count", "int"},
	{"material_count", "int"},
}

for _, field in ipairs(surface_cache.block) do
	sim_block[#sim_block + 1] = field
end

local gpu

local function create_pipeline(name, main)
	local slots = math.max(render.GetSwapchainImageCount() or 1, 1) + 1
	return EasyPipelineCompute.New{
		Name = name,
		DescriptorSetCount = slots,
		LocalSize = {x = GROUP, y = 1, z = 1},
		DescriptorSets = hit.GetDescriptorSets(1, "compute", 0),
		Block = sim_block,
		Write = function(self, block)
			for key, value in pairs(gpu.params) do
				if type(value) == "table" then
					for i = 1, #value do
						block[key][i - 1] = value[i]
					end
				else
					block[key] = value
				end
			end

			surface_cache.WriteBlock(block)
			return block
		end,
		CustomDeclarations = hit.GetSceneGLSL("sim_tlas", 0) .. hit.GetGLSL(1),
		Shader = get_sim_glsl() .. main,
	}
end

local function create_device_buffer(size, label)
	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst", "transfer_src"},
		memory_property = {"device_local"},
		label = label,
	}
end

local function create_host_buffer(size, usage, label)
	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = usage,
		memory_property = {"host_visible", "host_coherent"},
		label = label,
	}
end

local MATERIAL_CAPACITY = 65536
local surface_conditions_pipelines = pipeline_registry.Register{
	Name = "surface_conditions",
	Group = "surfaces",
	Create = function()
		local pipelines = {}
		pipelines.apply = create_pipeline(
			"surface_condition_apply",
			[[
		void main() {
			uint id = thread_id.x;
			SimOps ops = SimOps(compute.ops);
			int op = -1;

			for (int k = 0; k < compute.op_count; k++) {
				uint first = uint(ops.f[k * 16 + 10]);

				if (id >= first && id < first + uint(ops.f[k * 16 + 15])) {
					op = k;
					break;
				}
			}

			if (op < 0) return;

			uint b = uint(op) * 16u;
			float3 position = float3(ops.f[b], ops.f[b + 1u], ops.f[b + 2u]);
			float radius = ops.f[b + 3u];
			float3 n = float3(ops.f[b + 4u], ops.f[b + 5u], ops.f[b + 6u]);
			float amount = ops.f[b + 7u];
			uint ray = id - uint(ops.f[b + 10u]);
			int steps = int(ops.f[b + 11u]);
			float spacing = ops.f[b + 12u];
			float reach = ops.f[b + 13u];
			uint side = uint(steps * 2 + 1);
			float3 origin;
			float3 dir;
			float distance_limit;

			if (ray < side * side) {
				float3 jitter = pcg3d_unorm(uint3(ray, uint(ops.f[b + 14u]), 17u)) - 0.5;
				float u = (float(int(ray % side) - steps) + jitter.x * 0.6) * spacing;
				float v = (float(int(ray / side) - steps) + jitter.y * 0.6) * spacing;

				if (u * u + v * v > (radius + spacing * 0.5) * (radius + spacing * 0.5)) return;

				float3 U = normalize(cross(abs(n.y) > 0.9 ? float3(1.0, 0.0, 0.0) : float3(0.0, 1.0, 0.0), n));
				float3 V = cross(n, U);
				origin = position + n * reach + U * u + V * v;
				dir = -n;
				distance_limit = reach * 2.0;
			} else {
				float k = float(ray - side * side);
				float y = 1.0 - (k + 0.5) / 14.0 * 2.0;
				float r = sqrt(1.0 - y * y);
				dir = float3(cos(k * 2.39996323) * r, y, sin(k * 2.39996323) * r);
				origin = position + n * 0.1;
				distance_limit = radius + compute.cell;
			}

			float3 P;
			float3 N;
			uint instance;

			if (!sim_trace(origin, dir, distance_limit, P, N, instance)) return;

			float falloff = 1.0 - smoothstep(radius * 0.5, radius + compute.cell, distance(P, position));

			if (falloff <= 0.0) return;

			int index = sim_cell(P, N, instance);

			if (index < 0) return;

			uint word = uint(ops.f[b + 9u]);

			if (ops.f[b + 8u] < 0.5) {
				atomic_max(SimInbox(compute.inbox).w[uint(index) * SIM_IW + word], uint(amount * falloff * ]] .. FIXED .. [[.0 + 0.5));
			} else {
				SimRecords(compute.records).w[uint(index) * SIM_RW + word] = asuint(amount);
			}
		}
	]]
		)
		pipelines.step = create_pipeline(
			"surface_condition_step",
			[[
		void main() {
			uint index = thread_id.x;

			if (index >= min(SimHeader(compute.header).count, SIM_MAX)) return;

			if (SimRecords(compute.records).w[index * SIM_RW] == 0u) return;

			sim_rng = surface_cache_mix(index * 9781u + uint(compute.tick) * 6271u + 1u);
			sim_step_cell(index);
		}
	]]
		)
		return pipelines
	end,
}

local function get_gpu()
	if gpu then return gpu end

	gpu = {
		records = create_device_buffer(surface_conditions.MAX_CELLS * RECORD_BYTES, "surface_condition_records"),
		inbox = create_device_buffer(surface_conditions.MAX_CELLS * INBOX_WORDS * 4, "surface_condition_inbox"),
		header = create_device_buffer(HEADER_BYTES, "surface_condition_header"),
		sites = create_device_buffer(
			#kinds * surface_conditions.SITES_PER_KIND * SITE_BYTES,
			"surface_condition_sites"
		),
		materials = create_host_buffer(
			MATERIAL_CAPACITY * 8,
			{"storage_buffer", "shader_device_address"},
			"surface_condition_materials"
		),
		ops = create_host_buffer(
			(RING + 1) * surface_conditions.MAX_OPS * OP_FLOATS * 4,
			{"storage_buffer", "shader_device_address"},
			"surface_condition_ops"
		),
		readback = create_host_buffer((RING + 1) * READBACK_BYTES, {"transfer_dst"}, "surface_condition_readback"),
		mirrors = {},
		slots = {},
		params = {},
		frame = 0,
		tick = 0,
		accumulator = 0,
		generation = surface_cache.generation,
		materials_written = -1,
		sky = Vec3(0, 1, 0),
		sky_serial = 1,
		copy = ffi.typeof("$[?]", vulkan.vk.VkBufferCopy)(1 + #light_kinds),
	}
	gpu.readback_ptr = ffi.cast("uint8_t *", gpu.readback:Map())
	gpu.ops_ptr = ffi.cast("float *", gpu.ops:Map())

	for key, pipeline in pairs(surface_conditions_pipelines:Create()) do
		gpu[key] = pipeline
	end

	return gpu
end

local function update_materials(g)
	local list = scene_materials.list

	if
		g.materials_written == #list and
		g.materials_generation == Material.ray_material_generation
	then
		return
	end

	assert(
		#list <= MATERIAL_CAPACITY,
		"more materials than the surface condition table holds"
	)
	local out = ffi.cast("float *", g.materials:Map())
	out[0], out[1] = 0.3, 0

	for i, material in ipairs(list) do
		out[(i - 1) * 2] = material:GetFlammability() * (
				1 - math.clamp(material:GetMetallicMultiplier(), 0, 1)
			)
		out[(i - 1) * 2 + 1] = (material:GetAlphaTest() or material:GetDetailBending() ~= "none") and 1 or 0
	end

	g.materials_written = #list
	g.materials_generation = Material.ray_material_generation
end

local function bind(g, pipeline, slot, tlas)
	pipeline:UpdateDescriptorSet("acceleration_structure_khr", slot, 0, 0, tlas)
	hit.Bind(pipeline, slot, 1)
end

local function write_params(g, dt)
	local params = g.params
	params.records = g.records:GetDeviceAddress()
	params.inbox = g.inbox:GetDeviceAddress()
	params.header = g.header:GetDeviceAddress()
	params.sites = g.sites:GetDeviceAddress()
	params.materials = g.materials:GetDeviceAddress()
	local wind = atmosphere.GetWind()
	params.wind = params.wind or {0, 0, 0, 0}
	params.wind[1], params.wind[2], params.wind[3] = wind.x, wind.y, wind.z
	params.sky = params.sky or {0, 0, 0, 0}
	params.sky[1], params.sky[2], params.sky[3] = g.sky.x, g.sky.y, g.sky.z
	params.dt = dt
	params.temperature = atmosphere.GetTemperature()
	params.weather = surface_conditions.weather_wetness
	params.cell = surface_conditions.GetCellSize()
	params.tick = g.tick
	params.sky_serial = g.sky_serial
	params.material_count = math.max(#scene_materials.list, 1)
end

local function barrier(cmd)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "all_commands", memoryBarrier = true}
end

-- the queued applies, then ticks steps of dt, then copies of what the cpu reads into readback slot
local function record(cmd, tlas, descriptor, ticks, dt, slot)
	local g = get_gpu()
	update_materials(g)

	if surface_cache.generation ~= g.generation then
		g.generation = surface_cache.generation
		cmd:FillBuffer(g.header, 0, HEADER_BYTES, 0)
		barrier(cmd)
	end

	surface_conditions.weather_wetness = math.max(surface_weather.GetWetness(), surface_weather.GetSnowCover()) * surface_conditions.WEATHER_WETNESS

	if surface_weather.precipitation_direction:GetDot(g.sky) < 0.995 then
		g.sky = surface_weather.precipitation_direction:Copy()
		g.sky_serial = g.sky_serial % 0xFFFFFF + 1
	end

	gpu_timing.BeginScope(cmd, "surface_conditions", "lighting")

	if pending_ops[1] then
		write_params(g, 0)
		local ops = g.ops_ptr + slot * surface_conditions.MAX_OPS * OP_FLOATS
		local count = math.min(#pending_ops, surface_conditions.MAX_OPS)
		local rays = 0

		for i = 1, count do
			local op = pending_ops[i]
			local o = ops + (i - 1) * OP_FLOATS
			local side = op.steps * 2 + 1
			o[0], o[1], o[2], o[3] = op.x, op.y, op.z, op.radius
			o[4], o[5], o[6], o[7] = op.nx, op.ny, op.nz, op.amount
			o[8], o[9], o[10], o[11] = op.mode, op.word, rays, op.steps
			o[12], o[13], o[14], o[15] = op.spacing, op.reach, op.seed, side * side + 14
			rays = rays + side * side + 14
		end

		for i = 1, #pending_ops do
			pending_ops[i] = pending_ops[i + count]
		end

		g.params.ops = g.ops:GetDeviceAddress() + slot * surface_conditions.MAX_OPS * OP_FLOATS * 4
		g.params.op_count = count
		bind(g, g.apply, descriptor, tlas)
		barrier(cmd)
		g.apply:Dispatch(cmd, math.ceil(rays / GROUP), 1, 1, descriptor)
		barrier(cmd)
	end

	if ticks > 0 then bind(g, g.step, descriptor, tlas) end

	for _ = 1, ticks do
		g.tick = g.tick + 1
		write_params(g, dt)
		g.params.op_count = 0
		cmd:FillBuffer(g.header, SITE_HEADER_OFFSET, HEADER_BYTES - SITE_HEADER_OFFSET, 0)
		barrier(cmd)
		g.step:Dispatch(cmd, surface_conditions.MAX_CELLS / GROUP, 1, 1, descriptor)
		barrier(cmd)
	end

	gpu_timing.EndScope(cmd, "surface_conditions")
	local copy = g.copy
	copy[0].srcOffset = 0
	copy[0].dstOffset = slot * READBACK_BYTES
	copy[0].size = HEADER_BYTES

	for i, kind in ipairs(light_kinds) do
		copy[i].srcOffset = kind.index * surface_conditions.SITES_PER_KIND * SITE_BYTES
		copy[i].dstOffset = slot * READBACK_BYTES + HEADER_BYTES + (
				i - 1
			) * surface_conditions.SITES_PER_KIND * SITE_BYTES
		copy[i].size = surface_conditions.SITES_PER_KIND * SITE_BYTES
	end

	cmd:CopyBuffer(g.header, g.readback, copy, 1)

	if light_kinds[1] then
		cmd:CopyBuffer(g.sites, g.readback, copy + 1, #light_kinds)
	end

	local info = g.slots[slot] or {}
	g.slots[slot] = info
	info.clear_serial = known.clear_serial
	info.written = true
	info.mirror_count = 0

	if slot == SYNC_SLOT or system.GetElapsedTime() < known.query_until then
		local count = slot == SYNC_SLOT and
			surface_conditions.MAX_CELLS or
			math.min(surface_conditions.MAX_CELLS, known.count + 4096)
		local mirror = g.mirrors[slot]

		if not mirror or mirror.count < count then
			if mirror then mirror.buffer:Remove() end

			local capacity = math.min(surface_conditions.MAX_CELLS, math.max(count * 2, 8192))
			mirror = {
				buffer = create_host_buffer(capacity * RECORD_BYTES, {"transfer_dst"}, "surface_condition_mirror"),
				count = capacity,
			}
			mirror.ptr = mirror.buffer:Map()
			g.mirrors[slot] = mirror
		end

		copy[0].srcOffset = 0
		copy[0].dstOffset = 0
		copy[0].size = count * RECORD_BYTES
		cmd:CopyBuffer(g.records, mirror.buffer, copy, 1)
		info.mirror_count = count
	end

	cmd:PipelineBarrier{srcStage = "transfer", dstStage = "host", memoryBarrier = true}
end

local function read_slot(slot)
	local g = gpu
	local info = g.slots[slot]

	if not info or not info.written or info.clear_serial ~= known.clear_serial then
		return
	end

	info.written = false
	read_header(g.readback_ptr + slot * READBACK_BYTES)

	if info.mirror_count > 0 then
		read_mirror(g.mirrors[slot].ptr, math.min(info.mirror_count, known.count))
	end
end

local function forget()
	table.clear(pending_ops)
	known.content = false
	known.count = 0
	known.mirror = nil
	known.grid = nil
	known.mirror_count = 0
	known.clear_serial = known.clear_serial + 1
	known.bounds_min:Set(math.huge, math.huge, math.huge)
	known.bounds_max:Set(-math.huge, -math.huge, -math.huge)

	for _, kind in ipairs(kinds) do
		known.site_count[kind.index] = 0
		local sums = known.site_sums[kind.index]
		sums[1], sums[2], sums[3], sums[4] = 0, 0, 0, 0
	end
end

function surface_conditions.Clear()
	forget()

	if gpu then
		render.ExecuteCommand(function(cmd)
			surface_cache.ClearPins(cmd)
			cmd:FillBuffer(gpu.header, 0, HEADER_BYTES, 0)
			barrier(cmd)
		end)
	end

	surface_conditions.RemoveLights()
end

local function run_now(ticks, dt)
	if not surface_cache.IsReady() then surface_cache.Prepare() end

	render.ExecuteCommand(function(cmd)
		cmd.gpu_timing_disabled = true
		record(
			cmd,
			scene_rt.GetBuiltTLAS(cmd),
			math.max(render.GetSwapchainImageCount() or 1, 1) + 1,
			ticks,
			dt,
			SYNC_SLOT
		)
	end)

	read_slot(SYNC_SLOT)
end

-- one step of dt (and the applies queued before it) on the gpu at once, read back before it returns; for tests and
-- tools, the frames step the field by themselves
function surface_conditions.Step(dt)
	run_now(1, dt)
end

function surface_conditions.Simulate(seconds)
	run_now(math.ceil(seconds / surface_conditions.TICK), surface_conditions.TICK)
end

surface_cache.AddUpdater("surface_conditions", function(cmd, tlas)
	if not known.content then return end

	local g = get_gpu()
	g.frame = g.frame + 1
	local slot = g.frame % RING
	read_slot((g.frame + 1) % RING)
	g.accumulator = g.accumulator + system.GetFrameTime()
	local ticks = 0

	while g.accumulator >= surface_conditions.TICK and ticks < 2 do
		g.accumulator = g.accumulator - surface_conditions.TICK
		ticks = ticks + 1
	end

	if g.accumulator > surface_conditions.TICK then g.accumulator = 0 end

	if ticks == 0 and not pending_ops[1] then return end

	record(
		cmd,
		tlas,
		(
				(
					render.GetCurrentFrame() or
					1
				) - 1
			) % math.max(render.GetSwapchainImageCount() or 1, 1) + 1,
		ticks,
		surface_conditions.TICK,
		slot
	)
end)

function surface_conditions.GetSitesAddress()
	return gpu and known.content and gpu.sites:GetDeviceAddress() or 0
end

function surface_conditions.GetSiteHeaderAddress()
	return gpu and gpu.header:GetDeviceAddress() or 0
end

do
	local noise_texture

	function surface_conditions.GetNoiseTexture()
		if noise_texture then return noise_texture end

		noise_texture = Texture.New{
			width = 512,
			height = 512,
			format = "r8g8b8a8_unorm",
			mip_map_levels = "auto",
			image = {
				usage = {"storage", "sampled", "transfer_dst", "transfer_src", "color_attachment"},
			},
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				mipmap_mode = "linear",
				wrap_s = "repeat",
				wrap_t = "repeat",
			},
		}
		noise_texture:Shade(
			glsl_common.GetHashGLSL() .. [[
			float2 noise_gradient(int2 c, int period, uint seed) {
				c = ((c % period) + period) % period;
				float a = pcg_unorm(pcg3d(uint3(uint2(c), seed)).x) * 6.2831853;
				return float2(cos(a), sin(a));
			}

			float gradient_noise(float2 p, int period, uint seed) {
				int2 i = int2(floor(p));
				float2 f = frac(p);
				float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
				float a = dot(noise_gradient(i, period, seed), f);
				float b = dot(noise_gradient(i + int2(1, 0), period, seed), f - float2(1.0, 0.0));
				float c = dot(noise_gradient(i + int2(0, 1), period, seed), f - float2(0.0, 1.0));
				float d = dot(noise_gradient(i + int2(1, 1), period, seed), f - float2(1.0, 1.0));
				return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
			}

			float fbm(float2 uv, int period, int octaves, uint seed) {
				float sum = 0.0;
				float amplitude = 0.5;
				float norm = 0.0;

				for (int i = 0; i < octaves; i++) {
					sum += gradient_noise(uv * float(period), period, seed + uint(i) * 17u) * amplitude;
					norm += amplitude;
					amplitude *= 0.5;
					period *= 2;
				}

				return clamp(sum / norm * 1.6 + 0.5, 0.0, 1.0);
			}

			float2 cell_point(int2 c, int period) {
				c = ((c % period) + period) % period;
				return pcg3d_unorm(uint3(uint2(c), 913u)).xy;
			}

			float2 voronoi(float2 uv, int period) {
				float2 p = uv * float(period);
				int2 i = int2(floor(p));
				float2 f = frac(p);
				float2 nearest_offset = float2(0.0);
				int2 nearest_cell = i;
				float nearest = 8.0;

				for (int y = -1; y <= 1; y++) {
					for (int x = -1; x <= 1; x++) {
						int2 g = int2(x, y);
						float2 r = float2(g) + cell_point(i + g, period) - f;
						float d = dot(r, r);

						if (d < nearest) {
							nearest = d;
							nearest_offset = r;
							nearest_cell = i + g;
						}
					}
				}

				float edge = 8.0;

				for (int y = -2; y <= 2; y++) {
					for (int x = -2; x <= 2; x++) {
						int2 g = int2(floor(nearest_offset + f)) + int2(x, y);
						float2 r = float2(g) + cell_point(i + g, period) - f;
						float2 delta = r - nearest_offset;

						if (dot(delta, delta) > 1e-5) edge = min(edge, dot(0.5 * (nearest_offset + r), normalize(delta)));
					}
				}

				int2 wrapped = ((nearest_cell % period) + period) % period;
				return float2(edge, pcg_unorm(pcg3d(uint3(uint2(wrapped), 77u)).x));
			}

			float4 shade(float2 uv, float3 _cube_dir) {
				float2 cracks = voronoi(uv, 12);
				return float4(fbm(uv, 4, 5, 3u), fbm(uv, 16, 4, 101u), clamp(cracks.x * 2.0, 0.0, 1.0), cracks.y);
			}
		]]
		)
		return noise_texture
	end

	surface_conditions.block = {
		{"effect_records", "uint64_t"},
		{"effect_noise_tex", "int"},
		{"effect_time", "float"},
		{"effect_active", "int"},
		{"effect_min", "vec3"},
		{"effect_max", "vec3"},
	}

	function surface_conditions.IsFieldActive()
		return known.content and gpu ~= nil and noise_texture ~= nil and surface_cache.IsReady()
	end

	function surface_conditions.WriteBlock(self, block)
		if not surface_conditions.IsFieldActive() then
			block.effect_active = 0
			return block
		end

		block.effect_records = gpu.records:GetDeviceAddress()
		block.effect_active = 1
		block.effect_noise_tex = self:GetTextureIndex(noise_texture)
		block.effect_time = surface_conditions.GetTime()
		known.bounds_min:CopyToFloatPointer(block.effect_min)
		known.bounds_max:CopyToFloatPointer(block.effect_max)
		return block
	end
end

function surface_conditions.GetCommonGLSL(block_name)
	local out = {}

	for _, kind in ipairs(kinds) do
		if kind.glsl and kind.glsl.common then out[#out + 1] = kind.glsl.common end
	end

	local glsl = (
		medium_common.GetGLSL() .. glsl_common.GetHashGLSL() .. glsl_common.GetOctahedralGLSL() .. glsl_common.GetBlackbodyGLSL() .. [[
		#ifndef GOLUWA_SURFACE_EFFECTS_COMMON
		#define GOLUWA_SURFACE_EFFECTS_COMMON
		float4 effect_noise(float3 P, float3 N, float scale) {
			float3 w = N * N;
			w *= w;
			w /= dot(w, float3(1.0));
			return sample_texture(TEXTURE(BLOCK.effect_noise_tex), P.zy * scale) * w.x + sample_texture(TEXTURE(BLOCK.effect_noise_tex), P.xz * scale) * w.y + sample_texture(TEXTURE(BLOCK.effect_noise_tex), P.xy * scale) * w.z;
		}
		]] .. table.concat(out, "\n") .. [[
		#endif
	]]
	):gsub("BLOCK%.", block_name .. ".")
	return glsl
end

function surface_conditions.GetGLSL(block_name)
	local members = {}
	local defaults = {}
	local reads = {}
	local scales = {}
	local weather_snippets = {}
	local surface_snippets = {}

	for _, name in ipairs(channels) do
		members[#members + 1] = "float " .. name .. ";"
		defaults[#defaults + 1] = "e." .. name .. " = 0.0;"
		reads[#reads + 1] = string.format("e.%s += asfloat(r.w[base + %du]) * w;", name, field_word[name])
		scales[#scales + 1] = string.format("e.%s *= coverage;", name)
	end

	for _, kind in ipairs(kinds) do
		if kind.glsl and kind.glsl.weather then
			weather_snippets[#weather_snippets + 1] = "{\n" .. kind.glsl.weather .. "\n}"
		end

		if kind.glsl and kind.glsl.surface then
			surface_snippets[#surface_snippets + 1] = "{\n" .. kind.glsl.surface .. "\n}"
		end
	end

	local glsl = (
		surface_conditions.GetCommonGLSL(block_name) .. [[
		]] .. shader_features.GetDefaultGLSL("conditions") .. [[
		struct SurfaceConditionRecords_t { uint w[]; }; typealias SurfaceConditionRecords = Ptr<SurfaceConditionRecords_t>;

		struct SurfaceConditions {
			]] .. table.concat(members, "\n") .. [[
			float3 P;
			float3 N;
		};

		// the field at a surface point from the pinned cells of the surface cache around it, renormalised over the cells
		// that exist, so its edges are soft
		bool sample_surface_condition_field(float3 P, float3 N, inout SurfaceConditions e) {
			uint records[4];
			float weights[4];
			surface_cache_pinned(P, N, records, weights);
			SurfaceConditionRecords r = SurfaceConditionRecords(BLOCK.effect_records);
			float weight_sum = 0.0;

			for (int k = 0; k < 4; k++) {
				if (records[k] == 0u) continue;

				uint base = (records[k] - 1u) * ]] .. RECORD_WORDS .. [[u;
				float w = weights[k];
				]] .. table.concat(reads, "\n") .. [[
				weight_sum += w;
			}

			if (weight_sum < 1e-3) return false;

			float coverage = smoothstep(0.03, 0.25, weight_sum) / weight_sum;
			]] .. table.concat(scales, "\n") .. [[
			return true;
		}

		bool sample_surface_conditions(float3 P, float3 N, float dynamic, float3 noise_P, float3 noise_N, out SurfaceConditions e) {
			]] .. table.concat(defaults, "\n") .. [[
			e.P = noise_P;
			e.N = normalize(noise_N);
			bool found = false;

			if (SURFACE_CONDITIONS != 0 && fmod(dynamic, 2.0) < 0.5 && BLOCK.effect_active != 0 && all((P >= BLOCK.effect_min)) && all((P <= BLOCK.effect_max))) {
				found = sample_surface_condition_field(P, N, e);
			}

			return found;
		}

		void weather_surface_conditions(SurfaceConditions e, inout SurfaceWeather w) {
			]] .. table.concat(weather_snippets, "\n") .. [[
		}

		float apply_surface_conditions(inout Surface s, inout SurfaceWeather w, SurfaceConditions e) {
			float consumed = 0.0;
			]] .. table.concat(surface_snippets, "\n") .. [[
			return consumed;
		}
	]]
	):gsub("BLOCK%.", block_name .. ".")
	return glsl
end

do
	local slots = {}
	local clusters = {}
	local cluster_list = {}

	local function create_slot(i, x, y, z)
		local entity = Entity.New{
			Name = "surface_condition_light",
			transform = {Position = Vec3(x, y, z)},
			light_point = {Lumen = 0},
		}
		entity:SetTransient(true)
		local slot = {
			entity = entity,
			x = x,
			y = y,
			z = z,
			lumen = 0,
			target_x = x,
			target_y = y,
			target_z = z,
			target_lumen = 0,
			color = false,
			flicker = 0,
			phase = math.random() * 100,
			height = 0,
		}
		slots[i] = slot
		return slot
	end

	local function remove_slot(i)
		slots[i].entity:Remove()
		slots[i] = nil
	end

	local function by_score(a, b)
		return a.score > b.score
	end

	local used = {}

	function update_light_targets(sites)
		table.clear(clusters)
		table.clear(cluster_list)
		table.clear(used)
		local size = surface_conditions.LIGHT_CLUSTER_SIZE
		local camera = render3d.GetCamera():GetPosition()

		for li, kind in ipairs(light_kinds) do
			local light = kind.light

			for i = 0, known.site_count[kind.index] - 1 do
				local site = sites + ((li - 1) * surface_conditions.SITES_PER_KIND + i) * 12
				local power = site[8 + light.value]

				if power > 0 then
					local x, y, z = site[0], site[1], site[2]
					local key = (
							math.floor(x / size) * 8192 + math.floor(y / size)
						) * 8192 * MAX_KINDS + math.floor(z / size) * MAX_KINDS + kind.index
					local cluster = clusters[key]

					if not cluster then
						cluster = {
							x = 0,
							y = 0,
							z = 0,
							power = 0,
							kind = kind,
							score = 0,
						}
						clusters[key] = cluster
						cluster_list[#cluster_list + 1] = cluster
					end

					cluster.x = cluster.x + x * power
					cluster.y = cluster.y + (y + site[5] * 0.3 + light.height) * power
					cluster.z = cluster.z + z * power
					cluster.power = cluster.power + power
				end
			end
		end

		for _, cluster in ipairs(cluster_list) do
			cluster.x, cluster.y, cluster.z = cluster.x / cluster.power, cluster.y / cluster.power, cluster.z / cluster.power
			local d2 = (cluster.x - camera.x) ^ 2 + (cluster.y - camera.y) ^ 2 + (cluster.z - camera.z) ^ 2
			cluster.score = cluster.power / (1 + d2 / 400)
		end

		table.sort(cluster_list, by_score)
		local jump = (size * 2) ^ 2

		for i = 1, math.min(#cluster_list, surface_conditions.LIGHT_COUNT) do
			local cluster = cluster_list[i]
			local best, best_d2

			for s, slot in pairs(slots) do
				if not used[s] then
					local d2 = (slot.x - cluster.x) ^ 2 + (slot.y - cluster.y) ^ 2 + (slot.z - cluster.z) ^ 2

					if not best_d2 or d2 < best_d2 then best, best_d2 = s, d2 end
				end
			end

			if not best or best_d2 > jump then
				for s = 1, surface_conditions.LIGHT_COUNT do
					if not slots[s] then
						best = s
						create_slot(s, cluster.x, cluster.y, cluster.z)

						break
					end
				end
			end

			used[best] = true
			local slot = slots[best]
			local light = cluster.kind.light

			if best_d2 and best_d2 > jump then
				slot.x, slot.y, slot.z = cluster.x, cluster.y, cluster.z
			end

			slot.target_x, slot.target_y, slot.target_z = cluster.x, cluster.y, cluster.z
			slot.target_lumen = cluster.power * light.lumen
			slot.flicker = light.flicker
			slot.height = light.height

			if slot.color ~= light.color then
				slot.color = light.color
				slot.entity.light_point:SetColor(light.color)
			end
		end

		for s, slot in pairs(slots) do
			if not used[s] then slot.target_lumen = 0 end
		end
	end

	function surface_conditions.UpdateLights(dt)
		local t = surface_conditions.GetTime()
		local follow = 1 - math.exp(-dt * 3)

		for i = 1, surface_conditions.LIGHT_COUNT do
			local slot = slots[i]

			if slot then
				slot.x = slot.x + (slot.target_x - slot.x) * follow
				slot.y = slot.y + (slot.target_y - slot.y) * follow
				slot.z = slot.z + (slot.target_z - slot.z) * follow
				slot.lumen = slot.lumen + (slot.target_lumen - slot.lumen) * follow

				if slot.lumen < 1 and slot.target_lumen == 0 then
					remove_slot(i)
				else
					local phase = slot.phase + t
					local flicker = 1 + slot.flicker * (
							math.sin(phase * 11.3) * 0.35 + math.sin(phase * 23.7 + 1.3) * 0.25 + math.sin(phase * 5.1 + 0.7) * 0.4
						)
					slot.entity.transform:SetPosition(Vec3(slot.x, slot.y, slot.z))
					slot.entity.light_point:SetLumen(slot.lumen * flicker)
				end
			end
		end
	end

	function surface_conditions.RemoveLights()
		for i = 1, surface_conditions.LIGHT_COUNT do
			if slots[i] then remove_slot(i) end
		end
	end

	function surface_conditions.GetLights()
		return slots
	end
end

do
	local last_light_time = system.GetElapsedTime()

	event.AddListener(
		"PreRenderPass",
		"surface_conditions",
		function()
			local now = system.GetElapsedTime()
			surface_conditions.UpdateLights(now - last_light_time)
			last_light_time = now

			if known.content then surface_conditions.GetNoiseTexture() end
		end,
		{priority = 1}
	)
end

commands.Add("surface_condition=string,number[1.5],number[1]", function(kind, radius, amount)
	local hit = raycast.CastClosestFromCamera(render3d.GetCamera())

	if hit then
		surface_conditions.Apply(kind, hit.position, radius, amount, hit.normal)
	end
end)

commands.Add("surface_condition_clear", function()
	surface_conditions.Clear()
end)

return surface_conditions
