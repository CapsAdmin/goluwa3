-- how much of the light that would reach a surface is kept from it by what is too small for the shadows, the rays and the screen
-- space occlusion of the scene: creases, pits, what is right below an eyelid. 0 is open and 1 closed. Whatever draws a surface can
-- write it (skin_detail.lua, eye.lua), instead of a darker color, as that would be as dark in any light
return {
	name = "occlusion",
	fields = {
		{
			name = "occlusion",
			kind = "unorm8",
			default = "0.0",
			readers = {"lighting"},
		},
	},
	common = [[
		// what light that comes from everywhere is multiplied with. What bounces around in a pit takes on its color, so a light surface
		// loses less than a dark one and skin gets redder (Jimenez et al. 2016)
		float3 occluded_ambient(float open, float3 albedo) {
			float3 a = 2.0404 * albedo - 0.3324;
			float3 b = -4.7951 * albedo + 0.6417;
			float3 c = 2.7552 * albedo + 0.6903;
			return max(float3(open), ((open * a + b) * open + c) * open);
		}

		// the same for light from one direction, which gets in as long as it comes from about where the surface faces (the
		// micro shadowing of Uncharted 4)
		float occluded_direct(float open, float NoL) {
			return saturate(NoL + 2.0 * open * open - 1.0);
		}
	]],
	weather = [[
		// snow fills it
		s.occlusion *= 1.0 - w.snow;
	]],
}
