local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "gnome",
	Kind = "fish",
	Model = "models/props_junk/gnome.mdl",
	Description = "Bobs, spins and talks back.\nOnly fire or a big hit\nshuts it up.",
	Catch = {
		Bait = {
			"models/weapons/w_bugbait.mdl",
			"models/props_gameplay/bottle001.mdl",
			"models/props_junk/garbage_glassbottle001a.mdl",
			"models/props_junk/garbage_glassbottle002a.mdl",
			"models/weapons/w_models/w_bottle.mdl",
			"models/props_junk/GlassBottle01a.mdl",
			"models/props_junk/glassjug01.mdl",
			"models/props_junk/garbage_glassbottle003a.mdl",
		},
		MinDepth = fishing.Units(400),
		MaxDepth = fishing.Units(800),
		Level = 15,
		Experience = 80,
		Value = 500,
		Yank = 0,
		Rareness = 4000,
	},
	Components = {
		fishing_fish = {Forward = Vec3()},
		usable = {Prompt = "poke"},
		fishing_gnome = {},
	},
}
