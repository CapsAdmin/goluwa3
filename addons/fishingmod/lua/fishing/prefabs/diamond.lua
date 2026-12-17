local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "diamond",
	Kind = "fish",
	Swims = false,
	Model = "models/props_debris/concrete_chunk05g.mdl",
	HideModel = true,
	Mass = 10,
	BuoyancyDensity = 5000,
	Description = "A rough diamond.",
	Catch = {
		Bait = {"models/props_2fort/pick001.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(30000),
		Level = 44,
		Experience = 2500,
		Yank = 100,
		Rareness = 27500,
		Sellable = false,
		CashIn = {32000, 44000},
	},
	Components = {
		fishing_fish = {Forward = Vec3()},
		fishing_glint = {
			GlowRadius = fishing.Units(7.5),
			GlowPulseRate = 1,
			GlowFlicker = false,
		},
	},
	Nodes = {
		{
			guid = "diamond",
			parent = "root",
			properties = {Name = "diamond"},
			components = {
				transform = {},
				visual = {
					ModelPath = "models/props_debris/concrete_chunk05g.mdl",
					MaterialOverridePath = "materials/models/props_vents/borealis_vent001.vmt",
				},
			},
		},
	},
}
