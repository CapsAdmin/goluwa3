local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "rock",
	Kind = "fish",
	Swims = false,
	Models = {
		"models/props_junk/rock001a.mdl",
		"models/props_debris/concrete_chunk05g.mdl",
		"models/props_debris/concrete_chunk04a.mdl",
		"models/props_combine/breenbust_chunk02.mdl",
		"models/props_combine/breenbust_chunk03.mdl",
		"models/props_combine/breenbust_chunk04.mdl",
		"models/props_combine/breenbust_chunk05.mdl",
		"models/props_combine/breenbust_chunk06.mdl",
	},
	Mass = 5,
	BuoyancyDensity = 2500,
	Scalable = false,
	Description = "A rock. Somebody might\nbuy it.",
	Components = {fishing_fish = {Forward = Vec3()}},
	Catch = {
		Bait = {"models/props_2fort/pick001.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(30000),
		Level = 44,
		Experience = 50,
		Yank = 100,
		Rareness = 2000,
		Sellable = false,
		CashIn = {1, 100},
	},
}
