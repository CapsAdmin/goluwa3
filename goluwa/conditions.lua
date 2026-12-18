local Vec3 = import("goluwa/structs/vec3.lua")
-- the weather where the game is played, for whatever acts on it: the sky writes it where one renders, and a game
-- without one sets it here
return {
	Temperature = 15,
	Rain = 0,
	Snow = 0,
	Wetness = 0,
	SunDirection = Vec3(0.3, 0.6, 0.3):GetNormalized(),
}
