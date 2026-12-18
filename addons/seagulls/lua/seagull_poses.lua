local calls = import("lua/seagull_calls.lua")
local poses = {}
local sin, cos, pi, max, min = math.sin, math.cos, math.pi, math.max, math.min
local DEFAULT = {
	height = 0.15,
	stance = 1,
	shift = 0,
	pitch = 0.08,
	roll = 0,
	fluff = 1,
	neck_pitch = 0.35,
	neck_length = 0.055,
	head_yaw = 0,
	head_pitch = 0.05,
	head_roll = 0,
	gape = 0,
	fold_r = 0,
	fold_l = 0,
	lift_r = 0,
	lift_l = 0,
	stretch_r = 0,
	stretch_l = 0,
	flap = 0,
	flex = 0,
	sweep = 0,
	foot_x_r = 0.035,
	foot_y_r = 0,
	foot_z_r = 0.02,
	foot_x_l = 0.035,
	foot_y_l = 0,
	foot_z_l = 0.02,
	toe_r = 0,
	toe_l = 0,
}
-- how fast each parameter follows its target, per second
local RATES = {
	height = 6,
	stance = 6,
	shift = 6,
	pitch = 6,
	roll = 10,
	fluff = 3,
	neck_pitch = 10,
	neck_length = 10,
	head_yaw = 9,
	head_pitch = 12,
	head_roll = 12,
	gape = 30,
	fold_r = 5,
	fold_l = 5,
	lift_r = 8,
	lift_l = 8,
	stretch_r = 4,
	stretch_l = 4,
	flap = 30,
	flex = 30,
	sweep = 20,
	foot_x_r = 20,
	foot_y_r = 20,
	foot_z_r = 20,
	foot_x_l = 20,
	foot_y_l = 20,
	foot_z_l = 20,
	toe_r = 10,
	toe_l = 10,
}

function poses.New()
	local state = {
		params = {},
		target = {},
		look_time = 0,
		look_yaw = 0,
		look_pitch = 0,
		gait = 0,
		wingbeat = 0,
	}

	for key, value in pairs(DEFAULT) do
		state.params[key] = value
		state.target[key] = value
	end

	return state
end

local function tuck(t, side, height)
	t["foot_x_" .. side] = 0.014
	t["foot_y_" .. side] = height - 0.065
	t["foot_z_" .. side] = 0.035
	t["toe_" .. side] = -1.3
end

local function head_pose(t, neck_pitch, neck_length, head_pitch)
	t.neck_pitch, t.neck_length, t.head_pitch = neck_pitch, neck_length, head_pitch
end

-- the target of every parameter for what the bird does on the ground, t seconds into it
local POSES = {}

function POSES.stand(t, s, time) end

function POSES.alert(t, s, time)
	head_pose(t, 0.1, 0.085, -0.05)
end

POSES.watch = POSES.alert

function POSES.one_leg(t, s, time)
	tuck(t, s.side, t.height)
	t.fluff = 1.08
	head_pose(t, 0.2, 0.035, 0.1)
end

function POSES.sit(t, s, time)
	t.height, t.stance = 0.075, 0
	t.foot_y_r, t.foot_y_l, t.foot_z_r, t.foot_z_l = 0, 0, -0.01, -0.01
	t.toe_r, t.toe_l = 0, 0
	t.fluff = 1.1
	head_pose(t, 0.15, 0.03, 0.05)
end

function POSES.sleep(t, s, time)
	if s.water then
		POSES.float(t, s, time)
	elseif s.side == "l" then
		POSES.sit(t, s, time)
	else
		POSES.one_leg(t, s, time)
	end

	t.fluff = 1.12
	head_pose(t, -2.3, 0.025, 0.6)
	t.head_yaw = 2.9
end

function POSES.preen(t, s, time)
	local spot = math.floor(time / 1.2 + s.seed) % 5

	if spot == 0 or spot == 1 then
		local side = spot == 0 and 1 or -1
		head_pose(t, -1, 0.04, 0.9)
		t.head_yaw = 2.4 * side
	elseif spot == 2 then
		head_pose(t, 1.1, 0.045, 1.4)
	else
		local side = spot == 3 and "r" or "l"
		head_pose(t, 0.4, 0.05, 0.8)
		t.head_yaw = spot == 3 and -1.7 or 1.7
		t["lift_" .. side] = 0.15
		t["fold_" .. side] = 0.12
	end

	t.fluff = 1.06
	t.head_roll = 0.15 * sin(time * 30)
	t.gape = 0.08 + 0.08 * sin(time * 25)
end

function POSES.stretch(t, s, time)
	local side = s.side
	t["fold_" .. side] = 0.75
	t["stretch_" .. side] = 1
	t["foot_x_" .. side] = 0.04
	t["foot_y_" .. side] = 0.03
	t["foot_z_" .. side] = 0.14
	t["toe_" .. side] = -0.5
	head_pose(t, 0.7, 0.07, 0.4)
end

function POSES.stretch_both(t, s, time)
	t.fold_r, t.fold_l = 0.85, 0.85
	t.lift_r, t.lift_l = 1.1, 1.1
	head_pose(t, 0.6, 0.075, 0.2)
end

function POSES.shake(t, s, time)
	local fade = max(1 - time / 0.8, 0)
	t.roll = 0.25 * sin(time * 45) * fade
	t.head_roll = 0.4 * sin(time * 45 + 1) * fade
	t.fluff = 1.18
end

function POSES.yawn(t, s, time)
	head_pose(t, 0.6, 0.08, -0.4)
	t.gape = 0.7 * max(sin(pi * min(time / 1.2, 1)), 0)
end

function POSES.peck(t, s, time)
	local jab = max(sin(time * 9), 0) ^ 4
	t.pitch = 0.3
	head_pose(t, 1.35 + 0.1 * jab, 0.075 + 0.02 * jab, 1.35)
end

POSES.eat = POSES.peck

function POSES.gulp(t, s, time)
	head_pose(t, -0.2, 0.09 + 0.01 * sin(time * 14), -0.7)
	t.gape = 0.25
end

function POSES.beg(t, s, time)
	t.height, t.pitch = 0.12, 0.3
	head_pose(t, 0.6, 0.035, -0.6 + 0.2 * sin(time * 9))
	t.fold_r, t.fold_l = 0.08, 0.08
	t.lift_r = 0.06 * sin(time * 28)
	t.lift_l = t.lift_r
end

function POSES.head_toss(t, s, time)
	head_pose(t, 0.3, 0.045, 0.2 - 1.0 * max(sin(2 * pi * 1.4 * time), 0) ^ 4)
	t.gape = 0.15
end

function POSES.threat(t, s, time)
	t.pitch = -0.3
	t.height = 0.16
	head_pose(t, 0, 0.1, 0.75)
	t.fold_r, t.fold_l = 0.12, 0.12
	t.lift_r, t.lift_l = 0.25, 0.25
end

function POSES.grass_pull(t, s, time)
	if time % 1.2 < 0.6 then
		head_pose(t, 1.4, 0.085, 1.4)
		t.pitch = 0.3
	else
		head_pose(t, -0.1, 0.06, 0.3)
		t.head_roll = 0.3
	end
end

function POSES.choke(t, s, time)
	t.height = 0.11
	t.pitch = 0.5 + 0.08 * sin(time * 9)
	head_pose(t, 1.25, 0.05, 1.3)
	t.fold_r, t.fold_l = 0.05, 0.05
end

function POSES.long_call(t, s, time)
	local first = s.call_notes and s.call_notes[1]

	if first and time < first.t + first.d + 0.1 then
		t.pitch = 0.25
		head_pose(t, 1.3, 0.065, 1.45)
	else
		t.pitch = -0.15
		head_pose(t, -0.35, 0.09, -1)
	end

	t.fold_r, t.fold_l = 0.1, 0.1
	t.lift_r, t.lift_l = 0.15, 0.15
end

function POSES.mew(t, s, time)
	t.pitch = 0.15
	head_pose(t, 0.75, 0.07, 0.55)
end

function POSES.regurgitate(t, s, time)
	t.pitch = 0.4
	head_pose(t, 1.25, 0.05 + 0.012 * sin(time * 11), 1.35)
	t.gape = 0.35
end

function POSES.mount(t, s, time)
	t.fold_r, t.fold_l = 0.75, 0.75
	t.lift_r = 0.5 + 0.3 * sin(2 * pi * 2.5 * time)
	t.lift_l = t.lift_r
	t.pitch = -0.1
	t.height = 0.12
	t.foot_y_r = 0.01 * max(sin(time * 12), 0)
	t.foot_y_l = 0.01 * max(-sin(time * 12), 0)
	head_pose(t, 0.3, 0.07, 0.3)
end

function POSES.mounted(t, s, time)
	t.height, t.pitch = 0.12, 0.15
	head_pose(t, 0.2, 0.035, -0.4)
	t.fluff = 1.05
end

function POSES.carry(t, s, time)
	head_pose(t, 0.4, 0.06, 0.1)
end

-- sitting on water, the legs paddling out of sight
function POSES.float(t, s, time)
	t.height, t.stance = 0.07, 0
	tuck(t, "r", t.height)
	tuck(t, "l", t.height)
	t.pitch = 0.02
	t.fluff = 1.05
	head_pose(t, 0.25, 0.045, 0.05)
end

-- dips the head and breast, rises, rolls and beats the wings against the water
function POSES.bathe(t, s, time)
	POSES.float(t, s, time)
	local cycle = (time + s.seed) % 1.7
	t.fluff = 1.18

	if cycle < 0.5 then
		t.pitch = 0.55
		t.height = 0.05
		head_pose(t, 1.5, 0.05, 1.2)
	else
		local fade = (cycle - 0.5) / 1.2
		t.fold_r, t.fold_l = 0.55, 0.55
		t.lift_r = 0.35 + 0.35 * sin(time * 34)
		t.lift_l = t.lift_r
		t.roll = 0.3 * sin(time * 5) * (1 - fade)
		head_pose(t, 0.3, 0.05, -0.2)
	end

	t.head_roll = 0.3 * sin(time * 21)
end

-- treads fast on the spot, looking down where the feet work the ground
function POSES.paddle(t, s, time)
	local tread = sin(time * 2 * pi * 3.2)
	t.foot_y_r = 0.022 * max(tread, 0)
	t.foot_y_l = 0.022 * max(-tread, 0)
	t.toe_r, t.toe_l = -0.4 * max(tread, 0), -0.4 * max(-tread, 0)
	t.roll = 0.04 * tread
	t.pitch = 0.22
	local jab = (time + s.seed) % 3.1 > 2.6 and 1 or 0
	head_pose(t, 0.95 + 0.45 * jab, 0.05 + 0.025 * jab, 1.1 + 0.25 * jab)
end

-- low and fluffed, the wings let down and half spread and the back tilted to the sun
function POSES.sunbathe(t, s, time)
	POSES.sit(t, s, time)
	t.fluff = 1.15
	t.fold_r, t.fold_l = 0.32, 0.32
	t.lift_r, t.lift_l = -0.15, -0.15
	t.roll = s.side == "r" and 0.22 or -0.22
	head_pose(t, 0.35, 0.03, 0.15)
end

-- too warm: sleeked, the wings held off the body and the throat fluttering with the bill open
function POSES.pant(t, s, time)
	t.fluff = 0.92
	t.fold_r, t.fold_l = 0.14, 0.14
	t.lift_r, t.lift_l = 0.12, 0.12
	head_pose(t, 0.15, 0.07, -0.05)
	t.gape = 0.3 + 0.06 * sin(time * 38)
end

-- a chick hiding: pressed flat, the neck drawn in, still
function POSES.crouch(t, s, time)
	t.height, t.stance = 0.06, 0
	t.foot_y_r, t.foot_y_l, t.foot_z_r, t.foot_z_l = 0, 0, -0.01, -0.01
	t.toe_r, t.toe_l = 0, 0
	t.fluff = 0.96
	t.pitch = 0.12
	head_pose(t, 0.7, 0.015, 0.35)
end

-- on the eggs: low and fluffed, now and then rising to turn them with the bill
function POSES.incubate(t, s, time)
	POSES.sit(t, s, time)
	t.height = 0.095
	t.fluff = 1.14
	local cycle = (time + s.seed * 3) % 9

	if cycle > 7.4 then
		t.height = 0.13
		t.pitch = 0.35
		head_pose(t, 1.45, 0.06, 1.35)
		t.head_roll = 0.25 * sin(time * 9)
	elseif cycle < 0.6 then
		t.roll = 0.12 * sin(time * 16)
	end
end

-- shaping the nest: sitting in the cup, scraping backwards with the feet and tucking material with the bill
function POSES.build(t, s, time)
	POSES.sit(t, s, time)
	t.height = 0.085
	local kick = sin(time * 2 * pi * 2.2)
	t.foot_z_r = 0.04 + 0.05 * max(kick, 0)
	t.foot_z_l = 0.04 + 0.05 * max(-kick, 0)
	t.roll = 0.06 * kick

	if (time + s.seed) % 3 > 1.8 then
		head_pose(t, 1.3, 0.06, 1.3)
		t.pitch = 0.25
	end
end

-- dips the bill to the water, then raises the head to let it run down
function POSES.drink(t, s, time)
	local cycle = (time + s.seed) % 1.8

	if cycle < 0.7 then
		t.pitch = 0.3
		head_pose(t, 1.45, 0.07, 1.35)
	else
		head_pose(t, -0.2, 0.08, -0.75)
		t.gape = 0.06
	end
end

-- a chick working its wings on the spot, long before it can fly
function POSES.flap_practice(t, s, time)
	t.fold_r, t.fold_l = 0.9, 0.9
	t.lift_r = 0.55 + 0.55 * sin(time * 2 * pi * 3)
	t.lift_l = t.lift_r
	t.pitch = -0.1
	head_pose(t, 0.3, 0.06, 0.1)
end

function POSES.dead(t, s, time)
	t.height, t.stance = 0.08, 0
	t.roll = 1.5
	t.fold_r, t.fold_l = 0.5, 0.5
	t.flap = -0.2
	head_pose(t, 1.6, 0.06, 1.4)
	t.foot_y_r, t.foot_y_l = 0.05, 0.05
	t.toe_r, t.toe_l = -1.4, -1.4
end

local LOOKS = {
	stand = true,
	alert = true,
	watch = true,
	beg = true,
	threat = true,
	head_toss = true,
	mew = true,
	carry = true,
	float = true,
	pant = true,
	incubate = true,
}

-- s: pose (name), pose_time, side, seed, call_notes, call_time, look_yaw (to what it attends, relative), ground (bool),
-- speed (horizontal), vy, height_above (ground distance when flying), turn (yaw rate), size
function poses.Update(state, s, dt)
	local t = state.target

	for key, value in pairs(DEFAULT) do
		t[key] = value
	end

	local pose = s.pose
	local time = s.pose_time
	local flying = not s.ground and pose ~= "dead" and pose ~= "mount"

	if flying then
		local speed = math.sqrt(s.speed * s.speed + s.vy * s.vy)
		local slow = speed < 2.5
		local landing = s.vy < 0.2 and s.height_above < 1.2
		local flapping = slow or s.vy > 0.4 or sin(s.clock * 0.6 + s.seed * 3) > 0.1
		t.height, t.stance = 0.11, 0
		t.fold_r, t.fold_l = 1, 1
		t.pitch = -math.asin(math.clamp(s.vy / max(speed, 0.01), -1, 1)) * 0.6
		t.roll = math.clamp(-s.turn * 0.35, -0.7, 0.7)
		head_pose(t, 0.9, 0.04, -0.3)

		if flapping then
			local frequency = slow and 4.5 or 3.2
			state.wingbeat = state.wingbeat + dt * frequency * 2 * pi
			local beat = state.wingbeat
			local amplitude = slow and 0.95 or 0.7
			t.flap = 0.15 + amplitude * sin(beat)
			t.flex = -0.55 * amplitude * sin(beat - 0.9)
			t.sweep = 0.08 + 0.25 * (1 - cos(beat)) / 2
			local down = sin(beat) < 0

			if down and not state.down then state.beat = true end

			state.down = down
		else
			t.flap, t.flex, t.sweep = 0.08, 0.05, 0.12
		end

		if slow or landing then
			t.pitch = -0.45
			t.foot_x_r, t.foot_x_l = 0.035, 0.035
			t.foot_y_r, t.foot_y_l = 0.0, 0.0
			t.foot_z_r, t.foot_z_l = -0.04, -0.04
			t.toe_r, t.toe_l = 0.3, 0.3
		else
			t.foot_x_r, t.foot_x_l = 0.02, 0.02
			t.foot_y_r, t.foot_y_l = 0.06, 0.06
			t.foot_z_r, t.foot_z_l = 0.17, 0.17
			t.toe_r, t.toe_l = -1.6, -1.6
		end

		if pose == "mount" then POSES.mount(t, s, time) end
	else
		local walk = POSES[pose] or POSES.stand
		walk(t, s, time)

		if s.speed > 0.05 and pose ~= "dead" and pose ~= "mount" then
			local running = s.speed > 1
			local stride = (running and 0.2 or 0.11) * s.size
			state.gait = state.gait + s.speed / stride * dt * pi
			local gait = state.gait
			local reach = running and 0.07 or 0.045
			t.foot_z_r = 0.02 - reach * sin(gait)
			t.foot_z_l = 0.02 + reach * sin(gait)
			t.foot_y_r = 0.03 * max(cos(gait), 0)
			t.foot_y_l = 0.03 * max(-cos(gait), 0)
			t.toe_r, t.toe_l = -0.3 * max(cos(gait), 0), -0.3 * max(-cos(gait), 0)
			t.foot_x_r, t.foot_x_l = 0.035, 0.035
			t.roll = t.roll + 0.06 * sin(gait)
			t.pitch = t.pitch + 0.05
			t.neck_length = t.neck_length + 0.008 * cos(2 * gait)
			t.height, t.stance = 0.15, 1

			if running then t.fold_r, t.fold_l = 0.25, 0.25 end

			local step = sin(gait) > 0

			if step ~= state.step then
				state.step = step
				state.stepped = true
			end
		end
	end

	if LOOKS[pose] and not flying then
		state.look_time = state.look_time - dt

		if s.look_yaw then
			state.look_yaw = math.clamp(s.look_yaw, -2, 2)
		elseif state.look_time <= 0 then
			state.look_time = math.randomf(0.6, 3)
			state.look_yaw = math.random() < 0.3 and 0 or math.randomf(-1.6, 1.6)
			state.look_pitch = math.randomf(-0.25, 0.2)
		end

		t.head_yaw = state.look_yaw
		t.head_pitch = t.head_pitch + state.look_pitch
	end

	if s.call_notes then
		t.gape = max(t.gape, calls.GetGape(s.call_notes, s.call_time))
	end

	local p = state.params

	for key, value in pairs(t) do
		local current = p[key]
		p[key] = current + (value - current) * min(dt * RATES[key], 1)
	end

	if flying then p.flap, p.flex, p.sweep = t.flap, t.flex, t.sweep end

	return p
end

return poses
