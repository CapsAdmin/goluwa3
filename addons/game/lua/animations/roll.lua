local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local UNIT = import("goluwa/static_world/units.lua").meters
local character_scale = import("lua/character_scale.lua")
local animations = import("lua/animations.lua")
local clip_redirect = import("lua/clip_redirect.lua")
local PIVOT = 0.4
local PIVOT_FORWARD = 0.2
local PIVOT_HEIGHT = 0.15
local TURN = math.pi * 2
local RATE = 13
local REFERENCE_SPEED = 220 * UNIT
local SURGE = 0.3
local DRIFT = 0.12
local EASE = math.pi / 2
local BLEND_RATE = 8
-- how low it stays at the end of the turn, where the legs are still folded
local TUCKED = 0.55
local LOOK_PITCH = -1.1
local HUNCH = -0.1875
local HEAD_TUCK = -0.1125
local THIGH = 0.525
local CALF = -0.75
local UPPER_ARM = 0.3375
local FOREARM = 0.4125
local WOBBLE = 0.35
local AXES = {
	forward = {"RotatePitch", -1},
	back = {"RotatePitch", 1},
	left = {"RotateRoll", 1},
	right = {"RotateRoll", -1},
}
local UPPER = {
	"spine",
	"chest",
	"back",
	"neck",
	"head",
	"clavicle_r",
	"upperarm_r",
	"forearm_r",
	"hand_r",
	"clavicle_l",
	"upperarm_l",
	"forearm_l",
	"hand_l",
}
local HEAD = {"head"}
local LEG_R = {"thigh_r", "calf_r", "foot_r"}
local LEG_L = {"thigh_l", "calf_l", "foot_l"}
local ARM_R = {"upperarm_r", "forearm_r", "hand_r"}
local ARM_L = {"upperarm_l", "forearm_l", "hand_l"}
local LOWER_LEG_R = {"calf_r", "foot_r"}
local LOWER_LEG_L = {"calf_l", "foot_l"}
local FOREARM_R = {"forearm_r", "hand_r"}
local FOREARM_L = {"forearm_l", "hand_l"}
local pivot = Vec3(0, PIVOT, 0) + Quat(0, 0, 0, 1):GetForward() * PIVOT_FORWARD
local look = Quat()
-- with a clip of a roll nothing is turned here but the way it goes, as there is only one forward. Where in the clip it is
-- (seconds) over the turn, and over getting up from it. Backwards it is played in reverse, which ends on the feet
local CLIP_TIME = 0.65
local CLIP_KEYS = {{0, 0.1}, {1, 0.9, ease = "linear"}}
local CLIP_BACK_KEYS = {{0, 0.95}, {1, 0.05, ease = "linear"}}
local CLIP_UP_KEYS = {{0, 0.9}, {1, 1.3, ease = "linear"}}
local CLIP_YAW = {left = math.pi / 2, right = -math.pi / 2}
-- how much it is turned to the side over the turn
local CLIP_TURN = {{0, 0}, {0.2, 1}, {0.75, 1}, {1, 0}}
-- whoever goes on moving gets up while doing so
local UP_SPEED = 1
local UP_MOVING = 0.35
local sampled = {0}

local function find_clip(clips)
	local name, redirect = clip_redirect.Resolve("roll", "roll", clips)
	return redirect and clips[name] and name or nil
end

local function apply_turn(inst, target)
	local axis = AXES[inst.arg]
	target[axis[1]](target, axis[2] * ((inst.cycle + math.pi) % TURN - math.pi))
end

return {
	roll = {
		BoneKeys = {
			Time = "cycle",
			{
				Pivot = "waist",
				Chain = UPPER,
				Pitch = HUNCH,
				Wobble = WOBBLE,
				Frequency = 1,
				Offset = 1.3,
			},
			{
				Pivot = "neck",
				Chain = HEAD,
				Pitch = HEAD_TUCK,
				Wobble = WOBBLE,
				Frequency = 2,
				Offset = 2.6,
			},
			{
				Pivot = "thigh_r",
				Chain = LEG_R,
				Pitch = THIGH,
				Wobble = WOBBLE,
				Frequency = 1,
				Offset = 3.9,
			},
			{
				Pivot = "calf_r",
				Chain = LOWER_LEG_R,
				Pitch = CALF,
				Wobble = WOBBLE,
				Frequency = 3,
				Offset = 5.2,
			},
			{
				Pivot = "thigh_l",
				Chain = LEG_L,
				Pitch = THIGH,
				Wobble = WOBBLE,
				Frequency = 2,
				Offset = 6.5,
			},
			{
				Pivot = "calf_l",
				Chain = LOWER_LEG_L,
				Pitch = CALF,
				Wobble = WOBBLE,
				Frequency = 3,
				Offset = 7.8,
			},
			{
				Pivot = "upperarm_r",
				Chain = ARM_R,
				Pitch = UPPER_ARM,
				Wobble = WOBBLE,
				Frequency = 1,
				Offset = 9.1,
			},
			{
				Pivot = "forearm_r",
				Chain = FOREARM_R,
				Pitch = FOREARM,
				Wobble = WOBBLE,
				Frequency = 2,
				Offset = 10.4,
			},
			{
				Pivot = "upperarm_l",
				Chain = ARM_L,
				Pitch = UPPER_ARM,
				Wobble = WOBBLE,
				Frequency = 3,
				Offset = 11.7,
			},
			{
				Pivot = "forearm_l",
				Chain = FOREARM_L,
				Pitch = FOREARM,
				Wobble = WOBBLE,
				Frequency = 1,
				Offset = 13,
			},
		},
		Kind = "state",
		Enter = 0.15,
		Exit = 0.2,
		Period = TURN,
		Crouch = true,
		Locomotion = false,
		Legs = false,
		Sequence = function(inst, suffix, clips)
			inst.clip = find_clip(clips)
			inst.tumbling = inst.clip ~= nil and not inst.settled

			if inst.tumbling then return inst.clip end
		end,
		Cycle = function(inst, duration)
			if not inst.clip then return end

			local keys = inst.arg == "back" and CLIP_BACK_KEYS or CLIP_KEYS
			return animations.SampleKeys(keys, inst.cycle / TURN, sampled, 1)[1] / duration
		end,
		Settled = function(inst, pose)
			inst.tumbling = false

			if pose:IsCrouching() then return end

			if not inst.clip then
				pose:Trigger("get_up", 1)
			elseif inst.arg ~= "back" then
				pose:Trigger("roll_up", 1)
			end
		end,
		Advance = function(inst, pose, dt)
			local speed = math.clamp(
				math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2) / REFERENCE_SPEED,
				0.9,
				1.25
			)

			if inst.clip then
				return math.min(TURN / CLIP_TIME * speed * dt, TURN - inst.cycle)
			end

			local turn = RATE * speed * dt * (
					1 - SURGE * math.cos(inst.cycle) + DRIFT * math.sin(inst.time * 3 + pose.seed * TURN)
				)
			-- once around, however long the character keeps going
			return math.min(turn, TURN - inst.cycle)
		end,
		Aim = function(inst, aim)
			look:Identity()

			if not inst.clip then look:RotatePitch(LOOK_PITCH) end

			return aim:GetLerped(inst.weight, look)
		end,
		View = apply_turn,
		Body = function(inst, pose, position, base)
			if inst.clip then
				local yaw = CLIP_YAW[inst.arg]

				if yaw then
					base:RotateYaw(yaw * animations.SampleKeys(CLIP_TURN, inst.cycle / TURN, sampled, 1)[1])
				end

				return
			end

			local turned = base:Copy()
			apply_turn(inst, turned)
			local target = math.min(inst.cycle / EASE, TUCKED + (TURN - inst.cycle) / EASE, 1)
			local blend = inst.blend

			if blend then
				blend = math.approach(blend, target, BLEND_RATE * (inst.time - inst.blend_time))
			else
				blend = target
			end

			inst.blend = blend
			inst.blend_time = inst.time
			local height = math.lerp(blend, PIVOT, PIVOT_HEIGHT)
			local moved = position + (
					base:VecMul(pivot) + Vec3(0, height - PIVOT, 0) - turned:VecMul(pivot)
				) * (
					character_scale.Get(pose.Owner)
				)
			position:Set(moved.x, moved.y, moved.z)
			base:Set(turned.x, turned.y, turned.z, turned.w)
		end,
	},
	roll_up = {
		Kind = "action",
		Passive = true,
		Duration = 0.45,
		Exit = 0.15,
		Loop = false,
		Sequence = function(inst, suffix, clips)
			if inst.phase > UP_MOVING and (inst.ground_speed or 0) > UP_SPEED then return end

			return find_clip(clips)
		end,
		Cycle = function(inst, duration)
			return animations.SampleKeys(CLIP_UP_KEYS, inst.phase, sampled, 1)[1] / duration
		end,
		Bones = function(bones, inst, pose)
			inst.ground_speed = math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2)
		end,
	},
	get_up = {
		Kind = "action",
		Passive = true,
		Duration = 0.5,
		Exit = 0.15,
		Speed = 1.4,
		Loop = false,
		Crouch = true,
		Sequence = function(inst, suffix, clips)
			if clips.Crouch_to_stand then return "Crouch_to_stand" end
		end,
	},
}
