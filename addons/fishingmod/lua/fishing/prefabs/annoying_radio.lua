local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "annoying_radio",
	Kind = "fish",
	Swims = false,
	Model = "models/props_lab/citizenradio.mdl",
	Description = "Plays country music. Shoot it\nto make it stop, if only for\na while.",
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
		fishing_radio = {Loudness = 110},
	},
}
