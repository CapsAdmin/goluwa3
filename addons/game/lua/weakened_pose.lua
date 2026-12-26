local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local aim_pose = import("lua/aim_pose.lua")
local character_scale = import("lua/character_scale.lua")
local animations = import("lua/animations.lua")
local body_pose = import("lua/body_pose.lua")
local stumble_pose = import("lua/stumble_pose.lua")
-- somebody who can not stand anymore: down on the right knee with the left forearm resting on the other one, the
-- head hung and breathing hard. The numbers are those of body_pose, with the hips and the feet as places over the
-- ground
local weakened_pose = {}
weakened_pose.Pelvis = {0.02, 0.33, 0.04, -0.08, 0.08, 0.02}
weakened_pose.Spine = {-0.55, 0.08, -0.04}
weakened_pose.Head = {-0.75, 0.05, 0.08}
weakened_pose.ArmRight = {0.3, 0.12, 0.3}
weakened_pose.FootRight = {0.13, 0.035, 0.34, -1.1}
weakened_pose.FootLeft = {-0.12, 0, -0.26, 0}
-- where the left wrist is from the knee it rests on, where the elbow is (as aim_pose.ElbowPole) and how far the
-- hand hangs from the wrist
weakened_pose.WristOnKnee = Vec3(0, 0.065, -0.085)
weakened_pose.ElbowPole = Vec3(0.9, -0.1, 0.4)
weakened_pose.HandDroop = -0.9
weakened_pose.BreathRate = 5
weakened_pose.SwayRate = 1.3
-- how long a hit on somebody in the pose throws them about, and how much of a stumble the upper body and the
-- hips go through while the knees stay where they are
weakened_pose.HitDuration = 0.8
weakened_pose.HitShares = {
	pelvis = {0.6, 0, 0.6, 0.5, 0.6, 0.5},
	spine = {1, 1, 1},
	head = {1, 1, 1},
	arm_r = {0.9, 0.9, 0.9},
	arm_l = {0.9, 0.9, 0.9},
}
local frame = body_pose.NewFrame()
frame.absolute = true
frame.reach = false

local function set(out, from)
	for i = 1, #out do
		out[i] = from[i]
	end
end

-- they reel first and go down where the stumble ends
local function get_reel(pose)
	local reel = 0

	for i = 1, #pose.anims do
		local inst = pose.anims[i]

		if inst.def.Name == "stagger" then
			local t = math.clamp((inst.phase - 0.4) / 0.45, 0, 1)
			reel = math.max(reel, inst.weight * (1 - t * t * (3 - 2 * t)))
		end
	end

	return reel
end

local track = {}

local function add_hits(pose)
	for i = 1, #pose.anims do
		local inst = pose.anims[i]

		if inst.def.Name == "weakened_hit" then
			for name, shares in pairs(weakened_pose.HitShares) do
				stumble_pose.Sample(inst.stumble, name, inst.phase, track)
				local out = frame[name]

				for j = 1, #shares do
					out[j] = out[j] + track[j] * shares[j] * inst.weight
				end
			end
		end
	end
end

local wrist = Vec3()
local droop = Quat()
local matrix = Matrix44():Identity()
local HAND = {"hand_l"}
local swivel = Quat()
local LEG = {"thigh_l", "calf_l", "foot_l"}

-- the leg solver keeps the knee to where the standing one was, which has it cave in here: swivel the raised leg
-- about the line from its hip to its ankle until the knee is over the foot
local function knee_over_foot(bones, weight)
	local thigh, calf, foot = bones.thigh_l, bones.calf_l, bones.foot_l
	local ax, ay, az = foot.m30 - thigh.m30, foot.m31 - thigh.m31, foot.m32 - thigh.m32
	local length = math.sqrt(ax * ax + ay * ay + az * az)
	ax, ay, az = ax / length, ay / length, az / length
	local shin = math.sqrt((foot.m30 - calf.m30) ^ 2 + (foot.m31 - calf.m31) ^ 2 + (foot.m32 - calf.m32) ^ 2)
	local kx, ky, kz = calf.m30 - thigh.m30, calf.m31 - thigh.m31, calf.m32 - thigh.m32
	local along = kx * ax + ky * ay + kz * az
	kx, ky, kz = kx - ax * along, ky - ay * along, kz - az * along
	local wx, wy, wz = foot.m30 - thigh.m30, foot.m31 + shin - thigh.m31, foot.m32 - thigh.m32
	along = wx * ax + wy * ay + wz * az
	wx, wy, wz = wx - ax * along, wy - ay * along, wz - az * along
	aim_pose.SetBetween(swivel, kx, ky, kz, wx, wy, wz)
	swivel:Set(swivel.x * weight, swivel.y * weight, swivel.z * weight, math.lerp(weight, 1, swivel.w))
	matrix:SetRotation(swivel:Normalize())
	local rotation = foot:GetRotation()
	local x, y, z = foot.m30, foot.m31, foot.m32
	aim_pose.RotateChain(bones, LEG, #LEG, thigh, matrix)
	foot:SetRotation(rotation)
	foot:SetTranslation(x, y, z)
end

local function rest_on_knee(bones, weight)
	local size = body_pose.GetSize(bones)
	local knee, hand = bones.calf_l, bones.hand_l
	local offset = weakened_pose.WristOnKnee
	wrist:Set(
		math.lerp(weight, hand.m30, knee.m30 + offset.x * size),
		math.lerp(weight, hand.m31, knee.m31 + offset.y * size),
		math.lerp(weight, hand.m32, knee.m32 + offset.z * size)
	)
	aim_pose.SolveWrist(bones, -1, wrist, weakened_pose.ElbowPole)
	matrix:SetRotation(aim_pose.SetWrist(droop, weakened_pose.HandDroop * weight, 0, 0))
	aim_pose.RotateChain(bones, HAND, 1, bones.hand_l, matrix)
end

function weakened_pose.Apply(bones, inst, pose)
	local weight = inst.weight * (1 - get_reel(pose)) * (1 - animations.GetWeight(pose, "air"))

	if weight < 0.001 then return end

	local breath = math.sin(inst.time * weakened_pose.BreathRate)
	local sway = math.sin(inst.time * weakened_pose.SwayRate)
	set(frame.pelvis, weakened_pose.Pelvis)
	set(frame.spine, weakened_pose.Spine)
	set(frame.head, weakened_pose.Head)
	set(frame.arm_r, weakened_pose.ArmRight)
	set(frame.foot_r, weakened_pose.FootRight)
	set(frame.foot_l, weakened_pose.FootLeft)
	frame.pelvis[2] = frame.pelvis[2] + breath * 0.006
	frame.pelvis[6] = frame.pelvis[6] + sway * 0.03
	frame.spine[1] = frame.spine[1] + breath * 0.07
	frame.spine[3] = frame.spine[3] + sway * 0.06
	frame.head[1] = frame.head[1] - breath * 0.05
	add_hits(pose)
	body_pose.Apply(bones, frame, weight, pose)
	knee_over_foot(bones, weight)
	rest_on_knee(bones, weight)
end

-- A creature has no knees to go down on, it is on its back with the legs going. These are shares of its height, and a
-- rig in creature_rigs.lua can have a BackHeight of its own
weakened_pose.BackHeight = 1
weakened_pose.FlipHop = 0.5
weakened_pose.RockRate = 5
weakened_pose.RockAngle = 0.09
weakened_pose.HitRock = 0.55
local turn = Quat()
local offset = Vec3()

function weakened_pose.IsCreature(pose)
	return pose.driver ~= nil and
		pose.driver:IsValid() and
		pose.driver.Profile == "creature" and
		not pose.driver.LegIK
end

function weakened_pose.ApplyBody(inst, pose, position, rotation)
	if not weakened_pose.IsCreature(pose) then return end

	local weight = inst.weight
	local eased = weight * weight * (3 - 2 * weight)
	local height = pose.Owner.character_movement.Height * character_scale.Get(pose.Owner)
	local rock = math.sin(inst.time * weakened_pose.RockRate) * weakened_pose.RockAngle
	local pitch = math.sin(inst.time * weakened_pose.RockRate * 0.63) * weakened_pose.RockAngle * 0.6
	local bounce = 0

	for i = 1, #pose.anims do
		local hit = pose.anims[i]

		if hit.def.Name == "weakened_hit" then
			local swing = math.exp(-5 * hit.time) * math.sin(hit.time * 14) * weakened_pose.HitRock * hit.weight
			rock = rock - hit.push_x * swing
			pitch = pitch + hit.push_z * swing
			bounce = bounce + math.abs(swing) * 0.35
		end
	end

	turn:Identity()
	turn:RotateRoll(math.pi * eased + rock * eased)
	turn:RotatePitch(pitch * eased)
	local pivot = height * (pose.driver.LegRig.BackHeight or weakened_pose.BackHeight) / 2
	offset:Set(0, -pivot, 0)
	offset = turn:VecMul(offset)
	offset.y = offset.y + pivot + height * (
			math.sin(math.pi * weight) * weakened_pose.FlipHop + bounce * eased
		)
	offset = rotation:VecMul(offset)
	position:Set(position.x + offset.x, position.y + offset.y, position.z + offset.z)
	local turned = rotation * turn
	rotation:Set(turned.x, turned.y, turned.z, turned.w)
end

return weakened_pose
