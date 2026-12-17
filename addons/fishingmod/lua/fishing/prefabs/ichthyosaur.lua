local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "ichthyosaur",
	Kind = "fish",
	Model = "models/props_wasteland/rockcliff01g.mdl",
	HideModel = true,
	Mass = 2000,
	Scalable = false,
	MaxSpawned = 1,
	Description = "It eats swimmers.\nDo not go in after it.",
	Components = {
		fishing_fish = {Forward = Vec3(0, 0, -1), DeadBuoyancyDensity = 700},
		fishing_ichthyosaur = {},
		health = {Health = 500, MaxHealth = 500},
	},
	Nodes = {
		{
			guid = "body",
			parent = "root",
			properties = {Name = "body"},
			components = {
				transform = {Position = Vec3(0, 0, -fishing.Units(64))},
				visual = {ModelPath = "models/ichthyosaur.mdl"},
				animator = {Sequence = "swim"},
			},
		},
	},
	Catch = {
		Bait = {
			"models/gibs/antlion_gib_large_1.mdl",
			"models/gibs/antlion_gib_large_2.mdl",
			"models/gibs/antlion_gib_large_3.mdl",
			"models/gibs/strider_gib1.mdl",
			"models/gibs/strider_gib2.mdl",
		},
		MinDepth = fishing.Units(700),
		MaxDepth = fishing.Units(20000),
		Level = 52,
		Experience = 1000,
		Value = 1600,
		Yank = 100,
		Rareness = 10000,
	},
}
