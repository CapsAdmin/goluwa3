local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local CATCH = {
	Bait = {"models/props_c17/gravestone003a.mdl"},
	MinDepth = fishing.Units(200),
	MaxDepth = fishing.Units(20000),
	Level = 26,
	Experience = 80,
	Value = 100,
	Yank = 500,
	Rareness = 8500,
}

-- a ragdoll hanging from a small hidden body that goes on the hook
local function corpse(name, model, description)
	fishing.RegisterItem{
		Name = name,
		Kind = "fish",
		Swims = false,
		Model = "models/gibs/hgibs.mdl",
		HideModel = true,
		Mass = 5,
		Scalable = false,
		MaxSpawned = 5,
		Description = description,
		Components = {
			fishing_fish = {
				Forward = Vec3(),
				IdleVertical = 0,
				IdleAcceleration = fishing.Units(10),
				FightAcceleration = 2,
			},
			fishing_corpse = {RagdollModel = model},
		},
		Catch = CATCH,
	}
end

corpse("burned_corpse", "models/humans/charple01.mdl", "Well done.")
corpse(
	"partially_dismembered_corpse",
	"models/humans/charple02.mdl",
	"Most of somebody."
)
corpse("dismembered_torso", "models/humans/charple03.mdl", "Some of somebody.")
corpse("tortured_corpse", "models/humans/charple04.mdl", "It had a bad day.")
corpse("brutalized_corpse", "models/humans/charple01.mdl", "It had a worse day.")
corpse("zombie_legs", "models/zombie/classic_legs.mdl", "The rest swam off.")
corpse("zombie_torso", "models/zombie/classic_torso.mdl", "The legs are elsewhere.")
corpse("fast_zombie_legs", "models/gibs/fast_zombie_legs.mdl", "Not so fast now.")
corpse(
	"fast_zombie_torso",
	"models/gibs/fast_zombie_torso.mdl",
	"Not going anywhere fast."
)
corpse("whole_zombie", "models/zombie/classic.mdl", "All of a zombie, none of it alive.")
corpse("whole_fast_zombie", "models/zombie/fast.mdl", "Finally sitting still.")
corpse("whole_poison_zombie", "models/zombie/poison.mdl", "Smells as bad wet as dry.")
corpse("corpse", "models/humans/corpse1.mdl", "Somebody is missing this.")
