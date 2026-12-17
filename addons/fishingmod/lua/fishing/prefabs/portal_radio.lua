local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
-- the radio from Portal, drawn when Portal is mounted; its body is the citizen radio's
return fishing.RegisterItem{
	Name = "portal_radio",
	Kind = "fish",
	Swims = false,
	Model = "models/props_lab/citizenradio.mdl",
	HideModel = true,
	Description = "Still playing. Fizzles when\nshot, and a wrench gets it\ngoing again.",
	Catch = {
		Bait = {"models/props_radiostation/radio_antenna01_stay.mdl"},
		MinDepth = fishing.Units(100),
		MaxDepth = fishing.Units(20000),
		Level = 2,
		Experience = 25,
		Value = 50,
		Yank = 100,
		Rareness = 1000,
	},
	Components = {
		fishing_fish = {Forward = Vec3()},
		health = {Health = 1, MaxHealth = 1, Unkillable = true},
		usable = {Prompt = "tune"},
		fishing_radio = {Songs = {"ambient/music/looping_radio_mix.wav"}, Breaks = "fizzle"},
	},
	Nodes = {
		{
			guid = "radio",
			parent = "root",
			properties = {Name = "radio"},
			components = {transform = {}, visual = {ModelPath = "models/props/radio_reference.mdl"}},
		},
	},
}
