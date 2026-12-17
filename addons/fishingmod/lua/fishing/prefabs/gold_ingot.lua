local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "gold_ingot",
	Kind = "fish",
	Swims = false,
	Model = "models/props_mining/ingot001.mdl",
	Mass = 10,
	BuoyancyDensity = 5000,
	Description = "A gold ingot. It chimes\nall the time.",
	Catch = {
		Bait = {"models/props_2fort/pick001.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(30000),
		Level = 44,
		Experience = 475,
		Yank = 100,
		Rareness = 8000,
		Sellable = false,
		CashIn = {3000, 6000},
	},
	Components = {
		fishing_fish = {Forward = Vec3()},
		fishing_glint = {
			GlowOffsets = {
				Vec3(0, 0, fishing.Units(2)),
				Vec3(0, 0, fishing.Units(7)),
				Vec3(0, 0, fishing.Units(-7)),
			},
			GlowRadius = fishing.Units(30),
			GlowColor = Color(0.784, 0.784, 0.588, 1),
			SparkleInterval = 1,
			SparkleColor = Color(0.643, 0.643, 0.063, 1),
			SparkleSize = fishing.Units(3),
			ChimeInterval = 1,
		},
	},
}
