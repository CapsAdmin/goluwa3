local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "tribal_figurines",
	Kind = "fish",
	Model = "models/dav0r/hoverball.mdl",
	Mass = 1,
	BuoyancyDensity = 700,
	Rareness = 0.8,
	Description = "An ancient fish that has the\nability to mimic the\nappearance of all the\nplayer models.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_tribal_figurines = {}},
}
