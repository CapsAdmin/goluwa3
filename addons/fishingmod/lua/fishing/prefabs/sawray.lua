local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "sawray",
	Kind = "fish",
	Model = "models/props_junk/sawblade001a.mdl",
	Mass = 60,
	BuoyancyDensity = 7800,
	Description = "Glides along the bottom and\nsaws through melons.",
	Catch = {
		Bait = {
			"models/props_junk/watermelon01.mdl",
			"models/props_junk/watermelon01_chunk01a.mdl",
			"models/props_junk/watermelon01_chunk01b.mdl",
			"models/props_junk/watermelon01_chunk01c.mdl",
		},
		MinDepth = fishing.Units(640),
		MaxDepth = fishing.Units(20000),
		Level = 8,
		Experience = 60,
		Value = 300,
		Yank = 0,
		Rareness = 3500,
	},
	Components = {
		fishing_fish = {Forward = Vec3(), DeadBuoyancyDensity = 500},
		fishing_sawray = {},
	},
}
