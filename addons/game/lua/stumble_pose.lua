local animations = import("lua/animations.lua")
local body_pose = import("lua/body_pose.lua")
local character_scale = import("lua/character_scale.lua")
-- a character that is hit hard folds around the blow, is carried off its feet by it, catches itself over a few
-- steps and straightens up. There is one stumble for each way it can be pushed, the same every time
local stumble_pose = {}
stumble_pose.Duration = 1.1
-- how much of the duration the push carries the character for
stumble_pose.Travel = 0.72
local ROWS = 44
local TRACKS = {pelvis = 6, spine = 3, head = 3, arm_r = 3, arm_l = 3}
-- The keys are in seconds, meters and radians in the frame of the character: x is right, z is back. A positive
-- pitch leans back (and swings an arm forward), a positive yaw turns left and a positive roll leans left.
-- Arms are {forward, out, elbow}. A step is {lifts, lands, x, z, height}: where the foot lands from where it
-- would stand under the body, which has traveled some of the way by then
local stumbles = {
	-- hit in the belly
	back = {
		pelvis = {
			{0, 0, -0.03, 0.07, -0.12, 0, 0},
			{0.07, 0, -0.06, 0.13, -0.15, 0.05, 0},
			{0.22, 0.02, -0.08, 0.1, 0.25, 0.15, -0.05},
			{0.42, 0.02, -0.16, 0.04, 0.42, 0.05, 0.06},
			{0.62, 0, -0.2, 0, 0.12, -0.12, 0.03},
			{0.85, 0, -0.08, -0.02, -0.1, -0.04, 0},
			{1.1, 0, 0, 0, 0, 0, 0},
		},
		spine = {
			{0, -0.7, 0, 0},
			{0.07, -1, 0, 0},
			{0.22, -0.35, 0.1, 0},
			{0.42, 0.15, -0.1, 0},
			{0.62, -0.4, -0.05, 0},
			{0.85, -0.25, 0, 0},
			{1.1, 0, 0, 0},
		},
		head = {
			{0, -0.1, 0, 0},
			{0.07, -0.35, 0, 0},
			{0.22, -0.3, 0, 0.1},
			{0.42, -0.35, 0.1, 0},
			{0.62, 0.05, 0, 0},
			{0.85, 0.15, 0, 0},
			{1.1, 0, 0, 0},
		},
		arm_r = {
			{0, 1, 0.2, 0.3},
			{0.07, 1.3, 0.3, 0.3},
			{0.22, 0.9, 0.8, 0.5},
			{0.42, 0.6, 1.5, 0.4},
			{0.62, 0.7, 0.7, 0.7},
			{0.85, 0.2, 0.3, 0.5},
			{1.1, 0, 0, 0},
		},
		arm_l = {
			{0, 0.9, 0.25, 0.3},
			{0.07, 1.2, 0.35, 0.3},
			{0.22, 1.3, 0.6, 0.4},
			{0.42, 1.4, 1, 0.3},
			{0.62, 0.3, 1, 0.6},
			{0.85, 0.3, 0.3, 0.4},
			{1.1, 0, 0, 0},
		},
		foot_r = {{0.02, 0.15, 0.03, 0.24, 0.07}, {0.42, 0.57, 0.02, 0.02, 0.06}},
		foot_l = {{0.14, 0.33, -0.05, 0.36, 0.1}, {0.68, 0.84, 0, 0, 0.05}},
	},
	-- hit in the back
	forward = {
		pelvis = {
			{0, 0, -0.02, -0.07, 0.1, 0, 0},
			{0.07, 0, -0.04, -0.14, 0.18, -0.05, 0},
			{0.22, 0, -0.1, -0.08, -0.3, -0.12, 0},
			{0.42, 0, -0.2, 0, -0.6, 0.05, 0.05},
			{0.62, 0, -0.24, 0.04, -0.45, 0.1, 0},
			{0.85, 0, -0.1, 0.02, -0.15, 0.04, 0},
			{1.1, 0, 0, 0, 0, 0, 0},
		},
		spine = {
			{0, 0.5, 0, 0},
			{0.07, 0.75, 0, 0},
			{0.22, -0.1, 0, 0},
			{0.42, -0.45, 0.1, 0},
			{0.62, -0.5, 0, 0},
			{0.85, -0.2, 0, 0},
			{1.1, 0, 0, 0},
		},
		head = {
			{0, 0.35, 0, 0},
			{0.07, 0.55, 0, 0},
			{0.22, 0.3, 0, 0},
			{0.42, 0.4, 0, 0.1},
			{0.62, 0.35, 0, 0},
			{0.85, 0.1, 0, 0},
			{1.1, 0, 0, 0},
		},
		arm_r = {
			{0, -0.6, 0.4, 0.2},
			{0.07, -0.9, 0.7, 0.2},
			{0.22, 0.2, 1, 0.4},
			{0.42, 1.5, 0.5, 0.3},
			{0.62, 1, 0.4, 0.3},
			{0.85, 0.4, 0.2, 0.4},
			{1.1, 0, 0, 0},
		},
		arm_l = {
			{0, -0.5, 0.5, 0.2},
			{0.07, -0.8, 0.8, 0.2},
			{0.22, -0.2, 1.2, 0.3},
			{0.42, 1.1, 0.9, 0.4},
			{0.62, 1.2, 0.5, 0.2},
			{0.85, 0.5, 0.2, 0.3},
			{1.1, 0, 0, 0},
		},
		foot_l = {{0.02, 0.15, -0.03, -0.24, 0.07}, {0.42, 0.57, 0, -0.04, 0.06}},
		foot_r = {{0.14, 0.33, 0.04, -0.42, 0.1}, {0.7, 0.86, 0, 0, 0.05}},
	},
	-- hit in the left side
	right = {
		pelvis = {
			{0, 0.07, -0.02, 0, 0, 0, 0.1},
			{0.07, 0.13, -0.05, 0, 0, 0.08, 0.1},
			{0.22, 0.1, -0.08, 0, 0.05, 0.12, -0.25},
			{0.42, 0.03, -0.16, 0, 0.05, 0, -0.42},
			{0.62, -0.01, -0.18, 0, -0.1, -0.1, -0.15},
			{0.85, 0, -0.08, 0, -0.08, -0.04, 0.05},
			{1.1, 0, 0, 0, 0, 0, 0},
		},
		spine = {
			{0, -0.15, 0, 0.5},
			{0.07, -0.25, 0.1, 0.75},
			{0.22, -0.2, 0.15, 0.3},
			{0.42, -0.1, 0.1, -0.1},
			{0.62, -0.35, 0, 0.3},
			{0.85, -0.2, 0, 0.08},
			{1.1, 0, 0, 0},
		},
		head = {
			{0, 0, 0, 0.3},
			{0.07, -0.1, 0, 0.4},
			{0.22, 0, 0, 0.3},
			{0.42, 0, 0, 0.35},
			{0.62, 0.1, 0, 0.05},
			{0.85, 0.1, 0, 0},
			{1.1, 0, 0, 0},
		},
		arm_r = {
			{0, 0.5, -0.1, 0.4},
			{0.07, 0.7, -0.15, 0.5},
			{0.22, 0.6, 0.5, 0.7},
			{0.42, 0.4, 0.95, 0.7},
			{0.62, 0.6, 0.6, 0.7},
			{0.85, 0.3, 0.3, 0.5},
			{1.1, 0, 0, 0},
		},
		arm_l = {
			{0, 0.2, 0.7, 0.2},
			{0.07, 0.3, 1, 0.2},
			{0.22, 0.4, 1.15, 0.5},
			{0.42, 0.5, 1.35, 0.8},
			{0.62, 0.6, 0.6, 0.9},
			{0.85, 0.2, 0.3, 0.5},
			{1.1, 0, 0, 0},
		},
		foot_r = {
			{0.02, 0.15, 0.26, 0.02, 0.07},
			{0.36, 0.52, 0.2, 0.03, 0.07},
			{0.78, 0.92, 0, 0, 0.04},
		},
		foot_l = {{0.15, 0.34, 0.12, -0.14, 0.1}, {0.56, 0.7, 0, 0, 0.05}},
	},
}

do
	-- signs of the values once left and right have changed places
	local MIRROR = {pelvis = {-1, 1, 1, 1, -1, -1}, spine = {1, -1, -1}, head = {1, -1, -1}}
	local left = {}

	for name, signs in pairs(MIRROR) do
		left[name] = {}

		for i, key in ipairs(stumbles.right[name]) do
			left[name][i] = {key[1]}

			for j, sign in ipairs(signs) do
				left[name][i][j + 1] = key[j + 1] * sign
			end
		end
	end

	for _, side in ipairs{{"r", "l"}, {"l", "r"}} do
		left["arm_" .. side[1]] = stumbles.right["arm_" .. side[2]]
		left["foot_" .. side[1]] = {}

		for i, step in ipairs(stumbles.right["foot_" .. side[2]]) do
			left["foot_" .. side[1]][i] = {step[1], step[2], -step[3], step[4], step[5]}
		end
	end

	stumbles.left = left
end

function stumble_pose.GetTravel(phase)
	return animations.Eases.out(math.min(phase / stumble_pose.Travel, 1))
end

do
	local function get_slope(keys, i, column)
		local before, after = keys[i - 1], keys[i + 1]

		if not before or not after then return 0 end

		return (after[column] - before[column]) / (after[1] - before[1])
	end

	-- the body flows through its keys instead of coming to a halt in each one
	local function smooth_keys(keys, count)
		local rows = {}
		local k = 1

		for r = 0, ROWS do
			local time = r / ROWS * stumble_pose.Duration

			while k < #keys - 1 and time > keys[k + 1][1] do
				k = k + 1
			end

			local a, b = keys[k], keys[k + 1]
			local span = b[1] - a[1]
			local t = math.min((time - a[1]) / span, 1)
			local row = {r / ROWS, ease = "linear"}

			for i = 2, count + 1 do
				local from, to = get_slope(keys, k, i) * span, get_slope(keys, k + 1, i) * span
				row[i] = (
						2 * t ^ 3 - 3 * t ^ 2 + 1
					) * a[i] + (
						t ^ 3 - 2 * t ^ 2 + t
					) * from + (
						3 * t ^ 2 - 2 * t ^ 3
					) * b[i] + (
						t ^ 3 - t ^ 2
					) * to
			end

			rows[r + 1] = row
		end

		return rows
	end

	for _, stumble in pairs(stumbles) do
		for name, count in pairs(TRACKS) do
			stumble[name] = smooth_keys(stumble[name], count)
		end

		for _, name in ipairs{"foot_r", "foot_l"} do
			for _, step in ipairs(stumble[name]) do
				step[1], step[2] = step[1] / stumble_pose.Duration, step[2] / stumble_pose.Duration
				step.travel = stumble_pose.GetTravel(step[2])
			end
		end
	end
end

-- the push is in the space of the character
function stumble_pose.GetDirection(push_x, push_z)
	if math.abs(push_x) > math.abs(push_z) then
		return push_x > 0 and "right" or "left"
	end

	return push_z > 0 and "back" or "forward"
end

-- the values of one track of a stumble, "spine" for one
function stumble_pose.Sample(stumble, track, phase, out)
	return animations.SampleKeys(stumbles[stumble][track], phase, out, TRACKS[track])
end

local TOE_DROP = 5
local FEET = {"foot_r", "foot_l"}
local frame = body_pose.NewFrame()

local function get_foot(steps, phase)
	local travel, x, z, height = 0, 0, 0, 0

	for i = 1, #steps do
		local step = steps[i]

		if phase <= step[1] then break end

		local t = math.min((phase - step[1]) / (step[2] - step[1]), 1)
		local s = t * t * (3 - 2 * t)
		travel = travel + (step.travel - travel) * s
		x = x + (step[3] - x) * s
		z = z + (step[4] - z) * s
		height = step[5] * math.sin(math.pi * t)
	end

	return travel, x, z, height
end

function stumble_pose.Apply(bones, inst, pose)
	local stumble = stumbles[inst.stumble]
	local phase = inst.phase
	local traveled = stumble_pose.GetTravel(phase)
	local scale = 1 / (character_scale.Get(pose.Owner) * body_pose.GetSize(bones))

	for name, count in pairs(TRACKS) do
		animations.SampleKeys(stumble[name], phase, frame[name], count)
	end

	for _, name in ipairs(FEET) do
		local travel, x, z, height = get_foot(stumble[name], phase)
		local foot = frame[name]
		foot[1] = x + inst.push_x * (travel - traveled) * scale
		foot[2] = height
		foot[3] = z + inst.push_z * (travel - traveled) * scale
		foot[4] = -height * TOE_DROP
	end

	body_pose.Apply(bones, frame, inst.weight * (1 - animations.GetWeight(pose, "thrown")), pose)
end

return stumble_pose
