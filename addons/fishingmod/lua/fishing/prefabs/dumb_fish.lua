local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "dumb_fish",
	Kind = "fish",
	Models = {
		"models/props/cs_militia/fishriver01.mdl",
		"models/props/de_inferno/goldfish.mdl",
	},
	Mass = 10,
	Description = "Just a fish.",
	Catch = {
		Bait = {"models/weapons/w_bugbait.mdl"},
		MinDepth = fishing.Units(50),
		MaxDepth = fishing.Units(700),
		Level = 10,
		Experience = 300,
		Value = 700,
		Yank = 0,
		Rareness = 4000,
	},
}
