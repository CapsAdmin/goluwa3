local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "present",
	Kind = "fish",
	Swims = false,
	Models = {
		"models/effects/bday_gib01.mdl",
		"models/effects/bday_gib02.mdl",
		"models/effects/bday_gib03.mdl",
		"models/effects/bday_gib04.mdl",
	},
	Mass = 2,
	BuoyancyDensity = 500,
	Scalable = false,
	Description = "A present. Use it to\nopen it.",
	Components = {fishing_fish = {Forward = Vec3()}},
	Catch = {
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(20000),
		Level = 0,
		Experience = 50,
		Yank = 100,
		Rareness = 20000,
		Sellable = false,
		CashIn = {100, 2000},
	},
}
