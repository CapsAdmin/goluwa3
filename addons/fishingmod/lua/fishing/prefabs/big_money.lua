local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "big_money",
	Kind = "fish",
	Swims = false,
	Model = "models/props/cs_assault/moneypalleta.mdl",
	Mass = 40,
	BuoyancyDensity = 600,
	Scalable = false,
	Description = "A whole pallet of cash.\nUse it to cash it in.",
	Components = {fishing_fish = {Forward = Vec3()}},
	Catch = {
		Bait = {"models/props_c17/cashregister01a.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(20000),
		Level = 0,
		Experience = 50,
		Yank = 100,
		Rareness = 20000,
		Sellable = false,
		CashIn = {10000, 15000},
	},
}
