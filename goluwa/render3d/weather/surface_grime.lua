local surface_grime = {}
surface_grime.GRIME_COLOR = {0.24, 0.21, 0.17}
surface_grime.DUST_COLOR = {0.56, 0.52, 0.46}

function surface_grime.GetGLSL()
	local g, d = surface_grime.GRIME_COLOR, surface_grime.DUST_COLOR
	return (
		[[
		const vec3 GRIME_COLOR = vec3(%f, %f, %f);
		const vec3 GRIME_DUST_COLOR = vec3(%f, %f, %f);

		float grime_hash(vec3 p) {
			uvec3 v = uvec3(ivec3(p) + 32768) * uvec3(1664525u, 1013904223u, 2654435761u);
			uint h = v.x ^ (v.y * 2246822519u) ^ (v.z * 3266489917u);
			h ^= h >> 15u;
			h *= 2246822519u;
			h ^= h >> 13u;
			return float(h) * (1.0 / 4294967296.0);
		}

		float grime_noise(vec3 p) {
			vec3 i = floor(p);
			vec3 f = fract(p);
			f = f * f * (3.0 - 2.0 * f);
			float a = mix(grime_hash(i), grime_hash(i + vec3(1, 0, 0)), f.x);
			float b = mix(grime_hash(i + vec3(0, 1, 0)), grime_hash(i + vec3(1, 1, 0)), f.x);
			float c = mix(grime_hash(i + vec3(0, 0, 1)), grime_hash(i + vec3(1, 0, 1)), f.x);
			float d = mix(grime_hash(i + vec3(0, 1, 1)), grime_hash(i + vec3(1, 1, 1)), f.x);
			return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
		}

		float grime_fbm(vec3 p) {
			return (grime_noise(p) * 0.65 + grime_noise(p * 2.37 + 5.1) * 0.35);
		}

		// cavity and convexity come baked per vertex (weathering.x, weathering.y); everything else is world space so it
		// follows gravity and never repeats with the texture
		void apply_surface_grime(inout Surface s, vec2 weathering) {
			if (s.grime <= 0.0) return;

			vec3 P = s.world_pos;
			vec3 N = s.geometric_N;
			float hold = mix(0.2, 1.0, clamp(s.porosity_scale, 0.0, 1.0)) * s.grime;
			float cavity = clamp(weathering.x, 0.0, 1.0);
			float edge = clamp(weathering.y, 0.0, 1.0);
			float up = clamp(N.y, 0.0, 1.0);
			float wall = 1.0 - abs(N.y);
			float broad = grime_fbm(P * 0.45);
			float patches = grime_fbm(P * 2.7 + 7.1);
			float runs = grime_fbm(vec3(P.x * 7.0, P.y * 0.35, P.z * 7.0) + 3.3);
			float streaks = wall * smoothstep(0.42, 0.72, runs) * (0.35 + smoothstep(0.25, 0.65, broad));
			float dirt = cavity * (0.7 + 0.8 * patches) + streaks * 1.1 + smoothstep(0.45, 0.85, broad * 0.7 + patches * 0.4) * 0.5;
			dirt = clamp(dirt * hold * (1.0 - edge * 0.8), 0.0, 1.0);
			float dust = clamp(up * up * smoothstep(0.35, 0.7, patches * 0.5 + broad * 0.6) * hold * (1.0 - cavity * 0.5), 0.0, 1.0);
			float wear = edge * smoothstep(0.45, 0.75, grime_noise(P * 14.0)) * s.grime;
			vec3 dirty = mix(s.albedo * GRIME_COLOR * 2.2, GRIME_COLOR, 0.35);
			s.albedo = mix(s.albedo, dirty, dirt * 0.85);
			s.albedo = mix(s.albedo, GRIME_DUST_COLOR * (0.85 + 0.3 * patches), dust * 0.6);
			s.albedo = mix(s.albedo, min(s.albedo * 1.3 + 0.05, vec3(1.0)), wear * 0.5);
			float rough = max(dirt * 0.7, dust * 0.9);
			s.roughness_alpha = mix(s.roughness_alpha, 0.85, rough);
			s.metallic *= 1.0 - max(dirt, dust) * 0.85;
		}
	]]
	):format(g[1], g[2], g[3], d[1], d[2], d[3])
end

return surface_grime
