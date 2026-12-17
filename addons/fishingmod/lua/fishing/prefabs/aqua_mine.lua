local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "aqua_mine",
	Kind = "fish",
	Model = "models/roller.mdl",
	Rareness = 0.9,
	Description = "Hunts angry babies and shocks\neverything it touches.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_aqua_mine = {}},
}
