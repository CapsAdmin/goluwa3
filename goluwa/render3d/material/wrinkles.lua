-- the shader side of features/wrinkles.lua. The vertex color of the cloth says how much it is pressed together, as a share
-- of its length, along u, between u and v, along v and between v and -u. The map has folds across each of these in a
-- channel (textures.lua, wrinkle_slope and wrinkle_hollow), so any mix of them can be shown and no map is made for a
-- garment or a pose
local wrinkles = {}

function wrinkles.GetGLSL()
	return [[
		#if SURFACE_PARAMS_WRINKLES
		void apply_wrinkles(inout Surface s, float2 uv, float3x3 tbn, float4 pressed) {
			if (aux_model.WrinkleSlopeTexture == -1 || aux_model.WrinkleHollowTexture == -1) return;

			float2 at = uv * factor_model.WrinkleTiling;
			float2 dx = ddx(at);
			float2 dy = ddy(at);
			pressed = max(pressed, float4(0.0));
			float most = max(max(pressed.x, pressed.y), max(pressed.z, pressed.w));

			if (most <= 0.0) return;

			// a sine that is e longer than what it covers is 2 * sqrt(e) steep. What is pressed one way is also pressed half
			// as much between that and the other way, so divided by the root of the most it has fewer folds there. A
			// little more than that lets them begin slowly, the root alone goes straight up from nothing
			float4 amount = pressed / sqrt(most + 0.025);
			float4 slope = (TEXTURE(aux_model.WrinkleSlopeTexture).SampleGrad(at, dx, dy) - 0.5) * 4.0 * amount * 2.0 * factor_model.WrinkleDepth;
			float2 bump = float2(slope.x + (slope.y - slope.w) * 0.70710678, slope.z + (slope.y + slope.w) * 0.70710678);
			// where folds cross they are not steeper than one of them can be, and their far side is not in its own shadow
			bump /= sqrt(1.0 + 1.5 * dot(bump, bump));
			s.N = normalize(s.N - tbn[0] * bump.x - tbn[1] * bump.y);
			// little light gets in beside them
			float4 lower = TEXTURE(aux_model.WrinkleHollowTexture).SampleGrad(at, dx, dy);
			float hollow = 1.0 - exp(-dot(amount, lower) * 1.8 * factor_model.WrinkleShade);
			s.albedo *= 1.0 - hollow * 0.7;
			s.specular *= 1.0 - hollow;
		}

		// the cloth on both sides of a seam is a little round and goes down into it. blend is 1 at the seam
		void apply_seams(inout Surface s, float2 uv, float blend) {
			if (factor_model.SeamDepth <= 0.0 || aux_model.WrinkleHollowTexture == -1) return;

			// all of these before it is only done for some of the pixels
			float3 across = ddx(s.world_pos), down = ddy(s.world_pos);
			float2 rise = float2(ddx(blend), ddy(blend));
			float2 at = uv * 1.7, dx = ddx(at), dy = ddy(at);
			float width = factor_model.SeamWidth;
			float away = 1.0 - blend;
			float pixel = abs(rise.x) + abs(rise.y);
			// which way the blend rises over the surface, as in "surface gradient based bump mapping" by Mikkelsen
			float3 to_seam = cross(down, s.geometric_N) * rise.x + cross(s.geometric_N, across) * rise.y;
			to_seam *= sign(dot(across, cross(down, s.geometric_N)));
			float length_squared = dot(to_seam, to_seam);

			if (away > width * 6.0 || length_squared <= 0.0) return;

			to_seam /= sqrt(length_squared);
			// the thread holds it more in some places
			float held = 0.75 + 0.5 * dot(TEXTURE(aux_model.WrinkleHollowTexture).SampleGrad(at, dx, dy), float4(0.25));
			// far away it is less than a pixel
			float seen = saturate(width * 2.0 / max(pixel, 1e-6));
			// at the line itself both sides meet
			float slope = exp(-away / width) * saturate(away / max(pixel, 1e-6) + 0.25);
			s.N = normalize(s.N + to_seam * slope * held * seen * factor_model.SeamDepth);
			float hollow = exp(-away / (width * 0.45)) * held * seen * factor_model.SeamShade;
			s.albedo *= 1.0 - saturate(hollow);
			s.specular *= 1.0 - saturate(hollow);
		}
		#endif
	]]
end

return wrinkles
