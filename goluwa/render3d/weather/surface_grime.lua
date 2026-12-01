local surface_grime = {}
surface_grime.GRIME_COLOR = {0.24, 0.21, 0.17}
surface_grime.DUST_COLOR = {0.56, 0.52, 0.46}

function surface_grime.GetGLSL()
	local g, d = surface_grime.GRIME_COLOR, surface_grime.DUST_COLOR
	return (
		[[
		const vec3 GRIME_COLOR = vec3(%f, %f, %f);
		const vec3 GRIME_DUST_COLOR = vec3(%f, %f, %f);
		const vec3 GRIME_MOULD_COLOR = vec3(0.12, 0.14, 0.1);
		const vec3 GRIME_SOIL_COLOR = vec3(0.56, 0.49, 0.4);
		const vec3 GRIME_MOSS_DARK = vec3(0.045, 0.06, 0.03);
		const vec3 GRIME_MOSS_LIGHT = vec3(0.12, 0.15, 0.06);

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

		// a dusty place leaves a film on open floors (lighter, flatter, rougher; nothing settles where something covers
		// it, which the shelter map sees across objects) and a faint pale band on the sides of everything near the
		// ground, whatever its material; the band's height is above the instance origin, so it follows the object
		void apply_ground_dust(inout Surface s, float amount, float origin_y) {
			if (amount <= 0.0) return;

			vec3 P = s.world_pos;
			float height = P.y - origin_y;
			// floors are up facing surfaces at the base of their object; furniture tops and canopies get wiped or blown clean
			float up = smoothstep(0.6, 0.9, s.geometric_N.y) * (1.0 - smoothstep(0.15, 0.3, height));

			if (up > 0.0) {
				float open = get_precipitation_exposure(P, s.geometric_N);
				float film = up * open * amount * mix(0.35, 0.75, grime_fbm(P * 0.35 + 41.0)) * (0.85 + 0.3 * grime_fbm(P * 4.0));
				float flat_tone = dot(s.albedo, vec3(0.3, 0.59, 0.11));
				s.albedo = mix(s.albedo, mix(vec3(flat_tone), GRIME_DUST_COLOR, 0.6), film);
				s.roughness_alpha = mix(s.roughness_alpha, 0.9, film);
				s.metallic *= 1.0 - film;
			}

			if (height > 0.9 || height < -0.05) return;

			float sides = 1.0 - smoothstep(0.4, 0.85, s.geometric_N.y);
			float top = 0.12 + grime_fbm(P * 0.45) * 0.4 + grime_noise(vec3(P.x * 5.0, 0.0, P.z * 5.0)) * 0.15;
			float rise = clamp(1.0 - height / top, 0.0, 1.0);
			float cover = smoothstep(0.1, 0.55, rise * rise * amount * 1.3 + (grime_fbm(P * 12.0 + 17.0) - 0.5) * 0.45) * sides * amount * 0.45;
			s.albedo = mix(s.albedo, GRIME_SOIL_COLOR * (0.9 + 0.2 * rise), cover);
			s.roughness_alpha = mix(s.roughness_alpha, 0.85, cover);
			s.metallic *= 1.0 - cover;
		}

		// baked per vertex: cavity (x), convexity (y), how close a ledge is above a wall (z) and how much of the sky is
		// blocked (w); everything else is world space so it follows gravity and never repeats with the texture
		// instance.x is the instance's weathering age, instance.y the height of its origin (where a wall meets the ground);
		// texture_cavity is how recessed this point of the texture's relief is (grooves, joints, pits)
		void apply_surface_grime(inout Surface s, vec4 weathering, vec2 instance, float texture_cavity) {
			float age = s.grime * instance.x;

			if (age <= 0.0) return;

			vec3 P = s.world_pos;
			vec3 N = s.geometric_N;
			float hold = mix(0.2, 1.0, clamp(s.porosity_scale, 0.0, 1.0)) * age;
			float cavity = clamp(max(weathering.x, texture_cavity), 0.0, 1.0);
			float edge = clamp(weathering.y, 0.0, 1.0);
			float ledge = clamp(weathering.z, 0.0, 1.0);
			float shelter = clamp(weathering.w, 0.0, 1.0);
			// rain washes what it reaches, so sheltered surfaces keep more dirt
			hold *= mix(0.75, 1.3, shelter);
			float up = clamp(N.y, 0.0, 1.0);
			float wall = 1.0 - abs(N.y);
			float broad = grime_fbm(P * 0.45);
			float patches = grime_fbm(P * 2.7 + 7.1);
			// water off a ledge runs down the wall below it: dark right under the edge, each trail fading out after its
			// own length (ledge is 1 at the edge and falls toward 0 further down)
			float drips = grime_fbm(vec3(P.x * 26.0, P.y * 0.6, P.z * 26.0) + 11.3);
			float reach = mix(0.15, 0.9, grime_noise(vec3(P.x * 9.0, 0.0, P.z * 9.0) + 5.7));
			float trails = wall * smoothstep(1.0 - reach, 1.0, ledge) * smoothstep(0.35, 0.6, drips) * (1.0 - smoothstep(0.6, 0.9, shelter));
			// a broad stained sheet under the same edges, behind the trails
			float sheet = wall * smoothstep(0.3, 1.0, ledge) * smoothstep(0.35, 0.7, broad + grime_fbm(vec3(P.x * 5.0, P.y * 0.8, P.z * 5.0)) * 0.4);
			// water sitting on the top of a ledge leaves a dark line along its outer edge
			float rim = up * edge;
			float dirt = cavity * (0.7 + 0.8 * patches) + trails * 1.5 + sheet * 0.6 + rim * 0.8 + smoothstep(0.45, 0.85, broad * 0.7 + patches * 0.4) * 0.5;
			dirt = clamp(dirt * hold * (1.0 - edge * 0.8), 0.0, 1.0);
			float dust = clamp(up * up * smoothstep(0.35, 0.7, patches * 0.5 + broad * 0.6) * hold * (1.0 - cavity * 0.5) * mix(0.7, 1.2, shelter), 0.0, 1.0);
			float wear = edge * smoothstep(0.45, 0.75, grime_noise(P * 14.0)) * age;
			// paint and render flake off worn edges first, then in scattered patches over walls
			// ragged blotches: a broad field with fine noise eating its border, so pieces break off around each patch
			float flakes = grime_fbm(P * 3.0 + 23.0) + (grime_fbm(P * 28.0 + 3.0) - 0.5) * 0.35;
			float threshold = 0.82 - age * 0.1;
			float chip = s.chipping * clamp(edge * smoothstep(0.42, 0.5, flakes) * age * 1.5 + wall * step(threshold, flakes) * age * 1.5, 0.0, 1.0);
			// the bottom of a wall wicks water from the ground and grows dark damp and mould
			float height = P.y - instance.y;
			float damp = wall * (1.0 - smoothstep(0.1, 0.45 + broad * 0.9, height)) * hold * smoothstep(-0.05, 0.05, height);
			// rain splashes soil and dust onto everything near the ground: thickest at the base, a ragged top at its own
			// height around the object, caught in relief and recesses
			float splash_top = 0.15 + broad * 0.35 + grime_noise(vec3(P.x * 6.0, 0.0, P.z * 6.0)) * 0.2;
			float rise = clamp(1.0 - height / splash_top, 0.0, 1.0) * smoothstep(-0.05, 0.02, height) * smoothstep(-0.6, 0.0, N.y);
			// mud sticks to glaze too, so this follows age and shelter rather than porosity
			float splash_amount = age * mix(0.8, 1.2, shelter) * (0.8 + cavity * 0.6);
			float splash = smoothstep(0.15, 0.45, rise * rise * splash_amount * 1.4 + (grime_fbm(P * 14.0 + 31.0) - 0.5) * 0.5) * splash_amount;
			// moss and algae hold where water stays: down in joints and inside corners, at the foot of walls and on low faces
			// near the ground, more in the shade; a dark green stain spreads around the patches, and both grow with age
			float low = (1.0 - smoothstep(0.05, 0.6, height)) * smoothstep(-0.1, 0.0, height);
			float wet = (cavity * 1.8 + clamp(damp, 0.0, 1.0) * 0.8 + low * (0.15 + wall * 0.45)) * mix(0.7, 1.4, shelter);
			float growth = grime_fbm(P * 1.3 + 61.0) * 0.6 + grime_fbm(P * 9.0 + 13.0) * 0.4;
			float spread = wet * (0.5 + instance.x) * 0.8 + growth * 0.6;
			float moss = s.moss * smoothstep(0.7, 0.95, spread);
			float algae = s.moss * smoothstep(0.5, 0.8, spread) * 0.55;
			vec3 moss_color = mix(GRIME_MOSS_DARK, GRIME_MOSS_LIGHT, grime_noise(P * 45.0) * 0.7 + growth * 0.3);
			vec3 dirty = mix(s.albedo * GRIME_COLOR * 2.2, GRIME_COLOR, 0.35);
			s.albedo = mix(s.albedo, dirty, dirt * 0.85);
			s.albedo = mix(s.albedo, GRIME_DUST_COLOR * (0.85 + 0.3 * patches), dust * 0.6);
			s.albedo = mix(s.albedo, min(s.albedo * 1.3 + 0.05, vec3(1.0)), wear * 0.5);
			s.albedo = mix(s.albedo, s.chip_color * (0.75 + 0.5 * grime_noise(P * 60.0)), chip);
			s.albedo = mix(s.albedo, GRIME_SOIL_COLOR * (0.85 + 0.3 * broad), splash * 0.85);
			s.albedo = mix(s.albedo, mix(s.albedo * 0.55, GRIME_MOULD_COLOR, smoothstep(0.5, 0.8, patches) * 0.6), clamp(damp, 0.0, 1.0) * 0.8);
			s.albedo = mix(s.albedo, s.albedo * vec3(0.5, 0.6, 0.42), algae);
			s.albedo = mix(s.albedo, moss_color, moss);
			float rough = max(max(max(max(dirt * 0.7, dust * 0.9), chip * 0.8), splash * 0.9), moss);
			s.roughness_alpha = mix(s.roughness_alpha, 0.85, rough);
			s.metallic *= 1.0 - max(max(max(max(dirt, dust), chip), splash), max(moss, algae)) * 0.85;
		}
	]]
	):format(g[1], g[2], g[3], d[1], d[2], d[3])
end

return surface_grime
