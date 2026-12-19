local pvars = import("goluwa/cli/pvars.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local air_cache = {}
air_cache.LEVELS = 5
air_cache.SIZE = 32
air_cache.CELL_WORDS = 20
air_cache.CELLS = air_cache.LEVELS * air_cache.SIZE ^ 3
pvars.StartGroup("Lighting", "Air cache", {store = false, prefix = "air_cache_"})
air_cache.cell = pvars.Setup2{
	key = "air_cache_cell",
	default = 0.5,
	help = "meters a side of the finest cells, which reach 16 cells from the camera; each further level doubles both",
	callback = function(value)
		assert(value > 0, "air_cache_cell must be more than 0")
	end,
}
air_cache.history = pvars.Setup2{
	key = "air_cache_history",
	default = 32,
	help = "samples a cell keeps: more is smoother and follows a change of light later",
	callback = function(value)
		assert(value >= 1, "air_cache_history must be at least 1")
	end,
}
air_cache.rays = pvars.Setup2{
	key = "air_cache_rays",
	default = 4,
	integer = true,
	help = "rays a cell traces each time it takes a sample: every frame while something reads it, otherwise once in 8 frames (16 in the two coarsest levels)",
	callback = function(value)
		assert(value >= 1, "air_cache_rays must be at least 1")
	end,
}
pvars.EndGroup()
local state = {bases = {}, prev_bases = {}}

function air_cache.IsActive()
	return render.GetDevice().ray_query_supported == true and render3d.IsPassEnabled("world_cache")
end

function air_cache.ResetHistory()
	state.clear = true
end

function air_cache.GetState()
	if not state.cells then
		state.cells = render.CreateBuffer{
			byte_size = air_cache.CELLS * air_cache.CELL_WORDS * 4,
			buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
			memory_property = {"device_local"},
			label = "air_cache_cells",
		}
		state.address = state.cells:GetDeviceAddress()
		state.clear = true
		state.ready = false
	end

	return state
end

-- once a frame, before any block is written: where each level's cells lie, snapped to its cells, and where they lay last frame
function air_cache.Update()
	local frame = system.GetFrameNumber()

	if state.frame == frame then return end

	state.frame = frame
	local position = render3d.GetCamera():GetPosition()
	local cell = air_cache.cell:Get() * render3d.GetSnappedViewScale()

	for level = 1, air_cache.LEVELS do
		local size = cell * 2 ^ (level - 1)
		local base = state.bases[level]
		state.prev_bases[level] = base or false
		state.bases[level] = {
			math.floor(position.x / size + 0.5) - air_cache.SIZE / 2,
			math.floor(position.y / size + 0.5) - air_cache.SIZE / 2,
			math.floor(position.z / size + 0.5) - air_cache.SIZE / 2,
		}
	end

	if state.cell ~= cell then
		state.cell = cell
		state.clear = true
	end
end

function air_cache.GetBlockLayout()
	return {
		{"air_cache_address", "uint64_t"},
		{"air_cache_base", "vec4", air_cache.LEVELS},
		{"air_cache_prev_base", "vec4", air_cache.LEVELS},
		{"air_cache_cell", "float"},
		{"air_cache_history", "float"},
		{"air_cache_rays", "int"},
	}
end

function air_cache.WriteBlock(block)
	local active = air_cache.IsActive()

	if active then
		air_cache.GetState()
		air_cache.Update()
	end

	block.air_cache_address = active and state.ready and state.address or 0
	block.air_cache_cell = state.cell or 1
	block.air_cache_history = air_cache.history:Get()
	block.air_cache_rays = air_cache.rays:Get()

	for level = 1, air_cache.LEVELS do
		local base = state.bases[level]
		local prev = state.prev_bases[level]

		for i = 1, 3 do
			block.air_cache_base[level - 1][i - 1] = base and base[i] or 0
			block.air_cache_prev_base[level - 1][i - 1] = prev and prev[i] or 0
		end

		-- 0: the level had no cells last frame
		block.air_cache_prev_base[level - 1][3] = prev and 1 or 0
	end
end

-- after the air grid's glsl, in a shader with the gi_data block
function air_cache.GetGLSL()
	return [[
		#ifndef AIR_CACHE_GLSL
		#define AIR_CACHE_GLSL
		struct AirCacheWords_t { float w[]; }; typealias AirCacheWords = Ptr<AirCacheWords_t>;
		#define AIR_CACHE_W(i) AirCacheWords(gi_data.air_cache_address).w[i]
		#define AIR_CACHE_LEVELS ]] .. air_cache.LEVELS .. [[

		#define AIR_CACHE_SIZE ]] .. air_cache.SIZE .. [[

		#define AIR_CACHE_CELL ]] .. air_cache.CELL_WORDS .. [[u
		// words of a cell: the mean radiance arriving from surfaces (rays that reach the sky count as none), how open the sky is to a face that looks up, the mean radiance arriving from the sky (rays that meet a surface count as none), and the samples kept: 0 for a cell with none yet or inside a surface
		#define AIR_CACHE_SURFACES 0u
		#define AIR_CACHE_SKY_VISIBILITY 3u
		#define AIR_CACHE_SKY 4u
		#define AIR_CACHE_SAMPLES 7u
		// the frame something last read the cell, in its low 16 bits: the cells that are read take samples every frame
		#define AIR_CACHE_REQUEST 8u
		// where the light comes from: the mean of the rays' directions times their luminance
		#define AIR_CACHE_TOWARD 9u
		#define AIR_CACHE_SEEN_CHANGE 12u
		#define AIR_CACHE_CHANGE_FRAME 13u
		// the mean radiance arriving that the surfaces' part leaves out, for what the fog hands on to the surfaces: the emitters' own light where the fog samples them itself, and the light the fog around scattered here
		#define AIR_CACHE_UNSEEN 14u

		bool air_cache_available() {
			return gi_data.air_cache_address != 0ul;
		}

		float air_cache_cell_size(int level) {
			return gi_data.air_cache_cell * float(1 << level);
		}

		uint air_cache_word(int level, int3 c) {
			int3 w = c & (AIR_CACHE_SIZE - 1);
			return uint((level * AIR_CACHE_SIZE + w.z) * AIR_CACHE_SIZE * AIR_CACHE_SIZE + w.y * AIR_CACHE_SIZE + w.x) * AIR_CACHE_CELL;
		}

		#endif
	]]
end

-- inside gi.GetCommonGLSL, which has the visibility test the lookup puts its cells through
function air_cache.GetSampleGLSL()
	return [[
		// the light arriving at a point in the air from all around, as mean radiance: from the cells around it in the finest level that has any it can reach through air. false where there is none
		bool air_cache_sample(float3 P, out float3 surfaces, out float3 sky, out float sky_visibility, out float3 toward) {
			toward = float3(0.0);
			surfaces = float3(0.0);
			sky = float3(0.0);
			sky_visibility = 0.0;

			if (!air_cache_available()) return false;

			int sky_distance = air_grid_available() ? air_grid_sky_distance(0, P) : -1;
			air_grid_start grid_start = air_grid_start(-1, 0, 0.0);

			for (int level = 0; level < AIR_CACHE_LEVELS; level++) {
				float size = air_cache_cell_size(level);
				float3 g = P / size - 0.5;
				int3 low = int3(floor(g));
				float3 f = g - float3(low);
				int3 base = int3(gi_data.air_cache_base[level].xyz);

				if (any((low < base)) || any((low + 1 >= base + AIR_CACHE_SIZE))) continue;

				float total = 0.0;

				for (int i = 0; i < 8; i++) {
					int3 corner = int3(i & 1, (i >> 1) & 1, i >> 2);
					float3 w3 = lerp(1.0 - f, f, float3(corner));
					float w = w3.x * w3.y * w3.z;

					if (!(w > 0.0)) continue;

					uint word = air_cache_word(level, low + corner);

					if (!(AIR_CACHE_W(word + AIR_CACHE_SAMPLES) > 0.0)) continue;

					float3 centre = (float3(low + corner) + 0.5) * size;

					if (air_grid_available()) {
						if (air_grid_unreachable_from(P, sky_distance, centre)) continue;

						// a cell behind a wall is not this point's air: the air grid's march says so where it covers both, a ray where it does not
						float fraction = air_grid_segment_from(P, float3(0.0), centre, gi_data.air_grid_probe_visibility != 0, grid_start);

						if (fraction < 0.0 ? gi_hidden(P, centre) : fraction <= 1.0) continue;
					}

					float now = float(gi_data.frame & 0xFFFF);

					if (AIR_CACHE_W(word + AIR_CACHE_REQUEST) != now) AIR_CACHE_W(word + AIR_CACHE_REQUEST) = now;

					// not sampled since the sun's light was cut
					if (AIR_CACHE_W(word + AIR_CACHE_CHANGE_FRAME) < float(gi_data.light_jump_frame)) continue;

					surfaces += w * float3(AIR_CACHE_W(word), AIR_CACHE_W(word + 1u), AIR_CACHE_W(word + 2u));
					sky += w * float3(AIR_CACHE_W(word + AIR_CACHE_SKY), AIR_CACHE_W(word + AIR_CACHE_SKY + 1u), AIR_CACHE_W(word + AIR_CACHE_SKY + 2u));
					sky_visibility += w * AIR_CACHE_W(word + AIR_CACHE_SKY_VISIBILITY);
					toward += w * float3(AIR_CACHE_W(word + AIR_CACHE_TOWARD), AIR_CACHE_W(word + AIR_CACHE_TOWARD + 1u), AIR_CACHE_W(word + AIR_CACHE_TOWARD + 2u));
					total += w;
				}

				if (total > 0.05) {
					surfaces /= total;
					sky /= total;
					sky_visibility /= total;
					toward /= total;
					return true;
				}

				surfaces = float3(0.0);
				sky = float3(0.0);
				sky_visibility = 0.0;
				toward = float3(0.0);
			}

			return false;
		}

		// all the local light arriving at a point in the air, as mean radiance: the nearest cell of the finest level that has one, with no visibility test. for the fog along a gi ray, which is too many lookups for the test
		float3 air_cache_fluence(float3 P) {
			if (!air_cache_available()) return float3(0.0);

			for (int level = 0; level < AIR_CACHE_LEVELS; level++) {
				int3 cell = int3(floor(P / air_cache_cell_size(level)));
				int3 base = int3(gi_data.air_cache_base[level].xyz);

				if (any((cell < base)) || any((cell >= base + AIR_CACHE_SIZE))) continue;

				uint word = air_cache_word(level, cell);

				if (!(AIR_CACHE_W(word + AIR_CACHE_SAMPLES) > 0.0)) continue;

				if (AIR_CACHE_W(word + AIR_CACHE_CHANGE_FRAME) < float(gi_data.light_jump_frame)) return float3(0.0);

				return float3(AIR_CACHE_W(word), AIR_CACHE_W(word + 1u), AIR_CACHE_W(word + 2u)) + float3(AIR_CACHE_W(word + AIR_CACHE_UNSEEN), AIR_CACHE_W(word + AIR_CACHE_UNSEEN + 1u), AIR_CACHE_W(word + AIR_CACHE_UNSEEN + 2u));
			}

			return float3(0.0);
		}

		// whether the cells reach P at all
		bool air_cache_covers(float3 P) {
			if (!air_cache_available()) return false;

			float3 g = P / air_cache_cell_size(AIR_CACHE_LEVELS - 1) - 0.5 - gi_data.air_cache_base[AIR_CACHE_LEVELS - 1].xyz;
			return all((g >= float3(0.0))) && all((g < float3(AIR_CACHE_SIZE - 1)));
		}

		// the light a face looking along N takes from the air around P, over pi, and how open the sky is: the light taken as even with as much more from where it comes from as a first order fit gives
		bool air_cache_irradiance(float3 P, float3 N, out float4 irradiance) {
			float3 surfaces;
			float3 sky;
			float3 toward;
			float sky_visibility;
			irradiance = float4(0.0);

			if (!air_cache_sample(P, surfaces, sky, sky_visibility, toward)) return false;

			float3 light = surfaces + sky;
			float grey = dot(light, float3(0.2126, 0.7152, 0.0722));
			irradiance = float4(grey > 0.0 ? light * max(1.0 + 2.0 * dot(N, toward) / grey, 0.0) : light, sky_visibility);
			return true;
		}
	]]
end

return air_cache
