local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
-- hungry, a sawray goes for melons; it is wary of what is bigger than it but not easily frightened
fishing.RegisterSwimmer(
	"sawray",
	{
		Prefab = "fishing_sawray",
		Bait = "fishing_melon",
		FoodRange = fishing.Units(2000),
		HungerGrowth = 0.05,
	}
)
return fishing.RegisterItem{
	Name = "sawray",
	Kind = "fish",
	Model = "models/props_junk/sawblade001a.mdl",
	Mass = 60,
	BuoyancyDensity = 7800,
	Description = "Glides along the bottom and\nsaws through melons.",
	Catch = {
		Bait = {
			"models/props_junk/watermelon01.mdl",
			"models/props_junk/watermelon01_chunk01a.mdl",
			"models/props_junk/watermelon01_chunk01b.mdl",
			"models/props_junk/watermelon01_chunk01c.mdl",
		},
		MinDepth = fishing.Units(640),
		MaxDepth = fishing.Units(20000),
		Level = 8,
		Experience = 60,
		Value = 300,
		Yank = 0,
		Rareness = 3500,
	},
	Components = {
		fishing_fish = {Forward = Vec3(), DeadBuoyancyDensity = 500},
		fishing_sawray = {},
		ai_controller = {Kind = "sawray", FearCap = 0.5},
	},
}
