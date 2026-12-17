local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "hopper_mine",
	Kind = "fish",
	Swims = false,
	Model = "models/props_combine/combine_mine01.mdl",
	Mass = 10,
	Scalable = false,
	Description = "A Combine hopper mine,\nnot armed.",
	Components = {fishing_fish = {Forward = Vec3()}},
	Catch = {
		Bait = {"models/items/combine_rifle_ammo01.mdl"},
		MinDepth = fishing.Units(200),
		MaxDepth = fishing.Units(20000),
		Level = 100,
		Experience = 600,
		Value = 2200,
		Yank = 500,
		Rareness = 12000,
	},
}
