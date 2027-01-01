-- folds in cloth where its vertices say that it is pressed together, see material/wrinkles.lua
return {
	name = "wrinkles",
	rich = true,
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
		-- where it is sewn, which is where the texture blend of its vertices is 1 and falls to 0 further away: how steep the
		-- cloth goes down to there, how much of the blend that takes, and how dark it is in there
		{name = "SeamDepth", default = 0.0, requires = "WrinkleSlopeTexture"},
		{name = "SeamWidth", default = 0.1, requires = "WrinkleSlopeTexture"},
		{name = "SeamShade", default = 0.3, requires = "WrinkleSlopeTexture"},
	},
}
