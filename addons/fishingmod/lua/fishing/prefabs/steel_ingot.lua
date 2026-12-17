local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "steel_ingot",
	Kind = "fish",
	Swims = false,
	Model = "models/props_mining/ingot001.mdl",
	HideModel = true,
	Mass = 10,
	BuoyancyDensity = 5000,
	Scalable = false,
	Description = "A steel ingot.",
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
					MaterialOverridePath = "materials/models/shiny.vmt",
					Tint = {0.392, 0.392, 0.392, 1},
				},
			},
		},
	},
	Catch = {
		Bait = {"models/props_2fort/pick001.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(30000),
		Level = 44,
		Experience = 175,
		Yank = 100,
		Rareness = 4750,
		Sellable = false,
		CashIn = {1000, 1500},
	},
}
