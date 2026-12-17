local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "copper_ingot",
	Kind = "fish",
	Swims = false,
	Model = "models/props_mining/ingot001.mdl",
	HideModel = true,
	Mass = 10,
	BuoyancyDensity = 5000,
	Scalable = false,
	Description = "A copper ingot.",
	Components = {fishing_fish = {Forward = Vec3()}},
	Nodes = {
		{
			guid = "ingot",
			parent = "root",
			properties = {Name = "ingot"},
			components = {
				transform = {},
				visual = {ModelPath = "models/props_mining/ingot001.mdl", Tint = {0.722, 0.451, 0.2, 1}},
			},
		},
	},
	Catch = {
		Bait = {"models/props_2fort/pick001.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(30000),
		Level = 44,
		Experience = 125,
		Yank = 100,
		Rareness = 3750,
		Sellable = false,
		CashIn = {500, 1000},
	},
}
