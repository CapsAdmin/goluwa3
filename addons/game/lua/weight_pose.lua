local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local aim_follow = import("lua/aim_follow.lua")
local hit_pose = import("lua/hit_pose.lua")
local animations = import("lua/animations.lua")
local aim_pose = import("lua/aim_pose.lua")
local carry_pose = import("lua/carry_pose.lua")
-- what is held is a mass at the end of the arms: it stays behind when the character sets off, turns or jumps, goes on when it
-- stops or lands and is shaken by the steps, and the chest and the hips are pulled along and hold against it. Only what is
-- seen is, nothing gets slower or aims elsewhere from it
local weight_pose = {}
-- the weight that has half of the most it can ever do, so there is no end to how heavy something can be but there is one
-- to how it looks
weight_pose.HalfWeight = 10
-- each from what weighs nothing to what is infinitely heavy.
-- Frequency, Damping = of the spring of the arms, in radians per second
weight_pose.Frequency = {15, 5}
weight_pose.Damping = {0.8, 0.4}
-- how far it gets from where it is held, in meters
weight_pose.Limit = {0.02, 0.2}
-- how much of the way of the hands in a turn it feels
weight_pose.TurnShare = 0.45
-- what it does while nothing moves: how far it hangs down and is held closer, how far the chest leans back and the hips sink
weight_pose.Sag = 0.09
weight_pose.Near = 0.07
weight_pose.LeanBack = math.rad(16)
weight_pose.Sink = 0.06
weight_pose.Droop = math.rad(6)
-- what a meter of it does to the chest in radians, only half of it is seen, and to the hips in meters
weight_pose.ChestPitch = 4
weight_pose.ChestYaw = 6
weight_pose.ChestRoll = 3
weight_pose.HipSide = 0.35
weight_pose.HipDrop = 0.6
weight_pose.MuzzlePitch = 1.2
-- how much of the way of a swing it feels, how far from the hand the mass of what is swung is, and how far a meter of
-- being behind turns it, in radians
weight_pose.SwingShare = 0.18
weight_pose.SwingReach = 0.8
weight_pose.SwingTurn = 3.2
-- a swing is where it belongs when it hits: how much of being behind is gone then, and for how many seconds around it
weight_pose.HitFocus = 0.75
weight_pose.HitTime = 0.07
local REACH = 0.5
local MAX_TURN = 12
local MAX_BOB = 1.5
local MAX_SWING = 25
-- more than that in a frame is somebody who was put somewhere else
local MAX_JUMP = 14
local FADE = 8
local MAX_STEP = 1 / 240
local MAX_TIME = 0.1

function weight_pose.New()
	return {
		-- how much of all this there is, 0 to 1
		heft = 0,
		-- where it is from where it is held and how fast it gets there, along the axes of the world
		offset = Vec3(),
		velocity = Vec3(),
		-- how fast the hands went last frame
		seen = Vec3(),
		seen_yaw = nil,
		seen_pitch = nil,
		seen_hips = nil,
		-- where it is seen, in the frame of the legs
		hand = Vec3(),
		-- the same with how it hangs, which is what the hands are moved by in aim_pose.lua
		shown = Vec3(),
		-- what turns the chest and what is held, in the frame of the legs as well
		torso = Quat(0, 0, 0, 1),
		blade = Quat(0, 0, 0, 1),
		-- how much of it is a move that has the weapon, and where that has its mass in front of who looks ahead
		swing = 0,
		seen_mass = Vec3(),
	}
end

local function mix(range, t)
	return range[1] + (range[2] - range[1]) * t
end

local function wrap(angle)
	return (angle + math.pi) % (math.pi * 2) - math.pi
end

-- a move that swings the weapon has it, one that holds on to somebody has to stay on them
local function has_swing(pose)
	if
		pose.state_args.roll ~= nil or
		animations.IsTumbling(pose) or
		animations.GetWeight(pose, "block") >= 0.001
	then
		return false
	end

	for _, inst in ipairs(pose.anims) do
		if inst.def.PoseWeapon and inst.def.Locks then
			for _, lock in ipairs(inst.def.Locks) do
				if inst.phase >= lock[1] and inst.phase <= lock[2] then return false end
			end
		end
	end

	return animations.PosesWeapon(pose)
end

-- 1 when a swing hits
local function get_hit(pose)
	local most = 0

	for _, inst in ipairs(pose.anims) do
		if inst.def.PoseWeapon and inst.def.Events then
			for _, event in ipairs(inst.def.Events) do
				if event.Type == "hit" then
					local away = (inst.phase - event.At) * inst.duration / weight_pose.HitTime
					most = math.max(most, math.exp(-away * away) * inst.weight)
				end
			end
		end
	end

	return most
end

local AHEAD = Quat(0, 0, 0, 1)
local FORWARD = Vec3(0, 0, -1)
local wrist, held = Quat(), Quat()
local hand_keys = {0, 0, 0, 0, 0, 0}
local mass, shift, load, spin = Vec3(), Vec3(), Vec3(), Vec3()

local function set_load(out, aim)
	aim_pose.SetWrist(wrist, hand_keys[4], hand_keys[5], hand_keys[6])
	held:SetMul(aim, wrist)
	return Quat.SetVecMul(out, held, FORWARD)
end

-- where the keys of a move have the mass, for somebody who looks ahead
local function get_mass(pose)
	local aim = aim_pose.GetAim(pose, AHEAD)
	aim_pose.GetHand(pose, hand_keys)
	set_load(mass, aim)
	shift:Set(hand_keys[1], hand_keys[2], hand_keys[3])
	Quat.SetVecMul(load, aim, shift)
	local reach = weight_pose.SwingReach
	return mass:Set(mass.x * reach + load.x, mass.y * reach + load.y, mass.z * reach + load.z)
end

-- which way from the body it is, in the frame of the legs
local function get_load(pose, carried)
	aim_pose.GetHand(pose, hand_keys)
	set_load(load, aim_pose.GetHoldAim(pose, aim_pose.GetAim(pose, pose.hold_aim)))

	if carried > 0 then
		local holder = pose.Owner.weapon_holder
		local right = holder and holder:GetWeapon("right")
		local def = carry_pose.Get(right and right.weapon)

		if def then
			load:Set(
				math.lerp(carried, load.x, def.Blade.x),
				math.lerp(carried, load.y, def.Blade.y),
				math.lerp(carried, load.z, def.Blade.z)
			)
		end
	end

	return load
end

local speed = Vec3()

-- velocity is that of the character, for one of the reference size
function weight_pose.Update(state, pose, yaw, pitch, velocity, allowed, dt)
	local swings = has_swing(pose)
	local weight = allowed and
		(
			swings or
			aim_follow.HasAim(pose)
		)
		and
		aim_follow.GetWeight(pose) or
		0
	-- on the back it weighs nothing
	local target = weight / (weight + weight_pose.HalfWeight) * animations.GetWeight(pose, "hold")
	state.heft = state.heft + (target - state.heft) * (1 - math.exp(-FADE * dt))

	if state.heft < 0.001 or dt <= 0 then
		if dt > 0 then
			state.seen_yaw = nil
			state.offset:Set(0, 0, 0)
			state.velocity:Set(0, 0, 0)
			state.hand:Set(0, 0, 0)
			state.shown:Set(0, 0, 0)
			state.swing = 0
			state.torso:Identity()
			state.blade:Identity()
		end

		return
	end

	local heft, hips = state.heft, pose.hips_height
	local first = state.seen_yaw == nil
	local turn = first and 0 or math.clamp(wrap(yaw - state.seen_yaw) / dt, -MAX_TURN, MAX_TURN)
	local tilt = first and 0 or math.clamp((pitch - state.seen_pitch) / dt, -MAX_TURN, MAX_TURN)
	local bob = hips and
		state.seen_hips and
		math.clamp((hips - state.seen_hips) / dt, -MAX_BOB, MAX_BOB) or
		0
	state.seen_yaw, state.seen_pitch, state.seen_hips = yaw, pitch, hips
	local reach = REACH * weight_pose.TurnShare
	speed:Set(
		velocity.x - math.cos(yaw) * turn * reach,
		velocity.y + bob + tilt * reach,
		velocity.z + math.sin(yaw) * turn * reach
	)
	local keyed, seen_mass = get_mass(pose), state.seen_mass

	if not first then
		local share = weight_pose.SwingShare / dt
		local x, y, z = (keyed.x - seen_mass.x) * share,
		(keyed.y - seen_mass.y) * share,
		(keyed.z - seen_mass.z) * share
		local most = MAX_SWING * weight_pose.SwingShare
		local scale = most / math.max(math.sqrt(x * x + y * y + z * z), most)
		local s, c = math.sin(yaw), math.cos(yaw)
		speed:Set(
			speed.x + (x * c + z * s) * scale,
			speed.y + y * scale,
			speed.z + (z * c - x * s) * scale
		)
	end

	seen_mass:Set(keyed.x, keyed.y, keyed.z)
	state.swing = state.swing + (
			(
				swings and
				1 or
				0
			) - state.swing
		) * (
			1 - math.exp(-FADE * 2 * dt)
		)
	local offset, moving, seen = state.offset, state.velocity, state.seen
	local x, y, z = speed.x - seen.x, speed.y - seen.y, speed.z - seen.z
	seen:Set(speed.x, speed.y, speed.z)

	if not first and x * x + y * y + z * z < MAX_JUMP * MAX_JUMP then
		moving:Set(moving.x - x, moving.y - y, moving.z - z)
	end

	local w, damping, limit = mix(weight_pose.Frequency, heft),
	mix(weight_pose.Damping, heft),
	mix(weight_pose.Limit, heft)
	local time = math.min(dt, MAX_TIME)
	local count = math.ceil(time / MAX_STEP)
	local step = time / count

	for _ = 1, count do
		local pull, drag = w * w, 2 * damping * w
		moving:Set(
			moving.x - (offset.x * pull + moving.x * drag) * step,
			moving.y - (offset.y * pull + moving.y * drag) * step,
			moving.z - (offset.z * pull + moving.z * drag) * step
		)
		offset:Set(offset.x + moving.x * step, offset.y + moving.y * step, offset.z + moving.z * step)
	end

	-- comes to the limit slower and slower instead of stopping at it
	local length = math.sqrt(offset.x * offset.x + offset.y * offset.y + offset.z * offset.z)
	local scale = length > 1e-6 and limit * (1 - math.exp(-length / limit)) / length or 1
	yaw = yaw + pose.turn.offset
	local s, c = math.sin(yaw), math.cos(yaw)
	state.hand:Set(
		(offset.x * c - offset.z * s) * scale,
		offset.y * scale,
		(offset.x * s + offset.z * c) * scale
	)
	local first_person = pose:IsFirstPerson()
	local hand, amount = state.hand, first_person and aim_follow.FirstPerson or 1
	local swing, carried = state.swing, animations.GetWeight(pose, "carry")
	-- the poses of a move and of a run have how it is held in them
	local rest = heft * (1 - swing) * (1 - carried)
	local late = amount * (1 - get_hit(pose) * weight_pose.HitFocus)
	state.shown:Set(
		hand.x * late,
		hand.y * late - weight_pose.Sag * rest * amount,
		hand.z * late + weight_pose.Near * rest * amount
	)
	state.torso:Identity()
	state.blade:Identity()
	local to = get_load(pose, carried)
	-- around where the body is, what is at the end of it pulls it along
	spin:Set(
		to.y * hand.z - to.z * hand.y,
		to.z * hand.x - to.x * hand.z,
		to.x * hand.y - to.y * hand.x
	)

	if not first_person then
		hit_pose.Turn(
			state.torso,
			(spin.x + hand.z) * weight_pose.ChestPitch * heft + weight_pose.LeanBack * rest,
			spin.y * weight_pose.ChestYaw * heft,
			(spin.z * weight_pose.ChestPitch - hand.x * weight_pose.ChestRoll) * heft
		)
	end

	-- a shot is on the aim
	local left = first_person and
		0 or
		1 - math.clamp(pose.follow.shot / aim_follow.ShotTime, 0, 1)
	local droop = weight_pose.Droop * rest * left
	local turned = weight_pose.SwingTurn * swing * late
	local pitched = weight_pose.MuzzlePitch * (1 - swing) * left
	hit_pose.Turn(
		state.blade,
		spin.x * (turned + pitched) + to.z * droop,
		spin.y * turned,
		spin.z * (turned + pitched) - to.x * droop
	)
end

local function is_seen(state, pose)
	return state.heft >= 0.001 and not pose:IsFirstPerson()
end

local shifted = {0, 0, 0, 0, 0, 0}

function weight_pose.GetPelvis(state, pose, shift)
	if not is_seen(state, pose) then return shift end

	local hand = state.hand
	local heft = state.heft * (1 - animations.GetWeight(pose, "air"))

	for i = 1, 6 do
		shifted[i] = shift and shift[i] or 0
	end

	shifted[1] = shifted[1] - hand.x * weight_pose.HipSide * heft
	shifted[2] = shifted[2] + (
			math.min(hand.y, 0) * weight_pose.HipDrop - weight_pose.Sink
		) * heft
	return shifted
end

return weight_pose
