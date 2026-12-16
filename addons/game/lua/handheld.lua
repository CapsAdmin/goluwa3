-- How a camera held in the hand moves around where its operator points it. Nothing loops: every part is a damped
-- spring, driven by noise, by the operator's corrections, by footfalls or by the aim moving away.
--   follow   the camera starts late on a pan, catches up with a steady one and runs on past where it stops
--   sway     the body and arms drifting, mostly below 1 Hz
--   adjust   now and then the operator straightens the frame a little
--   tremor   the muscles, around 6 Hz for hands holding some weight
--   breath   about 0.25 Hz, faster and deeper after running
--   gait     up and down and pitch at the step rate (about 2 Hz), side and roll at half of it, a jolt per footfall
-- The frequencies and the walking pattern are from measurements of hands, standing and walking people. The amplitudes
-- are judged by eye, no measurement of a held camera was found.
local pvars = import("goluwa/cli/pvars.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local handheld = {}
local TAU = math.pi * 2
local STEP = 1 / 240
pvars.StartGroup("Game", "Handheld camera", {prefix = "handheld_"})

local function setting(key, help)
	return pvars.Setup2{
		key = "r_handheld_" .. key,
		default = 1,
		min = 0,
		max = 3,
		help = help,
	}
end

local strength = setting("strength", "all of the handheld camera's own motion, 0 holds it still")
local sway_setting = setting("sway", "slow drifting and the operator's small corrections")
local tremor_setting = setting("tremor", "the fine shaking of the hands")
local gait_setting = setting("walk", "the bounce and jolts of walking, running and landing")
local follow_setting = setting(
	"follow",
	"how heavy the camera is to turn: it lags and overshoots, 0 follows the mouse exactly"
)
pvars.EndGroup()
local META = {}
META.__index = META

local function spring(state, target, frequency, damping, h)
	local w = TAU * frequency
	state.v = state.v + (w * w * (target - state.x) - 2 * damping * w * state.v) * h
	state.x = state.x + state.v * h
	return state.x
end

function META:Random()
	self.seed = self.seed * 48271 % 2147483647
	return self.seed / 2147483647
end

function META:Gauss()
	return math.sqrt(-2 * math.log(self:Random())) * math.cos(TAU * self:Random())
end

-- a spring shaken by white noise, scaled so that it moves with the given root mean square
function META:Noise(name, rms, frequency, damping, h)
	local state = self.states[name]

	if not state then
		state = {x = 0, v = 0}
		self.states[name] = state
	end

	local w = TAU * frequency
	state.v = state.v + self:Gauss() * rms * math.sqrt(4 * damping * w * w * w * h)
	return spring(state, 0, frequency, damping, h)
end

function META:Spring(name, target, frequency, damping, h)
	local state = self.states[name]

	if not state then
		state = {x = 0, v = 0}
		self.states[name] = state
	end

	return spring(state, target, frequency, damping, h)
end

-- sets a spring swinging so that it peaks near the given amount
function META:Kick(name, amount, frequency)
	self:Spring(name, 0, frequency, 1, 0)
	local state = self.states[name]
	state.v = state.v + amount * TAU * frequency * 1.6
end

-- how far the camera is behind the aim, as a rotation vector in the aim's axes
function META:Follow(aim, dt, follow)
	local previous = self.previous_aim
	self.previous_aim = aim:Copy()

	if not previous or follow <= 0 then
		self.lag_x, self.lag_y, self.lag_z = 0, 0, 0
		return
	end

	local delta = previous:GetConjugated() * aim
	local sign = delta.w < 0 and -2 or 2
	local x, y, z = delta.x * sign, delta.y * sign, delta.z * sign

	-- a cut, not a turn of the hand
	if x * x + y * y + z * z > 1 then
		self.lag_x, self.lag_y, self.lag_z = 0, 0, 0
		return
	end

	-- the operator sees a steady pan coming and keeps up with it, which takes a moment to set in and to stop
	local k = 1 - math.exp(-dt / 0.16)
	self.lag_x, self.lag_y, self.lag_z = self.lag_x - x, self.lag_y - y, self.lag_z - z

	for i, axis in ipairs({"x", "y", "z"}) do
		local rate = (i == 1 and x or i == 2 and y or z) / dt
		self.anticipated[axis] = self.anticipated[axis] + (rate - self.anticipated[axis]) * k
	end

	local w = TAU * 2.4 / follow
	local steps = math.ceil(dt / STEP)
	local h = dt / steps

	for _ = 1, steps do
		for _, axis in ipairs({"x", "y", "z"}) do
			local lag, velocity = "lag_" .. axis, "lag_velocity_" .. axis
			self[velocity] = self[velocity] + (
					-w * w * self[lag] - 2 * 0.75 * w * (
						self[velocity] - self.anticipated[axis]
					)
				) * h
			self[lag] = self[lag] + self[velocity] * h
		end
	end

	local length = math.sqrt(self.lag_x ^ 2 + self.lag_y ^ 2 + self.lag_z ^ 2)
	local limit = math.rad(14)

	if length > limit then
		local keep = limit / length
		self.lag_x, self.lag_y, self.lag_z = self.lag_x * keep, self.lag_y * keep, self.lag_z * keep
	end
end

function META:Step(h, speed, grounded)
	local sway = sway_setting:Get()
	local tremor = tremor_setting:Get()
	local gait = gait_setting:Get()
	local rad = math.rad
	local pitch, yaw, roll, x, y = 0, 0, 0, 0, 0
	pitch = pitch + self:Noise("sway_pitch", rad(0.3), 0.35, 0.6, h) * sway
	yaw = yaw + self:Noise("sway_yaw", rad(0.4), 0.3, 0.6, h) * sway
	roll = roll + self:Noise("sway_roll", rad(0.45), 0.25, 0.6, h) * sway
	x = x + self:Noise("sway_x", 0.008, 0.3, 0.7, h) * sway
	y = y + self:Noise("sway_y", 0.006, 0.4, 0.7, h) * sway
	self.next_adjust = self.next_adjust - h

	if self.next_adjust <= 0 then
		self.next_adjust = 0.6 + self:Random() * 2
		self.adjust_pitch = self:Gauss() * rad(0.25)
		self.adjust_yaw = self:Gauss() * rad(0.3)
		self.adjust_roll = self:Gauss() * rad(0.4)
	end

	pitch = pitch + self:Spring("adjust_pitch", self.adjust_pitch, 1.4, 0.65, h) * sway
	yaw = yaw + self:Spring("adjust_yaw", self.adjust_yaw, 1.4, 0.65, h) * sway
	roll = roll + self:Spring("adjust_roll", self.adjust_roll, 1.1, 0.7, h) * sway
	pitch = pitch + self:Noise("tremor_pitch", rad(0.055), 6.5, 0.18, h) * tremor
	yaw = yaw + self:Noise("tremor_yaw", rad(0.045), 6, 0.18, h) * tremor
	roll = roll + self:Noise("tremor_roll", rad(0.035), 7, 0.18, h) * tremor
	-- running leaves the operator out of breath for a while
	local effort = math.clamp((speed - 2.5) / 3, 0, 1)
	self.exertion = self.exertion + (
			effort - self.exertion
		) * (
			1 - math.exp(-h / (effort > self.exertion and 4 or 9))
		)
	self.breath_phase = (self.breath_phase + h * (0.25 + 0.3 * self.exertion)) % 1
	-- in is quicker than out
	local breath = math.sin(TAU * self.breath_phase + 0.5 * math.sin(TAU * self.breath_phase))
	local depth = 1 + 2.5 * self.exertion
	pitch = pitch + breath * rad(0.12) * depth * sway
	y = y + breath * 0.003 * depth * sway
	local moving = grounded and speed > 0.3
	local target = moving and
		math.clamp(speed / 1.6, 0.35, 1) + math.clamp((speed - 2.5) / 3, 0, 1) * 0.9 or
		0
	self.gait = self.gait + (target - self.gait) * (1 - math.exp(-h / 0.18))

	if moving then
		local previous = self.step_phase
		self.step_phase = previous + h * math.clamp(1.45 + 0.22 * speed, 1.6, 2.9) * self.step_rate

		if math.floor(self.step_phase) > math.floor(previous) then
			-- no two steps are alike
			self.step_rate = 1 + self:Gauss() * 0.035
			self.step_size = 1 + self:Gauss() * 0.15
			local jolt = self.gait * self.step_size * gait
			self:Kick("jolt_pitch", -rad(0.22) * jolt, 5)
			self:Kick("jolt_roll", rad(0.25) * jolt * self:Gauss(), 4)
			self:Kick("jolt_y", -0.004 * jolt, 5)
		end
	end

	local amount = self.gait * self.step_size * gait
	local step = TAU * self.step_phase
	local stride = step * 0.5
	y = y - math.cos(step) * 0.012 * amount
	x = x + math.sin(stride) * 0.01 * amount
	pitch = pitch + math.cos(step + 0.9) * rad(0.4) * amount
	roll = roll + math.sin(stride + 0.4) * rad(0.55) * amount
	yaw = yaw + math.sin(stride - 0.6) * rad(0.35) * amount
	pitch = pitch + self:Spring("jolt_pitch", 0, 5, 0.3, h)
	roll = roll + self:Spring("jolt_roll", 0, 4, 0.3, h)
	y = y + self:Spring("jolt_y", 0, 5, 0.35, h)
	self.pitch, self.yaw, self.roll, self.x, self.y = pitch, yaw, roll, x, y
end

-- aim is where the operator points it, speed their horizontal speed and vertical their upwards one in m/s. Returns the
-- camera's rotation and its offset from the eye in the camera's axes
function META:Update(dt, aim, speed, grounded, vertical)
	dt = math.clamp(dt, 0, 0.1)
	local amount = strength:Get()

	if dt <= 0 then return self.rotation or aim, self.offset end

	self:Follow(aim, dt, follow_setting:Get())

	if grounded and not self.grounded and self.fall_speed > 1.5 then
		local drop = math.min(self.fall_speed - 1.5, 6) * gait_setting:Get()
		self:Kick("jolt_pitch", -math.rad(0.7) * drop, 5)
		self:Kick("jolt_y", -0.012 * drop, 5)
	end

	self.grounded = grounded
	self.fall_speed = grounded and 0 or math.max(-vertical, 0)
	local steps = math.ceil(dt / STEP)

	for _ = 1, steps do
		self:Step(dt / steps, speed, grounded)
	end

	local lag_x, lag_y, lag_z = self.lag_x, self.lag_y, self.lag_z
	local angle = math.sqrt(lag_x * lag_x + lag_y * lag_y + lag_z * lag_z)
	local rotation = aim:Copy()

	if angle > 1e-6 then rotation:Rotate(angle, lag_x, lag_y, lag_z) end

	rotation:RotateYaw(self.yaw * amount)
	rotation:RotatePitch(self.pitch * amount)
	rotation:RotateRoll(self.roll * amount)
	self.rotation = rotation
	self.offset:Set(self.x * amount, self.y * amount, 0)
	return rotation, self.offset
end

function handheld.New(seed)
	return setmetatable(
		{
			seed = seed or math.random(1, 2147483646),
			states = {},
			anticipated = {x = 0, y = 0, z = 0},
			lag_x = 0,
			lag_y = 0,
			lag_z = 0,
			lag_velocity_x = 0,
			lag_velocity_y = 0,
			lag_velocity_z = 0,
			next_adjust = 1,
			adjust_pitch = 0,
			adjust_yaw = 0,
			adjust_roll = 0,
			exertion = 0,
			breath_phase = 0,
			gait = 0,
			step_phase = 0,
			step_rate = 1,
			step_size = 1,
			grounded = true,
			fall_speed = 0,
			pitch = 0,
			yaw = 0,
			roll = 0,
			x = 0,
			y = 0,
			offset = Vec3(),
		},
		META
	)
end

return handheld
