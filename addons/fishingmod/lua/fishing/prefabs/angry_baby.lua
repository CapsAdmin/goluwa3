local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "angry_baby",
	Kind = "fish",
	Model = "models/props_c17/doll01.mdl",
	Mass = 25,
	Rareness = 0.5,
	Description = "Babies hunt as one. They go\nfor melons first, then for\nanything that splashes.",
	Components = {fishing_angry_baby = {}},
	Catch = {
		Bait = {
			"models/props_junk/watermelon01.mdl",
			"models/props_junk/watermelon01_chunk01a.mdl",
			"models/props_junk/watermelon01_chunk01b.mdl",
			"models/props_junk/watermelon01_chunk01c.mdl",
		},
		MinDepth = fishing.Units(200),
		MaxDepth = fishing.Units(20000),
		Level = 3,
		Experience = 50,
		Value = 150,
		Yank = 0,
		Rareness = 2000,
	},
}
