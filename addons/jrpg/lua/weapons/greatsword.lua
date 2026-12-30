local blade = import("lua/weapons/blade.lua")
local melee = import("lua/weapons/melee.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local COLOR = Color(1, 0.42, 0.08, 1)
return {
	Values = {
		Tertiary = true,
		WorldSize = Vec3(0.34, 0.09, 1.85),
		WorldCenter = FORWARD * 0.62,
		WorldMass = 25,
		Slot = 4.6,
		DisplayName = "Greatsword",
		Category = "melee",
		Stance = "melee",
		Weight = 14,
		Carry = "greatsword",
		TwoHanded = true,
		SupportGrip = Vec3(0, -0.15, 0.07),
		HoldOffset = Vec3(0.05, -0.1, 0),
		FireRate = 0.05,
		Rollable = true,
		Sheath = "back",
		SheathOffset = Vec3(0.12, 0.32, 0.22),
		SheathRotation = blade.SheathRotation(Vec3(-0.5, -1, 0.1)),
	},
	Nodes = blade.Nodes{Model = "greatsword", Color = COLOR, Grip = -0.05, Base = 0.4, Tip = 1.68},
	Source = melee.Source,
	ScriptValues = {
		Moveset = "greatsword",
		Damage = 38,
		Range = 2.4,
		SwingPitch = 0.65,
		Guard = 0.75,
		Parry = 0.16,
		TrailColor = COLOR,
		TrailEndColor = Color(0.8, 0.06, 0.02, 1),
		Sound = "greatsword",
	},
}
