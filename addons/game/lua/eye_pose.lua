local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local aim_pose = import("lua/aim_pose.lua")
local guard_pose = import("lua/guard_pose.lua")
local animations = import("lua/animations.lua")
local pose_variation = import("lua/pose_variation.lua")
local impacts = import("lua/impacts.lua")
local UNIT = import("goluwa/static_world/units.lua").meters
local FORWARD = import("goluwa/render3d/core/orientation.lua").FORWARD_VECTOR
local character_scale = import("lua/character_scale.lua")
local eye_pose = {}
eye_pose.EyeRadius = 16 * UNIT
eye_pose.BodyDrop = 8 * UNIT
eye_pose.EyeHeight = 64 * UNIT
eye_pose.CrouchEyeHeight = 28 * UNIT
eye_pose.ArmLength = 38 * UNIT
eye_pose.LegLength = 50 * UNIT
eye_pose.FootHeight = 2.5 * UNIT
eye_pose.FootSink = 1 * UNIT
eye_pose.GroundBound = 12 * UNIT
eye_pose.LimbRadius = 1.5 * UNIT
eye_pose.BlockGrip = Vec3(-0.05, 0.08, -0.28)
local EYE_RADIUS = eye_pose.EyeRadius
local ARM_LENGTH = eye_pose.ArmLength
local LEG_LENGTH = eye_pose.LegLength
local FOOT_HEIGHT = eye_pose.FootHeight
local FOOT_SINK = eye_pose.FootSink
local GROUND_BOUND = eye_pose.GroundBound
local HEIGHT = 72 * UNIT
local CROUCH_HEIGHT = 36 * UNIT
local WEAPON_FORWARD = 0.12
local WEAPON_RAISE = 0.12
local EYE_HOLD_BACK = 0.14
local STEP_TIME = 0.2
local STEP_LIFT = 4 * UNIT
local UP = Vec3(0, 1, 0)
local DOWN = Vec3(0, -1, 0)
local ZERO = Vec3(0, 0, 0)
local scratch = Quat()
local torso = Quat()
local tilt = Quat()
local tilted_torso = Quat()
local WEAPON_OFFSET = Vec3(0.2, -0.22, -0.15)
local TORSO_PITCH = 0.35
local HIP_OFFSET = Vec3(0.4 * EYE_RADIUS, -0.4 * EYE_RADIUS, 0.2 * EYE_RADIUS)
local BODY_DROP = eye_pose.BodyDrop
local SEAT_EYE_HEIGHT = EYE_RADIUS - 0.1 + BODY_DROP
local SEAT_FOOT = Vec3(0.12, -0.35, -0.45)
local SEAT_KNEE_POLE = Vec3(0, 1, -1)

local function solve(root, target, length_a, length_b, pole)
	local delta = target - root
	local length = delta:GetLength()
	local direction = length > 1e-5 and delta / length or Vec3(0, -1, 0)
	local dist = math.clamp(length, 1e-3, (length_a + length_b) * 0.999)
	local along = (length_a * length_a - length_b * length_b + dist * dist) / (2 * dist)
	local height = math.sqrt(math.max(length_a * length_a - along * along, 0))
	local bend = (pole - direction * pole:Dot(direction)):GetNormalized()
	return root + direction * along + bend * height, root + direction * dist
end

local function write(matrix, position, rotation)
	matrix:Identity()
	matrix:SetRotation(rotation)
	matrix:SetTranslation(position.x, position.y, position.z)
end

local function write_limb(matrix, from, to)
	aim_pose.SetBetween(scratch, 0, 1, 0, to.x - from.x, to.y - from.y, to.z - from.z)
	write(matrix, from, scratch)
end

-- the ground under a foot is cosmetic, so a ray of the last frame is good enough when the physics thread is busy
local function ground_foot(side, foot, owner, scale)
	local foot_height = FOOT_HEIGHT * scale
	local ground_bound = GROUND_BOUND * scale
	local plane = foot.y - foot_height
	local hit = physics.instance and
		physics.RayCastAsync(side, Vec3(foot.x, plane + ground_bound, foot.z), DOWN, ground_bound * 2, owner)
	foot.y = (hit and hit.position.y or plane) + foot_height - FOOT_SINK * scale
	return foot, hit
end

local SWITCH_TIME = 0.2
local LOWER_DROP = 0.3
local hand_free = Quat()
local hand_grip = Quat()
local seat_grip_rotation = Quat()
local hand_keys = {0, 0, 0, 0, 0, 0}
local hand_shift = Vec3()
local offhand = Vec3()

local function get_weapon_hold(weapon, aim, eye_height, sign, scale)
	if weapon:IsHeldAtEye() then
		return Vec3(0, eye_height, 0) - aim:GetForward() * (EYE_HOLD_BACK * scale)
	end

	local offset = weapon:GetHoldOffset() * scale

	if weapon:IsHoldFromHead() then
		return Vec3(0, eye_height, 0) + aim:VecMul(Vec3(offset.x * sign, offset.y, offset.z))
	end

	hand_shift:Set(
		(WEAPON_OFFSET.x * sign + hand_keys[1] * sign) * scale,
		(WEAPON_OFFSET.y + hand_keys[2]) * scale,
		(WEAPON_OFFSET.z + hand_keys[3]) * scale
	)
	return Vec3(0, eye_height, 0) + aim:VecMul(hand_shift) + Vec3(offset.x * sign, offset.y, offset.z)
end

-- the second result is true when the hand is the support hand of a two handed weapon
local function get_hand_target(entity, sign, aim, eye_height, scale)
	if not (entity and entity:IsValid()) then return end

	local weapon = entity.weapon

	if not weapon:IsTwoHanded() then
		return get_weapon_hold(weapon, aim, eye_height, sign, scale)
	end

	local hold = get_weapon_hold(weapon, aim, eye_height, 1, scale)

	if sign == 1 then return hold end

	return hold + aim:VecMul(weapon:GetSupportGrip() * scale), true
end

local function track_weapon(side, weapon)
	if side.held == nil then
		side.held = weapon
	elseif side.held ~= weapon then
		side.prev = side.held
		side.switch = 0
		side.held = weapon
	end
end

function eye_pose.New()
	return {
		velocity = Vec3(0, 0, 0),
		roll = 0,
		phase = 0,
		sides = {
			{name = "l", sign = -1, part = "foot_l", fall = 0},
			{name = "r", sign = 1, part = "foot_r", fall = 0},
		},
	}
end

function eye_pose.Compute(state, bones, owner, dt)
	local scale = character_scale.Get(owner)
	local EYE_RADIUS = EYE_RADIUS * scale
	local ARM_LENGTH = ARM_LENGTH * scale
	local LEG_LENGTH = LEG_LENGTH * scale
	local FOOT_HEIGHT = FOOT_HEIGHT * scale
	local BODY_DROP = BODY_DROP * scale
	local HEIGHT = HEIGHT * scale
	local CROUCH_HEIGHT = CROUCH_HEIGHT * scale
	local STEP_LIFT = STEP_LIFT * scale
	local SEAT_EYE_HEIGHT = SEAT_EYE_HEIGHT * scale
	local pose = owner.character_pose
	local transform = owner.transform
	local view = pose.pitch
	local aim = aim_pose.GetAim(pose, view)
	local hold_aim = aim_pose.GetHoldAim(pose, aim_pose.GetAim(pose, pose.hold_aim))
	aim_pose.GetHand(pose, hand_keys)
	local crouch = pose.crouch_alpha
	local body = owner.rigid_body
	local _, render_rotation = transform:GetRenderPositionRotation()
	local velocity = (
		render_rotation or
		transform:GetRotation()
	):GetConjugated():VecMul(body and body:GetVelocity() or transform:GetRenderVelocity())
	local grounded = not body or pose.grounded
	local holder = owner.weapon_holder
	local posed_right = holder and holder:GetPosedWeapon("right")
	local posed_left = holder and holder:GetPosedWeapon("left")
	local eye_height = math.lerp(crouch, eye_pose.EyeHeight, eye_pose.CrouchEyeHeight) * scale
	local seat_weight = animations.GetWeight(pose, "seat")
	local seat = seat_weight > 0.001 and pose:GetSeatComponent() or nil
	eye_height = math.lerp(seat_weight, eye_height, SEAT_EYE_HEIGHT)
	local hit = guard_pose.GetHit(pose)
	eye_height = eye_height + (
			guard_pose.Pelvis[2] * animations.GetWeight(pose, "block") - guard_pose.HitSink * math.abs(hit)
		) * scale
	local sides = state.sides
	pose.hold_wanted = posed_right ~= nil or posed_left ~= nil

	if pose.hold_wanted then
		track_weapon(sides[1], posed_left or false)
		track_weapon(sides[2], posed_right or false)
	end

	for i = 1, 2 do
		local side = sides[i]

		if side.prev ~= nil then
			side.switch = math.min(side.switch + dt / SWITCH_TIME, 1)

			if side.switch >= 1 or side.prev and not side.prev:IsValid() then
				side.prev = nil
			end
		end
	end

	local hold_weight = animations.GetWeight(pose, "hold")
	local block_weight = animations.GetWeight(pose, "block")
	local ready_weight = animations.GetWeight(pose, "ready")
	local holding = hold_weight > 0.001
	local hold_height = eye_height - (1 - ready_weight) * LOWER_DROP * scale
	local block_hold = holding and
		get_hand_target(sides[2].held, 1, hold_aim, hold_height, scale) or
		nil

	if block_weight > 0.001 and not block_hold then
		block_hold = Vec3(0, math.lerp(crouch, HEIGHT, CROUCH_HEIGHT) * 0.5 + WEAPON_RAISE * scale, 0) + view:GetForward() * (
				WEAPON_FORWARD * scale
			)
	end

	local smoothed = state.velocity
	smoothed = smoothed + (
			Vec3(velocity.x, 0, velocity.z) * (
				1 - seat_weight
			) - smoothed
		) * math.min(dt * 6, 1)
	state.velocity = smoothed
	local speed = smoothed:GetLength()
	state.roll = state.roll + (
			math.clamp(-smoothed.x * 0.12 / scale, -0.6, 0.6) - state.roll
		) * math.min(dt * 6, 1)
	state.phase = pose.Distance * 1.5 + pose.seed * math.pi * 2
	local look = view:GetForward()
	local lean = (look + smoothed * (0.05 / scale)):GetNormalized()
	aim_pose.SetBetween(scratch, look.x, look.y, look.z, lean.x, lean.y, lean.z)
	pose_variation.GetLean(tilt, pose.lean_side, pose.lean_forward)
	local rotation = tilt * QuatFromAxis(state.roll, lean) * scratch * view
	torso:Identity():RotatePitch(math.asin(math.clamp(look.y, -1, 1)) * TORSO_PITCH)
	tilted_torso:SetMul(tilt, torso)
	local upright = Vec3(0, eye_height - BODY_DROP, hit * guard_pose.HitShift * scale) - FORWARD * EYE_RADIUS
	local center = tilt:VecMul(upright)
	local pupil = center + lean * EYE_RADIUS
	write(bones.root, ZERO, scratch:Identity())
	write(bones.neck, center, rotation)
	write(bones.body, center, rotation)
	write(bones.waist, center, rotation)
	write(bones.spine, center, rotation)
	write(bones.chest, center, rotation)
	write(bones.back, center, rotation)
	write(bones.head, pupil, aim)
	local world = transform:GetWorldMatrix()
	local world_inverse = transform:GetWorldMatrixInverse()
	local move_dir = speed > 0.1 and smoothed / speed or ZERO
	local knee_pole = Vec3(lean.x, 0, lean.z)
	local foot_yaw = QuatFromAxis(math.atan2(-lean.x, -lean.z), UP)
	local step_duration = math.max(0.1, 0.22 - speed / scale * 0.015)
	local lead = smoothed * (step_duration * 0.5)
	local trigger = 0.35 * EYE_RADIUS + lead:GetLength() * 1.6
	local swing_amount = (1 - hold_weight) * math.min(speed / scale / 3, 1) * ARM_LENGTH * 0.7

	if knee_pole:GetLength() < 1e-3 then knee_pole = Vec3(0, 0, -1) end

	knee_pole = knee_pole + (SEAT_KNEE_POLE - knee_pole) * seat_weight
	local shield = aim_pose.UpdateShield(state, pose, holder, dt)

	for i = 1, 2 do
		local side = state.sides[i]
		local sign = side.sign
		local name = side.name
		local shoulder = tilt:VecMul(upright + torso:VecMul(Vec3(sign * 0.85 * EYE_RADIUS, 0, 0.1 * EYE_RADIUS)))
		local hip = tilt:VecMul(upright + Vec3(sign * HIP_OFFSET.x, HIP_OFFSET.y, HIP_OFFSET.z) * scale)
		local hang = (
			tilted_torso:VecMul(Vec3(sign * 0.7, -0.5, 0.3)) + Vec3(sign * 0.35, -0.9, 0.1)
		):GetNormalized()
		local free = shoulder + hang * (
				ARM_LENGTH * 0.85
			) + move_dir * (
				math.sin(state.phase) * -sign * swing_amount
			)
		local target = free
		local grip_weight = 0
		local supporting = false

		if holding then
			local new_target, new_support = get_hand_target(side.held, sign, hold_aim, hold_height, scale)
			local mixed = new_target or free
			local mixed_grip = new_target and 1 or 0
			supporting = new_support

			if side.prev ~= nil then
				local prev_target = get_hand_target(side.prev, sign, hold_aim, hold_height, scale)
				local prev_grip = prev_target and 1 or 0
				prev_target = prev_target or free
				local eased = side.switch * side.switch * (3 - 2 * side.switch)
				mixed = prev_target + (mixed - prev_target) * eased
				mixed_grip = prev_grip + (mixed_grip - prev_grip) * eased
			end

			target = free + (mixed - free) * hold_weight
			grip_weight = hold_weight * mixed_grip
		end

		if sign == -1 and block_weight > 0.001 then
			local block_target = block_hold + aim:VecMul(eye_pose.BlockGrip * scale)
			target = target + (block_target - target) * block_weight
			grip_weight = grip_weight + (1 - grip_weight) * block_weight
		end

		if sign == -1 and holding and sides[2].held then
			local weight = aim_pose.GetOffhand(pose, offhand) * hold_weight

			if weight > 0.001 then
				local grip = get_hand_target(sides[2].held, 1, hold_aim, hold_height, scale)

				if grip then
					target = target + (
							grip + aim_pose.GetGripAim(pose, hold_aim, 1):VecMul(offhand * scale) - target
						) * weight
					grip_weight = math.max(grip_weight, weight)
					supporting = true
				end
			end
		end

		local shield_rotation

		if sign == -1 and shield > 0.001 then
			local at, turned = aim_pose.GetShield(pose, hit * guard_pose.HitShield)
			target = target + (shoulder + at * ARM_LENGTH - target) * shield
			grip_weight = math.max(grip_weight, shield)
			shield_rotation = turned
		end

		local seat_grip = seat and seat:GetLimbNode(sign == 1 and seat.HandRight or seat.HandLeft)

		if seat_grip then
			local grip_world = seat_grip.transform:GetWorldMatrix()
			local grip_local = world_inverse:TransformVector(Vec3(grip_world.m30, grip_world.m31, grip_world.m32))
			target = target + (grip_local - target) * seat_weight
			grip_weight = math.max(grip_weight, seat_weight)
		end

		local follow = 14

		if grip_weight > 0.001 then follow = supporting and 40 or 1e6 end

		side.hand = side.hand and
			side.hand + (
				target - side.hand
			) * math.min(dt * follow, 1)
			or
			target
		local elbow, hand = solve(
			shoulder,
			side.hand,
			ARM_LENGTH * 0.5,
			ARM_LENGTH * 0.5,
			tilted_torso:VecMul(Vec3(sign * 0.6, -0.7, 0.4))
		)
		write(bones["clavicle_" .. name], shoulder, rotation)
		write_limb(bones["upperarm_" .. name], shoulder, elbow)
		write_limb(bones["forearm_" .. name], elbow, hand)
		aim_pose.SetBetween(hand_free, 0, 1, 0, hand.x - elbow.x, hand.y - elbow.y, hand.z - elbow.z)

		if seat_grip then
			world_inverse:GetRotation(hand_grip)
			hand_grip:SetMul(hand_grip, seat_grip.transform:GetWorldMatrix():GetRotation(seat_grip_rotation))

			if hand_free:Dot(hand_grip) < 0 then
				hand_grip:Set(-hand_grip.x, -hand_grip.y, -hand_grip.z, -hand_grip.w)
			end

			hand_free:Lerp(seat_weight, hand_grip):Normalize()
		elseif grip_weight > 0.001 then
			local grip_aim = aim_pose.GetGripAim(pose, hold_aim, sign)
			hand_grip:Set(grip_aim.x, grip_aim.y, grip_aim.z, grip_aim.w)

			if hand_free:Dot(hand_grip) < 0 then
				hand_grip:Set(-grip_aim.x, -grip_aim.y, -grip_aim.z, -grip_aim.w)
			end

			hand_free:Lerp(grip_weight, hand_grip):Normalize()
		end

		if shield_rotation then
			if hand_free:Dot(shield_rotation) < 0 then
				hand_free:Set(-hand_free.x, -hand_free.y, -hand_free.z, -hand_free.w)
			end

			hand_free:Lerp(shield, shield_rotation):Normalize()
		end

		write(bones["hand_" .. name], hand, hand_free)
		local home_local = Vec3(sign * 0.55 * EYE_RADIUS, FOOT_HEIGHT, 0.2 * EYE_RADIUS)
		local home = world:TransformVector(home_local)
		local target_foot = world:TransformVector(home_local + lead)
		local foot

		if not grounded then
			side.planted = world:TransformVector(home_local - smoothed * 0.08)
			side.on_ground = false
			side.step_time = nil

			if pose.airborne then side.fall = math.max(side.fall, -pose.vertical_speed) end

			foot = side.planted
		elseif not side.planted or (side.planted - home):GetLength() > LEG_LENGTH * 2 then
			local hit
			side.planted, hit = ground_foot(side, target_foot, owner, scale)
			side.on_ground = hit ~= nil
			side.step_time = nil
			side.fall = 0
			foot = side.planted
		elseif side.fall > 0 then
			local hit
			side.planted, hit = ground_foot(side, side.planted, owner, scale)
			side.on_ground = hit ~= nil

			if hit then impacts.FireFootstep(owner, side.part, hit, side.fall) end

			side.fall = 0
			foot = side.planted
		elseif side.step_time then
			side.step_time = side.step_time + dt / step_duration

			if side.step_time >= 1 then
				local hit
				side.planted, hit = ground_foot(side, target_foot, owner, scale)
				side.on_ground = hit ~= nil

				if hit then
					impacts.FireFootstep(owner, side.part, hit, math.pi * STEP_LIFT / step_duration)
				end

				side.step_time = nil
				foot = side.planted
			else
				ground_foot(side, target_foot, owner, scale)
				local t = side.step_time * side.step_time * (3 - 2 * side.step_time)
				foot = side.step_from + (target_foot - side.step_from) * t
				foot.y = foot.y + math.sin(side.step_time * math.pi) * STEP_LIFT
			end
		else
			-- the ray of a foot that was just put down may not be back yet, and until it is the foot is only as low as
			-- the character was
			if not side.on_ground then
				local lowered, hit = ground_foot(side, side.planted:Copy(), owner, scale)

				if hit then
					side.planted = lowered
					side.on_ground = true
				end
			end

			foot = side.planted
			local gap = math.sqrt((foot.x - target_foot.x) ^ 2 + (foot.z - target_foot.z) ^ 2)
			local other = state.sides[3 - i]

			if gap > trigger and (not other.step_time or gap > trigger * 1.5) then
				side.step_from = foot
				side.step_time = 0
			end
		end

		local foot_local = world_inverse:TransformVector(foot)

		if seat then
			local seat_foot = seat:GetLimbNode(sign == 1 and seat.FootRight or seat.FootLeft)
			local target_local

			if seat_foot then
				local foot_world = seat_foot.transform:GetWorldMatrix()
				target_local = world_inverse:TransformVector(Vec3(foot_world.m30, foot_world.m31, foot_world.m32))
			else
				target_local = Vec3(SEAT_FOOT.x * sign, SEAT_FOOT.y, SEAT_FOOT.z) * scale
			end

			foot_local = foot_local + (target_local - foot_local) * seat_weight

			if seat_weight >= 0.999 then side.planted = nil end
		end

		local knee, ankle = solve(hip, foot_local, LEG_LENGTH * 0.5, LEG_LENGTH * 0.5, knee_pole)
		write_limb(bones["thigh_" .. name], hip, knee)
		write_limb(bones["calf_" .. name], knee, ankle)
		write(bones["foot_" .. name], ankle, foot_yaw)
	end
end

return eye_pose
