local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local aim_pose = import("lua/aim_pose.lua")
local leg_pose = import("lua/leg_pose.lua")
-- Poses a whole body from a few numbers over whatever its rig is in, for any rig with the bones of a human.
-- Everything is in the frame of the character for legs of the reference length: x is right, z is back. A
-- positive pitch leans back (and swings an arm forward), a positive yaw turns left and a positive roll leans left
local body_pose = {}
local LEG_LENGTH = 0.64
local MAX_REACH = 0.985
local MIN_HEIGHT = 0.45
local ARMED = 0.45
local CROUCH_RATE = 2
local SPINE_SHARES = {{"back", 0.2}, {"chest", 0.3}, {"spine", 0.3}, {"waist", 0.2}}
local ABOVE = {}

do
	local HEAD = {"neck", "head"}
	local ARMS = {
		"clavicle_r",
		"upperarm_r",
		"forearm_r",
		"hand_r",
		"clavicle_l",
		"upperarm_l",
		"forearm_l",
		"hand_l",
	}
	local above = {unpack(HEAD)}

	for _, name in ipairs(ARMS) do
		above[#above + 1] = name
	end

	for _, share in ipairs(SPINE_SHARES) do
		table.insert(above, 1, share[1])
		ABOVE[share[1]] = {unpack(above)}
	end

	ABOVE.neck = HEAD
	ABOVE.head = {"head"}

	for _, side in ipairs{"r", "l"} do
		ABOVE["upperarm_" .. side] = {"upperarm_" .. side, "forearm_" .. side, "hand_" .. side}
		ABOVE["forearm_" .. side] = {"forearm_" .. side, "hand_" .. side}
	end
end

-- pelvis {x, y, z, pitch, yaw, roll}, spine and head {pitch, yaw, roll}, arms {forward, out, elbow}, feet
-- {x, y, z, pitch}. They are added to the pose, unless `absolute` says that the pelvis and the feet are places
-- over the ground. `reach` has the hips sink until the legs reach the feet
function body_pose.NewFrame()
	return {
		pelvis = {0, 0, 0, 0, 0, 0},
		spine = {0, 0, 0},
		head = {0, 0, 0},
		arm_r = {0, 0, 0},
		arm_l = {0, 0, 0},
		foot_r = {0, 0, 0, 0},
		foot_l = {0, 0, 0, 0},
		reach = true,
		absolute = false,
	}
end

local quat = Quat()
local matrix = Matrix44():Identity()

local function rotate(bones, chain, pivot, pitch, yaw, roll)
	matrix:SetRotation(aim_pose.SetWrist(quat, pitch, yaw, roll))
	aim_pose.RotateChain(bones, chain, #chain, bones[pivot], matrix)
end

local function swing_arm(bones, arm, weight, side, sign)
	rotate(bones, ABOVE["forearm_" .. side], "forearm_" .. side, arm[3] * weight, 0, 0)
	rotate(
		bones,
		ABOVE["upperarm_" .. side],
		"upperarm_" .. side,
		0,
		0,
		arm[2] * weight * sign
	)
	rotate(bones, ABOVE["upperarm_" .. side], "upperarm_" .. side, arm[1] * weight, 0, 0)
end

local function get_length(a, b)
	return math.sqrt((a.m30 - b.m30) ^ 2 + (a.m31 - b.m31) ^ 2 + (a.m32 - b.m32) ^ 2)
end

function body_pose.GetSize(bones)
	return (
			get_length(bones.thigh_r, bones.calf_r) + get_length(bones.calf_r, bones.foot_r)
		) / LEG_LENGTH
end

local ANKLE_SLACK = 0.12
local ANKLE_RATE = 1.9
local MAX_HEEL_LIFT = 0.8
local MAX_TOE_LIFT = 0.35
local ANKLE_HEIGHT = 0.085
local TOE_LENGTH = 0.13
local HEEL_LENGTH = 0.05
local SIDES = {"r", "l"}
local BODY = {
	"body",
	"thigh_r",
	"calf_r",
	"foot_r",
	"thigh_l",
	"calf_l",
	"foot_l",
	unpack(ABOVE.waist),
}
local SOLE_CHAINS = {{1}, {2}}
local soles = {}

for i in ipairs(SIDES) do
	soles[i] = Matrix44():Identity()
end

-- a foot far behind the hip stands on its toes, and one far ahead of it on its heel
local function roll_foot(sole, i, ahead, size, weight)
	local angle = math.max(math.abs(ahead) - ANKLE_SLACK * size, 0) / size * ANKLE_RATE * weight
	local z = TOE_LENGTH

	if ahead > 0 then
		angle, z = math.min(angle, MAX_TOE_LIFT), -HEEL_LENGTH
	else
		angle = -math.min(angle, MAX_HEEL_LIFT)
	end

	local y = ANKLE_HEIGHT
	local c, s = math.cos(angle), math.sin(angle)
	matrix:SetRotation(aim_pose.SetWrist(quat, angle, 0, 0))
	aim_pose.RotateChain(soles, SOLE_CHAINS[i], 1, sole, matrix)
	sole.m31 = sole.m31 + (y * c - z * s - y) * size
	sole.m32 = sole.m32 + (y * s + z * c - z) * size
end

function body_pose.Apply(bones, frame, weight, pose)
	if weight < 0.001 then return end

	local arms = pose.hold_wanted and weight * ARMED or weight
	local size = body_pose.GetSize(bones)
	local shift = size * weight
	local absolute = frame.absolute and weight or 0

	for i, side in ipairs(SIDES) do
		local target = frame["foot_" .. side]
		local sole = soles[i]
		aim_pose.CopyMatrix(sole, bones["foot_" .. side])
		sole.m30 = sole.m30 * (1 - absolute) + target[1] * shift
		sole.m31 = sole.m31 * (1 - absolute) + target[2] * shift + ANKLE_HEIGHT * size * absolute
		sole.m32 = sole.m32 * (1 - absolute) + target[3] * shift
		matrix:SetRotation(aim_pose.SetWrist(quat, target[4] * weight, 0, 0))
		aim_pose.RotateChain(soles, SOLE_CHAINS[i], 1, sole, matrix)
	end

	swing_arm(bones, frame.arm_r, arms, "r", 1)
	swing_arm(bones, frame.arm_l, arms, "l", -1)
	local head, spine, pelvis = frame.head, frame.spine, frame.pelvis

	for _, name in ipairs(ABOVE.neck) do
		local part = 0.5 * weight
		rotate(bones, ABOVE[name], name, head[1] * part, head[2] * part, head[3] * part)
	end

	for _, share in ipairs(SPINE_SHARES) do
		local part = share[2] * weight
		rotate(
			bones,
			ABOVE[share[1]],
			share[1],
			spine[1] * part,
			spine[2] * part,
			spine[3] * part
		)
	end

	rotate(bones, BODY, "body", pelvis[4] * weight, pelvis[5] * weight, pelvis[6] * weight)
	local length = LEG_LENGTH * size
	local dx, dy, dz = pelvis[1] * shift, pelvis[2] * shift, pelvis[3] * shift

	if frame.absolute then
		local body = bones.body
		dx, dy, dz = dx - body.m30 * weight, dy - body.m31 * weight, dz - body.m32 * weight
	else
		-- one that already stands crouched has less left to sink
		local stand = math.min(
			(bones.thigh_r.m31 + bones.thigh_l.m31 - bones.foot_r.m31 - bones.foot_l.m31) / 2 / length,
			1
		)
		dy = dy * math.max(1 - (1 - stand) * CROUCH_RATE, 0)
	end

	if frame.reach then
		for i, side in ipairs(SIDES) do
			local hip, sole = bones["thigh_" .. side], soles[i]
			roll_foot(sole, i, hip.m32 + dz - sole.m32, size, weight)
			local x, z = hip.m30 + dx - sole.m30, hip.m32 + dz - sole.m32
			local height = math.sqrt(math.max((length * MAX_REACH) ^ 2 - x * x - z * z, (length * MIN_HEIGHT) ^ 2))
			dy = math.min(dy, sole.m31 + height - hip.m31)
		end
	end

	for _, name in ipairs(BODY) do
		local bone = bones[name]
		bone.m30, bone.m31, bone.m32 = bone.m30 + dx, bone.m31 + dy, bone.m32 + dz
	end

	for i, side in ipairs(SIDES) do
		local sole, foot = soles[i], bones["foot_" .. side]
		local x, y, z = foot.m30, foot.m31, foot.m32
		aim_pose.CopyMatrix(foot, sole)
		foot.m30, foot.m31, foot.m32 = x, y, z
		leg_pose.SolveFoot(bones, i, sole.m30, sole.m31, sole.m32)
	end
end

return body_pose
