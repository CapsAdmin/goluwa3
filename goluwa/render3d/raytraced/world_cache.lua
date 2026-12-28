local ffi = require("ffi")
local pvars = import("goluwa/cli/pvars.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local commands = import("goluwa/cli/commands.lua")
local quality = import("goluwa/render3d/core/quality.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local world_cache = {}
world_cache.ENTRY_WORDS = 26
world_cache.BUCKET = 8
world_cache.MAX_LEVEL = 20
world_cache.LIST_HEADER_WORDS = 10
pvars.StartGroup("Lighting", "World cache", {store = false, prefix = "world_cache_"})
world_cache.size = pvars.Setup2{
	key = "world_cache_size",
	default = -1,
	integer = true,
	min = -1,
	max = 24,
	help = "the cache holds two to this power cells of 88 bytes each, -1 follows r_quality. cells that nothing has read for a few seconds are freed",
}
world_cache.cell = pvars.Setup2{
	key = "world_cache_cell",
	default = 0.1,
	min = 0.01,
	help = "width in meters of the finest cells, the ones nearer the camera than world_cache_distance. the size doubles with every doubling of the distance past it. smaller keeps finer shadows of bounced light and takes more cells and longer to converge",
}
world_cache.distance = pvars.Setup2{
	key = "world_cache_distance",
	default = 3,
	min = 0.1,
	help = "distance from the camera in meters up to which the cells are world_cache_cell wide",
}
world_cache.budget = pvars.Setup2{
	key = "world_cache_budget",
	default = -1,
	integer = true,
	min = -1,
	help = "cells that take a new sample each frame, -1 follows r_quality. with more cells in use than this each is updated every few frames. a sample costs one bounce ray and up to three shadow rays",
}
world_cache.history = pvars.Setup2{
	key = "world_cache_history",
	default = 48,
	min = 1,
	help = "the most samples a cell averages its bounced light over, more is smoother and follows changes slower",
}
world_cache.direct_history = pvars.Setup2{
	key = "world_cache_direct_history",
	default = 12,
	min = 1,
	help = "the most samples a cell averages its direct light over (the sun, the local lights, the emissive surfaces), which has less noise than the bounced light and should follow a light that moves or switches",
}
world_cache.light_change = pvars.Setup2{
	key = "world_cache_light_change",
	default = true,
	help = "a cell drops most of the light it holds when a lamp, the sun or an emissive surface that lights it changes, and so do the cells that take their bounced light from it. off, every cell follows a change at the pace of its history",
}
world_cache.debug = pvars.Setup2{
	key = "world_cache_debug",
	default = "off",
	enums = {"off", "cells", "direct", "indirect", "steady", "light"},
	help = "replaces the image with the cache as the camera sees it: cells shows each cell in its own colour, direct, indirect and light show what the cells hold, steady the bounced light as translucent surfaces read it",
}
pvars.EndGroup()
local state = {}

function world_cache.GetSizeLog2()
	local size = world_cache.size:Get()

	if size >= 0 then return math.max(size, 10) end

	return quality.Get().world_cache_size
end

function world_cache.GetBudget()
	local budget = world_cache.budget:Get()

	if budget >= 0 then return math.max(budget, 64) end

	return quality.Get().world_cache_budget
end

function world_cache.IsSupported()
	return render.GetDevice().ray_query_supported == true
end

function world_cache.IsActive()
	return world_cache.IsSupported() and render3d.IsPassEnabled("world_cache")
end

function world_cache.GetDebugView()
	if not world_cache.IsActive() then return "off" end

	return world_cache.debug:Get()
end

-- 0 marks a word that was never written
function world_cache.GetFrame()
	return system.GetFrameNumber() % 0x40000000 + 1
end

function world_cache.ResetHistory()
	state.clear = true
end

-- the buffers the passes fill: the cells, and the list of cells that take a sample this frame
function world_cache.GetBuffers()
	local size = world_cache.GetSizeLog2()
	local budget = world_cache.GetBudget()

	if state.size ~= size or state.budget ~= budget then
		if state.cells then
			state.retired = state.retired or {}
			list.insert(state.retired, {buffer = state.cells, frame = render.frame_serial + 8})
			list.insert(state.retired, {buffer = state.list, frame = render.frame_serial + 8})
		end

		state.size = size
		state.budget = budget
		state.count = 2 ^ size
		state.list_capacity = budget * 4
		state.cells = render.CreateBuffer{
			byte_size = state.count * world_cache.ENTRY_WORDS * 4,
			buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst", "transfer_src"},
			memory_property = {"device_local"},
			label = "world_cache_cells",
		}
		state.list = render.CreateBuffer{
			byte_size = (world_cache.LIST_HEADER_WORDS + state.list_capacity) * 4,
			buffer_usage = {"storage_buffer", "indirect_buffer", "transfer_dst", "transfer_src"},
			memory_property = {"device_local"},
			label = "world_cache_list",
		}
		state.address = state.cells:GetDeviceAddress()
		state.clear = true
		state.ready = false
	end

	if state.retired then
		for i = #state.retired, 1, -1 do
			if state.retired[i].frame <= render.frame_serial then
				state.retired[i].buffer:Remove()
				table.remove(state.retired, i)
			end
		end
	end

	return state
end

-- cells that take a sample this frame, and cells read in the last frames: a readback that waits for the gpu, for the console and tests
function world_cache.ReadBackStats()
	local words = ffi.cast(
		"uint32_t*",
		import("goluwa/render3d/scene/store.lua").Download(state.list, world_cache.LIST_HEADER_WORDS * 4)
	)
	return {
		updated = math.min(words[0], state.list_capacity),
		active = math.max(words[4], words[5]),
		near = math.max(words[6], words[7]),
		mid = math.max(words[8], words[9]),
		capacity = state.count,
	}
end

function world_cache.GetBlockLayout()
	return {
		{"world_cache_address", "uint64_t"},
		{"world_cache_origin", "vec4"},
		{"world_cache_mask", "int"},
		{"world_cache_frame", "int"},
		{"world_cache_cell", "float"},
		{"world_cache_history", "float"},
		{"world_cache_direct_history", "float"},
		{"world_cache_light_change", "int"},
	}
end

function world_cache.WriteBlock(block)
	local active = world_cache.IsActive() and state.ready
	block.world_cache_address = active and state.address or 0
	block.world_cache_mask = active and state.count - 1 or 0
	block.world_cache_frame = world_cache.GetFrame()
	local scale = render3d.GetSnappedViewScale()
	local position = render3d.GetCamera():GetPosition()
	block.world_cache_origin[0] = position.x
	block.world_cache_origin[1] = position.y
	block.world_cache_origin[2] = position.z
	block.world_cache_origin[3] = world_cache.distance:Get() * scale
	block.world_cache_cell = world_cache.cell:Get() * scale
	block.world_cache_history = world_cache.history:Get()
	block.world_cache_direct_history = world_cache.direct_history:Get()
	block.world_cache_light_change = world_cache.light_change:Get() and 1 or 0
end

-- a cell is 16 words: its key, the frame it was last read, the frame its point was last written, the depth of its reader (0 read by
-- the screen, 1 by a cell the screen reads, ...), the point and normal it is shaded at, then its direct and bounced light (E / pi)
-- each with the number of samples behind it
function world_cache.GetGLSL()
	return glsl_common.GetHashGLSL() .. [[
		#ifndef WORLD_CACHE_GLSL
		#define WORLD_CACHE_GLSL
		struct WorldCacheWords_t { uint w[]; }; typealias WorldCacheWords = Ptr<WorldCacheWords_t>;
		#define WORLD_CACHE_W(i) WorldCacheWords(gi_data.world_cache_address).w[i]
		#define GI_LIGHT_CHANGE_SETTLE 60
		#define WORLD_CACHE_NONE 0xFFFFFFFFu
		#define WORLD_CACHE_ENTRY ]] .. world_cache.ENTRY_WORDS .. [[u
		#define WORLD_CACHE_BUCKET ]] .. world_cache.BUCKET .. [[u
		#define WORLD_CACHE_MAX_LEVEL ]] .. world_cache.MAX_LEVEL .. [[

		#define WORLD_CACHE_REQUEST_FRAME 1u
		#define WORLD_CACHE_CLAIM_FRAME 2u
		#define WORLD_CACHE_DEPTH 3u
		#define WORLD_CACHE_POINT 4u
		#define WORLD_CACHE_NORMAL 7u
		#define WORLD_CACHE_DIRECT 8u
		#define WORLD_CACHE_INDIRECT 12u
		// the light the lamps and the sun would give the cell's point with nothing in the way: a number with no noise in it, so a step in it is a light that changed
		#define WORLD_CACHE_SIGNAL 16u
		// the frame of the last change of light the cell took part in, its own or one it saw in a cell it reads
		#define WORLD_CACHE_CHANGE_FRAME 17u
		// the bounced light averaged over several times as many samples: what a reader with no denoiser of its own shows as it is
		#define WORLD_CACHE_STEADY 18u
		#define WORLD_CACHE_STEADY_HISTORY 6.0
		// how many more cells the cell's last change is passed on through. each cell further from the change keeps twice the samples of the one before it, as each bounce carries less of it: a change handed on whole from reader to reader crosses the scene, and a lamp that moves in one room keeps every other room forgetting
		#define WORLD_CACHE_CHANGE_REACH 22u
		// the part of the direct light that comes from emissive surfaces, averaged as long as the steady copy: for a reader that lights its hits with the sun and the lamps itself
		#define WORLD_CACHE_EMITTED 23u
		#define WORLD_CACHE_CHANGE_REACH_MAX 5u
		// the frames the cells around a change take to hand it on bounce by bounce
		#define WORLD_CACHE_CHANGE_SETTLE 40u
		#define WORLD_CACHE_REPLACE_AGE 8u
		// a cell this deep is read by cells nothing on screen reads, it makes no new cells
		#define WORLD_CACHE_MAX_DEPTH 3u
		// a reader that only looks: it neither keeps the cell alive nor makes one
		#define WORLD_CACHE_READ_ONLY 0xFFu
		#define WORLD_CACHE_FAR_SIDE 8u
		#define WORLD_CACHE_LOCKED 0xFFFFFFFFu

		bool world_cache_available() {
			return gi_data.world_cache_address != 0ul;
		}

		float world_cache_cell_size(int level) {
			return gi_data.world_cache_cell * float(1 << level);
		}

		int world_cache_level(float3 P, float u) {
			float d = distance(P, gi_data.world_cache_origin.xyz) / gi_data.world_cache_origin.w;
			return clamp(int(floor(log2(max(d, 1.0)) + 0.25 * u)), 0, WORLD_CACHE_MAX_LEVEL);
		}

		// the axis the cell faces, picked by the squared normal: the six cells around a point hold its light the way an ambient cube does
		uint world_cache_face(float3 N, float u) {
			float3 n2 = N * N;
			int axis = u < n2.x ? 0 : u < n2.x + n2.y ? 1 : 2;
			return uint(axis * 2) + (N[axis] < 0.0 ? 1u : 0u);
		}

		// the point is carried half a cell off its surface, so a surface lying on a cell boundary stays in one cell, then moved within its plane by up to half a cell, so the cells blend into each other
		int3 world_cache_cell(float3 P, float3 N, int level, float2 jitter) {
			float size = world_cache_cell_size(level);
			float3 T = normalize(cross(N, abs(N.y) < 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
			return int3(floor((P + N * (0.5 * size) + (T * (jitter.x - 0.5) + cross(N, T) * (jitter.y - 0.5)) * size) / size));
		}

		// tag is the cell's face, plus WORLD_CACHE_FAR_SIDE for the cell of the points that cannot see the first cell's point
		uint world_cache_find(int3 cell, int level, uint tag, bool insert) {
			uint4 h = pcg4d(uint4(uint3(cell), uint(level) * 16u + tag));
			uint mask = uint(gi_data.world_cache_mask);
			uint check = h.y | 1u;
			uint empty = WORLD_CACHE_NONE;
			uint stale = WORLD_CACHE_NONE;
			uint stale_key = 0u;
			uint stale_age = WORLD_CACHE_REPLACE_AGE;
			uint frame = uint(gi_data.world_cache_frame);

			for (uint i = 0u; i < WORLD_CACHE_BUCKET; i++) {
				uint slot = (h.x + i) & mask;
				uint key = WORLD_CACHE_W(slot * WORLD_CACHE_ENTRY);

				if (key == check) return slot;

				if (key == 0u) {
					if (empty == WORLD_CACHE_NONE) empty = slot;

					continue;
				}

				uint age = frame - WORLD_CACHE_W(slot * WORLD_CACHE_ENTRY + WORLD_CACHE_REQUEST_FRAME);

				if (age > stale_age && age < 0x80000000u) {
					stale = slot;
					stale_key = key;
					stale_age = age;
				}
			}

			if (!insert) return WORLD_CACHE_NONE;

			if (empty != WORLD_CACHE_NONE) {
				uint previous = atomic_comp_swap(WORLD_CACHE_W(empty * WORLD_CACHE_ENTRY), 0u, check);
				return previous == 0u || previous == check ? empty : WORLD_CACHE_NONE;
			}

			// a full bucket gives up the cell nothing has read for the longest: the table fills with the cells of places the camera has left, and a new place would get none until they time out
			if (stale == WORLD_CACHE_NONE) return WORLD_CACHE_NONE;

			uint base = stale * WORLD_CACHE_ENTRY;

			if (atomic_comp_swap(WORLD_CACHE_W(base), stale_key, check) != stale_key) return WORLD_CACHE_NONE;

			WORLD_CACHE_W(base + WORLD_CACHE_REQUEST_FRAME) = frame;

			for (uint k = 0u; k < 4u; k++) {
				WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + k) = 0u;
				WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + k) = 0u;
				WORLD_CACHE_W(base + WORLD_CACHE_STEADY + k) = 0u;
			}

			for (uint k = 0u; k < 3u; k++) {
				WORLD_CACHE_W(base + WORLD_CACHE_EMITTED + k) = 0u;
			}

			WORLD_CACHE_W(base + WORLD_CACHE_SIGNAL) = 0u;
			WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_FRAME) = 0u;
			WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_REACH) = 0u;
			WORLD_CACHE_W(base + WORLD_CACHE_CLAIM_FRAME) = 0u;
			return stale;
		}

		uint world_cache_pack_normal(float3 n) {
			float2 e = n.xz / (abs(n.x) + abs(n.y) + abs(n.z));

			if (n.y < 0.0) e = (1.0 - abs(e.yx)) * float2(e.x >= 0.0 ? 1.0 : -1.0, e.y >= 0.0 ? 1.0 : -1.0);

			uint2 q = uint2(clamp(e * 0.5 + 0.5, 0.0, 1.0) * 65535.0 + 0.5);
			return q.x | (q.y << 16u);
		}

		float3 world_cache_unpack_normal(uint packed) {
			float2 e = float2(float(packed & 0xFFFFu), float(packed >> 16u)) / 65535.0 * 2.0 - 1.0;
			float3 n = float3(e.x, 1.0 - abs(e.x) - abs(e.y), e.y);
			float t = max(-n.y, 0.0);
			n.x += n.x >= 0.0 ? -t : t;
			n.z += n.z >= 0.0 ? -t : t;
			return normalize(n);
		}

		static bool world_cache_steady = false;
		// of the cell read last. direct holds it too
		static float3 world_cache_emitted = float3(0.0);

		bool world_cache_read(uint slot, out float3 direct, out float3 indirect) {
			uint base = slot * WORLD_CACHE_ENTRY;
			direct = float3(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_DIRECT)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 1u)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 2u)));
			indirect = float3(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 1u)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_INDIRECT + 2u)));

			world_cache_emitted = float3(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_EMITTED)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_EMITTED + 1u)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_EMITTED + 2u)));

			if (world_cache_steady) indirect = float3(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_STEADY)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 1u)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_STEADY + 2u)));

			return asfloat(WORLD_CACHE_W(base + WORLD_CACHE_DIRECT + 3u)) >= 1.0;
		}

		#endif
	]]
end

-- world_cache_irradiance, for a shader that has the scene's acceleration structure as scene_tlas. mask is the instance mask its rays take
function world_cache.GetLookupGLSL(mask)
	return [[
		#ifndef WORLD_CACHE_LOOKUP_GLSL
		#define WORLD_CACHE_LOOKUP_GLSL
		// the latest change of light among the cells read so far that is still passed on, and how far it has left to go
		static uint world_cache_seen_change = 0u;
		static uint world_cache_seen_reach = 0u;

		bool world_cache_visible(float3 a, float3 b) {
			float3 d = b - a;
			float len = length(d);

			if (len < 1e-5) return true;

			RayQuery<RAY_FLAG_NONE> query;
			query.TraceRayInline(scene_tlas, RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH, ]] .. mask .. [[, ray_desc(a, 0.0, d / len, len));

			while (query.Proceed()) {}

			return query.CommittedStatus() == COMMITTED_NOTHING;
		}

		// the light (E / pi) arriving at a surface point, apart as direct and bounced. shade_point is P lifted off its surface into the air the reader saw it through: where the cell is shaded if this reader's point becomes the cell's. depth is the reader's, WORLD_CACHE_READ_ONLY for one that only looks. false when the cell holds no light yet.
		// a cell is a cube that knows nothing of the walls through it, so only points that see the point it is shaded at share it: the floor on the two sides of a thin wall would otherwise share their light. the points that do not see it share the cell's second one, and a point that sees neither gets no light from the cache
		bool world_cache_irradiance(float3 P, float3 N, float3 shade_point, float4 u, uint depth, out float3 direct, out float3 indirect) {
			direct = float3(0.0);
			indirect = float3(0.0);
			world_cache_emitted = float3(0.0);

			if (!world_cache_available()) return false;

			bool reads_only = depth == WORLD_CACHE_READ_ONLY;

			// a cell or a probe averages what it reads over many rays and frames, so it takes each surface's one cell: the random choice of level, face and place would have it ask for several times as many cells as there are samples to give them
			if (depth > 0u && !reads_only) {
				float3 n2 = N * N;
				u = float4(0.5, 0.5, n2.x >= max(n2.y, n2.z) ? 0.0 : n2.y >= n2.z ? n2.x + 0.5 * n2.y : 0.9999, 0.0);
			}
			int level = world_cache_level(P, u.w);
			uint face = world_cache_face(N, u.z);
			int3 cell = world_cache_cell(P, N, level, u.xy);
			float lift = 0.15 * world_cache_cell_size(level);

			[loop]
			for (uint side = 0u; side < 2u; side++) {
				uint slot = world_cache_find(cell, level, face + side * WORLD_CACHE_FAR_SIDE, !reads_only && depth <= WORLD_CACHE_MAX_DEPTH);

				if (slot == WORLD_CACHE_NONE) return false;

				uint base = slot * WORLD_CACHE_ENTRY;

				uint claim = WORLD_CACHE_W(base + WORLD_CACHE_CLAIM_FRAME);

				// its point is being written
				if (claim == WORLD_CACHE_LOCKED) return false;

				if (claim != 0u) {
					float3 cell_point = float3(asfloat(WORLD_CACHE_W(base + WORLD_CACHE_POINT)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_POINT + 1u)), asfloat(WORLD_CACHE_W(base + WORLD_CACHE_POINT + 2u)));

					if (!world_cache_visible(shade_point + N * lift, cell_point + world_cache_unpack_normal(WORLD_CACHE_W(base + WORLD_CACHE_NORMAL)) * lift)) continue;
				}

				bool found = world_cache_read(slot, direct, indirect);

				// the sun's light was cut and the cell has not been sampled since: what it holds is of the old lighting, and a reader that keeps little history takes all of it
				if (WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_FRAME) < uint(max(gi_data.light_jump_frame, 0))) {
					found = false;
					direct = float3(0.0);
					indirect = float3(0.0);
					world_cache_emitted = float3(0.0);
				}

				if (WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_REACH) > 0u && WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_FRAME) > world_cache_seen_change) {
					world_cache_seen_change = WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_FRAME);
					world_cache_seen_reach = WORLD_CACHE_W(base + WORLD_CACHE_CHANGE_REACH);
				}

				if (!reads_only) {
					uint frame = uint(gi_data.world_cache_frame);

					if (WORLD_CACHE_W(base + WORLD_CACHE_REQUEST_FRAME) != frame) {
						WORLD_CACHE_W(base + WORLD_CACHE_REQUEST_FRAME) = frame;
						WORLD_CACHE_W(base + WORLD_CACHE_DEPTH) = depth;
					} else if (WORLD_CACHE_W(base + WORLD_CACHE_DEPTH) > depth) {
						WORLD_CACHE_W(base + WORLD_CACHE_DEPTH) = depth;
					}

					// the first reader gives the cell its point, and it keeps it while it has a surface under it. a point that follows its readers would hand all the light the cell holds to the other side of a wall the one time a ray slips between two meshes
					if (claim == 0u && atomic_comp_swap(WORLD_CACHE_W(base + WORLD_CACHE_CLAIM_FRAME), 0u, WORLD_CACHE_LOCKED) == 0u) {
						WORLD_CACHE_W(base + WORLD_CACHE_POINT) = asuint(shade_point.x);
						WORLD_CACHE_W(base + WORLD_CACHE_POINT + 1u) = asuint(shade_point.y);
						WORLD_CACHE_W(base + WORLD_CACHE_POINT + 2u) = asuint(shade_point.z);
						WORLD_CACHE_W(base + WORLD_CACHE_NORMAL) = world_cache_pack_normal(N);
						WORLD_CACHE_W(base + WORLD_CACHE_CLAIM_FRAME) = frame;
					}
				}

				return found;
			}

			return false;
		}
		#endif
	]]
end

commands.Add("world_cache_stats", function()
	local stats = world_cache.ReadBackStats()
	logf(
		"world cache: %d cells sampled this frame, %d in use, room for %d\n",
		stats.updated,
		stats.active,
		stats.capacity
	)
end)

return world_cache
