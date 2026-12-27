local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local aim_pose = import("lua/aim_pose.lua")
local pose_variation = import("lua/pose_variation.lua")
-- the small signs of life of a character with the bones of a human: it breathes, harder after it ran, and one that
-- stands still rests on one leg and then the other. Both follow from the seed of the character and the clock, so
-- every machine shows the same. Lengths are in meters for a character of the reference size, angles in radians
local vital_pose = {}
vital_pose.BreathRate = 0.24
vital_pose.BreathSpread = 0.15
vital_pose.ExertedRate = 0.35
-- how far the chest opens and the shoulders rise with a breath at rest, and how many times that out of breath
vital_pose.ChestPitch = 0.022
vital_pose.ShoulderLift = 0.035
vital_pose.ExertedDepth = 2.2
vital_pose.ExertionSpeed = 5
vital_pose.ExertionRise = 0.12
vital_pose.ExertionFall = 0.06
-- the weight is moved about this often and takes this long to arrive
vital_pose.ShiftInterval = 9
vital_pose.ShiftTime = 1.6
vital_pose.ShiftSide = 0.034
vital_pose.ShiftDrop = 0.007
vital_pose.HipRoll = 0.055
vital_pose.HipYaw = 0.05
-- how much of the tilt of the hips the back takes back, more than one has the shoulders tilt the other way
vital_pose.SpineCounter = 1.45
vital_pose.StillSpeed = 0.3
vital_pose.StillFollow = 2.5
-- the head comes along with eyes that watch somebody, for this much of the way
vital_pose.HeadShare = 0.65
vital_pose.HeadYaw = math.rad(30)
vital_pose.HeadPitch = math.rad(20)
vital_pose.HeadFollow = 3
local INHALE = 0.4
local EXHALE = 0.45
local ABOVE = {}

do
	local arms = {
		"clavicle_r",
		"upperarm_r",
		"forearm_r",
		"hand_r",
		"clavicle_l",
		"upperarm_l",
		"forearm_l",
		"hand_l",
	}
	local spine = {"head", "neck", "back", "chest", "spine", "waist"}
	local chain = {unpack(arms)}

	for _, name in ipairs(spine) do
		chain[#chain + 1] = name
		ABOVE[name] = {unpack(chain)}
	end

	ABOVE.head = {"head"}
	ABOVE.neck = {"neck", "head"}
	ABOVE.clavicle_r = {unpack(arms, 1, 4)}
	ABOVE.clavicle_l = {unpack(arms, 5, 8)}
	ABOVE.upperarm_r = {unpack(arms, 2, 4)}
	ABOVE.upperarm_l = {unpack(arms, 6, 8)}
end

function vital_pose.NewState()
	return {
		phase = 0,
		breath = 0,
		exertion = 0,
		still = 0,
		head_yaw = 0,
		head_pitch = 0,
		-- added to the hips by leg_pose, which keeps the feet where they are: x, y, z, pitch, yaw and roll
		pelvis = {0, 0, 0, 0, 0, 0},
	}
end

-- 0 is out, 1 is in. In is quicker than out, and there is a rest before the next one
function vital_pose.GetBreath(phase)
	phase = phase % 1

	if phase < INHALE then return (1 - math.cos(phase / INHALE * math.pi)) / 2 end

	return (1 + math.cos(math.min((phase - INHALE) / EXHALE, 1) * math.pi)) / 2
end

local function hash(seed, index)
	return pose_variation.HashSeed(seed * 91.7 + index * 0.731)
end

-- which leg the weight is on, -1 left to 1 right
local function get_side(seed, index)
	local value = hash(seed, index)
	-- mostly the other leg than before, sometimes both
	local side = (index + math.floor(seed * 1000)) % 2 == 0 and 1 or -1

	if value < 0.2 then return side * value end

	return side * (0.55 + 0.45 * value)
end

function vital_pose.GetShift(seed, time)
	local interval = vital_pose.ShiftInterval * (0.8 + 0.4 * seed)
	local at = time / interval + seed * 7
	local index = math.floor(at)
	local start = hash(seed, index + 0.5) * (interval - vital_pose.ShiftTime)
	local t = math.clamp(((at - index) * interval - start) / vital_pose.ShiftTime, 0, 1)
	t = t * t * t * (t * (t * 6 - 15) + 10)
	return math.lerp(t, get_side(seed, index - 1), get_side(seed, index))
end

-- agent is the npc whose feelings have it breathe harder, if it is one
function vital_pose.Update(state, pose, time, dt, agent)
	local speed = math.sqrt(pose.forward_speed ^ 2 + pose.right_speed ^ 2)
	local effort = math.clamp(speed / vital_pose.ExertionSpeed, 0, 1) ^ 2

	if pose:GetActiveAction() then effort = math.max(effort, 0.7) end

	if agent then effort = math.max(effort, agent.Fear, agent.Anger * 0.6) end

	local rate = effort > state.exertion and vital_pose.ExertionRise or vital_pose.ExertionFall
	state.exertion = state.exertion + (effort - state.exertion) * (1 - math.exp(-dt * rate))
	-- what being out of breath adds is all that is not from the clock
	state.phase = state.phase + state.exertion * vital_pose.ExertedRate * dt
	local own = vital_pose.BreathRate * (
			1 + (
				pose.seed * 3.7 % 1 * 2 - 1
			) * vital_pose.BreathSpread
		)
	state.breath = vital_pose.GetBreath(time * own + pose.seed + state.phase) * (
			1 + 0.25 * pose_variation.Noise(pose.seed, 4, time)
		) * math.lerp(state.exertion, 1, vital_pose.ExertedDepth)
	local still = pose.grounded and
		not pose:GetActiveAction()
		and
		speed < vital_pose.StillSpeed and
		pose.crouch_alpha < 0.1 and
		not pose:IsWeakened()
		and
		not pose:IsFirstPerson()
		and
		not pose:GetSeat():IsValid()
	state.still = state.still + (
			(
				still and
				1 or
				0
			) - state.still
		) * (
			1 - math.exp(-dt * vital_pose.StillFollow * (still and 1 or 3))
		)
	local shift = state.still > 1e-3 and vital_pose.GetShift(pose.seed, time) * state.still or 0
	local pelvis = state.pelvis
	pelvis[1] = shift * vital_pose.ShiftSide
	pelvis[2] = -math.abs(shift) * vital_pose.ShiftDrop
	pelvis[5] = shift * vital_pose.HipYaw
	-- the hip over the leg that stands is the higher one
	pelvis[6] = shift * vital_pose.HipRoll
end

-- eyes is who turns the head, nil for one that is turned by the aim
function vital_pose.UpdateHead(state, eyes, dt)
	local yaw, pitch = 0, 0

	if eyes and eyes:GetWatched() then
		yaw, pitch = eyes:GetWatchAngles()

		-- it waits for a short look away
		if not yaw then return end

		-- the eyes are turned from where the head already is
		local share, limit_yaw, limit_pitch = vital_pose.HeadShare, vital_pose.HeadYaw, vital_pose.HeadPitch
		yaw = math.clamp((yaw + state.head_yaw) * share, -limit_yaw, limit_yaw)
		pitch = math.clamp((pitch + state.head_pitch) * share, -limit_pitch, limit_pitch)
	end

	local follow = 1 - math.exp(-dt * vital_pose.HeadFollow)
	state.head_yaw = state.head_yaw + (yaw - state.head_yaw) * follow
	state.head_pitch = state.head_pitch + (pitch - state.head_pitch) * follow
end

local rotation = Quat()
local matrix = Matrix44():Identity()

-- turns the head, neck, chest, waist or an arm and what is on it, in radians: up, to the left and the right side up
function vital_pose.Turn(bones, pivot, pitch, yaw, roll)
	matrix:SetRotation(aim_pose.SetWrist(rotation, pitch, yaw, roll))
	aim_pose.RotateChain(bones, ABOVE[pivot], #ABOVE[pivot], bones[pivot], matrix)
end

local rotate = vital_pose.Turn

-- the upper body, over whatever the rig is in
function vital_pose.Apply(bones, state)
	local pitch = vital_pose.ChestPitch * state.breath
	local lift = vital_pose.ShoulderLift * state.breath
	local pelvis = state.pelvis

	if math.abs(pelvis[6]) > 1e-4 then
		local roll = -pelvis[6] * vital_pose.SpineCounter / 2
		local yaw = -pelvis[5] / 2
		rotate(bones, "waist", 0, yaw, roll)
		rotate(bones, "chest", 0, yaw, roll)
		-- the head stays upright
		rotate(bones, "neck", 0, 0, pelvis[6] * (vital_pose.SpineCounter - 1))
	end

	if math.abs(state.head_yaw) + math.abs(state.head_pitch) > 1e-3 then
		rotate(bones, "neck", state.head_pitch / 2, state.head_yaw / 2, 0)
		rotate(bones, "head", state.head_pitch / 2, state.head_yaw / 2, 0)
	end

	rotate(bones, "chest", pitch, 0, 0)
	rotate(bones, "neck", -pitch, 0, 0)
	rotate(bones, "clavicle_r", 0, 0, lift)
	rotate(bones, "clavicle_l", 0, 0, -lift)
	-- the arms go up with the shoulders and hang as they did
	rotate(bones, "upperarm_r", -pitch, 0, -lift)
	rotate(bones, "upperarm_l", -pitch, 0, lift)
end

return vital_pose
