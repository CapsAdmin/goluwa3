local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "bomb",
	Kind = "fish",
	Model = "models/combine_helicopter/helicopter_bomb01.mdl",
	Outfit = "bomb",
	Rareness = 0.7,
	Description = "A fish that explodes when\ndamaged. It might be useful\nfor dynamite fishing.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_bomb = {}},
}
