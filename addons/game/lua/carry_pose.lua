local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local aim_pose = import("lua/aim_pose.lua")
local body_pose = import("lua/body_pose.lua")
-- How a weapon is carried by someone who runs with it, in place of being held ready in front. A weapon names its
-- carry (`Carry`). Everything is in the frame of the character (x is right, y is up, z is back) for the right
-- hand, the left one is its mirror image
local carry_pose = {}
carry_pose.Definitions = {}
-- how far the end of the weapon stays behind at most, in its own length, and how much of that the hand gives way
local MAX_LAG = 0.55
local HAND_LAG = 0.12
local MAX_STEP = 1 / 30

-- Hand = from the shoulder, in lengths of the arm
-- Blade = where the weapon points
-- Palm = the side of the weapon that the forearm comes from is the other way
-- SupportPalm = the same for the left hand of a two handed one
-- Through = where the weapon points halfway from the hold to the carry, so it does not go through the body
-- Pole, SupportPole = where the elbows are
-- Tilt = how far up from the aim the weapon points in the hand
-- Spine, Head = {pitch, yaw, roll} and Sink = how far the hips are lowered, see body_pose
-- Follow = how much the hand goes along with the shoulder in every stride, a heavy weapon stays where it is
-- Frequency, Damping = of the spring that has the end of the weapon follow the hand
function carry_pose.Register(name, def)
	def.Tilt = def.Tilt or math.rad(65)
	def.Palm = def.Palm or Vec3(0, -1, 0)
	def.SupportPalm = def.SupportPalm or def.Palm
	def.Through = def.Through or Vec3(1, 0, 0)
	def.Pole = def.Pole or Vec3(0.5, 0, 1)
	def.SupportPole = def.SupportPole or Vec3(0.6, -1, 0.2)
	def.Blade = def.Blade:GetNormalized()
	def.Follow = def.Follow or 0.5
	def.Frequency = def.Frequency or 9
	def.Damping = def.Damping or 0.45
	-- the weapon and the way of the forearm, square to it, in the frame of the grip
	def.Axis = Vec3(0, math.sin(def.Tilt), -math.cos(def.Tilt))
	def.Side = Vec3(0, -math.cos(def.Tilt), -math.sin(def.Tilt))
	local frame = body_pose.NewFrame()
	frame.reach = false
	def.Frame = frame
	carry_pose.Definitions[name] = def
end

function carry_pose.Get(weapon)
	local name = weapon and weapon:GetCarry() or ""
	return name ~= "" and
		assert(carry_pose.Definitions[name], "unknown carry " .. name) or
		nil
end

function carry_pose.NewState()
	return {
		ready = false,
		anchor = Vec3(),
		grip = Vec3(),
		lag = Vec3(),
		velocity = Vec3(),
	}
end

function carry_pose.ApplyBody(bones, pose, def, weight, side)
	local frame = def.Frame
	local spine, head = def.Spine, def.Head

	for i = 1, 3 do
		local sign = i == 1 and 1 or side
		frame.spine[i] = spine[i] * sign
		frame.head[i] = head[i] * sign
	end

	frame.pelvis[2] = -(def.Sink or 0)
	body_pose.Apply(bones, frame, weight, pose)
end

local blade, palm, position = Vec3(), Vec3(), Vec3()
local start_blade, start_palm = Vec3(), Vec3()
local want, pole = Vec3(), Vec3()
local first, second, rotation, start = Quat(), Quat(), Quat(), Quat()
local turned = Vec3()
local grip = Matrix44():Identity()

local function set_mirrored(out, from, side)
	return out:Set(from.x * side, from.y, from.z)
end

local function normalize(v)
	local length = math.max(math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z), 1e-6)
	return v:Set(v.x / length, v.y / length, v.z / length)
end

-- the rotation of the grip that has the weapon along `along` and the forearm on the side of `toward`
local function set_grip_rotation(out, def, along, toward)
	local axis, side = def.Axis, def.Side
	aim_pose.SetBetween(first, axis.x, axis.y, axis.z, along.x, along.y, along.z)
	Quat.SetVecMul(turned, first, side)
	local dot = toward.x * along.x + toward.y * along.y + toward.z * along.z
	local x, y, z = toward.x - along.x * dot, toward.y - along.y * dot, toward.z - along.z * dot
	local cx, cy, cz = turned.y * z - turned.z * y, turned.z * x - turned.x * z, turned.x * y - turned.y * x
	local angle = math.atan2(
		cx * along.x + cy * along.y + cz * along.z,
		turned.x * x + turned.y * y + turned.z * z
	)
	local s = math.sin(angle / 2)
	second:Set(along.x * s, along.y * s, along.z * s, math.cos(angle / 2))
	return out:SetMul(second, first):Normalize()
end

local function blend(out, from, to, weight)
	return out:Set(
		from.x + (to.x - from.x) * weight,
		from.y + (to.y - from.y) * weight,
		from.z + (to.z - from.z) * weight
	)
end

-- the end of the weapon stays where it is when the hand moves, rises, falls or turns, and a spring brings it back
local function update_lag(state, def, dt, turn, rise)
	local lag, velocity, last = state.lag, state.velocity, state.grip
	local x, y, z = position.x - last.x, position.y - last.y + rise, position.z - last.z
	last:Set(position.x, position.y, position.z)
	lag:Set(lag.x - x - blade.z * turn, lag.y - y, lag.z - z + blade.x * turn)
	local w = def.Frequency
	local left = math.min(dt, 0.1)

	while left > 0 do
		local step = math.min(left, MAX_STEP)
		left = left - step
		local damping = 2 * def.Damping * w
		velocity:Set(
			velocity.x - (lag.x * w * w + velocity.x * damping) * step,
			velocity.y - (lag.y * w * w + velocity.y * damping) * step,
			velocity.z - (lag.z * w * w + velocity.z * damping) * step
		)
		lag:Set(lag.x + velocity.x * step, lag.y + velocity.y * step, lag.z + velocity.z * step)
	end

	local length = math.sqrt(lag.x * lag.x + lag.y * lag.y + lag.z * lag.z)

	if length > MAX_LAG then
		local scale = MAX_LAG / length
		lag:Set(lag.x * scale, lag.y * scale, lag.z * scale)
	end
end

local function get_length(a, b)
	return math.sqrt((a.m30 - b.m30) ^ 2 + (a.m31 - b.m31) ^ 2 + (a.m32 - b.m32) ^ 2)
end

local SIDES = {
	[1] = {"upperarm_r", "forearm_r", "hand_r"},
	[-1] = {"upperarm_l", "forearm_l", "hand_l"},
}

-- takes the arm that holds the weapon ready (and the left one on a two handed weapon) to where it is carried.
-- `turn` is how far the character turned and `rise` how far it went up since the last frame, `load` is the state of weight_pose
function carry_pose.Solve(bones, state, def, weapon, side, weight, dt, turn, rise, load)
	local names = SIDES[side]
	local upper, lower, hand = bones[names[1]], bones[names[2]], bones[names[3]]
	local length = get_length(upper, lower) + get_length(lower, hand)
	local anchor = state.anchor
	local hand_turn = side == 1 and weapon:GetHandTurn() or nil
	local held = aim_pose.GetFollowGripMatrix(hand, side == 1, hand_turn)

	if not state.ready then
		anchor:Set(upper.m30, upper.m31, upper.m32)
		state.lag:Set(0, 0, 0)
		state.velocity:Set(0, 0, 0)
	end

	local follow = math.min(dt * 4, 1)
	anchor:Set(
		anchor.x + (upper.m30 - anchor.x) * follow,
		anchor.y + (upper.m31 - anchor.y) * follow,
		anchor.z + (upper.m32 - anchor.z) * follow
	)
	set_mirrored(blade, def.Blade, side)
	local at = def.Hand
	position:Set(
		math.lerp(def.Follow, anchor.x, upper.m30) + at.x * side * length,
		math.lerp(def.Follow, anchor.y, upper.m31) + at.y * length,
		math.lerp(def.Follow, anchor.z, upper.m32) + at.z * length
	)

	if not state.ready then
		state.ready = true
		state.grip:Set(position.x, position.y, position.z)
	end

	update_lag(state, def, dt, turn, rise)
	local lag = state.lag
	position:Set(
		position.x + lag.x * HAND_LAG,
		position.y + lag.y * HAND_LAG,
		position.z + lag.z * HAND_LAG
	)
	normalize(blade:Set(blade.x + lag.x, blade.y + lag.y, blade.z + lag.z))

	if load then
		local shown = load.shown
		position:Set(position.x + shown.x, position.y + shown.y, position.z + shown.z)
		normalize(blade:Set(blade.x + shown.x, blade.y + shown.y, blade.z + shown.z))
	end

	-- from the way it is held
	held:GetRotation(start)
	Quat.SetVecMul(start_blade, start, def.Axis)
	Quat.SetVecMul(start_palm, start, def.Side)
	local a, b, c = (1 - weight) ^ 2, 2 * weight * (1 - weight), weight ^ 2
	set_mirrored(want, def.Through, side)
	normalize(
		blade:Set(
			start_blade.x * a + want.x * b + blade.x * c,
			start_blade.y * a + want.y * b + blade.y * c,
			start_blade.z * a + want.z * b + blade.z * c
		)
	)
	position:Set(
		math.lerp(weight, held.m30, position.x) + want.x * b * 0.25 * length,
		math.lerp(weight, held.m31, position.y),
		math.lerp(weight, held.m32, position.z)
	)
	blend(palm, start_palm, set_mirrored(want, def.Palm, side), weight)
	set_grip_rotation(rotation, def, blade, palm)
	blend(pole, aim_pose.ElbowPole, def.Pole, weight)
	aim_pose.SolveGrip(bones, side, position, rotation, pole, hand_turn)

	if side == -1 or not weapon:IsTwoHanded() then return end

	aim_pose.CopyMatrix(grip, aim_pose.GetFollowGripMatrix(hand, true, hand_turn))
	Quat.SetVecMul(position, rotation, weapon:GetSupportGrip())
	position:Set(position.x + grip.m30, position.y + grip.m31, position.z + grip.m32)
	blend(palm, start_palm, def.SupportPalm, weight)
	set_grip_rotation(rotation, def, blade, palm)
	blend(pole, aim_pose.ElbowPole, def.SupportPole, weight)
	aim_pose.SolveGrip(bones, -1, position, rotation, pole)
end

return carry_pose
