local blade = import("lua/weapons/blade.lua")
local melee = import("lua/weapons/melee.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local COLOR = Color(0.85, 0.35, 1, 1)
return {
	Values = {
		Tertiary = true,
		WorldSize = Vec3(0.12, 0.12, 1.35),
		WorldCenter = FORWARD * 0.5,
		WorldMass = 1.5,
		Slot = 4.7,
		DisplayName = "Rapier",
		Category = "melee",
		Stance = "melee",
		Weight = 1.2,
		Carry = "rapier",
		HoldOffset = Vec3(0.12, -0.03, 0),
		FireRate = 0.05,
		Rollable = true,
		Sheath = "back",
		SheathOffset = Vec3(0.12, 0.25, 0.16),
		SheathRotation = blade.SheathRotation(Vec3(-0.5, -1, 0.1)),
	},
	Nodes = blade.Nodes{Model = "rapier", Color = COLOR, Grip = -0.06, Base = 0.2, Tip = 1.24},
	Source = melee.Source,
	ScriptValues = {
		Moveset = "rapier",
		Damage = 16,
		Range = 1.9,
		SwingPitch = 1.35,
		Guard = 0.4,
		Parry = 0.3,
		TrailColor = COLOR,
		TrailEndColor = Color(0.25, 0.12, 1, 1),
		Sound = "rapier",
		EdgeCount = 2,
	},
}
