local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "ancient_pottery",
	Kind = "fish",
	Swims = false,
	Models = {
		"models/props_c17/pottery01a.mdl",
		"models/props_c17/pottery02a.mdl",
		"models/props_c17/pottery03a.mdl",
		"models/props_c17/pottery04a.mdl",
		"models/props_c17/pottery05a.mdl",
		"models/props_c17/pottery06a.mdl",
		"models/props_c17/pottery07a.mdl",
		"models/props_c17/pottery08a.mdl",
	},
	Mass = 4,
	BuoyancyDensity = 1500,
	Scalable = false,
	Description = "Old pottery from the\nbottom of the sea.",
	Components = {fishing_fish = {Forward = Vec3()}},
	Catch = {
		Bait = {"models/props_2fort/pick001.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(30000),
		Level = 44,
		Experience = 75,
		Yank = 100,
		Rareness = 4000,
		Sellable = false,
		CashIn = {1, 750},
	},
}
