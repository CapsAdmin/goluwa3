local animations = import("lua/animations.lua")
local body_pose = import("lua/body_pose.lua")
local HOLD_SPEED = 1
local RUN_SPEED = 4
local footwork = {}
local braced = body_pose.NewFrame()
braced.absolute = true
local pushed = body_pose.NewFrame()
pushed.reach = false
local value = {0}

local function sample(keys, time)
	return animations.SampleKeys(keys, time, value, 1)[1]
end

local function set(out, a, b, c, d, e, f)
	out[1], out[2], out[3], out[4], out[5], out[6] = a, b, c, d, e, f
end

-- which way the character goes in its own space, kept once it has almost stopped
function footwork.UpdateDirection(inst, pose)
	local speed = math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2)

	if not inst.to_x or inst.on and speed > HOLD_SPEED then
		inst.to_x, inst.to_z = 0, -1

		if speed > 0.01 then
			inst.to_x, inst.to_z = pose.right_speed / speed, -pose.forward_speed / speed
		end
	end

	return inst.to_x, inst.to_z
end

-- the leg that goes ahead: the one on that side, or the one that is there already
function footwork.GetLead(inst, bones, x, z)
	if not inst.lead then
		if math.abs(x) > 0.5 then
			inst.lead = x > 0 and "r" or "l"
		else
			local r, l = bones.foot_r, bones.foot_l
			inst.lead = (r.m30 - l.m30) * x + (r.m32 - l.m32) * z > 0 and "r" or "l"
		end
	end

	return inst.lead, inst.lead == "r" and 1 or -1
end

-- goes on one stretched leg, leaning away from where it is going
local function brace(bones, inst, pose, def)
	local x, z = footwork.UpdateDirection(inst, pose)
	local lead, sign = footwork.GetLead(inst, bones, x, z)
	local other = lead == "r" and "l" or "r"
	local spread = def.Spread * sign
	local lean = def.Lean
	local twist = -sign * z * def.Twist
	set(
		braced.pelvis,
		-x * def.Behind,
		def.Hips,
		-z * def.Behind,
		-z * lean,
		twist,
		x * lean
	)
	set(braced.spine, def.Curl, -twist * 0.8, 0)
	set(braced.head, def.Nod + z * lean * 0.5, -twist * 0.2, -x * lean * 0.5)
	set(braced["arm_" .. lead], unpack(def.LeadArm))
	set(braced["arm_" .. other], unpack(def.OtherArm))
	set(braced["foot_" .. lead], x * def.Ahead + spread, 0, z * def.Ahead, 0)
	set(braced["foot_" .. other], x * def.Under - spread, 0, z * def.Under, 0)
	body_pose.Apply(bones, braced, inst.weight, pose)
end

local TAKEOFF_TIME = 0.34
-- the body is off the ground at once, so the squat, the push and the stretch are shown while it already rises:
-- the hips are held back and the pushing leg stays where it left the ground
local HIPS = {{0, -0.2}, {0.04, -0.25}, {0.1, -0.08}, {0.18, 0.03}, {TAKEOFF_TIME, 0}}
local CURL = {{0, -0.45}, {0.05, -0.4}, {0.15, 0.22}, {TAKEOFF_TIME, 0}}
local PLANT = {{0, 1}, {0.07, 1}, {0.2, 0}}
local SWING = {{0, -0.8}, {0.05, -0.6}, {0.16, 1}, {TAKEOFF_TIME, 0.4}}
local KNEE = {{0, 0}, {0.14, 1}, {TAKEOFF_TIME, 0}}
local LATE = 0.02
local MAX_STRETCH = 0.36

local function take_off(bones, inst, pose)
	local time = inst.time
	local size = body_pose.GetSize(bones)
	local step = inst.stepped and time - inst.stepped or LATE
	inst.stepped = time

	if not inst.plant_r then
		inst.x, inst.y, inst.z = 0, 0, 0
		inst.run = math.min(math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2) / RUN_SPEED, 1)
		inst.push = bones.foot_r.m31 < bones.foot_l.m31 and "r" or "l"

		for _, side in ipairs{"r", "l"} do
			local foot = bones["foot_" .. side]
			inst["plant_" .. side] = {foot.m30, foot.m31, foot.m32}
		end
	end

	inst.x = inst.x - pose.right_speed * step
	inst.y = inst.y - pose.vertical_speed * step
	inst.z = inst.z + pose.forward_speed * step
	local stretch = math.min(MAX_STRETCH * size / math.max(math.sqrt(inst.x ^ 2 + inst.z ^ 2), 1e-3), 1)
	local swing, knee = sample(SWING, time), sample(KNEE, time)

	for _, side in ipairs{"r", "l"} do
		local pushes = side == inst.push
		local plant = sample(PLANT, time) * (pushes and 1 or 1 - inst.run) / size
		local lift = pushes and 0 or knee * inst.run
		local from, foot = inst["plant_" .. side], bones["foot_" .. side]
		set(
			pushed["foot_" .. side],
			(from[1] + inst.x * stretch - foot.m30) * plant,
			(from[2] + inst.y - foot.m31) * plant + lift * 0.18,
			(from[3] + inst.z * stretch - foot.m32) * plant - lift * 0.12,
			-plant * time * 6
		)
		local arm = pushes and swing or swing * (1 - inst.run * 1.5)
		set(pushed["arm_" .. side], arm, math.abs(swing) * 0.25, 0.4)
	end

	set(pushed.pelvis, 0, sample(HIPS, time), 0, 0, 0, 0)
	set(pushed.spine, sample(CURL, time), 0, 0)
	body_pose.Apply(bones, pushed, inst.weight, pose)
end

local TUCK_SPEED = 3.5
local FALL_SPEED = 5
local flying = body_pose.NewFrame()
flying.reach = false

-- the legs fold over the top of the jump and part again for the ground, the arms float up in the fall
function footwork.Fly(bones, inst, pose)
	local x, z = footwork.UpdateDirection(inst, pose)
	local lead = footwork.GetLead(inst, bones, x, z)
	local other = lead == "r" and "l" or "r"

	if pose.airborne or not inst.fall then
		inst.tuck = math.max(1 - math.abs(pose.vertical_speed) / TUCK_SPEED, 0)
		inst.fall = math.clamp(-pose.vertical_speed / FALL_SPEED, 0, 1)
		inst.run = math.min(math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2) / RUN_SPEED, 1)
	end

	local tuck, fall, run = inst.tuck, inst.fall, inst.run
	local behind = -run * (0.12 * tuck + 0.26 * fall)
	set(flying["foot_" .. lead], 0, 0.12 * tuck + 0.03 * fall, 0, 0)
	set(
		flying["foot_" .. other],
		x * behind,
		0.2 * tuck + 0.1 * fall * run,
		z * behind,
		-0.5 * run * (tuck + fall)
	)
	set(flying["arm_" .. lead], -0.3 * fall * run, 0.25 * tuck + 0.75 * fall, 0.3 * tuck)
	set(flying["arm_" .. other], 0.4 * tuck + 0.3 * fall, 0.2 * tuck + 0.6 * fall, 0.3 * tuck)
	set(flying.spine, -0.2 * tuck, 0, 0)
	-- nobody who is thrown keeps their legs under them
	inst.thrown = animations.GetWeight(pose, "thrown")
	body_pose.Apply(bones, flying, inst.weight * (1 - inst.thrown), pose)
end

local SKID = {
	Hips = 0.5,
	Behind = 0.08,
	Ahead = 0.4,
	Under = -0.1,
	Spread = 0.1,
	Lean = 0.38,
	Twist = 0.45,
	Curl = -0.45,
	Nod = 0.2,
	LeadArm = {-0.5, 0.7, 0.5},
	OtherArm = {0.9, 0.45, 0.4},
}
local SLIDE = {
	Hips = 0.24,
	Behind = 0.12,
	Ahead = 0.52,
	Under = 0.05,
	Spread = 0.08,
	Lean = 0.6,
	Twist = 0.5,
	Curl = 0.45,
	Nod = -0.25,
	LeadArm = {0.3, 0.7, 0.3},
	OtherArm = {-1.1, 0.7, 0},
}
-- low over wide feet, the leg on that side reaches and the other one has pushed off
local STEP = {
	Hips = 0.55,
	Behind = -0.05,
	Ahead = 0.3,
	Under = -0.3,
	Spread = 0.05,
	Lean = 0.16,
	Twist = 0.25,
	Curl = -0.3,
	Nod = 0.15,
	LeadArm = {-0.2, 0.5, 0.5},
	OtherArm = {0.4, 0.4, 0.5},
}
footwork.Animations = {
	step = {
		Kind = "state",
		Enter = 0.05,
		Exit = 0.16,
		Locomotion = false,
		Bones = function(bones, inst, pose)
			brace(bones, inst, pose, STEP)
		end,
	},
	skid = {
		Kind = "state",
		Enter = 0.07,
		-- longer than the turn takes, so the character runs out of the crouch instead of standing up first
		Exit = 0.3,
		Locomotion = false,
		Bones = function(bones, inst, pose)
			brace(bones, inst, pose, SKID)
		end,
	},
	slide = {
		Kind = "state",
		Enter = 0.1,
		Exit = 0.2,
		Locomotion = false,
		Bones = function(bones, inst, pose)
			brace(bones, inst, pose, SLIDE)
		end,
	},
	takeoff = {
		Kind = "action",
		Passive = true,
		Restart = true,
		Duration = TAKEOFF_TIME,
		Exit = 0.12,
		Bones = take_off,
	},
}
return footwork
