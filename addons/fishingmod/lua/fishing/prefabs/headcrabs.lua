local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local CATCH = {
	Bait = {"models/gibs/hgibs.mdl"},
	MinDepth = fishing.Units(200),
	MaxDepth = fishing.Units(20000),
	Level = 7,
	Experience = 100,
	Value = 100,
	Yank = 500,
	Rareness = 4000,
}

local function live(name, model, npc, description)
	fishing.RegisterItem{
		Name = name,
		Kind = "fish",
		Swims = false,
		Model = model,
		HideModel = true,
		Mass = 3,
		Scalable = false,
		MaxSpawned = 10,
		Description = description,
		Components = {
			fishing_fish = {KeepUpright = true, IdleVertical = 0.3, IdleAcceleration = fishing.Units(30)},
			fishing_headcrab = {NPC = npc},
		},
		Nodes = {
			{
				guid = "model",
				parent = "root",
				properties = {Name = "model"},
				components = {
					transform = {},
					visual = {ModelPath = model},
					animator = {Sequence = "Drown"},
				},
			},
		},
		Catch = CATCH,
	}
end

local function dead(name, model, description)
	fishing.RegisterItem{
		Name = name,
		Kind = "fish",
		Swims = false,
		Model = "models/gibs/hgibs.mdl",
		HideModel = true,
		Mass = 1,
		Scalable = false,
		MaxSpawned = 10,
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

live(
	"normal_headcrab",
	"models/headcrabclassic.mdl",
	"headcrab",
	"Wants your head.\nLand it and it jumps for you."
)
live(
	"black_headcrab",
	"models/headcrabblack.mdl",
	"headcrab_black",
	"Poisonous. Land it and run."
)
live("fast_headcrab", "models/headcrab.mdl", "", "Too drowned to run.")
dead(
	"dead_normal_headcrab",
	"models/headcrabclassic.mdl",
	"It did not survive the trip."
)
dead("dead_black_headcrab", "models/headcrabblack.mdl", "Still poisonous.")
