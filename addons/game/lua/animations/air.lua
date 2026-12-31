local UNIT = import("goluwa/static_world/units.lua").meters
local animations = import("lua/animations.lua")
local body_pose = import("lua/body_pose.lua")
local clip_redirect = import("lua/clip_redirect.lua")
local footwork = import("lua/animations/footwork.lua")
local REFERENCE_SPEED = 200 * UNIT
local MAX_RATIO = 1.5
local TILT = 0.3
local FLIP_SPEED = 2.5
local BODY = {
	"body",
	"waist",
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
	"thigh_r",
	"calf_r",
	"foot_r",
	"thigh_l",
	"calf_l",
	"foot_l",
}

local function get_flip(inst, pose)
	if pose.airborne or not inst.flip then
		inst.flip = math.clamp(pose.air_up / FLIP_SPEED, -1, 1)
	end

	return inst.flip
end

local function tilt_pitch(inst, pose)
	return -math.clamp(pose.air_forward / REFERENCE_SPEED, -MAX_RATIO, MAX_RATIO) * TILT * get_flip(inst, pose)
end

local function tilt_roll(inst, pose)
	return -math.clamp(pose.air_right / REFERENCE_SPEED, -MAX_RATIO, MAX_RATIO) * TILT * get_flip(inst, pose)
end

-- how far down the legs give, over the time the landing takes
local GIVE = {{0, 0.3}, {0.12, 1}, {0.3, 0.9}, {0.75, -0.08}, {1, 0}}
local HOLD = {{0, 0.4}, {0.1, 1}, {0.6, 1}, {1, 0}}
local HARD_FROM = 0.55
local HARD_TO = 0.8
local MOVING_SPEED = 3
local STILL_SPEED = 0.5
local soft = body_pose.NewFrame()
-- a drop from high up onto one knee and one hand
local hard = body_pose.NewFrame()
hard.absolute = true
hard.pelvis = {0, 0.31, 0.02, -0.55, 0.3, 0}
hard.spine = {-0.75, 0.1, 0}
hard.head = {0.75, -0.2, 0}
hard.arm_r = {-1.1, 0.8, 0.2}
hard.arm_l = {1, 0.1, 0.1}
hard.foot_r = {0.14, 0, -0.2, 0}
hard.foot_l = {-0.14, 0, 0.3, 0}
local value = {0}

local function land(bones, inst, pose)
	local strength = inst.strength
	local fade = inst.weight / strength
	inst.ground_speed = math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2)

	if not inst.moving then
		inst.moving = math.min(inst.ground_speed / MOVING_SPEED, 1)
	end

	local give = animations.SampleKeys(GIVE, inst.phase, value, 1)[1]
	local open = math.max(give, 0)
	soft.pelvis[2] = -(0.09 + 0.35 * strength) * give
	soft.pelvis[4] = -0.25 * strength * give
	soft.spine[1] = -(0.2 + 0.6 * strength) * give
	soft.head[1] = (0.1 + 0.4 * strength) * give
	soft.arm_r[1], soft.arm_l[1] = -0.35 * open, -0.35 * open
	soft.arm_r[2], soft.arm_l[2] = (0.3 + 0.5 * strength) * open, (0.3 + 0.5 * strength) * open
	soft.arm_r[3], soft.arm_l[3] = 0.4 * open, 0.4 * open
	local heavy = math.clamp((strength - HARD_FROM) / (HARD_TO - HARD_FROM), 0, 1) * (
			1 - inst.moving
		)
	body_pose.Apply(bones, soft, fade * (1 - heavy), pose)
	body_pose.Apply(
		bones,
		hard,
		fade * heavy * animations.SampleKeys(HOLD, inst.phase, value, 1)[1],
		pose
	)
end

return {
	air = {
		Bones = footwork.Fly,
		BoneKeys = {{Pivot = "body", Chain = BODY, Pitch = tilt_pitch, Roll = tilt_roll}},
		Kind = "state",
		Enter = 0.08,
		Exit = 0.15,
		Loop = false,
		Sequence = function(inst, suffix, clips)
			if not inst.on or inst.weight <= 0.5 or inst.thrown and inst.thrown > 0.5 then
				return
			end

			local start, start_redirect = clip_redirect.Resolve("jump_start", "jump_holding_jump", clips)

			if clips[start] then
				if
					inst.time < clips[start].Duration - (
						start_redirect and
						start_redirect.StartTime or
						0
					)
				then
					inst.redirect = start_redirect
					return start
				end

				local loop, loop_redirect = clip_redirect.Resolve("jump_loop", "jump_holding_glide", clips)
				inst.redirect = loop_redirect
				return loop
			end

			return "jump_" .. (suffix == "all" and "passive" or suffix)
		end,
	},
	land = {
		Kind = "action",
		Passive = true,
		Duration = 0.7,
		Cutoff = function(strength)
			return 0.35 + 0.65 * strength
		end,
		Exit = 0.2,
		Speed = 1.4,
		Loop = false,
		Crouch = true,
		Sequence = function(inst, suffix, clips)
			-- the clip stands on the spot, whoever goes on moving is shown moving
			if (inst.ground_speed or math.huge) > STILL_SPEED then return end

			if inst.weight > inst.strength * 0.25 then
				local name, redirect = clip_redirect.Resolve("land", "jump_holding_land", clips)

				if redirect and clips[name] then
					inst.redirect = redirect
					return name
				end
			end
		end,
		Bones = land,
	},
}
