local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "heavy",
	Kind = "fish",
	Model = "models/props_junk/popcan01a.mdl",
	Mass = 0.5,
	-- the original spawned as often as anything with no limit; it is a whole ragdoll, so it is rare here
	Rareness = 0.95,
	MaxSpawned = 2,
	Description = "Comes with a sandwich.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_heavy = {}},
}
