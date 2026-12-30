local blade = import("lua/weapons/blade.lua")
local melee = import("lua/weapons/melee.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local COLOR = Color(0.62, 0.7, 1, 1)
local TILT = math.rad(90)
return {
	Values = {
		Tertiary = true,
		WorldSize = Vec3(0.28, 0.06, 1.7),
		WorldCenter = FORWARD * 0.1,
		WorldMass = 2,
		Slot = 5,
		DisplayName = "Staff",
		Category = "magic",
		Stance = "all",
		Weight = 3,
		Carry = "staff",
		HoldOffset = Vec3(0.12, -0.12, 0.08),
		FireRate = 0.05,
		Rollable = true,
		Sheath = "back",
		SheathOffset = Vec3(0.02, -0.12, 0.18),
		SheathRotation = blade.SheathRotation(Vec3(0.45, 1, 0.1), TILT),
	},
	Nodes = blade.Nodes{Model = "staff", Color = COLOR, Tilt = TILT, Grip = 0, Base = 0.68, Tip = 0.92},
	Source = melee.Source,
	ScriptValues = {
		Moveset = "staff",
		-- how close someone who fights with it by itself goes
		Range = 12,
		SwingPitch = 1.3,
		TrailColor = COLOR,
		TrailEndColor = Color(0.25, 0.3, 1, 1),
		-- it does not turn in the hand to lead with an edge
		EdgeCount = 0,
		Focus = true,
	},
}
