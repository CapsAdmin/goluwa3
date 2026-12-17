local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "tribal_cosmogram",
	Kind = "fish",
	Swims = false,
	Model = "models/props_combine/breenglobe.mdl",
	Mass = 10,
	BuoyancyDensity = fishing.WaterDensity / 1.5,
	Description = "Use it and the world\nturns around you.",
	Catch = {
		Bait = {"models/props_lab/huladoll.mdl"},
		MinDepth = fishing.Units(300),
		MaxDepth = fishing.Units(30000),
		Level = 36,
		Experience = 200,
		Value = 750,
		Yank = 100,
		Rareness = 4000,
	},
	Components = {
		fishing_fish = {Forward = Vec3()},
		usable = {Prompt = "spin"},
		fishing_cosmogram = {},
		fishing_glint = {
			GlowOffsets = {Vec3(0, fishing.Units(3), 0)},
			GlowRadius = fishing.Units(25),
			GlowColor = Color(1, 1, 0, 1),
			SparkleInterval = 0.1,
			SparkleColor = Color(0.6, 0.6, 0, 1),
			SparkleSize = fishing.Units(2),
			SparkleSpread = fishing.Units(20),
		},
	},
}
