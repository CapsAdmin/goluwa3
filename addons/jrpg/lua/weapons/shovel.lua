local blade = import("lua/weapons/blade.lua")
local melee = import("lua/weapons/melee.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local COLOR = Color(1, 0.7, 0.15, 1)
return {
	Values = {
		Tertiary = true,
		WorldSize = Vec3(0.34, 0.1, 1.95),
		WorldCenter = FORWARD * 0.56,
		WorldMass = 6,
		Slot = 4.9,
		DisplayName = "Gravedigger",
		Category = "melee",
		Stance = "melee",
		Weight = 6,
		Carry = "shovel",
		TwoHanded = true,
		SupportGrip = Vec3(0, -0.15, 0.07),
		HoldOffset = Vec3(0.05, -0.1, 0),
		FireRate = 0.05,
		Rollable = true,
		Sheath = "back",
		SheathOffset = Vec3(0.12, 0.3, 0.2),
		SheathRotation = blade.SheathRotation(Vec3(-0.5, -1, 0.1)),
	},
	Nodes = blade.Nodes{Model = "shovel", Color = COLOR, Grip = -0.05, Base = 0.95, Tip = 1.6},
	Source = melee.Source,
	ScriptValues = {
		Moveset = "shovel",
		Damage = 35,
		Range = 2.2,
		SwingPitch = 0.75,
		Guard = 0.6,
		Parry = 0.2,
		TrailColor = COLOR,
		TrailEndColor = Color(1, 0.2, 0.04, 1),
		Sound = "shovel",
		EdgeCount = 2,
	},
}
