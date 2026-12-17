local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
-- an aqua mine hungers for angry babies and goes for them, fears nothing and is feared as much as a player
fishing.RegisterSwimmer(
	"aqua_mine",
	{
		Prefab = "fishing_aqua_mine",
		Eats = function(_, entity)
			local item = entity.fishing_item
			return item and item:GetClass() == "fishing_angry_baby" and not item:IsDead()
		end,
		FoodRange = fishing.Units(500),
		EatRange = fishing.Units(16),
		HungerGrowth = 1,
		Threat = 1,
		Noises = {},
	}
)
return fishing.RegisterItem{
	Name = "aqua_mine",
	Kind = "fish",
	Model = "models/roller.mdl",
	Description = "Hunts angry babies and shocks\neverything it touches.",
	Components = {
		fishing_fish = {Forward = Vec3(), BiteAcceleration = 5},
		fishing_aqua_mine = {},
		ai_controller = {Kind = "aqua_mine", FearCap = 0},
	},
	Catch = {
		Bait = {
			"models/props_junk/watermelon01.mdl",
			"models/props_junk/watermelon01_chunk01a.mdl",
			"models/props_junk/watermelon01_chunk01b.mdl",
			"models/props_junk/watermelon01_chunk01c.mdl",
		},
		MinDepth = fishing.Units(640),
		MaxDepth = fishing.Units(20000),
		Level = 3,
		Experience = 30,
		Value = 250,
		Yank = 0,
		Rareness = 3000,
	},
}
