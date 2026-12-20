-- The shader side of the surf patch, for whoever draws the water or lights the sand: functions that turn a world position
-- into what the simulation says there, through the textures nearshore_export.lua keeps and the block fields that
-- nearshore_world.lua writes. $B stands for the block's name
local planet = import("goluwa/planet.lua")
local nearshore = import("goluwa/render3d/water/nearshore.lua")
local shading = {}
-- where the patch is and how much it speaks for a spot, the start of both shaders below
local PATCH_GLSL = [[
	// along the shore and towards it, from the patch's corner
	float2 nearshore_local(float2 world_xz) {
		float2 rel = world_xz - $B.near_rect.xy;
		float2 axis = $B.near_axis.xy;
		return float2(dot(rel, axis), dot(rel, float2(-axis.y, axis.x)));
	}

	float2 nearshore_uv(float2 world_xz) {
		return nearshore_local(world_xz) / $B.near_rect.z;
	}

	// how much a patch in a place speaks for the water here: it takes over from the open sea across the seaward edge and
	// gives back to the older surf model across the sides
	float nearshore_window(float2 m, float2 world_xz) {
		float size = $B.near_rect.z;

		if (any((m <= float2(0.0))) || any((m >= float2(size)))) return 0.0;

		// a wide fade with round corners, its line wandering so that no straight edge shows
		float2 inside = max(float2(min(m.x, size - m.x) / 48.0, (m.y - 1.0) / 40.0), float2(0.0));
		inside *= 1.0 + 0.3 * sin(world_xz.x * 0.13 + 2.0 * sin(world_xz.y * 0.071)) * sin(world_xz.y * 0.11 + 2.0 * sin(world_xz.x * 0.053));
		float short_of = length(max(1.0 - inside, float2(0.0)));
		return (1.0 - smoothstep(0.0, 1.0, short_of)) * smoothstep(0.0, 4.0, size - m.y);
	}

	float nearshore_weight(float2 world_xz) {
		if ($B.near_surface_tex < 0) return 0.0;

		float weight = nearshore_window(nearshore_local(world_xz), world_xz);

		if ($B.near_mix > 0.0 && weight > 0.0) {
			float2 rel = world_xz - $B.near_other.xy;
			float2 axis = $B.near_other.zw;
			float there = nearshore_window(float2(dot(rel, axis), dot(rel, float2(-axis.y, axis.x))), world_xz);
			weight = lerp(weight, min(weight, there), $B.near_mix);
		}

		return weight * $B.near_axis.w;
	}

	// a finer patch lies inside the patch, near the camera. How much it speaks for the water here instead, with where
	// that is in its textures: nothing near its edge, where its water is only what the patch around it tells it
	float nearshore_fine(float2 world_xz, out float2 uv) {
		uv = float2(0.0);

		if ($B.fine_surface_tex < 0) return 0.0;

		float2 rel = world_xz - $B.fine_rect.xy;
		float2 axis = $B.near_axis.xy;
		float2 m = float2(dot(rel, axis), dot(rel, float2(-axis.y, axis.x)));
		float size = $B.fine_rect.z;
		uv = m / size;
		return smoothstep(1.5, $B.fine_rect.w, min(min(m.x, m.y), min(size - m.x, size - m.y)));
	}

	// one of the patch's textures at a place, from the finer patch where that speaks
	float4 nearshore_sample(int coarse, int fine, float2 world_xz) {
		float2 uv;
		float share = nearshore_fine(world_xz, uv);

		if (share >= 1.0) return TEXTURE(fine).SampleLevel(uv, 0.0);

		float4 value = TEXTURE(coarse).SampleLevel(nearshore_uv(world_xz), 0.0);

		if (share > 0.0) value = lerp(value, TEXTURE(fine).SampleLevel(uv, 0.0), share);

		return value;
	}

	// foam cover, wetness of the sand, churned foam, the trace water leaves
	float4 nearshore_ground(float2 world_xz) {
		return nearshore_sample($B.near_foam_tex, $B.fine_foam_tex, world_xz);
	}

	// height above sea level, slope along world x and z, depth
	float4 nearshore_surface(float2 world_xz) {
		float4 surface = nearshore_sample($B.near_surface_tex, $B.fine_surface_tex, world_xz);
		float2 axis = $B.near_axis.xy;
		return float4(surface.x, axis * surface.y + float2(-axis.y, axis.x) * surface.z, surface.w);
	}
]]

-- for the water pass
function shading.GetGLSL(block_name)
	return (
		PATCH_GLSL .. [[
		// how hard the face of a bore is turning over here, see bore_face.lua
		float nearshore_rolling(float2 world_xz) {
			if ($B.near_face_tex < 0) return 0.0;

			return nearshore_sample($B.near_face_tex, $B.fine_face_tex, world_xz).x;
		}

		// the same with how fast the front runs, m/s
		float2 nearshore_roller(float2 world_xz) {
			if ($B.near_face_tex < 0) return float2(0.0);

			return nearshore_sample($B.near_face_tex, $B.fine_face_tex, world_xz).xy;
		}

		// the white water the flow carries with it, made where waves break and slow to go
		float nearshore_churned(float2 world_xz) {
			return nearshore_ground(world_xz).b;
		}

		// where the water that is here now was when each layer of its travel started, for drawing things that ride on it
		void nearshore_drift(float2 world_xz, out float2 first, out float2 second) {
			float4 travel = nearshore_sample($B.near_drift_tex, $B.fine_drift_tex, world_xz);
			float2 axis = $B.near_axis.xy;
			float2 side = float2(-axis.y, axis.x);
			first = world_xz - axis * travel.x - side * travel.y;
			second = world_xz - axis * travel.z - side * travel.w;
		}

		float nearshore_foam(float2 world_xz, float footprint) {
			float soften = max(footprint * 0.5, 0.04);
			return 0.4 * nearshore_ground(world_xz).r + 0.15 * (
				nearshore_ground(world_xz + float2(soften, 0.0)).r + nearshore_ground(world_xz - float2(soften, 0.0)).r +
				nearshore_ground(world_xz + float2(0.0, soften)).r + nearshore_ground(world_xz - float2(0.0, soften)).r
			);
		}
	]]
	):gsub("%$B", block_name)
end

-- for the g-buffer: the sand (and whatever else stands there) is wetted as a material, before it is lit. To follow
-- surface_weather.GetGLSL
function shading.GetSurfaceGLSL(block_name)
	return (
		planet.GLSL .. PATCH_GLSL .. nearshore.DRY_GLSL .. [[
		float nearshore_noise(float2 p) {
			int2 i = int2(floor(p));
			float2 f = p - floor(p);
			f = f * f * (3.0 - 2.0 * f);
			uint2 a = uint2(i + 32768) * uint2(1597334677u, 3812015801u);
			uint2 b = uint2(i + 32769) * uint2(1597334677u, 3812015801u);
			float4 corners = float4(uint4(a.x ^ a.y, b.x ^ a.y, a.x ^ b.y, b.x ^ b.y) * 2246822519u >> 8u) / 16777215.0;
			return lerp(lerp(corners.x, corners.y, f.x), lerp(corners.z, corners.w, f.x), f.y);
		}

		// soaked sand is dark, sand the water has just left is covered by a film that mirrors the sky until it drains, and a
		// faint damp stays as far up as the waves of the last minutes reached
		void apply_beach_wetness(inout Surface s, inout SurfaceWeather w) {
			float2 xz = s.world_pos.xz;
			float near = nearshore_weight(xz);

			if (near <= 0.0) return;

			float4 water = nearshore_surface(xz);
			// only what the water can have reached
			near *= 1.0 - smoothstep(0.15, 0.4, s.world_pos.y + planet_drop(xz) - $B.near_axis.z - water.x - (NEARSHORE_DRY_DROP - 0.06));

			if (near <= 0.0) return;

			// an edge that wanders down to the size of a few grains
			float2 wander = float2(nearshore_noise(xz / 0.6), nearshore_noise(xz / 0.6 + 41.0)) - 0.5;
			wander += (float2(nearshore_noise(xz / 0.17 + 13.0), nearshore_noise(xz / 0.17 + 29.0)) - 0.5) * 0.35;
			float4 ground = nearshore_ground(xz + wander * 0.45);
			float wet = ground.g + (nearshore_noise(xz / 0.07) - 0.5) * 0.11 * saturate(ground.g * 4.0) * saturate((1.0 - ground.g) * 4.0);
			float under = smoothstep(0.004, 0.02, water.w);
			float dark = max(max(smoothstep(0.08, 0.7, wet), ground.a * 0.3), under) * near;

			if (dark > w.wet) {
				float darkest = lerp(1.0, 0.38, w.porosity);
				s.albedo *= lerp(1.0, darkest, dark) / lerp(1.0, darkest, w.wet);
				w.wet = dark;
			}

			float sheen = smoothstep(0.5, 0.95, wet) * (1.0 - under) * near;

			if (sheen > 0.0) {
				// the film fills the grain
				s.N = normalize(lerp(s.N, s.geometric_N, sheen * 0.8));
				// kept under half: a film stronger than that has its reflections traced, which shows stripes across the flat sand
				add_surface_film(w, sheen * 0.49, 0.01);
			}
		}
	]]
	):gsub("%$B", block_name)
end

return shading
