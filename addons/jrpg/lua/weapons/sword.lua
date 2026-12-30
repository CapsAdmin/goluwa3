local blade = import("lua/weapons/blade.lua")
local melee = import("lua/weapons/melee.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local COLOR = Color(0.25, 0.85, 1, 1)
return {
	Values = {
		Tertiary = true,
		WorldSize = Vec3(0.13, 0.06, 1.3),
		WorldCenter = FORWARD * 0.52,
		Slot = 4.5,
		DisplayName = "Sword",
		Category = "melee",
		Stance = "melee",
		Weight = 3.5,
		Carry = "sword",
		HoldOffset = Vec3(0.1, -0.05, 0),
		FireRate = 0.05,
		Rollable = true,
		Sheath = "back",
		SheathOffset = Vec3(0.12, 0.25, 0.18),
		SheathRotation = blade.SheathRotation(Vec3(-0.5, -1, 0.1)),
	},
	Nodes = blade.Nodes{Model = "sword", Color = COLOR, Grip = -0.08, Base = 0.26, Tip = 1.24},
	Source = melee.Source,
	ScriptValues = {
		Moveset = "sword",
		Damage = 19,
		Range = 1.7,
		TrailColor = COLOR,
		TrailEndColor = Color(0.08, 0.2, 1, 1),
		Sound = "sword",
		EdgeCount = 2,
	},
}
