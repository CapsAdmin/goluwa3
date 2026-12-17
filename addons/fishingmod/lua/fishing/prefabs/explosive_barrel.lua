local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "explosive_barrel",
	Kind = "fish",
	Swims = false,
	Model = "models/props_c17/oildrum001_explosive.mdl",
	Mass = 30,
	BuoyancyDensity = 400,
	Scalable = false,
	Description = "Do not shoot it.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_bomb = {Fuse = 0, FuseSound = ""}},
	Catch = {
		Bait = {
			"models/props_explosive/explosive_butane_can02.mdl",
			"models/props_explosive/explosive_butane_can.mdl",
			"models/weapons/w_c4_planted.mdl",
		},
		MinDepth = fishing.Units(100),
		MaxDepth = fishing.Units(20000),
		Level = 2,
		Experience = 30,
		Value = 30,
		Yank = 2000,
		Rareness = 1000,
	},
}
