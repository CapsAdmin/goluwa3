local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local actors = import("lua/actors.lua")
-- an ichthyosaur is hungry for gib bait and hates anything with a body that swims where it can see it; it chases both
-- (fishing_ichthyosaur swims it there) and eats what comes in front of its mouth. Nothing frightens it
fishing.RegisterSwimmer(
	"ichthyosaur",
	{
		Prefab = "fishing_ichthyosaur",
		Size = Vec3(2, 2, 6),
		Bait = "fishing_gibs",
		FoodRange = fishing.Units(1024),
		EatRange = fishing.Units(180),
		HungerGrowth = 0.02,
		Hates = function(_, entity)
			return entity.character_movement ~= nil and
				actors.IsAlive(entity) and
				fishing.GetWaterDepth(actors.GetCenter(entity)) ~= nil
		end,
		HateRange = fishing.Units(1024),
		Pursues = true,
		Threat = 1,
		Noises = {},
	}
)
return fishing.RegisterItem{
	Name = "ichthyosaur",
	Kind = "fish",
	Model = "models/props_wasteland/rockcliff01g.mdl",
	HideModel = true,
	Mass = 2000,
	Scalable = false,
	MaxSpawned = 1,
	Description = "It eats swimmers.\nDo not go in after it.",
	Components = {
		fishing_fish = {Forward = Vec3(0, 0, -1), DeadBuoyancyDensity = 700},
		fishing_ichthyosaur = {},
		ai_controller = {Kind = "ichthyosaur", FearCap = 0, AngerCap = 1},
		health = {Health = 500, MaxHealth = 500},
	},
	Nodes = {
		{
			guid = "body",
			parent = "root",
			properties = {Name = "body"},
			components = {
				transform = {Position = Vec3(0, 0, -fishing.Units(64))},
				visual = {ModelPath = "models/ichthyosaur.mdl"},
				animator = {Sequence = "swim"},
			},
		},
	},
	Catch = {
		Bait = {
			"models/gibs/antlion_gib_large_1.mdl",
			"models/gibs/antlion_gib_large_2.mdl",
			"models/gibs/antlion_gib_large_3.mdl",
			"models/gibs/strider_gib1.mdl",
			"models/gibs/strider_gib2.mdl",
		},
		MinDepth = fishing.Units(700),
		MaxDepth = fishing.Units(20000),
		Level = 52,
		Experience = 1000,
		Value = 1600,
		Yank = 100,
		Rareness = 10000,
	},
}
