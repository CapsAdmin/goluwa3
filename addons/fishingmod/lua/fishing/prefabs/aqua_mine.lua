local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "aqua_mine",
	Kind = "fish",
	Model = "models/roller.mdl",
	Rareness = 0.9,
	Description = "Hunts angry babies and shocks\neverything it touches.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_aqua_mine = {}},
	Catch = {
		Bait = {
			"models/props_junk/watermelon01.mdl",
			"models/props_junk/watermelon01_chunk01a.mdl",
			"models/props_junk/watermelon01_chunk01b.mdl",
			"models/props_junk/watermelon01_chunk01c.mdl",
		},
		MinDepth = fishing.Units(640),
		MaxDepth = fishing.Units(20000),
		Level = 3,
		Experience = 30,
		Value = 250,
		Yank = 0,
		Rareness = 3000,
	},
}
