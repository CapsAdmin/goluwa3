local blade = import("lua/weapons/blade.lua")
local melee = import("lua/weapons/melee.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local COLOR = Color(0.2, 1, 0.45, 1)
return {
	Values = {
		Tertiary = true,
		WorldSize = Vec3(1.1, 0.08, 1.7),
		WorldCenter = FORWARD * 0.4,
		WorldMass = 4,
		Slot = 4.8,
		DisplayName = "Reaper",
		Category = "melee",
		Stance = "melee",
		Weight = 8,
		Carry = "reaper",
		HoldOffset = Vec3(0.1, -0.05, 0),
		FireRate = 0.05,
		Rollable = true,
		Sheath = "back",
		SheathOffset = Vec3(0.12, 0.25, 0.18),
		SheathRotation = blade.SheathRotation(Vec3(-0.5, -1, 0.1)),
	},
	Nodes = blade.Nodes{Model = "reaper", Color = COLOR, Grip = -0.06, Base = 0.72, Tip = 1.2},
	Source = melee.Source,
	ScriptValues = {
		Moveset = "reaper",
		Damage = 34,
		Range = 1.9,
		SwingPitch = 0.85,
		Guard = 0.5,
		Parry = 0.2,
		TrailColor = COLOR,
		TrailEndColor = Color(0, 0.35, 0.5, 1),
		Sound = "reaper",
	},
}
