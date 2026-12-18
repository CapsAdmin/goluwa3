local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local npc_motor = import("lua/npc_motor.lua")
local perception = import("lua/npc_perception.lua")
local wings = {Physical = true, Holds = true, CruiseFraction = 0.5}
local GROUND_INTERVAL = 0.1
local GROUND_PROBE = 0.2
-- birds and what is held or carried are in the held group: never ground or anything to fly round
local GROUND_TRACE = {IgnoreRigidBodies = false, GroupMask = bit.bnot(usercmd.HELD_COLLISION_GROUP)}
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
-- points around the middle, for a body resting on an edge or a corner with its middle over the drop
local RING = {}

for i = 1, 6 do
	local angle = i / 6 * math.pi * 2
	RING[i] = {math.sin(angle), math.cos(angle)}
end

-- the rays of a motor never wait for the physics thread: each rides the next job and is read when it has been
-- answered, a frame or two later
local function new_rays(count)
	local rays = {}

	for i = 1, count do
		rays[i] = {}
	end

	return rays
end

local function ground_below(query, agent, x, z, reach)
	probe.x, probe.y, probe.z = x, agent.y, z
	physics.QueueRayCast(query, probe, DOWN, reach, agent.Owner, nil, GROUND_TRACE)
end

-- what a bird would fly into: not animals or people, which move, nor light things it would knock aside
local function solid(entity)
	if entity.ai_controller or entity.character_movement then return false end

	local rigid_body = entity.rigid_body
	return not rigid_body or not rigid_body:IsDynamic() or rigid_body:GetMass() > LIGHT_MASS
end

local direction = Vec3()

local function feel(query, agent, x, y, z, dx, dy, dz, length)
	probe.x, probe.y, probe.z = x, y, z
	direction.x, direction.y, direction.z = dx, dy, dz
	physics.QueueRayCast(query, probe, direction, length, agent.Owner, solid, GROUND_TRACE)
end

-- how far the last answer of a feeler found something, and what
local function felt(query, length)
	local hit = query.result

	if hit and hit.distance < length then return hit.distance, hit end

	return length, nil
end

local AHEAD, LEFT, RIGHT, OVER, LOW, CEILING = 1, 2, 3, 4, 5, 6

-- looks along where it is about to go, below and overhead, and while something was ahead a little to each side and
-- over the top: sense reads what these find once they are answered. agent.feel_reach, when the brain sets it, is how
-- far off the spot it is making for is, so it does not shy from what it lands on
local function reach_out(agent, hx, hz, speed)
	local rays = agent.feel_rays
	local x, y, z = agent.x, agent.y, agent.z
	local length = math.clamp(speed * 0.9 + 1, 1.5, 6)

	if agent.feel_reach then length = math.min(length, agent.feel_reach) end

	agent.feel_length = length
	agent.feel_wide = false

	if length > 0.3 then
		feel(rays[AHEAD], agent, x, y, z, hx, 0, hz, length)

		if agent.ahead_hit then
			local c, s = math.cos(FEEL_SPREAD), math.sin(FEEL_SPREAD)
			feel(rays[LEFT], agent, x, y, z, hx * c + hz * s, 0, hz * c - hx * s, length)
			feel(rays[RIGHT], agent, x, y, z, hx * c - hz * s, 0, hz * c + hx * s, length)
			feel(rays[OVER], agent, x, y + FEEL_OVER, z, hx, 0, hz, length + 0.6)
			agent.feel_wide = true
		end

		feel(rays[LOW], agent, x, y, z, hx * 0.8, -0.6, hz * 0.8, length * 0.8)
	end

	feel(rays[CEILING], agent, x, y, z, 0, 1, 0, FEEL_CEILING)
	agent.feeling = true
end

local function answered(agent)
	local rays = agent.feel_rays

	if not rays[CEILING].done then return false end

	if agent.feel_length <= 0.3 then return true end

	return rays[AHEAD].done and
		rays[LOW].done and
		(
			not agent.feel_wide or
			rays[LEFT].done and
			rays[RIGHT].done and
			rays[OVER].done
		)
end

-- how far to veer and to which side, how much to climb and slow, and a push off anything it is about to touch
local function sense(agent)
	agent.feeling = false
	agent.veer, agent.climb, agent.slow, agent.push_x, agent.push_z = 0, 0, 0, 0, 0
	agent.ahead_hit = false
	local rays, length = agent.feel_rays, agent.feel_length

	if length > 0.3 then
		local ahead, hit = felt(rays[AHEAD], length)

		if hit then
			agent.ahead_hit = true
			local w = 1 - ahead / length

			if agent.feel_wide then
				local left = felt(rays[LEFT], length)
				local right = felt(rays[RIGHT], length)

				-- keeps to the side it chose for a moment, so it does not dither between two walls
				if agent.veer_time <= 0 or agent.veer_side == 0 then
					agent.veer_side = left > right and 1 or left < right and -1 or (math.random() < 0.5 and 1 or -1)
					agent.veer_time = VEER_HOLD
				end

				-- low enough to clear by climbing
				if felt(rays[OVER], length + 0.6) > ahead + 0.5 then agent.climb = w * 15 end
			elseif agent.veer_side == 0 then
				-- a side for now, chosen properly once it has looked to both
				agent.veer_side = math.random() < 0.5 and 1 or -1
				agent.veer_time = 0
			end

			agent.veer = agent.veer_side * w
			agent.slow = 0.6 * w

			if ahead < 0.6 then
				agent.push_x, agent.push_z = hit.normal.x * 4, hit.normal.z * 4
			end
		end

		-- the face of something low just ahead, not the ground it flies over
		local low_length = length * 0.8
		local low, low_hit = felt(rays[LOW], low_length)

		if low_hit and low_hit.normal.y < 0.7 then
			agent.climb = math.max(agent.climb, (1 - low / low_length) * 12)
		end
	end

	agent.ceiling = felt(rays[CEILING], FEEL_CEILING) < FEEL_CEILING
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
			reach_out(agent, math.sin(want), math.cos(want), math.max(speed, actual))
		end

		if agent.feeling and answered(agent) then sense(agent) end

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
	agent.feeling, agent.feel_wide, agent.ahead_hit, agent.feel_length = false, false, false, 0
	agent.feel_rays = new_rays(6)
	agent.ground_rays = new_rays(1 + #RING)
	agent.ring_sent = false
	agent.radius = agent.radius or 0
	agent.power = agent.power or 1
end

wings.Sync = npc_motor.SyncBody

function wings.IsOnGround(agent, dt)
	agent.ground_time = agent.ground_time - dt

	if agent.ground_time > 0 then return agent.on_ground end

	agent.ground_time = GROUND_INTERVAL
	local rays = agent.ground_rays
	-- from the middle, so a body sunk a little into the ground still finds it
	local reach = agent.radius + GROUND_PROBE * agent.power
	ground_below(rays[1], agent, agent.x, agent.z, reach)
	local found = rays[1].result ~= nil
	agent.support_x, agent.support_z = 0, 0

	-- round the middle while the middle finds nothing; points not asked this time forget what they found
	if found then
		for i = 1, #RING do
			rays[i + 1].result = nil
		end
	else
		local r = agent.radius * 0.7

		for i = 1, #RING do
			local ox, oz = RING[i][1], RING[i][2]
			ground_below(rays[i + 1], agent, agent.x + ox * r, agent.z + oz * r, reach)

			if not found and rays[i + 1].result then
				agent.support_x, agent.support_z = ox, oz
				found = true
			end
		end
	end

	agent.on_ground = found
	return found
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

------------------------------------------------------------------------------------------------------------------------
-- steering for a brain: a desired velocity turned into the acceleration the motor follows. Seek goes to a spot on a
-- surface, walking when it is near and level and flying otherwise. It reads from the agent flightless, cruise_height
-- and ground_y, and from the definition WalkSpeed, RunSpeed, CruiseSpeed, WalkDamping, FlyDamping and IsFood(entity)
local sqrt, max, min = math.sqrt, math.max, math.min
local randomf = math.randomf

local function flat_distance(ax, az, bx, bz)
	local dx, dz = ax - bx, az - bz
	return sqrt(dx * dx + dz * dz)
end

wings.WalkGain = 6
wings.FlyGain = 3
local WALK_TRACE = {IgnoreRigidBodies = false}

function wings.InitSteering(agent)
	agent.goal_x = nil
	agent.stuck, agent.progress_time, agent.escape_until, agent.escape_heading = 0, 0, 0, 0
	agent.blocked = {}
	agent.hover_time = 0
	agent.walk_check = 0
	agent.walk_blocked = false
end

function wings.Accel(agent, vx, vy, vz, gain, damping)
	return (vx - agent.vx) * gain + agent.vx * damping,
	(vy - agent.vy) * gain + agent.vy * damping,
	(vz - agent.vz) * gain + agent.vz * damping
end

function wings.Hold(agent, definition)
	if agent.flying then
		return wings.Accel(agent, 0, 0, 0, wings.FlyGain, definition.FlyDamping)
	end

	return 0, 0, 0
end

-- what it can walk into: not animals, people or its food, which move or get out of the way
local walking

local function walk_filter(entity)
	return not entity.ai_controller and
		not entity.character_movement and
		not walking.IsFood(entity)
end

local function feel_walk(agent, definition, x, y, z, dx, dy, dz, length)
	walking = definition
	local hit = physics.RayCast(Vec3(x, y, z), Vec3(dx, dy, dz), length, agent.Owner, walk_filter, WALK_TRACE)
	return hit and hit.distance or length, hit
end

local function wrap_angle(angle)
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

-- flies toward a velocity, drifting a little when cruising; the wings motor turns it in arcs and round what is
-- ahead. reach is how far off the spot it is making for is: it slows so its turning circle fits the spot, and the
-- motor does not shy from what the spot is on
function wings.Steer(agent, definition, vx, vy, vz, precise, reach)
	local now = perception.Time
	local speed = sqrt(vx * vx + vz * vz)
	local want = math.atan2(vx, vz)

	if not precise and speed > 3 then
		local seed = agent.seed
		want = want + 0.3 * math.sin(now * 0.45 + seed) + 0.15 * math.sin(now * 1.3 + seed * 2)
		vy = vy + 0.5 * math.sin(now * 0.6 + seed * 3)
		speed = speed * (1 + 0.12 * math.sin(now * 0.8 + seed * 4))
	end

	agent.feel_reach = reach
	local actual = sqrt(agent.vx * agent.vx + agent.vz * agent.vz)

	-- a spot off to the side: slows until its turning circle fits, rather than circling it
	if reach and actual > 1.5 then
		local miss = math.abs(wrap_angle(want - math.atan2(agent.vx, agent.vz)))

		if miss > 0.3 then
			local circle = reach / max(2 * math.sin(math.min(miss, math.pi / 2)), 0.3)
			speed = math.min(speed, max(sqrt(9 * circle), 1))
		end
	end

	return wings.Accel(
		agent,
		math.sin(want) * speed,
		vy,
		math.cos(want) * speed,
		wings.FlyGain,
		definition.FlyDamping
	)
end

-- makes progress toward a fixed spot or is stuck: after a few tries it backs off and climbs, and in the end
-- gives the spot up for good
local function watch_progress(agent, tx, ty, tz, distance)
	local now = perception.Time

	if
		agent.goal_x and
		flat_distance(agent.goal_x, agent.goal_z, tx, tz) < 0.5 and
		math.abs(agent.goal_y - ty) < 0.5
	then
		if now > agent.progress_time then
			-- slow and getting nowhere: held by something, not just circling in
			if
				agent.goal_distance - distance < 0.4 and
				sqrt(agent.vx * agent.vx + agent.vz * agent.vz) < 2
			then
				agent.stuck = agent.stuck + 1
				agent.escape_until = now + 1.2
				agent.escape_heading = math.atan2(agent.x - tx, agent.z - tz) + randomf(-0.8, 0.8)

				if agent.stuck >= 3 then
					local blocked = agent.blocked
					table.insert(blocked, 1, {x = tx, y = ty, z = tz})
					blocked[9] = nil
					agent.give_up = true
				end
			else
				agent.stuck = 0
			end

			agent.goal_distance, agent.progress_time = distance, now + 2
		end
	else
		agent.goal_x, agent.goal_y, agent.goal_z = tx, ty, tz
		agent.goal_distance, agent.progress_time = distance, now + 2
		agent.stuck = 0
	end
end

function wings.IsBlocked(agent, x, y, z)
	for _, spot in ipairs(agent.blocked) do
		if flat_distance(spot.x, spot.z, x, z) < 1 and math.abs(spot.y - y) < 1 then
			return true
		end
	end

	return false
end

-- goes to a spot on a surface: walks when it is near and level, flies otherwise, and lands on it unless
-- options.land is false. returns the acceleration and whether it is there
function wings.Seek(agent, definition, tx, ty, tz, options)
	local radius = agent.radius
	local dx, dz = tx - agent.x, tz - agent.z
	local dh = sqrt(dx * dx + dz * dz)
	local feet = agent.y - radius
	local dy = ty - feet
	local arrive = options and options.radius or 0.15

	if not agent.flying and not agent.flightless then
		if
			dh > (
				options and
				options.walk or
				5
			)
			or
			dy > 0.3 or
			dy < -1 or
			(
				options and
				options.fly
			)
		then
			if dh > arrive or dy > 0.3 or dy < -0.3 then agent.flying = true end
		end
	end

	if not agent.flying then
		if dh < arrive then return 0, 0, 0, agent.on_ground end

		local ux, uz = dx / dh, dz / dh

		-- something in the way at its feet: hops up and over it, or a chick stops
		if agent.on_ground and perception.Time > agent.walk_check then
			agent.walk_check = perception.Time + 0.3
			local blocked = feel_walk(
					agent,
					definition,
					agent.x,
					agent.y - radius * 0.3,
					agent.z,
					ux,
					0,
					uz,
					radius + 0.25
				) < radius + 0.25
			agent.walk_blocked = blocked and min(dh, 5) > radius + 0.25

			if agent.walk_blocked and not agent.flightless then agent.flying = true end
		end

		if agent.walk_blocked and agent.flightless then return 0, 0, 0, false end

		local speed = min(
			(options and options.run) and definition.RunSpeed or definition.WalkSpeed,
			dh * 2 + 0.1
		)
		local ax, ay, az = wings.Accel(agent, ux * speed, 0, uz * speed, wings.WalkGain, definition.WalkDamping)
		return ax, ay, az, false
	end

	local land = not (options and options.land == false)
	local hover = ty + radius + (land and 0.3 or 0.05)
	local vy, speed

	if dh > 5 then
		-- a short hop goes up and over in a low arc, a long flight at its cruising height
		local arc = math.min(agent.cruise_height, 1 + dh * 0.35)
		local cruise = max(
			ty + radius + 1.5,
			agent.ground_y + arc,
			min(agent.y - 0.5, agent.ground_y + agent.cruise_height)
		)
		vy = math.clamp((cruise - agent.y) * 1.2, -2, 3)
		speed = min(definition.CruiseSpeed, dh * 0.8 + 1.5)
	else
		vy = math.clamp((hover - agent.y) * 1.8, -2.5, 2.5)
		speed = min(definition.CruiseSpeed, dh * 1.4 + (land and 0 or 3))
		-- a spot above it is reached by climbing first and coming in over it, not by flying at its underside
		local below = ty + radius - agent.y

		if below > -0.1 then speed = speed * math.clamp(0.6 - below, 0.15, 1) end
	end

	local vx, vz = 0, 0

	if dh > 0.01 then vx, vz = dx / dh * speed, dz / dh * speed end

	local distance = sqrt(dh * dh + dy * dy)
	watch_progress(agent, tx, ty, tz, distance)
	local ax, ay, az

	if perception.Time < agent.escape_until then
		-- stuck: away and up for a moment before trying again
		ax, ay, az = wings.Steer(
			agent,
			definition,
			math.sin(agent.escape_heading) * 3,
			2.5,
			math.cos(agent.escape_heading) * 3,
			true,
			3
		)
	else
		ax, ay, az = wings.Steer(agent, definition, vx, vy, vz, dh < 4, distance - radius - 0.1)
	end

	-- hovering over the spot a while without settling onto it: comes down anyway
	if land and dh < 0.5 and math.abs(dy) < 1 then
		agent.hover_time = agent.hover_time + agent.think_dt
	else
		agent.hover_time = 0
	end

	if
		land and
		(
			(
				dh < min(0.3, arrive + 0.05) and
				dy > -0.65 and
				dy < 0.08
			)
			or
			agent.hover_time > 3
		)
	then
		agent.flying = false
		agent.hover_time = 0
		return ax * 0.3, 0, az * 0.3, false
	end

	return ax, ay, az, not land and dh < arrive and math.abs(dy) < 0.6
end

-- flies along with no spot to land on: in a direction, at a height over the ground. reach, when given, is how far
-- off a point it is making for, to slow and turn in onto it
function wings.FlyToward(agent, definition, dx, dz, height, speed, reach)
	if agent.flightless then
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		return wings.Accel(
			agent,
			dx / length * definition.WalkSpeed,
			0,
			dz / length * definition.WalkSpeed,
			wings.WalkGain,
			definition.WalkDamping
		)
	end

	agent.flying = true
	local length = sqrt(dx * dx + dz * dz)

	if length > 0.001 then dx, dz = dx / length * speed, dz / length * speed end

	local vy = math.clamp((agent.ground_y + height - agent.y) * 1.2, -2, 3)
	return wings.Steer(agent, definition, dx, vy, dz, reach ~= nil, reach)
end

return npc_motor.Register("wings", wings)
