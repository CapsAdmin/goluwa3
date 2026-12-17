local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
-- the cores from Portal, drawn and heard when Portal is mounted; the body is a sphere of about their size
return fishing.RegisterItem{
	Name = "personality_core",
	Kind = "fish",
	Swims = false,
	Model = "models/roller.mdl",
	HideModel = true,
	Description = "Curious, angry or full of\nrecipes. One of them just\nwatches.",
	Catch = {
		Bait = {"models/props/sphere.mdl"},
		MinDepth = fishing.Units(400),
		MaxDepth = fishing.Units(20000),
		Level = 20,
		Experience = 80,
		Value = 100,
		Yank = 0,
		Rareness = 2500,
	},
	Components = {fishing_fish = {Forward = Vec3()}, fishing_personality_core = {}},
	Nodes = {
		{
			guid = "core",
			parent = "root",
			properties = {Name = "core"},
			components = {
				transform = {},
				visual = {ModelPath = "models/props_bts/glados_ball_reference.mdl"},
				animator = {Sequence = "idle"},
			},
		},
	},
}
