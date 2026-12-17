local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
-- figurines are a herd that keeps together from far apart: each swims toward the middle of the others it sees
fishing.RegisterSwimmer(
	"tribal_figurines",
	{
		Prefab = "fishing_tribal_figurines",
		Align = 0.2,
		Cohesion = 10,
		Separation = 1,
		AttractMin = 0.6,
		AttractMax = fishing.Units(2000),
	}
)
return fishing.RegisterItem{
	Name = "tribal_figurines",
	Kind = "fish",
	Model = "models/dav0r/hoverball.mdl",
	Mass = 1,
	BuoyancyDensity = 700,
	Description = "An ancient fish that has the\nability to mimic the\nappearance of all the\nplayer models.",
	Components = {
		-- light floating balls that meet a lot of water: they swim harder than fish to get anywhere
		fishing_fish = {Forward = Vec3(), IdleAcceleration = 5, IdleDamping = 2},
		fishing_tribal_figurines = {},
		ai_controller = {Kind = "tribal_figurines"},
	},
	Catch = {
		MinDepth = fishing.Units(300),
		MaxDepth = fishing.Units(30000),
		Level = 18,
		Experience = 100,
		Value = 300,
		Yank = 0,
		Rareness = 2000,
	},
}
