local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local npc_motor = import("lua/npc_motor.lua")
local wings = {Physical = true, CruiseFraction = 0.5}
local GROUND_INTERVAL = 0.1
local GROUND_PROBE = 0.2
local GROUND_TRACE = {IgnoreRigidBodies = false}
local DOWN = Vec3(0, -1, 0)
local ACTIVE_LIFT = 0.2
local FLEE_LIFT = 1
local CARRY_LIFT_GAIN = 0.1
local CARRY_LIFT_LIMIT = 0.25
local CARRY_VERTICAL_DAMPING = 0.05
local FEEL_INTERVAL = 0.15
local FEEL_SPREAD = 0.7
local FEEL_CEILING = 1.2
local FEEL_OVER = 1.8
local LIGHT_MASS = 20
local VEER_ANGLE = 1.5
local VEER_HOLD = 1.5
local UNDER_TIME = 1.2
local TURN_MIN_SPEED = 1.5
-- what a brain asks for is read as the change in velocity it wants over this long
local RESPONSE = 1 / 3
local impulse = Vec3()
local probe = Vec3()
local ignored

local function not_ignored(entity)
	return entity ~= ignored
end

-- points around the middle, for a body resting on an edge or a corner with its middle over the drop
local RING = {}

for i = 1, 6 do
	local angle = i / 6 * math.pi * 2
	RING[i] = {math.sin(angle), math.cos(angle)}
end

local function ground_below(agent, x, z, reach)
	probe.x, probe.y, probe.z = x, agent.y, z
	return physics.RayCast(probe, DOWN, reach, agent.Owner, ignored and not_ignored, GROUND_TRACE)
end

-- what a bird would fly into: not animals or people, which move, nor light things it would knock aside
local function solid(entity)
	if entity == ignored or entity.ai_controller or entity.character_movement then
		return false
	end

	local rigid_body = entity.rigid_body
	return not rigid_body or not rigid_body:IsDynamic() or rigid_body:GetMass() > LIGHT_MASS
end

local direction = Vec3()

local function feel(agent, x, y, z, dx, dy, dz, length)
	probe.x, probe.y, probe.z = x, y, z
	direction.x, direction.y, direction.z = dx, dy, dz
	local hit = physics.RayCast(probe, direction, length, agent.Owner, solid, GROUND_TRACE)
	return hit and hit.distance or length, hit
end

-- looks along where it is about to go, a little to each side, below and overhead: how far to veer and to which
-- side, how much to climb and slow, and a push off anything it is about to touch. agent.feel_reach, when the brain
-- sets it, is how far off the spot it is making for is, so it does not shy from what it lands on
local function sense(agent, hx, hz, speed)
	agent.veer, agent.climb, agent.slow, agent.push_x, agent.push_z = 0, 0, 0, 0, 0
	local carrying = agent.carrying
	ignored = carrying and carrying.Owner
	local x, y, z = agent.x, agent.y, agent.z
	local length = math.clamp(speed * 0.9 + 1, 1.5, 6)

	if agent.feel_reach then length = math.min(length, agent.feel_reach) end

	if length > 0.3 then
		local ahead, hit = feel(agent, x, y, z, hx, 0, hz, length)

		if hit then
			local w = 1 - ahead / length
			local c, s = math.cos(FEEL_SPREAD), math.sin(FEEL_SPREAD)
			local left = feel(agent, x, y, z, hx * c + hz * s, 0, hz * c - hx * s, length)
			local right = feel(agent, x, y, z, hx * c - hz * s, 0, hz * c + hx * s, length)

			-- keeps to the side it chose for a moment, so it does not dither between two walls
			if agent.veer_time <= 0 or agent.veer_side == 0 then
				agent.veer_side = left > right and 1 or left < right and -1 or (math.random() < 0.5 and 1 or -1)
				agent.veer_time = VEER_HOLD
			end

			-- low enough to clear by climbing
			local over = feel(agent, x, y + FEEL_OVER, z, hx, 0, hz, ahead + 0.6)

			if over > ahead + 0.5 then agent.climb = w * 15 end

			agent.veer = agent.veer_side * w
			agent.slow = 0.6 * w

			if ahead < 0.6 then
				agent.push_x, agent.push_z = hit.normal.x * 4, hit.normal.z * 4
			end
		end

		-- the face of something low just ahead, not the ground it flies over
		local low_length = length * 0.8
		local low, low_hit = feel(agent, x, y, z, hx * 0.8, -0.6, hz * 0.8, low_length)

		if low_hit and low_hit.normal.y < 0.7 then
			agent.climb = math.max(agent.climb, (1 - low / low_length) * 12)
		end
	end

	agent.ceiling = feel(agent, x, y, z, 0, 1, 0, FEEL_CEILING) < FEEL_CEILING
	ignored = nil
end

local function wrap_angle(angle)
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

-- flies as a bird does: reads what it is asked for as the way it wants to be going in a moment, turns its heading
-- toward that at the rate its wings allow, so it flies arcs and banks round instead of stopping to turn, and
-- veers, slows and climbs for what its feelers find
local function steer(agent, definition, dt, ax, ay, az)
	local vx, vz = agent.vx, agent.vz
	local actual = math.sqrt(vx * vx + vz * vz)
	local wx, wz = vx + ax * RESPONSE, vz + az * RESPONSE
	local speed = math.sqrt(wx * wx + wz * wz)
	local want = speed > 0.05 and math.atan2(wx, wz) or agent.heading or math.atan2(vx, vz)

	if definition.ObstacleAvoidance then
		agent.veer_time = agent.veer_time - dt
		agent.under_time = agent.under_time - dt
		agent.feel_time = agent.feel_time - dt

		if agent.feel_time <= 0 then
			agent.feel_time = FEEL_INTERVAL
			sense(agent, math.sin(want), math.cos(want), math.max(speed, actual))
		end

		want = want + agent.veer * VEER_ANGLE
		speed = speed * (1 - agent.slow)
		ay = ay + agent.climb

		-- under a roof or an overhang and wanting up: backs out the way it came rather than climbing into it
		if agent.ceiling and ay > 1 then agent.under_time = UNDER_TIME end

		if agent.under_time > 0 then
			want = want + math.pi
			speed = math.max(speed, 1.5)
			ay = math.min(ay, 0)
		end
	end

	local heading = agent.heading

	-- nearly still it turns on the spot, and knocked off its line it picks up from where it is going
	if
		not heading or
		actual < 0.5 or
		(
			actual > TURN_MIN_SPEED and
			math.abs(wrap_angle(math.atan2(vx, vz) - heading)) > 1.6
		)
	then
		heading = actual < 0.5 and want or math.atan2(vx, vz)
	end

	local turning = definition.TurnAcceleration

	if turning then
		-- the turning circle tightens as it slows
		local rate = math.clamp(turning * agent.power / math.max(speed, actual, 0.1), 1.5, 7) * dt
		heading = wrap_angle(heading + math.clamp(wrap_angle(want - heading), -rate, rate))
	else
		heading = want
	end

	agent.heading = heading
	ax = (math.sin(heading) * speed - vx) / RESPONSE
	az = (math.cos(heading) * speed - vz) / RESPONSE

	if definition.ObstacleAvoidance then
		ax, az = ax + agent.push_x, az + agent.push_z
	end

	return ax, ay, az
end

function wings.Place(definition, origin, radius)
	return origin.x + math.randomf(-radius, radius),
	origin.y + math.randomf(definition.HeightMin, definition.HeightMax),
	origin.z + math.randomf(-radius, radius)
end

function wings.Init(agent, definition)
	agent.on_ground = false
	agent.ground_time = 0
	agent.support_x, agent.support_z = 0, 0
	agent.feel_time, agent.veer_time, agent.under_time = 0, 0, 0
	agent.veer, agent.veer_side, agent.climb, agent.slow = 0, 0, 0, 0
	agent.push_x, agent.push_z = 0, 0
	agent.ceiling = false
	agent.radius = agent.radius or 0
	agent.power = agent.power or 1
end

wings.Sync = npc_motor.SyncBody

function wings.IsOnGround(agent, dt)
	agent.ground_time = agent.ground_time - dt

	if agent.ground_time > 0 then return agent.on_ground end

	agent.ground_time = GROUND_INTERVAL
	local carrying = agent.carrying
	ignored = carrying and carrying.Owner
	-- from the middle, so a body sunk a little into the ground still finds it
	local reach = agent.radius + GROUND_PROBE * agent.power
	local hit = ground_below(agent, agent.x, agent.z, reach)
	agent.support_x, agent.support_z = 0, 0

	if not hit then
		local r = agent.radius * 0.7

		for i = 1, #RING do
			local ox, oz = RING[i][1], RING[i][2]
			hit = ground_below(agent, agent.x + ox * r, agent.z + oz * r, reach)

			if hit then
				agent.support_x, agent.support_z = ox, oz

				break
			end
		end
	end

	ignored = nil
	agent.on_ground = hit ~= nil
	return agent.on_ground
end

function wings.Step(agent, definition, dt)
	local body = agent.body
	local power = agent.power
	local carrying = agent.carrying
	local ax, ay, az = agent.ax * definition.Agility,
	agent.ay * definition.Agility,
	agent.az * definition.Agility
	local damping
	local on_ground = wings.IsOnGround(agent, dt)
	local walking

	-- flying is what the npc wants when it says, otherwise it walks while calm and flies when it wants something
	if agent.flying == nil then
		walking = not carrying and agent.Mood == "calm"
	else
		walking = not agent.flying
	end

	if walking and on_ground then
		local length = math.sqrt(ax * ax + az * az)
		local limit = definition.WalkAcceleration * power

		if length > limit then ax, az = ax / length * limit, az / length * limit end

		ay = 0
		-- held up only at its side: steps back onto what holds it
		ax, az = ax + agent.support_x * 4, az + agent.support_z * 4
		damping = agent.speed < definition.StopSpeed * power and
			definition.StopDamping or
			definition.WalkDamping
	else
		if definition.ObstacleAvoidance or definition.TurnAcceleration then
			ax, ay, az = steer(agent, definition, dt, ax, ay, az)
		end

		local length = math.sqrt(ax * ax + ay * ay + az * az)
		local limit = definition.FlyAcceleration * power

		if length > limit then
			ax, ay, az = ax / length * limit, ay / length * limit, az / length * limit
		end

		local jitter = definition.FlyJitter
		ax = ax + math.randomf(-jitter, jitter)
		ay = ay + math.randomf(-jitter, jitter)
		az = az + math.randomf(-jitter, jitter)
		damping = definition.FlyDamping
		local lift = 0

		if agent.flying ~= nil then
			lift = agent.flying and 1 or 0
		elseif carrying then
			local below = agent.hold_height - agent.y
			lift = 1 + math.clamp(below * CARRY_LIFT_GAIN, -CARRY_LIFT_LIMIT, CARRY_LIFT_LIMIT) - agent.vy * CARRY_VERTICAL_DAMPING
		elseif agent.Mood == "afraid" then
			lift = 1 + FLEE_LIFT
		elseif agent.Mood ~= "calm" then
			lift = 1 + ACTIVE_LIFT
		end

		if lift ~= 0 then
			local gravity = body:GetPhysics().Gravity
			ax, ay, az = ax - gravity.x * lift, ay - gravity.y * lift, az - gravity.z * lift
		end
	end

	local water = npc_motor.GetWaterLevel(agent)

	if water and agent.y - agent.radius < water then
		ay = ay + definition.WaterLift
	end

	local mass = body:GetMass()

	if carrying then mass = mass + carrying:GetMass() end

	local drag = mass * math.min(damping * dt, 1)
	impulse.x = ax * mass * dt - agent.vx * drag
	impulse.y = ay * mass * dt - agent.vy * drag
	impulse.z = az * mass * dt - agent.vz * drag
	body:ApplyImpulse(impulse)
end

return npc_motor.Register("wings", wings)
