local prefab = import("goluwa/entities/prefab.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local npcs = import("lua/npcs.lua")
local fishing = import("lua/fishing.lua")
-- a heavy flies after its leader and keeps a few meters from their eyes, grows loyal to them and punches whoever hurts
-- them or an enemy it sees; nothing frightens it
npcs.Register(
	"heavy",
	{
		Motor = "hover",
		Drives = false,
		Activities = false,
		Prefab = "fishing_heavy_npc",
		Size = Vec3(0.8, 1.8, 0.8),
		Threat = 1,
		FollowDistance = fishing.Units(200),
		FollowHeight = 1.6,
		FlyAcceleration = 6,
		-- dragged along by its head and hands, the rest of it trailing, as the original
		PullParts = {"head", "hand"},
		FlyDamping = 2,
		HeightMin = 1,
		HeightMax = 2,
		Attack = {Range = 1.5, MinDamage = 25, MaxDamage = 35, Interval = 1, Force = 6},
		ScareDistance = 3,
		Noises = {},
		MinSpeed = 0,
		MaxSpeed = 6,
		FieldOfView = 360,
		Align = 0,
		Cohesion = 0,
		Separation = 1,
		AttractMin = 1,
		AttractMax = 3,
		OriginFactor = 0.05,
	}
)
prefab.Register(
	"fishing_heavy_npc",
	{
		info = {Category = "fishing", Label = "heavy npc"},
		entities = {
			{
				guid = "root",
				components = {
					source_ragdoll = {ModelPath = "models/player/heavy.mdl"},
					fishing_heavy_npc = {},
					health = {Health = 300, MaxHealth = 300},
					ai_controller = {
						Kind = "heavy",
						Motor = "hover",
						Faction = "friend",
						FearCap = 0,
						AngerCap = 1,
						HungerCap = 0,
						LoyaltyCap = 1,
					},
				},
			},
		},
	}
)
return fishing.RegisterItem{
	Name = "heavy",
	Kind = "fish",
	Model = "models/props_junk/popcan01a.mdl",
	Mass = 0.5,
	-- the original spawned as often as anything with no limit; it is a whole ragdoll, so it is rare here
	MaxSpawned = 2,
	Description = "Comes with a sandwich.",
	Components = {fishing_fish = {Forward = Vec3()}, fishing_heavy = {}},
	Catch = {
		Bait = {"models/weapons/c_models/c_sandwich/c_sandwich.mdl"},
		MinDepth = fishing.Units(100),
		MaxDepth = fishing.Units(20000),
		Level = 8,
		Experience = 70,
		Value = 300,
		Yank = 100000,
		Rareness = 3500,
	},
}
