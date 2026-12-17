local fishing = import("lua/fishing.lua")
-- babies go for melons when hungry and are angered by anything that splashes or shoots, and an angry baby angers the
-- babies near it at what it is after, so they hunt together; they fear what hurts them and aqua mines
fishing.RegisterSwimmer(
	"angry_baby",
	{
		Prefab = "fishing_angry_baby",
		Bait = "fishing_melon",
		FoodRange = fishing.Units(2000),
		HungerGrowth = 0.05,
		Pursues = true,
		ScareDistance = 3,
		Noises = {hurt = "fear", death = "fear", gunshot = "anger", splash = "anger"},
	}
)
return fishing.RegisterItem{
	Name = "angry_baby",
	Kind = "fish",
	Model = "models/props_c17/doll01.mdl",
	Mass = 25,
	Description = "Babies hunt as one. They go\nfor melons first, then for\nanything that splashes.",
	Components = {
		fishing_fish = {BiteAcceleration = 10},
		fishing_angry_baby = {},
		ai_controller = {Kind = "angry_baby", AngerCap = 1},
	},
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
