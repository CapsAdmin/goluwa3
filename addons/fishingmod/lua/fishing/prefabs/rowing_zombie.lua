local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local OAR_MODEL = "models/gibs/wood_gib01d.mdl"

-- an oar swings in its oarlock; the plank is moved along it so the oarlock holds it near the handle
local function oar(side)
	local guid = "oar_" .. side
	return {
		guid = guid,
		parent = "root",
		properties = {Name = guid},
		components = {transform = {}},
	},
	{
		guid = guid .. "_model",
		parent = guid,
		properties = {Name = guid .. "_model"},
		components = {transform = {Scale = Vec3(2, 0.8, 4)}, visual = {ModelPath = OAR_MODEL}},
	}
end

local oar_left, oar_left_model = oar("left")
local oar_right, oar_right_model = oar("right")
-- the boat's bow is -z and its stern +z; the rower sits on the middle seat facing the stern, as rowers do,
-- and the turret stands at the bow
return fishing.RegisterItem{
	Name = "rowing_zombie",
	Kind = "fish",
	Model = "models/props_canal/boat002b.mdl",
	Mass = 60,
	BuoyancyDensity = 300,
	MaxSpawned = 5,
	Catch = {
		MinDepth = 0,
		MaxDepth = math.huge,
		Level = 0,
		Experience = 500,
		Value = 1000,
		Yank = 500,
		Rareness = 50000,
	},
	Description = "A zombie in a boat with a\nturret. It keeps the seagulls\naway.",
	Components = {
		fishing_fish = {
			Forward = Vec3(0, 0, -1),
			KeepUpright = true,
			IdleVertical = 0,
			AngularDamping = 6.6,
			DeadBuoyancyDensity = 300,
		},
		fishing_rowing_zombie = {},
	},
	Nodes = {
		{
			guid = "rower",
			parent = "root",
			properties = {Name = "rower"},
			components = {
				transform = {Position = Vec3(0, -0.56, 0.25), Rotation = QuatDeg3(0, 180, 0)},
				visual = {ModelPath = "models/zombie/classic.mdl"},
				animator = {Sequence = "Idle01", Playing = false},
			},
		},
		oar_left,
		oar_left_model,
		oar_right,
		oar_right_model,
		{
			guid = "turret",
			parent = "root",
			properties = {Name = "turret"},
			components = {
				transform = {Position = Vec3(0, 0, -0.79), Rotation = QuatDeg3(0, 0, 180)},
				visual = {ModelPath = "models/combine_turrets/ceiling_turret.mdl"},
				animator = {Sequence = "fire", Playing = false},
			},
		},
	},
}
