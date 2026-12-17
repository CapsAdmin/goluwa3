local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "rowing_zombie",
	Kind = "fish",
	Model = "models/props_canal/boat002b.mdl",
	Outfit = "rowing_zombie",
	-- the outfit has the boat too
	HideModel = true,
	Mass = 60,
	BuoyancyDensity = 300,
	Rareness = 0.999,
	MaxSpawned = 5,
	Description = "A zombie in a boat with a\nturret. It keeps the seagulls\naway.",
	Components = {
		fishing_fish = {
			Forward = Vec3(-1, 0, 0),
			KeepUpright = true,
			IdleVertical = 0,
			AngularDamping = 6.6,
			DeadBuoyancyDensity = 300,
		},
		fishing_rowing_zombie = {},
	},
}
