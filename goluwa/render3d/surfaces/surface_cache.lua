local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local pvars = import("goluwa/cli/pvars.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local bridge = import("goluwa/render3d/scene/bridge.lua")
local system = import("goluwa/system.lua")
local surface_cache = {}
-- what is known about the surfaces around the camera, per world cell: a gpu hash table of cells (CELL near the camera,
-- doubling per level further out over LEVELS levels, one per axis a surface faces) that the gbuffer looks up and asks
-- for, and a pass fills by tracing the whole scene. What a cell holds is its channels' words (AddChannel), the height
-- of the ground below it and where it is; cells nobody looked at for a while are swept out, and cells near what changed
-- in the static scene are filled again. Cells of PIN_LEVEL can be pinned to a record of state someone keeps for them
-- (surface conditions): a pinned cell is never swept out or given up
surface_cache.CAPACITY = 2 ^ 21
surface_cache.MAX_REQUESTS = 131072
surface_cache.LEVELS = 10
-- key, the ground below with the stale flag and where the cell is, where it is, the record it is pinned to (1 based,
-- 0 for none); the channels' words follow
surface_cache.HEADER_WORDS = 4
surface_cache.PIN_LEVEL = 3
local SWEEP = surface_cache.CAPACITY / 128
local DATA_STRIDE = ffi.sizeof(instances.InstanceData) / 4
local DATA_WEATHERING = ffi.offsetof(instances.InstanceData, "weathering") / 4
local GROUP = 64
local MAX_BOXES = 64
pvars.StartGroup("Rendering", "Surface cache", {store = false, prefix = "surface_cache_"})
surface_cache.enabled = pvars.Setup2{
	key = "surface_cache",
	default = true,
	help = "trace what is known about the surfaces around the camera (where grime goes) per world cell against the whole ray traced scene, so seams between separate objects count; off leaves surfaces without it",
}
local cell = pvars.Setup2{
	key = "surface_cache_cell",
	default = 0.05,
	help = "meters per cell near the camera, every level further out doubles it",
	callback = function(_, is_init)
		if not is_init then surface_cache.Reset() end
	end,
}
local near = pvars.Setup2{
	key = "surface_cache_near",
	default = 6,
	help = "meters from the camera the finest cells reach, every level further out reaches twice as far",
}
local keep_frames = pvars.Setup2{
	key = "surface_cache_keep_frames",
	default = 600,
	help = "frames a cell nobody looked at stays in the cache",
}
pvars.EndGroup()
-- the weathering age every hit counts as (0 to 1), or below 0 for each instance's own
surface_cache.hit_age_override = -1
surface_cache.block = {
	{"surface_cache_entries", "uint64_t"},
	{"surface_cache_used", "uint64_t"},
	{"surface_cache_requests", "uint64_t"},
	{"surface_cache_cell", "float"},
	{"surface_cache_near", "float"},
	{"surface_cache_frame", "int"},
	{"surface_cache_mask", "int"},
}
local channels = {}
local words = 0
local updaters = {}
local state
-- counts every time the table is made again, which drops every pin
surface_cache.generation = 0

function surface_cache.GetWords()
	return words
end

function surface_cache.Reset()
	if state then
		state.pipeline:Remove()

		for _, buffer in ipairs(state.buffers) do
			buffer:Remove()
		end

		state.box_buffer:Remove()
		state.unpin_pipeline:Remove()
	end

	state = nil
	surface_cache.generation = surface_cache.generation + 1
end

-- fn(cmd, tlas) runs after the fill every frame the cache runs, to record passes that pin cells or read them
function surface_cache.AddUpdater(name, fn)
	updaters[name] = fn
end

function surface_cache.GetCellSize(level)
	return cell:Get() * 2 ^ level
end

-- a channel is words of a cell that its fill (glsl statements in the fill pass) writes to values[$FIRST] onwards, from
-- origin (just off the surface the cell is about), n (the axis it faces), t1, t2 (across it), cs (the cell's size),
-- center, found (how far along -n the surface was from center + n * cs, cs * 2 for none) and trace(origin, dir,
-- reach) (distance to the first hit or reach; hit_age is how long what it hit has stood there); glsl is declarations it
-- needs and changed() whether everything it holds must be filled again. Its first word's lowest bit is the cache's.
-- Adding one again by name replaces it. Returns the index of its first word
function surface_cache.AddChannel(spec)
	spec.words = spec.words or 1

	for i, channel in ipairs(channels) do
		if channel.name == spec.name then
			assert(channel.words == spec.words, "a surface cache channel cannot change its word count")
			spec.first = channel.first
			channels[i] = spec
			surface_cache.Reset()
			return spec.first
		end
	end

	spec.first = words
	words = words + spec.words
	channels[#channels + 1] = spec
	surface_cache.Reset()
	return spec.first
end

local function create_buffer(size, label)
	return render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = label,
	}
end

local function get_stride()
	return surface_cache.HEADER_WORDS + words
end

-- the hash, its check and the cell key are shared by the gbuffer, which looks cells up and claims missing ones, and
-- the fill pass; a cell is a world cell of a level and the axis its surface faces; a slot is the key, how far below the
-- cell's centre the ground is (low 16 bits, the lowest of them set while the value is stale) and where the cell is (the
-- rest, half metres, so a change in the scene only refills the cells near it), then the channels' words (ready once the
-- first one's lowest bit is set)
local function get_common_glsl()
	return [[
	#define SURFACE_CACHE_EMPTY 0u
	#define SURFACE_CACHE_TOMB 1u
	#define SURFACE_CACHE_LEVELS ]] .. surface_cache.LEVELS .. [[

	#define SURFACE_CACHE_MAX_REQUESTS ]] .. surface_cache.MAX_REQUESTS .. [[u
	#define SURFACE_CACHE_STALE 48u
	#define SURFACE_CACHE_STRIDE ]] .. get_stride() .. [[u
	#define SURFACE_CACHE_WORDS ]] .. math.max(words, 1) .. [[

	#define SURFACE_CACHE_VALUES ]] .. surface_cache.HEADER_WORDS .. [[u
	#define SURFACE_CACHE_PIN 3u
	#define SURFACE_CACHE_PIN_LEVEL ]] .. surface_cache.PIN_LEVEL .. [[

	#define SURFACE_CACHE_LOCKED 0xFFFFFFFFu
	struct SurfaceCacheEntries_t { uint e[]; }; typealias SurfaceCacheEntries = Ptr<SurfaceCacheEntries_t>;
	struct SurfaceCacheUsed_t { uint f[]; }; typealias SurfaceCacheUsed = Ptr<SurfaceCacheUsed_t>;
	struct SurfaceCacheRequests_t { uint count; uint pad0; uint pad1; uint pad2; int4 r[]; }; typealias SurfaceCacheRequests = Ptr<SurfaceCacheRequests_t>;

	uint surface_cache_mix(uint h) {
		h ^= h >> 16u;
		h *= 0x7feb352du;
		h ^= h >> 15u;
		h *= 0x846ca68bu;
		h ^= h >> 16u;
		return h;
	}

	uint surface_cache_hash(int3 c, uint meta, uint seed) {
		return surface_cache_mix(uint(c.x) * 73856093u ^ surface_cache_mix(uint(c.y) * 19349663u ^ surface_cache_mix(uint(c.z) * 83492791u ^ meta * 2654435761u ^ seed)));
	}

	// how far below a cell's centre the ground is, -1 to 8 metres in the low 16 bits; the lowest is the stale flag
	uint surface_cache_pack_drop(float drop) {
		return packUnorm2x16(float2((drop + 1.0) / 9.0, 0.0)) & 0xFFFEu;
	}

	// where a cell is to within half a metre, 16 bits per axis (32 km across), in the high half of the drop word and a
	// word of its own
	uint2 surface_cache_pack_place(float3 p, uint drop) {
		uint3 q = uint3(clamp(round(p * 2.0) + 32768.0, 0.0, 65535.0));
		return uint2(drop | (q.x << 16u), q.y | (q.z << 16u));
	}

	float3 surface_cache_unpack_place(uint a, uint b) {
		return (float3(float(a >> 16u), float(b & 0xFFFFu), float(b >> 16u)) - 32768.0) * 0.5;
	}

	float surface_cache_unpack_drop(uint packed) {
		return unpackUnorm2x16ToFloat(packed).x * 9.0 - 1.0;
	}

	float3 surface_cache_axis(uint axis) {
		float3 n = float3(0.0);
		n[axis >> 1u] = (axis & 1u) == 0u ? 1.0 : -1.0;
		return n;
	}

	uint surface_cache_axis_of(float3 N) {
		float3 a = abs(N);
		return a.x > a.y && a.x > a.z ? (N.x > 0.0 ? 0u : 1u) : a.y > a.z ? (N.y > 0.0 ? 2u : 3u) : (N.z > 0.0 ? 4u : 5u);
	}
]]
end

-- the slot of a cell, or -1 when it is not in the table; never claims it
local FIND_GLSL = [[
	int surface_cache_find(int3 c, uint meta) {
		uint mask = uint($B.surface_cache_mask);
		uint h = surface_cache_hash(c, meta, 0u);
		uint check = surface_cache_mix(h ^ 0x9e3779b9u) | 2u;
		SurfaceCacheEntries entries = SurfaceCacheEntries($B.surface_cache_entries);

		for (uint i = 0u; i < 16u; i++) {
			uint s = (h + i) & mask;
			uint found = entries.e[s * SURFACE_CACHE_STRIDE];

			if (found == check) return int(s);

			if (found == SURFACE_CACHE_EMPTY) break;
		}

		return -1;
	}
]]

-- glsl for the gbuffer reading the block named block_name; noise2 is the name of a vec2 (vec3) value noise the lookup
-- warps cells with
function surface_cache.GetGLSL(block_name, noise2)
	return (
		get_common_glsl() .. FIND_GLSL .. [[
		// the slot of the cell holding a surface point at level once it is filled, or -1; a missing cell is claimed and
		// queued for the fill pass
		int surface_cache_cell(int3 c, uint meta) {
			uint mask = uint($B.surface_cache_mask);
			uint h = surface_cache_hash(c, meta, 0u);
			uint slot = h & mask;
			uint check = surface_cache_mix(h ^ 0x9e3779b9u) | 2u;
			SurfaceCacheEntries entries = SurfaceCacheEntries($B.surface_cache_entries);

			SurfaceCacheUsed used = SurfaceCacheUsed($B.surface_cache_used);
			uint2 pixel = uint2(frag_position.xy) + uint2($B.surface_cache_frame, $B.surface_cache_frame >> 2);
			bool refresh = (pixel.x & 3u) == 0u && (pixel.y & 3u) == 0u;
			int free_slot = -1;
			uint free_found = 0u;
			int stale_slot = -1;
			uint stale_found = 0u;
			uint stale_used = uint($B.surface_cache_frame);

			for (uint i = 0u; i < 16u; i++) {
				uint s = (slot + i) & mask;
				uint found = entries.e[s * SURFACE_CACHE_STRIDE];

				if (found == check) {
					// a rotating sixteenth of the pixels stamps the frame without reading it first, so a cell in view is
					// stamped at least every 16 frames and no lookup waits on the read
					if (refresh) used.f[s] = uint($B.surface_cache_frame);

					uint filled = entries.e[s * SURFACE_CACHE_STRIDE + SURFACE_CACHE_VALUES];
					uint drop = entries.e[s * SURFACE_CACHE_STRIDE + 1u];

					// a cell near a change in the scene keeps showing its old value while the one pixel that clears the
					// stale flag queues it to be filled again
					if ((drop & 1u) != 0u && filled != 0u && (atomic_and(entries.e[s * SURFACE_CACHE_STRIDE + 1u], ~1u) & 1u) != 0u) {
						SurfaceCacheRequests requests = SurfaceCacheRequests($B.surface_cache_requests);
						uint index = atomic_add(requests.count, 1u);

						if (index < SURFACE_CACHE_MAX_REQUESTS) {
							requests.r[index] = int4(c, int(s | (meta << 24u)));
						} else {
							atomic_or(entries.e[s * SURFACE_CACHE_STRIDE + 1u], 1u);
						}
					}

					return filled != 0u ? int(s) : -1;
				}

				if ((found == SURFACE_CACHE_EMPTY || found == SURFACE_CACHE_TOMB) && free_slot < 0) {
					free_slot = int(s);
					free_found = found;
				} else if (found > SURFACE_CACHE_TOMB && used.f[s] < stale_used && entries.e[s * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN] == 0u) {
					stale_slot = int(s);
					stale_found = found;
					stale_used = used.f[s];
				}

				// past an empty slot nothing of this cell can follow; a freed one can still have it further on
				if (found == SURFACE_CACHE_EMPTY) break;
			}

			// a full chain gives up the cell it saw longest ago, so the cache follows the camera instead of waiting for
			// the sweep; a cell in view is stamped at least every 16 frames, so only ones out of view for a while go
			if (free_slot < 0) {
				if (stale_slot < 0 || stale_used + SURFACE_CACHE_STALE > uint($B.surface_cache_frame)) return -1;

				free_slot = stale_slot;
				free_found = stale_found;
			}

			uint s = uint(free_slot);
			uint claimed = atomic_comp_swap(entries.e[s * SURFACE_CACHE_STRIDE], free_found, check);

			// every pixel that sees a new cell tries to claim it in the same frame; the losers wait for the winner,
			// and one that lost the slot to another cell tries again next frame rather than spreading copies
			if (claimed != free_found) return -1;

			entries.e[s * SURFACE_CACHE_STRIDE + SURFACE_CACHE_VALUES] = 0u;
			used.f[s] = uint($B.surface_cache_frame);
			SurfaceCacheRequests requests = SurfaceCacheRequests($B.surface_cache_requests);
			uint index = atomic_add(requests.count, 1u);

			if (index < SURFACE_CACHE_MAX_REQUESTS) {
				requests.r[index] = int4(c, int(s | (meta << 24u)));
			} else {
				entries.e[s * SURFACE_CACHE_STRIDE] = SURFACE_CACHE_TOMB;
			}

			return -1;
		}

		// the cells of size cs around a surface point: they are pushed around along the surface by noise about their own
		// size, and blended with smooth weights, so the grid reads as ragged patches rather than soft squares. Along the
		// axis the surface faces only the layer of cells it lies in: the fill finds the surface along that axis anyway, so
		// blending two layers would only double the cells a view needs
		void surface_cache_grid(float3 P, float3 N, uint axis, float cs, out int3 base, out float3 f) {
			float3 q = P / cs;
			float2 coarse = $N(q * 0.7 + 3.1);
			float2 fine = $N(q * 2.3 + 7.9);
			float2 last = $N(float3(q.xy * 0.7, q.z * 2.3) + 41.7);
			float3 warp = float3(coarse, last.x) - 0.5 + (float3(fine, last.y) - 0.5) * 0.5;
			warp -= N * dot(warp, N);
			float3 g = (P + warp * cs * 1.6 + N * cs * 0.5) / cs - 0.5;
			base = int3(floor(g));
			f = g - float3(base);
			f = f * f * (3.0 - 2.0 * f);
			uint along = axis >> 1u;
			base[along] = int(floor(g[along] + 0.5));
			f[along] = 0.0;
		}

		// the records of the pinned cells around a surface point (0 where there is none, else the record + 1) and their
		// weights, blended like the other cells
		void surface_cache_pinned(float3 P, float3 N, out uint records[4], out float weights[4]) {
			for (int k = 0; k < 4; k++) {
				records[k] = 0u;
				weights[k] = 0.0;
			}

			if ($B.surface_cache_mask < 0) return;

			uint axis = surface_cache_axis_of(N);
			int3 base;
			float3 f;
			surface_cache_grid(P, N, axis, $B.surface_cache_cell * float(1 << SURFACE_CACHE_PIN_LEVEL), base, f);
			uint along = axis >> 1u;
			uint meta = uint(SURFACE_CACHE_PIN_LEVEL) | (axis << 4u);
			SurfaceCacheEntries entries = SurfaceCacheEntries($B.surface_cache_entries);

			for (int k = 0; k < 4; k++) {
				int3 o = int3(0);
				o[(along + 1u) % 3u] = k & 1;
				o[(along + 2u) % 3u] = k >> 1;
				int s = surface_cache_find(base + o, meta);

				if (s < 0) continue;

				uint record = entries.e[uint(s) * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN];

				if (record == 0u || record == SURFACE_CACHE_LOCKED) continue;

				float3 w3 = lerp(1.0 - f, f, float3(o));
				records[k] = record;
				weights[k] = w3.x * w3.y * w3.z;
			}
		}

		// the cells of one level around a surface point, weighted by scale, added to values, ground and weight
		void surface_cache_level(float3 P, float3 N, uint axis, int level, float scale, inout float4 values[SURFACE_CACHE_WORDS], inout float ground, inout float weight) {
			float cs = $B.surface_cache_cell * float(1 << level);
			uint meta = uint(level) | (axis << 4u);
			int3 base;
			float3 f;
			surface_cache_grid(P, N, axis, cs, base, f);
			uint along = axis >> 1u;
			SurfaceCacheEntries entries = SurfaceCacheEntries($B.surface_cache_entries);

			for (int k = 0; k < 4; k++) {
				int3 o = int3(0);
				o[(along + 1u) % 3u] = k & 1;
				o[(along + 2u) % 3u] = k >> 1;
				float3 w3 = lerp(1.0 - f, f, float3(o));
				int s = surface_cache_cell(base + o, meta);

				if (s >= 0) {
					float w = w3.x * w3.y * w3.z * scale;
					uint at = uint(s) * SURFACE_CACHE_STRIDE;

					for (int i = 0; i < SURFACE_CACHE_WORDS; i++) values[i] += unpackUnorm4x8ToFloat(entries.e[at + SURFACE_CACHE_VALUES + uint(i)]) * w;

					ground += ((float(base.y + o.y) + 0.5) * cs - surface_cache_unpack_drop(entries.e[at + 1u])) * w;
					weight += w;
				}
			}
		}

		// the channels' words at a surface point (each as four unorm8, 0 until filled) from the cells around it that are
		// filled; ground_y becomes the height of the ground below the point (what it stands on, whatever object that is),
		// and is left alone without the cache
		void surface_cache_sample(float3 P, float3 N, float3 camera, inout float ground_y, out float4 values[SURFACE_CACHE_WORDS]) {
			for (int i = 0; i < SURFACE_CACHE_WORDS; i++) values[i] = float4(0.0);

			if ($B.surface_cache_mask < 0) return;

			// level 0 reaches surface_cache_near and every level after it twice as far; over the outer half of a level's
			// range (in log2 distance) the next level fades in, so the coarser cells never start at a hard ring
			float level_f = log2(max(distance(P, camera) / $B.surface_cache_near, 1e-6)) + 1.0;
			int level = clamp(int(floor(level_f)), 0, SURFACE_CACHE_LEVELS - 1);
			float blend = level < SURFACE_CACHE_LEVELS - 1 ? smoothstep(0.5, 1.0, level_f - float(level)) : 0.0;
			uint axis = surface_cache_axis_of(N);
			float ground = 0.0;
			float weight = 0.0;

			if (blend < 1.0) surface_cache_level(P, N, axis, level, 1.0 - blend, values, ground, weight);

			if (blend > 0.0) surface_cache_level(P, N, axis, level + 1, blend, values, ground, weight);

			// until a cell is filled nothing knows where the ground is, so nothing grows from it
			ground_y = weight > 0.001 ? ground / weight : -1e9;

			for (int i = 0; i < SURFACE_CACHE_WORDS; i++) values[i] = weight > 0.001 ? values[i] / weight : float4(0.0);
		}
	]]
	):gsub("%$B", block_name):gsub("%$N", noise2)
end

-- glsl for compute passes that pin cells, reading the block named block_name (surface_cache.block, WriteBlock):
-- surface_cache_pin(P, N, slot) is the record the cell holding a surface point is pinned to; -1 when it cannot be had
-- this time (the table is busy there, or another thread is pinning it); -2 when it was not pinned and this thread now
-- holds it, and must surface_cache_publish(slot, record) or surface_cache_release(slot). A cell it claims is queued to
-- be filled like one the gbuffer claims
function surface_cache.GetPinGLSL(block_name)
	return (
		get_common_glsl() .. FIND_GLSL .. [[
		int surface_cache_pin_slot(int3 c, uint meta) {
			uint mask = uint($B.surface_cache_mask);
			uint h = surface_cache_hash(c, meta, 0u);
			uint check = surface_cache_mix(h ^ 0x9e3779b9u) | 2u;
			SurfaceCacheEntries entries = SurfaceCacheEntries($B.surface_cache_entries);
			SurfaceCacheUsed used = SurfaceCacheUsed($B.surface_cache_used);
			int free_slot = -1;
			uint free_found = 0u;
			int stale_slot = -1;
			uint stale_found = 0u;
			uint stale_used = uint($B.surface_cache_frame);

			for (uint i = 0u; i < 16u; i++) {
				uint s = (h + i) & mask;
				uint found = entries.e[s * SURFACE_CACHE_STRIDE];

				if (found == check) return int(s);

				if ((found == SURFACE_CACHE_EMPTY || found == SURFACE_CACHE_TOMB) && free_slot < 0) {
					free_slot = int(s);
					free_found = found;
				} else if (found > SURFACE_CACHE_TOMB && used.f[s] < stale_used && entries.e[s * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN] == 0u) {
					stale_slot = int(s);
					stale_found = found;
					stale_used = used.f[s];
				}

				if (found == SURFACE_CACHE_EMPTY) break;
			}

			if (free_slot < 0) {
				if (stale_slot < 0 || stale_used + SURFACE_CACHE_STALE > uint($B.surface_cache_frame)) return -1;

				free_slot = stale_slot;
				free_found = stale_found;
			}

			uint s = uint(free_slot);

			if (atomic_comp_swap(entries.e[s * SURFACE_CACHE_STRIDE], free_found, check) != free_found) return -1;

			entries.e[s * SURFACE_CACHE_STRIDE + SURFACE_CACHE_VALUES] = 0u;
			entries.e[s * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN] = 0u;
			used.f[s] = uint($B.surface_cache_frame);
			SurfaceCacheRequests requests = SurfaceCacheRequests($B.surface_cache_requests);
			uint index = atomic_add(requests.count, 1u);

			if (index >= SURFACE_CACHE_MAX_REQUESTS) {
				entries.e[s * SURFACE_CACHE_STRIDE] = SURFACE_CACHE_TOMB;
				return -1;
			}

			requests.r[index] = int4(c, int(s | (meta << 24u)));
			return int(s);
		}

		int surface_cache_pin(float3 P, float3 N, out uint slot) {
			slot = 0u;

			if ($B.surface_cache_mask < 0) return -1;

			uint axis = surface_cache_axis_of(N);
			float cs = $B.surface_cache_cell * float(1 << SURFACE_CACHE_PIN_LEVEL);
			int s = surface_cache_pin_slot(int3(floor((P + N * cs * 0.5) / cs)), uint(SURFACE_CACHE_PIN_LEVEL) | (axis << 4u));

			if (s < 0) return -1;

			slot = uint(s);
			SurfaceCacheEntries entries = SurfaceCacheEntries($B.surface_cache_entries);
			uint pin = atomic_comp_swap(entries.e[slot * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN], 0u, SURFACE_CACHE_LOCKED);

			if (pin == 0u) return -2;

			return pin == SURFACE_CACHE_LOCKED ? -1 : int(pin - 1u);
		}

		void surface_cache_publish(uint slot, uint record) {
			DeviceMemoryBarrier();
			atomic_exchange(SurfaceCacheEntries($B.surface_cache_entries).e[slot * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN], record + 1u);
		}

		void surface_cache_release(uint slot) {
			atomic_exchange(SurfaceCacheEntries($B.surface_cache_entries).e[slot * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN], 0u);
		}
	]]
	):gsub("%$B", block_name)
end

local function build_pipeline()
	local declarations = {}
	local fills = {}

	for _, channel in ipairs(channels) do
		declarations[#declarations + 1] = channel.glsl or ""
		fills[#fills + 1] = "{\n" .. channel.fill:gsub("%$FIRST", tostring(channel.first)) .. "\n}"
	end

	return EasyPipelineCompute.New{
		Name = "surface_cache_fill",
		DescriptorSetCount = math.max(render.GetSwapchainImageCount() or 1, 1) + 1,
		LocalSize = {x = GROUP, y = 1, z = 1},
		DescriptorSets = {
			{type = "acceleration_structure_khr", binding_index = 0, stageFlags = "compute"},
		},
		Block = {
			{"entries", "uint64_t"},
			{"used", "uint64_t"},
			{"requests", "uint64_t"},
			{"clear", "uint64_t"},
			{"data", "uint64_t"},
			{"cell", "float"},
			{"frame", "int"},
			{"keep", "int"},
			{"sweep", "int"},
			{"age", "float"},
			{"boxes", "uint64_t"},
			{"box_count", "int"},
		},
		Write = function(self, block)
			for key, value in pairs(state.params) do
				block[key] = value
			end

			return block
		end,
		CustomDeclarations = [[
			[vk::binding(0, 0)] RaytracingAccelerationStructure surface_cache_tlas;
		]],
		Shader = get_common_glsl() .. [[
			#define MASK ]] .. string.format("0x%02Xu", instances.MASK_GI_SOLID) .. [[

			#define CAPACITY ]] .. surface_cache.CAPACITY .. [[u
			struct SurfaceCacheInstanceData_t { float f[]; }; typealias SurfaceCacheInstanceData = Ptr<SurfaceCacheInstanceData_t>;
			struct SurfaceCacheBoxes_t { float3 b[]; }; typealias SurfaceCacheBoxes = Ptr<SurfaceCacheBoxes_t>;
			#define SWEEP ]] .. SWEEP .. [[u

			static float hit_age;

			// distance to the first hit within reach, or reach; hit_age is how long what it hit has stood there (its
			// weathering age)
			float trace(float3 origin, float3 dir, float reach) {
				RayQuery<RAY_FLAG_NONE> query;
				query.TraceRayInline(surface_cache_tlas, RAY_FLAG_FORCE_OPAQUE, MASK, ray_desc(origin, 0.0, dir, reach));

				while (query.Proceed()) {}

				if (query.CommittedStatus() == COMMITTED_NOTHING) {
					hit_age = 0.0;
					return reach;
				}

				uint id = uint(int(query.CommittedInstanceID()));
				hit_age = compute.age >= 0.0 ? min(compute.age, 1.0) : clamp(SurfaceCacheInstanceData(compute.data).f[id * ]] .. DATA_STRIDE .. [[u + ]] .. DATA_WEATHERING .. [[u], 0.0, 1.0);
				return query.CommittedRayT();
			}

			]] .. table.concat(declarations, "\n") .. [[

			void main() {
				uint id = thread_id.x;
				SurfaceCacheEntries entries = SurfaceCacheEntries(compute.entries);

				// a slice of the table per frame: cells nobody looked at for a while make room
				if (id < SWEEP) {
					uint s = (uint(compute.sweep) + id) % CAPACITY;
					uint key = entries.e[s * SURFACE_CACHE_STRIDE];

					if (key > SURFACE_CACHE_TOMB && uint(compute.frame) - SurfaceCacheUsed(compute.used).f[s] > uint(compute.keep) && entries.e[s * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN] == 0u) {
						entries.e[s * SURFACE_CACHE_STRIDE] = SURFACE_CACHE_TOMB;
						entries.e[s * SURFACE_CACHE_STRIDE + SURFACE_CACHE_VALUES] = 0u;
					}
				}

				// after the scene changed in places, every cell within reach of a ray of a changed box (8 m, the sky rays)
				// is marked stale, so the rest of the cache stays; a stale cell keeps its value until it is seen and filled
				// again, or the surface would lose what it shows for the frames in between
				if (compute.box_count > 0 && id < CAPACITY) {
					uint key = entries.e[id * SURFACE_CACHE_STRIDE];

					if (key > SURFACE_CACHE_TOMB) {
						float3 p = surface_cache_unpack_place(entries.e[id * SURFACE_CACHE_STRIDE + 1u], entries.e[id * SURFACE_CACHE_STRIDE + 2u]);
						SurfaceCacheBoxes boxes = SurfaceCacheBoxes(compute.boxes);

						for (int k = 0; k < compute.box_count; k++) {
							if (all((p > boxes.b[k * 2] - 9.0)) && all((p < boxes.b[k * 2 + 1] + 9.0))) {
								entries.e[id * SURFACE_CACHE_STRIDE + 1u] |= 1u;
								break;
							}
						}
					}
				}

				if (id == 0u) SurfaceCacheRequests(compute.clear).count = 0u;

				SurfaceCacheRequests requests = SurfaceCacheRequests(compute.requests);

				if (id >= min(requests.count, SURFACE_CACHE_MAX_REQUESTS)) return;

				int4 request = requests.r[id];
				uint slot = uint(request.w) & 0xFFFFFFu;
				uint meta = uint(request.w) >> 24u;
				uint level = meta & 15u;
				float3 n = surface_cache_axis(meta >> 4u);
				float cs = compute.cell * float(1u << level);
				float3 center = (float3(request.xyz) + 0.5) * cs;
				// the surface the cell is about lies somewhere across it along its axis; the rays start just off it
				float found = trace(center + n * cs, -n, cs * 2.0);
				float eps = max(cs * 0.1, 0.004);
				float3 origin = found < cs * 2.0 ? center + n * (cs - found + eps) : center;
				float3 axis = abs(n.x) > 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
				float3 t1 = normalize(cross(n, axis));
				float3 t2 = cross(n, t1);
				uint values[SURFACE_CACHE_WORDS];

				for (int i = 0; i < SURFACE_CACHE_WORDS; i++) values[i] = 0u;

				]] .. table.concat(fills, "\n") .. [[

				// the ground is the first thing straight down from the surface that also reaches 30 cm out in front of it: the
				// floor at the foot of a wall or a balcony slab, what an object stands on, the surface itself for a floor, but
				// not a narrow sill or trim, which the second ray falls past
				float3 out_front = float3(n.x, 0.0, n.z) * 0.3;
				float ground_y = origin.y - max(trace(origin, float3(0.0, -1.0, 0.0), 7.0), trace(origin + out_front, float3(0.0, -1.0, 0.0), 7.0));
				uint2 place = surface_cache_pack_place(center, surface_cache_pack_drop(center.y - ground_y));
				uint at = slot * SURFACE_CACHE_STRIDE;
				entries.e[at + 1u] = place.x;
				entries.e[at + 2u] = place.y;

				for (int i = 1; i < SURFACE_CACHE_WORDS; i++) entries.e[at + SURFACE_CACHE_VALUES + uint(i)] = values[i];

				// the lowest bit of the first word marks a filled cell, 0 is a cell still waiting; it is written last
				entries.e[at + SURFACE_CACHE_VALUES] = values[0] | 1u;
			}
		]],
	}
end

local surface_cache_pipelines = pipeline_registry.Register{
	Name = "surface_cache",
	Group = "surfaces",
	Create = function()
		return {
			pipeline = build_pipeline(),
			unpin_pipeline = EasyPipelineCompute.New{
				Name = "surface_cache_unpin",
				LocalSize = {x = GROUP, y = 1, z = 1},
				Block = {{"entries", "uint64_t"}},
				Write = function(self, block)
					block.entries = state.entries
					return block
				end,
				Shader = get_common_glsl() .. [[
				void main() {
					SurfaceCacheEntries(compute.entries).e[thread_id.x * SURFACE_CACHE_STRIDE + SURFACE_CACHE_PIN] = 0u;
				}
			]],
			},
		}
	end,
}

local function get_state()
	if state then return state end

	local stride = get_stride()
	local entries = create_buffer(surface_cache.CAPACITY * stride * 4, "surface_cache_entries")
	local used = create_buffer(surface_cache.CAPACITY * 4, "surface_cache_used")
	local requests = {
		create_buffer(16 + surface_cache.MAX_REQUESTS * 16, "surface_cache_requests_a"),
		create_buffer(16 + surface_cache.MAX_REQUESTS * 16, "surface_cache_requests_b"),
	}

	render.ExecuteCommand(function(cmd)
		for _, buffer in ipairs{entries, used, requests[1], requests[2]} do
			cmd:FillBuffer(buffer, 0, buffer.size, 0)
		end
	end)

	local pipelines = surface_cache_pipelines:Create()
	state = {
		buffers = {entries, used, requests[1], requests[2]},
		entries = entries:GetDeviceAddress(),
		used = used:GetDeviceAddress(),
		requests = {requests[1]:GetDeviceAddress(), requests[2]:GetDeviceAddress()},
		pipeline = pipelines.pipeline,
		unpin_pipeline = pipelines.unpin_pipeline,
		dirty_queue = bridge.CreateDirtyQueue(true),
		params = {},
		pending_boxes = {},
		box_buffer = render.CreateBuffer{
			byte_size = MAX_BOXES * 24,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "surface_cache_boxes",
		},
		sweep = 0,
		frame = 1,
	}
	return state
end

local function available()
	return surface_cache.enabled:Get() and render.GetDevice().ray_query_supported
end

-- runs before the gbuffer: fills the cells the last frame asked for and empties the queue this frame's gbuffer writes
function surface_cache.Update(cmd)
	if not available() then return end

	local tlas = scene_rt.GetTLAS(cmd)

	if not tlas then return end

	local s = get_state()
	-- what a cell holds depends on everything static around it, so once the static scene changed and has been still for
	-- a moment, the cells near what changed are marked stale, or all of them when the whole scene or what a channel
	-- depends on changed
	local all, boxes = bridge.ConsumeDirty(s.dirty_queue)

	for _, channel in ipairs(channels) do
		if channel.changed and channel.changed() then all = true end
	end

	if all then
		s.wipe = true
		s.changed = system.GetElapsedTime()
	end

	if boxes[1] then
		for _, box in ipairs(boxes) do
			if #s.pending_boxes >= MAX_BOXES then
				s.wipe = true

				break
			end

			s.pending_boxes[#s.pending_boxes + 1] = box
		end

		s.changed = system.GetElapsedTime()
	end

	local box_count = 0

	if s.changed and system.GetElapsedTime() - s.changed > 0.5 then
		s.changed = nil
		local out = ffi.cast("float *", s.box_buffer:Map())

		if s.wipe then
			out[0], out[1], out[2], out[3], out[4], out[5] = -1e30, -1e30, -1e30, 1e30, 1e30, 1e30
			box_count = 1
		else
			for i, box in ipairs(s.pending_boxes) do
				for k = 1, 6 do
					out[(i - 1) * 6 + k - 1] = box[k]
				end
			end

			box_count = #s.pending_boxes
		end

		s.wipe = false
		table.clear(s.pending_boxes)
	end

	s.frame = s.frame + 1
	local params = s.params
	params.entries, params.used = s.entries, s.used
	params.requests = s.requests[(s.frame - 1) % 2 + 1]
	params.clear = s.requests[s.frame % 2 + 1]
	params.data = instances.GetDataTable():GetAddress()
	params.cell = cell:Get()
	params.frame = s.frame
	params.keep = keep_frames:Get()
	params.sweep = s.sweep
	params.age = surface_cache.hit_age_override
	params.boxes = s.box_buffer:GetDeviceAddress()
	params.box_count = box_count
	s.sweep = (s.sweep + SWEEP) % surface_cache.CAPACITY
	local slot = (
			(
				render.GetCurrentFrame() or
				1
			) - 1
		) % math.max(render.GetSwapchainImageCount() or 1, 1) + 1
	s.pipeline:UpdateDescriptorSet("acceleration_structure_khr", slot, 0, 0, tlas)
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	gpu_timing.BeginScope(cmd, "surface_cache", "lighting")
	s.pipeline:Dispatch(
		cmd,
		math.max(surface_cache.MAX_REQUESTS, SWEEP, box_count > 0 and surface_cache.CAPACITY or 0) / GROUP,
		1,
		1,
		slot
	)
	gpu_timing.EndScope(cmd, "surface_cache")
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
	s.ready = true

	for _, fn in pairs(updaters) do
		fn(cmd, tlas)
	end
end

-- whether cells can be pinned and read: the table exists and has run once
function surface_cache.IsReady()
	return state ~= nil and state.ready and available()
end

-- makes the table without running the fill, for callers that pin cells outside the frames (tests stepping surface
-- conditions without the cache pass)
function surface_cache.Prepare()
	assert(available(), "the surface cache is off or the device has no ray queries")
	get_state().ready = true
end

-- unpins every cell, for whoever keeps the records to start over
function surface_cache.ClearPins(cmd)
	if not state then return end

	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	state.unpin_pipeline:Dispatch(cmd, surface_cache.CAPACITY / GROUP, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "all_commands", memoryBarrier = true}
end

function surface_cache.WriteBlock(block)
	local s = state

	if not (s and s.ready and available()) then
		block.surface_cache_mask = -1
		return block
	end

	block.surface_cache_entries = s.entries
	block.surface_cache_used = s.used
	block.surface_cache_requests = s.requests[s.frame % 2 + 1]
	block.surface_cache_cell = cell:Get()
	block.surface_cache_near = near:Get()
	block.surface_cache_frame = s.frame
	block.surface_cache_mask = surface_cache.CAPACITY - 1
	return block
end

return surface_cache
