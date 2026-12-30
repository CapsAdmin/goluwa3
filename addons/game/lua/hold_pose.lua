local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- How a gun is held against the body. A weapon names its hold (`Hold`), without one it is held at its HoldOffset. The numbers
-- are from the stances of gmod and the pistol of the pack our movement is from, with the gun turned onto the aim, which they
-- leave to other animations. Everything swings around the shoulder with the aim, for the right hand, the left one is its
-- mirror image
local hold_pose = {}
hold_pose.Definitions = {}

-- Grip = from the shoulder joint in the frame of the aim (x is right, y is up, z is back)
-- LowGrip = the same while the gun is lowered
-- SupportTurn = how the left hand is turned on the gun, its fingers are those of the stance
-- Support = where the left hand is on a gun that is not two handed, when it has nothing else to hold
-- Weight = how it follows the aim: 1 is a pistol, what is heavier is slower and swings further (see aim_follow.lua)
-- Head = {pitch, yaw, roll} that brings the eyes to the sights, not for whoever looks out of it
function hold_pose.Register(name, def)
	def.LowGrip = def.LowGrip or def.Grip
	def.SupportTurn = def.SupportTurn:GetNormalized()
	hold_pose.Definitions[name] = def
end

function hold_pose.Get(weapon)
	local name = weapon and weapon:GetHold() or ""
	return name ~= "" and
		assert(hold_pose.Definitions[name], "unknown hold " .. name) or
		nil
end

function hold_pose.GetGrip(def, side, ready, out)
	local low, grip = def.LowGrip, def.Grip
	return out:Set(
		(low.x + (grip.x - low.x) * ready) * side,
		low.y + (grip.y - low.y) * ready,
		low.z + (grip.z - low.z) * ready
	)
end

local UNDER = Quat(-0.372, -0.459, 0.587, 0.553)
hold_pose.Register(
	"pistol",
	{
		Weight = 1,
		Grip = Vec3(-0.1, 0.02, -0.45),
		LowGrip = Vec3(-0.1, 0.02, -0.38),
		Support = Vec3(-0.012, -0.029, 0.016),
		SupportTurn = Quat(-0.129, -0.188, 0.39, 0.892),
	}
)
hold_pose.Register(
	"smg",
	{
		Weight = 2.2,
		Grip = Vec3(-0.04, -0.14, -0.28),
		SupportTurn = Quat(0.063, -0.398, 0.029, 0.915),
		Head = {0.14, 0, -0.08},
	}
)
hold_pose.Register(
	"rifle",
	{
		Weight = 3.2,
		Grip = Vec3(-0.03, -0.15, -0.275),
		SupportTurn = UNDER,
		Head = {0.14, 0, -0.12},
	}
)
hold_pose.Register(
	"crossbow",
	{
		Weight = 4,
		Grip = Vec3(-0.03, -0.13, -0.275),
		SupportTurn = Quat(-0.534, -0.402, 0.472, 0.575),
		Head = {0.14, 0, -0.1},
	}
)
-- no stock to put to the shoulder, held in front of the chest
hold_pose.Register(
	"shotgun",
	{
		Weight = 3.5,
		Grip = Vec3(-0.02, -0.16, -0.24),
		SupportTurn = UNDER,
		Head = {0.14, 0, -0.06},
	}
)
hold_pose.Register(
	"launcher",
	{
		Weight = 7,
		Grip = Vec3(0.02, -0.1, -0.266),
		SupportTurn = Quat(-0.22, -0.532, 0.514, 0.635),
	}
)
return hold_pose
