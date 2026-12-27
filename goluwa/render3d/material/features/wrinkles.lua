-- folds in cloth where its vertices say that it is pressed together, see material/wrinkles.lua
return {
	name = "wrinkles",
	category = "Wrinkles",
	params = {
		{name = "WrinkleSlopeTexture", kind = "texture", type = "render_texture"},
		{name = "WrinkleHollowTexture", kind = "texture", type = "render_texture"},
		-- how often they repeat in one repeat of the other textures
		{name = "WrinkleTiling", default = 1.0, requires = "WrinkleSlopeTexture"},
		-- 1 is as steep as cloth gets that is pressed together as much as the vertices say
		{name = "WrinkleDepth", default = 1.0, requires = "WrinkleSlopeTexture"},
		-- how much of what a pose presses together goes into folds, on top of those that the cloth has at rest
		{name = "WrinkleBend", default = 1.0, requires = "WrinkleSlopeTexture"},
		-- how dark it is between them
		{name = "WrinkleShade", default = 1.0, requires = "WrinkleSlopeTexture"},
	},
}
