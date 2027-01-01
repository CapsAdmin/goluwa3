-- hair and fur drawn as cards: lit as round fibers that run along the v of the texture (from root to tip) and not as the
-- sheet they are drawn on, after Marschner's model in the closed forms of Karis (Physically Based Hair Shading in
-- Unreal, 2016). Light meets a fiber from all around, so what matters is its angle to the fiber and not which way the card
-- faces. DiffuseTransmission is how much of the light from behind goes through the fibers
return {
	name = "strand",
	rich = true,
	presence = "strand",
	category = "Strand",
	params = {
		{name = "Strand", default = 0.0, getter = "get_strand"},
		-- light that went through many hairs before it comes out, which is what hair that is not black gets its color from
		{
			name = "StrandScatter",
			default = 0.5,
			requires = "Strand",
			getter = "get_strand_scatter",
		},
		-- of the hairs that are drawn one by one (strands/passes.lua), compared to what they were made with
		{name = "StrandThickness", default = 1.0},
	},
	fields = {
		{
			name = "strand",
			kind = "unorm4",
			default = "0.0",
			material = "get_strand()",
			readers = {"lighting", "radiance"},
		},
		{
			name = "strand_scatter",
			sheet = "strand",
			kind = "unorm4",
			default = "0.0",
			material = "get_strand_scatter()",
			readers = {"lighting"},
		},
		-- the direction of the fiber as an angle around the normal
		{
			name = "strand_angle",
			sheet = "strand",
			member = false,
			kind = "unorm8",
			default = "0.0",
			readers = {"lighting", "radiance"},
		},
		-- how far the hair at this place leans out of the card, 0.5 for not at all
		{
			name = "strand_tilt",
			sheet = "strand",
			kind = "unorm4",
			default = "0.5",
			readers = {"lighting"},
		},
	},
	encoders = [[
		// no two hairs lie quite the same way, which is what frays the edges of a band of shine. Gone where a hair is under a pixel wide
		float strand_tilt_at(float2 uv) {
			float tilt = 0.0;

			for (int i = 0; i < 2; i++) {
				float x = uv.x * (i == 0 ? 310.0 : 83.0);
				float2 ends = frac(sin((floor(x) + float2(0.0, 1.0) + float(i) * 57.0) * 12.9898) * 43758.5453) - 0.5;
				tilt += lerp(ends.x, ends.y, smoothstep(0.0, 1.0, frac(x))) * (1.0 - smoothstep(0.4, 1.0, fwidth(x)));
			}

			return saturate(0.5 + 0.6 * tilt);
		}

		void strand_frame(float3 N, out float3 X, out float3 Y) {
			float side = N.z >= 0.0 ? 1.0 : -1.0;
			float a = -1.0 / (side + N.z);
			float b = N.x * N.y * a;
			X = float3(1.0 + side * N.x * N.x * a, side * b, -side * N.x);
			Y = float3(b, side + N.y * N.y * a, -N.y);
		}

		float encode_strand_angle(float3 N, float3 T) {
			float3 X, Y;
			strand_frame(N, X, Y);
			// 255 steps around, as 0 and 1 are the same direction
			return frac(atan2(dot(T, Y), dot(T, X) + 1e-8) / 6.2831853 + 1.0);
		}
	]],
	decoders = [[
		float3 gbuffer_strand_direction(COORD c, float3 N) {
			float side = N.z >= 0.0 ? 1.0 : -1.0;
			float a = -1.0 / (side + N.z);
			float b = N.x * N.y * a;
			float angle = gbuffer_strand_angle(c) * 6.2831853;
			return cos(angle) * float3(1.0 + side * N.x * N.x * a, side * b, -side * N.x) + sin(angle) * float3(b, side + N.y * N.y * a, -N.y);
		}
	]],
	surface_members = [[

		float3 strand_T;
		float strand_back;
		// how much hair lies above this place, as the light that is straight above has to go through it
		float strand_depth;
	]],
	surface_default = [[
		s.strand_T = float3(0.0, 1.0, 0.0);
		s.strand_back = 0.0;
		s.strand_depth = -1.0;
	]],
	gbuffer_write = [[
		set_strand_angle(s.strand > 0.0 ? encode_strand_angle(s.N, s.strand_T) : 0.0);
	]],
	surface_decode = [[
		s.strand_T = float3(0.0, 1.0, 0.0);
		s.strand_depth = -1.0;

		if (s.strand > 0.0) {
			float3 strand_N = gbuffer_normal(uv);
			s.strand_T = normalize(gbuffer_strand_direction(uv, strand_N) + strand_N * (s.strand_tilt - 0.5) * STRAND_TILT);
		}
	]],
	weather = [[
		s.strand *= 1.0 - w.snow;
	]],
	-- the light through a fiber is a lobe of its own and not that of a leaf
	surface_finish = [[
		s.strand_back = 0.0;

		if (s.strand > 0.0) {
			s.strand_back = s.transmission;

			// what is not known is about at the top of the hair. The more light goes on among the hairs the more of them there are
			if (s.strand_depth < 0.0) s.strand_depth = STRAND_TOP * s.strand_scatter;

			s.transmission *= 1.0 - s.strand;
		}
	]],
	lit_from_behind = "s.strand > 0.0",
	gbuffer_lit_from_behind = "gbuffer_strand(c) > 0.0",
	common = [[
		static const float STRAND_TILT = 0.3;
		// how far into hair the light gets, in meters
		static const float STRAND_FADE_DEPTH = 0.01;
		static const float STRAND_TOP = 0.35;

		// the side of a fiber that is seen
		float3 strand_normal(float3 T, float3 V) {
			return normalize(V - T * dot(T, V) + V * 1e-3);
		}

		float strand_gaussian(float width, float x) {
			return exp(-0.5 * x * x / (width * width)) / (2.5066283 * width);
		}

		float strand_fresnel(float cos_theta) {
			return 0.0465 + 0.9535 * pow(saturate(1.0 - cos_theta), 5.0);
		}

		float3 strand_reflectance(float3 T, float3 V, float3 L, float3 color, float roughness, float specular_scale, float back) {
			float VoL = dot(V, L);
			float sin_L = clamp(dot(T, L), -1.0, 1.0);
			float sin_V = clamp(dot(T, V), -1.0, 1.0);
			float cos_D = cos(0.5 * abs(asin(sin_V) - asin(sin_L)));
			float3 across_L = L - sin_L * T;
			float3 across_V = V - sin_V * T;
			float cos_phi = dot(across_L, across_V) / sqrt(dot(across_L, across_L) * dot(across_V, across_V) + 1e-4);
			float cos_half_phi = sqrt(saturate(0.5 + 0.5 * cos_phi));
			float index = 1.19 / cos_D + 0.36 * cos_D;
			float width = max(roughness * roughness, 0.02);
			// the scales of a hair lean toward its tip, which moves what it mirrors toward the root and what comes out again after a turn inside it toward the tip
			const float SHIFT = 0.035;
			float along = sin_L + sin_V;
			// off the surface, the color of the light
			float3 light = float3(strand_gaussian(width, along + 2.0 * SHIFT) * 0.25 * cos_half_phi * strand_fresnel(sqrt(saturate(0.5 + 0.5 * VoL))) * specular_scale);

			// straight through, colored by the hair
			if (back > 0.0) {
				float a = 1.0 / index;
				float h = cos_half_phi * (1.0 + a * (0.6 - 0.8 * cos_phi));
				float f = strand_fresnel(cos_D * sqrt(saturate(1.0 - h * h)));
				float3 through = pow(color, float3(0.5 * sqrt(max(1.0 - h * h * a * a, 0.0)) / cos_D));
				light += strand_gaussian(width * 0.5, along - SHIFT) * exp(-3.65 * cos_phi - 3.98) * (1.0 - f) * (1.0 - f) * through * back;
			}

			// in, off the far side and out again
			float f = strand_fresnel(cos_D * 0.5);
			light += strand_gaussian(width * 2.0, along - 4.0 * SHIFT) * exp(17.0 * cos_phi - 16.78) * (1.0 - f) * (1.0 - f) * f * pow(color, float3(0.8 / cos_D));
			return light;
		}

		// light that comes out of a whole lock, about as from a matte body between the round one of a fiber and the lock's own. What is in shadow got there through more hair, and has more of its color
		float3 strand_scattering(float3 T, float3 V, float3 N, float3 L, float3 color, float shadow) {
			float NoL = 0.5 + 0.5 * dot(normalize(strand_normal(T, V) + N), L);
			float3 tint = pow(color / max(luminance(color), 1e-4), float3(0.5 - 0.5 * shadow));
			return color * tint * NoL * NoL / PI;
		}
	]],
	-- a card is no surface that light stops at. A shadow test that is on or off, moved along the normal of the card, comes
	-- and goes in blobs as a head sways by less than a texel
	direct_shadow = [[

		if (s.strand > 0.5) {
			shadow_N = L;
			shadow_fade_depth = STRAND_FADE_DEPTH;
		}
	]],
	direct_layer = [[
		if (s.strand > 0.0) {
			float3 strand_color = clamp(s.albedo, float3(1e-3), float3(1.0));
			// the rest of the hair and the head are in the way of what comes from behind the lock. The shape of the hair knows that where the light grazes it and the texels of a shadow map are too coarse to
			float strand_NoL = dot(s.N, L);
			radiance *= lerp(1.0, smoothstep(-0.35, 0.25, strand_NoL), s.strand);
			// the lower the light the more hairs it goes through, or all of a side would shine alike
			float strand_through = exp(-s.strand_depth / max((strand_NoL + 0.25) / 1.25, 0.05));
			specular += s.strand * strand_reflectance(s.strand_T, s.V, L, strand_color, s.perceptual_roughness, s.specular, s.strand_back) * strand_through * radiance;
			diffuse += s.strand * s.strand_scatter * strand_scattering(s.strand_T, s.V, s.N, L, strand_color, shadow_factor * strand_through) * sqrt(strand_through) * radiance;
			Fd *= 1.0 - s.strand;
			Fr *= 1.0 - s.strand;
		}
	]],
	-- what a fiber mirrors comes from a cone around it, the middle of which is the side of it that is seen
	reflection = [[

		if (gbuffer_strand(gbuffer_pos) > 0.0) {
			float3 strand_V = normalize(restir_data.camera_position.xyz - world_pos);
			float3 strand_T = gbuffer_strand_direction(gbuffer_pos, N);
			N = normalize(lerp(N, normalize(strand_V - strand_T * dot(strand_T, strand_V) + strand_V * 1e-3), 0.5 * gbuffer_strand(gbuffer_pos)));
		}
	]],
	indirect = [[
		if (s.strand > 0.0) {
			ambient_diffuse *= lerp(1.0, s.strand_scatter, s.strand);
		}
	]],
}
