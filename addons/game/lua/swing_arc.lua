local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local animations = import("lua/animations.lua")
local aim_pose = import("lua/aim_pose.lua")
-- Turns the keys of a swing into those of the arm, the chest, the hips and the free arm. The hand goes around the shoulder
-- in a plane and what it holds goes ahead of it or trails it, so what is between two keys is an arc and not a straight
-- line. The hips turn before the chest, the chest before the arm, and the free arm goes against them.
-- An arc is {direction, angle, lead, reach, x, y, rise}, in degrees and metres:
-- direction is the way it goes as it passes in front, as seen by who swings: 0 to the right, 90 up, 180 left, -90 down
-- angle is where the hand is on the way, 0 in front, negative before it, lead how far what it holds is ahead of the hand
-- reach is how far the arm is stretched, x and y shift the hand, rise tips the plane up in front
local swing_arc = {}
-- how what is held is turned in a hand that points ahead
swing_arc.HoldTilt = math.rad(65)
-- metres from the shoulder for a reach of 0 and 1
swing_arc.Near = 0.1
swing_arc.Far = 0.56
-- metres from the shoulder of a hand that no key moves
swing_arc.Held = 0.44
-- between keys whose directions are further apart than this the blade is turned over in the hand
swing_arc.TurnOver = 100
-- seconds that each part goes ahead of the hand
swing_arc.HipLead = 0.06
swing_arc.ChestLead = 0.035
swing_arc.FreeLead = 0.03
-- how much of the way of the hand is in them
swing_arc.AimYaw = 0.85
swing_arc.AimPitch = 0.6
swing_arc.HipYaw = 0.3
swing_arc.HipShift = 0.05
swing_arc.ChestYaw = 0.14
swing_arc.ChestPitch = 0.1
swing_arc.ChestRoll = 0.16
-- where the free hand is from its shoulder for a swing that goes away from it and one that goes towards it, before, as and
-- after it hits
swing_arc.FreeAway = {Vec3(0.24, -0.16, -0.2), Vec3(-0.18, -0.24, -0.04), Vec3(-0.42, -0.04, 0.14)}
swing_arc.FreeTowards = {Vec3(0.02, -0.08, -0.42), Vec3(-0.14, -0.26, -0.02), Vec3(-0.3, -0.12, 0.28)}
swing_arc.FreeAngle = 75
-- the head stays on who it looks at
swing_arc.HeadFollow = 0.1
local SAMPLES_PER_SECOND = 60
local DEGREES_PER_SAMPLE = 9
local MAX_SAMPLES = 90
local COUNT = 7

local function get_plane(arc)
	local direction, rise = math.rad(arc[1]), math.rad(arc[7])
	local c, s = math.cos(direction), math.sin(direction)
	return Vec3(0, math.sin(rise), -math.cos(rise)),
	Vec3(c, s * math.cos(rise), s * math.sin(rise))
end

-- where the hand is from the shoulder and how what it holds is turned
local function get_state(arc)
	local ahead, way = get_plane(arc)
	local hand = math.rad(arc[2])
	local blade = hand + math.rad(arc[3])
	local pointing = ahead * math.cos(hand) + way * math.sin(hand)
	local along = ahead * math.cos(blade) + way * math.sin(blade)
	local edge = ahead * -math.sin(blade) + way * math.cos(blade)
	local side = edge:GetCross(along)
	-- the blade goes along the frame it is held in as FORWARD tipped up by the tilt, its edge ahead
	local c, s = math.cos(swing_arc.HoldTilt), math.sin(swing_arc.HoldTilt)
	local up = along * s - edge * c
	local back = along * -c - edge * s
	local right = up:GetCross(back)
	local matrix = Matrix44():Identity()
	matrix.m00, matrix.m01, matrix.m02 = right.x, right.y, right.z
	matrix.m10, matrix.m11, matrix.m12 = up.x, up.y, up.z
	matrix.m20, matrix.m21, matrix.m22 = back.x, back.y, back.z
	local reach = swing_arc.Near + (swing_arc.Far - swing_arc.Near) * arc[4]
	return {
		position = Vec3(pointing.x * reach + arc[5], pointing.y * reach + arc[6], pointing.z * reach),
		rotation = matrix:GetRotation(),
		yaw = math.asin(math.clamp(-pointing.x, -1, 1)),
		pitch = math.asin(math.clamp(pointing.y, -1, 1)),
		angle = arc[2],
		away = (1 + math.cos(math.rad(arc[1]))) / 2,
	}
end

local function get_turn(a, b)
	return (b - a + 180) % 360 - 180
end

local function mix_states(a, b, t)
	local from, to = a.position:GetLength(), b.position:GetLength()
	local position = a.position:GetLerped(t, b.position)
	local length = position:GetLength()
	-- around the shoulder, not through it
	position = position * ((from + (to - from) * t) / math.max(length, from * 0.4))
	return {
		position = position,
		rotation = a.rotation:Interpolate(b.rotation, t),
		yaw = a.yaw + (b.yaw - a.yaw) * t,
		pitch = a.pitch + (b.pitch - a.pitch) * t,
		-- a new swing starts over
		angle = a.angle + (b.angle - a.angle) * t,
		away = a.away + (b.away - a.away) * t,
	}
end

local function sample(keys, time)
	if time <= keys[1][1] then return get_state(keys[1].arc) end

	for i = 2, #keys do
		local key = keys[i]

		if time <= key[1] then
			local previous = keys[i - 1]
			local t = animations.Eases[key.ease or
			"smooth"]((time - previous[1]) / (key[1] - previous[1]))
			local a, b = previous.arc, key.arc
			local turn = get_turn(a[1], b[1])

			if math.abs(turn) > swing_arc.TurnOver then
				return mix_states(get_state(a), get_state(b), t)
			end

			local arc = {a[1] + turn * t}

			for j = 2, COUNT do
				arc[j] = a[j] + (b[j] - a[j]) * t
			end

			return get_state(arc)
		end
	end

	return get_state(keys[#keys].arc)
end

local function wrap(angle, near)
	return angle + math.floor((near - angle) / math.tau + 0.5) * math.tau
end

-- the pitch, yaw and roll that turn it, of the ones that do the ones next to the last
local function get_angles(q, last)
	local x, y, z, w = q.x, q.y, q.z, q.w
	local pitch = math.asin(math.clamp(2 * (w * x - y * z), -1, 1))
	local yaw = math.atan2(2 * (x * z + w * y), 1 - 2 * (x * x + y * y))
	local roll = math.atan2(2 * (x * y + w * z), 1 - 2 * (x * x + z * z))
	local a = {wrap(pitch, last[1]), wrap(yaw, last[2]), wrap(roll, last[3])}
	local b = {
		wrap(math.pi - pitch, last[1]),
		wrap(yaw + math.pi, last[2]),
		wrap(roll + math.pi, last[3]),
	}

	local function get_distance(angles)
		return math.abs(angles[1] - last[1]) + math.abs(angles[2] - last[2]) + math.abs(angles[3] - last[3])
	end

	return get_distance(a) <= get_distance(b) and a or b
end

local function mix_free(state)
	local t = math.clamp(state.angle / swing_arc.FreeAngle, -1, 1)
	local i = t < 0 and 1 or 2
	t = t < 0 and t + 1 or t
	local away = swing_arc.FreeAway[i]:GetLerped(t, swing_arc.FreeAway[i + 1])
	local towards = swing_arc.FreeTowards[i]:GetLerped(t, swing_arc.FreeTowards[i + 1])
	local free = towards:GetLerped(state.away, away)
	local neutral = aim_pose.NeutralHand
	return free.x + neutral.x, free.y - neutral.y, free.z - neutral.z
end

local aimed, turned = Quat(), Quat()

-- keys are {time, arc = , ease = } in seconds. The rows are {time, ...} for the tracks aim, hand, torso, pelvis and free
function swing_arc.Bake(keys)
	local rows = {aim = {}, hand = {}, torso = {}, pelvis = {}, free = {}}
	local last = {0, 0, 0}

	local function add(time)
		local state = sample(keys, time)
		local yaw, pitch = state.yaw * swing_arc.AimYaw, state.pitch * swing_arc.AimPitch
		aimed:Identity():RotateYaw(yaw):RotatePitch(pitch)
		local back = aimed:GetConjugated()
		local position = back:VecMul(state.position)
		turned:SetMul(back, state.rotation)
		last = get_angles(turned, last)
		rows.aim[#rows.aim + 1] = {time, yaw, pitch, ease = "linear"}
		-- from where a hand that only points along the aim is
		rows.hand[#rows.hand + 1] = {
			time,
			position.x - aim_pose.HandOffset.x,
			position.y - aim_pose.HandOffset.y,
			position.z + swing_arc.Held,
			last[1],
			last[2],
			last[3],
			ease = "linear",
		}
		local hips = sample(keys, time + swing_arc.HipLead)
		rows.pelvis[#rows.pelvis + 1] = {
			time,
			-math.sin(hips.yaw) * swing_arc.HipShift,
			0,
			0,
			hips.yaw * swing_arc.HipYaw,
			0,
			0,
			ease = "linear",
		}
		local chest = sample(keys, time + swing_arc.ChestLead)
		rows.torso[#rows.torso + 1] = {
			time,
			chest.pitch * swing_arc.ChestPitch,
			chest.yaw * swing_arc.ChestYaw,
			-chest.yaw * chest.pitch * swing_arc.ChestRoll,
			ease = "linear",
		}
		local x, y, z = mix_free(sample(keys, time + swing_arc.FreeLead))
		rows.free[#rows.free + 1] = {time, x, y, z, ease = "linear"}
	end

	add(keys[1][1])

	for i = 2, #keys do
		local a, b = keys[i - 1], keys[i]
		local length = b[1] - a[1]
		local way = math.max(
			math.abs(b.arc[2] - a.arc[2]),
			math.abs(b.arc[2] + b.arc[3] - a.arc[2] - a.arc[3]),
			math.abs(get_turn(a.arc[1], b.arc[1]))
		)
		local count = math.clamp(
			math.ceil(math.max(length * SAMPLES_PER_SECOND, way / DEGREES_PER_SAMPLE)),
			1,
			MAX_SAMPLES
		)

		for j = 1, count do
			add(a[1] + length * j / count)
		end
	end

	return rows
end

return swing_arc
