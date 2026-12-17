local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "platinum_ingot",
	Kind = "fish",
	Swims = false,
	Model = "models/props_mining/ingot001.mdl",
	HideModel = true,
	Mass = 10,
	BuoyancyDensity = 5000,
	Description = "A platinum ingot. It will\nnot stop chiming.",
	Catch = {
		Bait = {"models/props_2fort/pick001.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(30000),
		Level = 44,
		Experience = 1000,
		Yank = 100,
		Rareness = 15000,
		Sellable = false,
		CashIn = {6000, 17500},
	},
	Components = {
		fishing_fish = {Forward = Vec3()},
		fishing_glint = {
			GlowOffsets = {
				Vec3(0, 0, fishing.Units(2)),
				Vec3(0, 0, fishing.Units(7)),
				Vec3(0, 0, fishing.Units(-7)),
			},
			GlowRadius = fishing.Units(37.5),
			GlowPulse = fishing.Units(5),
			SparkleInterval = 0.5,
			SparkleSize = fishing.Units(6),
			ChimeInterval = 0.5,
		},
	},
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
					Tint = {0.643, 0.643, 0.643, 1},
				},
			},
		},
	},
}
