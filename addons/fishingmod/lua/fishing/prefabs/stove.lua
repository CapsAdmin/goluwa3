local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "stove",
	Kind = "fish",
	Swims = false,
	Model = "models/props_c17/furniturestove001a.mdl",
	Mass = 80,
	BuoyancyDensity = 2000,
	Scalable = false,
	Description = "A stove with its pots.\nCatches cook on it.",
	Components = {fishing_fish = {Forward = Vec3()}},
	Nodes = {
		{
			guid = "front_right_pan",
			parent = "root",
			properties = {Name = "front_right_pan"},
			components = {
				transform = {
					Position = fishing.Units(Vec3(11, 21, -6)),
					Rotation = QuatDeg3(0, 180, 0),
					Scale = Vec3(0.7, 0.7, 0.7),
				},
				visual = {ModelPath = "models/props_c17/metalpot002a.mdl"},
			},
		},
		{
			guid = "front_left_pan",
			parent = "root",
			properties = {Name = "front_left_pan"},
			components = {
				transform = {
					Position = fishing.Units(Vec3(-11, 21, -6)),
					Rotation = QuatDeg3(0, 180, 0),
					Scale = Vec3(0.7, 0.7, 0.7),
				},
				visual = {ModelPath = "models/props_c17/metalpot002a.mdl"},
			},
		},
		{
			guid = "back_right_pot",
			parent = "root",
			properties = {Name = "back_right_pot"},
			components = {
				transform = {
					Position = fishing.Units(Vec3(11, 24.5, 10)),
					Rotation = QuatDeg3(0, 90, 0),
					Scale = Vec3(0.7, 0.7, 0.7),
				},
				visual = {ModelPath = "models/props_c17/metalpot001a.mdl"},
			},
		},
		{
			guid = "back_left_pot",
			parent = "root",
			properties = {Name = "back_left_pot"},
			components = {
				transform = {
					Position = fishing.Units(Vec3(-11, 24.5, 10)),
					Rotation = QuatDeg3(0, 90, 0),
					Scale = Vec3(0.7, 0.7, 0.7),
				},
				visual = {ModelPath = "models/props_c17/metalpot001a.mdl"},
			},
		},
	},
	Catch = {
		Bait = {"models/props_c17/metalpot002a.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(20000),
		Level = 5,
		Experience = 150,
		Value = 600,
		Yank = 1000,
		Rareness = 2500,
	},
}
