local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "stove",
	Kind = "fish",
	Swims = false,
	Model = "models/props_c17/furniturestove001a.mdl",
	Mass = 80,
	BuoyancyDensity = 2000,
	Scalable = false,
	Description = "An old stove under a black glass induction top.\nCatches cook on its zones.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_stove = {}},
	Catch = {
		Bait = {"models/props_c17/metalpot002a.mdl"},
		MinDepth = fishing.Units(0),
		MaxDepth = fishing.Units(20000),
		Level = 5,
		Experience = 150,
		Value = 600,
		Yank = 1000,
		Rareness = 2500,
	},
}
