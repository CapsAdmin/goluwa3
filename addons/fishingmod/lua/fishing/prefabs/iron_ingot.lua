local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "iron_ingot",
	Kind = "fish",
	Swims = false,
	Model = "models/props_mining/ingot001.mdl",
	HideModel = true,
	Mass = 10,
	BuoyancyDensity = 5000,
	Scalable = false,
	Description = "An iron ingot.",
	Components = {fishing_fish = {Forward = Vec3()}},
	Nodes = {
		{
			guid = "ingot",
			parent = "root",
			properties = {Name = "ingot"},
			components = {
				transform = {},
				visual = {
					ModelPath = "models/props_mining/ingot001.mdl",
					MaterialOverridePath = "materials/models/props_combine/metal_combinebridge001.vmt",
				},
			},
		},
	},
	Catch = {
		Bait = {"models/props_2fort/pick001.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(30000),
		Level = 44,
		Experience = 150,
		Yank = 100,
		Rareness = 4250,
		Sellable = false,
		CashIn = {750, 1250},
	},
}
