local Texture = import("goluwa/render/texture.lua")
local eye_light = import("goluwa/render3d/lighting/eye_light.lua")
return Texture.New{
	width = eye_light.WIDTH,
	height = eye_light.HEIGHT * eye_light.SLICES,
	format = "r32g32b32a32_sfloat",
	buffer = eye_light.Build(),
	mip_map_levels = 1,
	sampler = {
		min_filter = "linear",
		mag_filter = "linear",
		wrap_s = "clamp_to_edge",
		wrap_t = "clamp_to_edge",
	},
}
