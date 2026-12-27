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
		#endif
	]]
end

return wrinkles
