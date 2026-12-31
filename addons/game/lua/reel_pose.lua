local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local animations = import("lua/animations.lua")
local aim_pose = import("lua/aim_pose.lua")
local body_pose = import("lua/body_pose.lua")
local character_scale = import("lua/character_scale.lua")
-- what a blade makes of whoever it hits without taking them off their feet: they are whipped along with the cut, folded
-- by one that comes down, thrown open by one that goes up and doubled over by the point. Off the ground they are thrown
-- about instead, turned further by every hit until they land
local reel_pose = {}
local UP = Vec3(0, 1, 0)
reel_pose.Duration = 0.6
-- how much later the head and the arms go than the chest, in seconds
reel_pose.Lag = {pelvis = 0, spine = 0.01, head = 0.045, arm_r = 0.06, arm_l = 0.075}
reel_pose.Attack = 0.035
reel_pose.Hold = 0.1
reel_pose.Damping = 6
reel_pose.Frequency = 10
-- pelvis {x, y, z, pitch, yaw, roll}, the rest as in body_pose.lua. They are added up by how much the cut goes that way
reel_pose.Shapes = {
	-- to the right of who is hit, mirrored for the left
	side = {
		pelvis = {0.09, -0.05, 0.04, 0, 0, -0.12},
		spine = {-0.12, 0, -0.5},
		head = {0, 0, -0.55},
		arm_r = {0.5, 0.9, 0.5},
		arm_l = {0.9, 0.2, 0.7},
	},
	down = {
		pelvis = {0, -0.24, 0.02, -0.1, 0, 0},
		spine = {-0.95, 0, 0},
		head = {-0.75, 0, 0},
		arm_r = {0.6, 0.5, 0.3},
		arm_l = {0.5, 0.6, 0.3},
	},
	up = {
		pelvis = {0, 0.02, -0.06, 0.16, 0, 0},
		spine = {0.75, 0, 0},
		head = {0.8, 0, 0},
		arm_r = {0.9, 1, 0.3},
		arm_l = {0.7, 1.1, 0.3},
	},
	-- into the belly, and into the back
	back = {
		pelvis = {0, -0.08, 0.2, -0.22, 0, 0},
		spine = {-0.9, 0, 0},
		head = {-0.35, 0, 0},
		arm_r = {1.2, 0.2, 0.25},
		arm_l = {1.1, 0.25, 0.25},
	},
	forward = {
		pelvis = {0, -0.05, -0.18, 0.18, 0, 0},
		spine = {0.7, 0, 0},
		head = {0.65, 0, 0},
		arm_r = {-0.8, 0.6, 0.3},
		arm_l = {-0.7, 0.7, 0.3},
	},
}
-- the chest and the head turn around the side that was hit
reel_pose.Twist = {spine = 0.75, head = 0.6, pelvis = 0.25}
reel_pose.Step = 0.2
local STEP_KEYS = {{0, 0}, {0.06, 0}, {0.3, 1}, {0.55, 1}, {1, 0}}
local LIFT_KEYS = {{0, 0}, {0.06, 0}, {0.18, 1}, {0.3, 0}, {0.62, 0}, {0.8, 0.7}, {1, 0}}
local MIRRORED = {arm_r = "arm_l", arm_l = "arm_r"}
local MIRROR = {
	pelvis = {-1, 1, 1, 1, -1, -1},
	spine = {1, -1, -1},
	head = {1, -1, -1},
	arm_r = {1, 1, 1},
	arm_l = {1, 1, 1},
}
local TRACKS = {"pelvis", "spine", "head", "arm_r", "arm_l"}
local TWISTED = {pelvis = 5, spine = 2, head = 2}
local frame = body_pose.NewFrame()
local value = {0}

local function get_swing(time)
	if time <= 0 then return 0 end

	if time < reel_pose.Attack then return 1 - (1 - time / reel_pose.Attack) ^ 3 end

	if time < reel_pose.Hold then return 1 end

	time = time - reel_pose.Hold
	return math.exp(-reel_pose.Damping * time) * math.cos(reel_pose.Frequency * time)
end

local function add_shape(shape, amount, mirrored)
	if amount < 0.01 then return end

	for _, name in ipairs(TRACKS) do
		local from = shape[mirrored and MIRRORED[name] or name]
		local out, signs = frame[name], MIRROR[name]

		for i = 1, #from do
			out[i] = out[i] + from[i] * amount * (mirrored and signs[i] or 1)
		end
	end
end

-- x, y and z are the way of the cut in the frame of who is hit, x is right and z is back. turn is as in hit_pose.GetTurn
function reel_pose.Init(inst, x, y, z, turn)
	inst.cut_x, inst.cut_y, inst.cut_z, inst.cut_turn = x, y, z, turn
end

function reel_pose.Apply(bones, inst, pose)
	local x, y, z = inst.cut_x, inst.cut_y, inst.cut_z
	local time = inst.phase * inst.duration

	for _, name in ipairs(TRACKS) do
		local out = frame[name]

		for i = 1, #out do
			out[i] = 0
		end
	end

	local shapes = reel_pose.Shapes
	add_shape(shapes.side, math.abs(x), x < 0)
	add_shape(y < 0 and shapes.down or shapes.up, math.abs(y))
	add_shape(z > 0 and shapes.back or shapes.forward, math.abs(z))

	for name, amount in pairs(reel_pose.Twist) do
		local out = frame[name]
		out[TWISTED[name]] = out[TWISTED[name]] + inst.cut_turn * amount
	end

	for _, name in ipairs(TRACKS) do
		local out, swing = frame[name], get_swing(time - reel_pose.Lag[name])

		for i = 1, #out do
			out[i] = out[i] * swing
		end
	end

	-- the foot on the side it goes to catches it
	local step = animations.SampleKeys(STEP_KEYS, inst.phase, value, 1)[1] * reel_pose.Step
	local lift = animations.SampleKeys(LIFT_KEYS, inst.phase, value, 1)[1] * 0.07
	local caught, other = frame.foot_r, frame.foot_l

	if x < 0 then caught, other = other, caught end

	caught[1], caught[2], caught[3], caught[4] = x * step, lift, math.max(z, 0.35) * step, -lift * 5
	other[1], other[2], other[3], other[4] = 0, 0, 0, 0
	frame.reach = not pose.airborne
	body_pose.Apply(bones, frame, inst.weight, pose)
end

do
	-- the springs that turn who is thrown about, in radians a second
	local FREQUENCY = 6.5
	local MAX_STEP = 1 / 120
	-- how far they lie back while they go up and when they come down
	local RISING, FALLING = 1.05, 1.4
	local FALL_SPEED = 5
	-- the speed something has to go up with to throw them about, and the one that does all the way
	local LEAST_SPEED, FULL_SPEED = 1.5, 3.5
	-- how hard a hit has to be to turn them over
	local TURN_STRENGTH = 0.8
	local CENTER = 0.95
	-- from a bone to the skin
	local THICKNESS = 0.1
	-- from this far up they come down to where the body touches the ground however it is turned
	local SETTLE_HEIGHT = 1.6
	local PROBE_LIFT = Vec3(0, 0.5, 0)
	local DOWN = Vec3(0, -1, 0)

	local function is_world(entity)
		local body = entity.rigid_body
		return body ~= nil and (body.WorldGeometry or body:IsStatic())
	end

	local function get_ground_distance(pose)
		local scale = character_scale.Get(pose.Owner)
		local hit = physics.RayCast(
			pose.Owner.transform:GetPosition() + PROBE_LIFT,
			DOWN,
			PROBE_LIFT.y + SETTLE_HEIGHT * scale,
			pose.Owner,
			is_world
		)
		return hit and math.max(hit.distance - PROBE_LIFT.y, 0) / scale or SETTLE_HEIGHT
	end

	local up = body_pose.NewFrame()
	up.reach = false
	up.spine = {0.6, 0, 0}
	up.head = {0.6, 0, 0}
	up.arm_r = {-0.75, 0.75, 0.35}
	up.arm_l = {-0.5, 0.95, 0.5}
	up.foot_r = {0.04, 0.16, 0.34, -0.7}
	up.foot_l = {-0.04, 0.05, 0.14, -0.5}
	local down = body_pose.NewFrame()
	down.reach = false
	down.spine = {-0.55, 0, 0}
	down.head = {0.35, 0, 0}
	down.arm_r = {1.6, 0.5, 0.3}
	down.arm_l = {1.35, 0.75, 0.45}
	down.foot_r = {0.05, 0.36, -0.36, 0.3}
	down.foot_l = {-0.06, 0.2, -0.48, 0.2}
	local mixed = body_pose.NewFrame()
	mixed.reach = false

	local function spring(state, name, target, dt)
		local at, speed = state[name], state[name .. "_speed"]
		local count = math.ceil(dt / MAX_STEP)
		local step = dt / count

		for _ = 1, count do
			speed = speed + (
					(
						target - at
					) * FREQUENCY * FREQUENCY - speed * 2 * 0.75 * FREQUENCY
				) * step
			at = at + speed * step
		end

		state[name], state[name .. "_speed"] = at, speed
	end

	-- a hit on somebody who is off the ground or is about to be
	function reel_pose.Throw(pose, inst)
		local state = pose.juggle

		if not state then
			state = {
				power = 0,
				pitch = 0,
				pitch_speed = 0,
				yaw = 0,
				yaw_speed = 0,
				side = 1,
				flips = 0,
				turns = 0,
				fall = 0,
				height = SETTLE_HEIGHT,
			}
			pose.juggle = state
		end

		-- pushed onto the back, or onto the face when it came from behind
		if math.abs(inst.cut_z) > 0.5 then state.side = inst.cut_z > 0 and 1 or -1 end

		state.hit = 0
		state.waiting = inst

		if inst.strength >= TURN_STRENGTH then
			if inst.cut_y > 0.6 then
				state.flips = state.flips + state.side
			elseif math.abs(inst.cut_x) > 0.6 then
				state.turns = state.turns - math.sign(inst.cut_x)
			end
		end
	end

	-- it lasts for as long as they are in the air. Returns how hard they come down when they do
	function reel_pose.UpdateThrow(pose, dt)
		local state = pose.juggle

		if not state then return end

		-- what holds them or their limp body moves them now
		local owner = pose.Owner

		if
			owner.ragdoll and
			owner.ragdoll.Limp or
			owner.character_movement and
			owner.character_movement.latch
		then
			pose.juggle = nil
			return
		end

		state.hit = state.hit + dt

		if not pose.airborne then
			-- the push comes a moment after the hit
			if state.power == 0 and state.hit < 0.25 then return end

			local power = state.power
			pose.juggle = nil
			return power
		end

		state.height = get_ground_distance(pose)
		state.power = math.max(
			state.power,
			math.clamp((math.abs(pose.vertical_speed) - LEAST_SPEED) / (FULL_SPEED - LEAST_SPEED), 0, 1)
		)
		local fall = math.clamp(0.5 - pose.vertical_speed / FALL_SPEED, 0, 1)
		state.fall = state.fall + (fall - state.fall) * (1 - math.exp(-10 * dt))
		spring(
			state,
			"pitch",
			(
					math.lerp(state.fall, RISING, FALLING) * state.side + state.flips * math.tau
				) * state.power,
			dt
		)
		spring(state, "yaw", state.turns * math.tau * state.power, dt)
	end

	local turned = Quat()
	local pivot = Vec3()

	local function turn_body(inst, pose, position, rotation)
		local scale = character_scale.Get(pose.Owner)

		if not pose.airborne then inst.height = 0 end

		pivot:Set(0, CENTER * scale, 0)
		local weight = inst.landed and inst.weight or 1
		turned:Set(rotation.x, rotation.y, rotation.z, rotation.w)
		turned:RotatePitch(inst.pitch * weight):RotateYaw(inst.yaw * weight)
		local moved = position + rotation:VecMul(pivot) - turned:VecMul(pivot)
		inst.up = turned:GetConjugated():VecMul(UP)
		local drop = 0

		if inst.lowest then
			drop = (moved.y - position.y + inst.lowest * scale) * (1 - inst.height / SETTLE_HEIGHT)
		end

		position:Set(moved.x, moved.y - drop, moved.z)
		rotation:Set(turned.x, turned.y, turned.z, turned.w)
	end

	-- where the body of somebody who is thrown is, for what goes on with it from there
	function reel_pose.TurnBody(pose, position, rotation)
		for _, inst in ipairs(pose.anims) do
			if inst.def.Body == reel_pose.ApplyThrowBody and inst.pitch then
				turn_body(inst, pose, position, rotation)
			end
		end
	end

	function reel_pose.ApplyThrowBody(inst, pose, position, rotation)
		local state = pose.juggle
		local ragdoll = pose.Owner.ragdoll

		-- it has been turned by reel_pose.TurnBody
		if ragdoll and ragdoll.Limp then return end

		if state then
			inst.pitch, inst.yaw, inst.height = state.pitch, state.yaw, state.height
		elseif not inst.landed then
			-- the shortest way back up
			inst.landed = true
			inst.pitch, inst.yaw = math.normalizeangle(inst.pitch), math.normalizeangle(inst.yaw)
		end

		turn_body(inst, pose, position, rotation)
	end

	function reel_pose.ApplyThrow(bones, inst, pose)
		local state = pose.juggle

		if state then inst.fall, inst.power = state.fall, state.power end

		for name, out in pairs(mixed) do
			if type(out) == "table" then
				for i = 1, #out do
					out[i] = math.lerp(inst.fall, up[name][i], down[name][i])
				end
			end
		end

		body_pose.Apply(bones, mixed, inst.weight * inst.power, pose)

		if not inst.up then return end

		local up = inst.up
		local lowest = math.huge

		for _, name in ipairs(aim_pose.Bones) do
			local bone = bones[name]
			lowest = math.min(lowest, bone.m30 * up.x + bone.m31 * up.y + bone.m32 * up.z)
		end

		inst.lowest = lowest - THICKNESS
	end

	function reel_pose.IsThrown(pose)
		return pose.juggle ~= nil and pose.juggle.power > 0
	end
end

return reel_pose
