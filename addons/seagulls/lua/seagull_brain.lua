local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local perception = import("lua/npc_perception.lua")
local npc_motor = import("lua/npc_motor.lua")
local Entity = import("goluwa/entities/entity.lua")
local body = import("lua/seagull_body.lua")
local Nest = import("lua/components/seagull_nest.lua")
local render = RENDER_3D and import("goluwa/render/render.lua")
local brain = {}
local sqrt, max, min, random = math.sqrt, math.max, math.min, math.random
local randomf = math.randomf
local SENSE_RANGE = 22
local FOOD_RANGE = 25
local FOOD_SCAN = 1
local GUARD_DISTANCE = 2.2
local PERCH_SCAN = 0.5
local PERCH_MEMORY = 8
local CRUISE_SPEED = 7
local WALK_SPEED = 0.5
local RUN_SPEED = 1.5
local WALK_GAIN = 6
local FLY_GAIN = 3
local PECK_INTERVAL = 0.7
local PECK_HUNGER = 0.04
local GULP_HUNGER = 0.35
local CARRY_MASS = 0.6
local MAX_FOOD_MASS = 8
local PERCH_TRACE = {IgnoreRigidBodies = false}
local DOWN = Vec3(0, -1, 0)
local WATER_MEMORY = 4
local FLOAT_DEPTH = 0.12
local CRACK_HEIGHT = 2.5
local MAX_DROPS = 5
local HOT = 0.45
local NEST_SPACING = 2.5
-- how near a person may come to its nest or chicks before a parent goes for them
local DEFEND_RANGE_MOTHER = 10
local DEFEND_RANGE_FATHER = 6.5
-- shells, nuts and eggs it cannot open with its bill, so it drops them from a height onto something hard
local HARD_WORDS = {
	"clam",
	"mussel",
	"oyster",
	"crab",
	"cockle",
	"whelk",
	"scallop",
	"snail",
	"walnut",
	"hazelnut",
	"coconut",
	"egg",
	"shellfish",
}
-- words in a model's name that make a rigid body food
local FOOD_WORDS = {
	"melon",
	"banana",
	"orange",
	"apple",
	"bread",
	"burger",
	"hotdog",
	"hot_dog",
	"sandwich",
	"pizza",
	"chips",
	"fries",
	"fish",
	"meat",
	"sausage",
	"cheese",
	"egg",
	"cake",
	"cookie",
	"donut",
	"doughnut",
	"pie",
	"food",
	"popcorn",
	"carrot",
	"corn",
	"potato",
	"tomato",
	"lettuce",
	"cabbage",
	"bun",
	"bagel",
	"croissant",
	"taco",
	"kebab",
	"noodle",
	"shrimp",
	"crab",
	"squid",
	"chicken",
	"drumstick",
	"ham",
	"bacon",
	"steak",
	"fruit",
	"berry",
	"grape",
	"pear",
	"peach",
	"lemon",
	"cucumber",
	"pumpkin",
	"bait",
	"clam",
	"mussel",
	"oyster",
	"cockle",
	"whelk",
	"scallop",
	"snail",
	"walnut",
	"hazelnut",
	"coconut",
	"shellfish",
}
local is_food_cache = setmetatable({}, {__mode = "k"})
local is_hard_cache = setmetatable({}, {__mode = "k"})

local function model_name(entity)
	local name = (entity.Name or ""):lower()
	local rigid_body = entity.rigid_body

	if rigid_body then
		name = name .. " " .. rigid_body:GetShapeModelPath():lower()
	end

	return name
end

function brain.IsHard(entity)
	local cached = is_hard_cache[entity]

	if cached ~= nil then return cached end

	local name = model_name(entity)
	local hard = false

	for _, word in ipairs(HARD_WORDS) do
		if name:find(word, 1, true) then
			hard = true

			break
		end
	end

	is_hard_cache[entity] = hard
	return hard
end

-- still needs breaking open before it can be eaten
local function is_closed(entity)
	return brain.IsHard(entity) and
		not entity.seagull_cracked and
		(
			entity.seagull_drops or
			0
		) < MAX_DROPS
end

function brain.IsFood(entity)
	local cached = is_food_cache[entity]

	if cached ~= nil then return cached end

	local name = model_name(entity)
	local food = false

	if not entity.seagull_real and not entity.character_movement then
		for _, word in ipairs(FOOD_WORDS) do
			if name:find(word, 1, true) then
				food = true

				break
			end
		end
	end

	is_food_cache[entity] = food
	return food
end

-- the weather where the birds are: read from the sky when this machine renders one, otherwise what was set here
brain.Conditions = {Temperature = 15, SunX = 0.3, SunY = 0.6, SunZ = 0.3, Rain = 0, Wetness = 0}
local conditions_time = -math.huge

local function read_conditions()
	local now = perception.Time

	if now - conditions_time < 5 then return brain.Conditions end

	conditions_time = now

	if RENDER_3D and render.IsInitialized() then
		local weather = import("goluwa/render3d/weather/weather.lua")
		local c = brain.Conditions
		local sun = weather.GetSunDirection()
		c.Temperature = weather.GetTemperature()
		c.SunX, c.SunY, c.SunZ = sun.x, sun.y, sun.z
		c.Rain = weather.GetRain()
		c.Wetness = weather.GetWetness()
	end

	return brain.Conditions
end

local function distance2(ax, ay, az, bx, by, bz)
	local dx, dy, dz = ax - bx, ay - by, az - bz
	return dx * dx + dy * dy + dz * dz
end

local function flat_distance(ax, az, bx, bz)
	local dx, dz = ax - bx, az - bz
	return sqrt(dx * dx + dz * dz)
end

local function position_of(entity)
	return entity.transform:GetPosition()
end

local function is_alive(entity)
	return entity:IsValid() and not (entity.health and entity.health:IsDead())
end

local function is_adult(gull)
	return gull:GetTraits().age >= 3.5
end

local function is_juvenile(gull)
	return gull:GetTraits().age < 1
end

------------------------------------------------------------------------------------------------------------------------
-- movement: desired velocities turned into the acceleration the wings motor follows
local function accel_to(agent, vx, vy, vz, gain, damping)
	return (vx - agent.vx) * gain + agent.vx * damping,
	(vy - agent.vy) * gain + agent.vy * damping,
	(vz - agent.vz) * gain + agent.vz * damping
end

local function hold(gull, agent, definition)
	if agent.flying then
		return accel_to(agent, 0, 0, 0, FLY_GAIN, definition.FlyDamping)
	end

	return 0, 0, 0
end

-- something in the way of flight: climb over it and turn from it
-- what it can fly into: not other gulls, people or food, which move or get out of the way
local function solid_filter(entity)
	return not entity.seagull_real and
		not entity.character_movement and
		not brain.IsFood(entity)
end

local function wrap_angle(angle)
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

local function feel(agent, x, y, z, dx, dy, dz, length)
	local hit = physics.RayCast(Vec3(x, y, z), Vec3(dx, dy, dz), length, agent.Owner, solid_filter, PERCH_TRACE)
	return hit and hit.distance or length, hit
end

-- looks ahead along where it means to go, a little to each side and overhead, now and then: how far it should
-- veer and to which side, how much to climb, how much to slow, and a push off anything it is about to touch
local function sense_obstacles(gull, agent, heading, speed, reach)
	local now = perception.Time

	if now < gull.feel_time then return end

	gull.feel_time = now + 0.15
	gull.veer, gull.climb, gull.slow, gull.push_x, gull.push_z = 0, 0, 1, 0, 0
	gull.ceiling = false
	local x, y, z = agent.x, agent.y, agent.z
	local length = math.min(math.clamp(speed * 0.9 + 1, 1.5, 6), reach)

	if length > 0.3 then
		local hx, hz = math.sin(heading), math.cos(heading)
		local ahead, hit = feel(agent, x, y, z, hx, 0, hz, length)

		if hit then
			local w = 1 - ahead / length
			local left = feel(agent, x, y, z, math.sin(heading + 0.7), 0, math.cos(heading + 0.7), length)
			local right = feel(agent, x, y, z, math.sin(heading - 0.7), 0, math.cos(heading - 0.7), length)

			-- keeps to the side it chose for a moment, so it does not dither between two walls
			if now > gull.veer_until or gull.veer_side == 0 then
				gull.veer_side = left > right and 1 or left < right and -1 or (random() < 0.5 and 1 or -1)
				gull.veer_until = now + 1.5
			end

			-- low enough to clear by climbing
			local over = feel(agent, x, y + 1.8, z, hx, 0, hz, ahead + 0.6)

			if over > ahead + 0.5 then gull.climb = w * 5 end

			gull.veer = gull.veer_side * w * 1.5
			gull.slow = 1 - 0.6 * w

			if ahead < 0.6 then
				gull.push_x, gull.push_z = hit.normal.x * 4, hit.normal.z * 4
			end
		end

		-- something just below and ahead: up
		local low = feel(agent, x, y, z, hx * 0.8, -0.6, hz * 0.8, length * 0.8)

		if low < length * 0.8 then
			gull.climb = math.max(gull.climb, (1 - low / (length * 0.8)) * 4)
		end
	end

	-- a roof or an overhang above
	gull.ceiling = feel(agent, x, y, z, 0, 1, 0, 1.2) < 1.2
end

-- flies toward a velocity as a bird does: turning at a limited rate and banking into it, drifting a little when
-- cruising, and steering round what is ahead. reach is how far ahead obstacles matter (the target's distance)
local function fly_steer(gull, agent, definition, vx, vy, vz, precise, reach)
	local now = perception.Time
	local speed = sqrt(vx * vx + vz * vz)
	local heading = gull.heading
	local actual = sqrt(agent.vx * agent.vx + agent.vz * agent.vz)

	-- knocked off its line: picks up from where it is actually going
	if
		not heading or
		(
			actual > 1.5 and
			math.abs(wrap_angle(math.atan2(agent.vx, agent.vz) - heading)) > 1.6
		)
	then
		heading = actual > 0.3 and math.atan2(agent.vx, agent.vz) or math.atan2(vx, vz)
	end

	local want = speed > 0.05 and math.atan2(vx, vz) or heading

	if not precise and speed > 3 then
		local seed = gull:GetTraits().seed
		want = want + 0.3 * math.sin(now * 0.45 + seed) + 0.15 * math.sin(now * 1.3 + seed * 2)
		vy = vy + 0.5 * math.sin(now * 0.6 + seed * 3)
		speed = speed * (1 + 0.12 * math.sin(now * 0.8 + seed * 4))
	end

	sense_obstacles(gull, agent, want, max(speed, actual), reach or 6)
	want = want + gull.veer
	speed = speed * gull.slow
	vy = vy + gull.climb

	-- under something: back out the way it came rather than climb into it
	if gull.ceiling and vy > 0.2 then gull.under_until = now + 1.2 end

	if now < gull.under_until then
		want = want + math.pi
		speed = max(speed, 1.5)
		vy = math.min(vy, 0)
	end

	-- a spot off to the side: slows until its turning circle fits, rather than circling it
	local miss = math.abs(wrap_angle(want - heading))

	if reach and miss > 0.3 then
		local circle = reach / max(2 * math.sin(math.min(miss, math.pi / 2)), 0.3)
		speed = math.min(speed, max(sqrt(9 * circle), 1))
	end

	-- a turning circle that tightens as it slows: wide arcs at speed, a tight turn when hovering in
	local turn = math.clamp(9 / max(max(speed, actual), 0.1), 1.5, 7)
	local dt = gull.think_dt
	heading = wrap_angle(heading + math.clamp(wrap_angle(want - heading), -turn * dt, turn * dt))
	gull.heading = heading
	local ax, ay, az = accel_to(
		agent,
		math.sin(heading) * speed,
		vy,
		math.cos(heading) * speed,
		FLY_GAIN,
		definition.FlyDamping
	)
	return ax + gull.push_x, ay, az + gull.push_z
end

-- makes progress toward a fixed spot or is stuck: after a few tries it backs off and climbs, and in the end
-- gives the spot up for good
local function watch_progress(gull, agent, tx, ty, tz, distance)
	local now = perception.Time

	if
		gull.goal_x and
		flat_distance(gull.goal_x, gull.goal_z, tx, tz) < 0.5 and
		math.abs(gull.goal_y - ty) < 0.5
	then
		if now > gull.progress_time then
			-- slow and getting nowhere: held by something, not just circling in
			if
				gull.goal_distance - distance < 0.4 and
				sqrt(agent.vx * agent.vx + agent.vz * agent.vz) < 2
			then
				gull.stuck = gull.stuck + 1
				gull.escape_until = now + 1.2
				gull.escape_heading = (gull.heading or 0) + math.pi + randomf(-0.8, 0.8)

				if gull.stuck >= 3 then
					local blocked = gull.blocked
					table.insert(blocked, 1, {x = tx, y = ty, z = tz})
					blocked[9] = nil
					gull.give_up = true
				end
			else
				gull.stuck = 0
			end

			gull.goal_distance, gull.progress_time = distance, now + 2
		end
	else
		gull.goal_x, gull.goal_y, gull.goal_z = tx, ty, tz
		gull.goal_distance, gull.progress_time = distance, now + 2
		gull.stuck = 0
	end
end

local function is_blocked(gull, x, y, z)
	for _, spot in ipairs(gull.blocked) do
		if flat_distance(spot.x, spot.z, x, z) < 1 and math.abs(spot.y - y) < 1 then
			return true
		end
	end

	return false
end

-- goes to a spot on a surface: walks when it is near and level, flies otherwise, and lands on it unless
-- options.land is false. returns the acceleration and whether it is there
local function go_to(gull, agent, definition, tx, ty, tz, options)
	local radius = agent.radius
	local dx, dz = tx - agent.x, tz - agent.z
	local dh = sqrt(dx * dx + dz * dz)
	local feet = agent.y - radius
	local dy = ty - feet
	local arrive = options and options.radius or 0.15

	if not agent.flying and not gull.flightless then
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
		if agent.on_ground and perception.Time > gull.walk_check then
			gull.walk_check = perception.Time + 0.3
			local blocked = feel(agent, agent.x, agent.y - radius * 0.3, agent.z, ux, 0, uz, radius + 0.25) < radius + 0.25
			gull.walk_blocked = blocked and min(dh, 5) > radius + 0.25

			if gull.walk_blocked and not gull.flightless then agent.flying = true end
		end

		if gull.walk_blocked and gull.flightless then return 0, 0, 0, false end

		local speed = min((options and options.run) and RUN_SPEED or WALK_SPEED, dh * 2 + 0.1)
		local ax, ay, az = accel_to(agent, ux * speed, 0, uz * speed, WALK_GAIN, definition.WalkDamping)
		return ax, ay, az, false
	end

	local land = not (options and options.land == false)
	local hover = ty + radius + (land and 0.3 or 0.05)
	local vy, speed

	if dh > 5 then
		-- a short hop goes up and over in a low arc, a long flight at its cruising height
		local arc = math.min(gull.cruise_height, 1 + dh * 0.35)
		local cruise = max(
			ty + radius + 1.5,
			gull.ground_y + arc,
			min(agent.y - 0.5, gull.ground_y + gull.cruise_height)
		)
		vy = math.clamp((cruise - agent.y) * 1.2, -2, 3)
		speed = min(CRUISE_SPEED, dh * 0.8 + 1.5)
	else
		vy = math.clamp((hover - agent.y) * 1.8, -2.5, 2.5)
		speed = min(CRUISE_SPEED, dh * 1.4 + (land and 0 or 3))
		-- a spot above it is reached by climbing first and coming in over it, not by flying at its underside
		local below = ty + radius - agent.y

		if below > -0.1 then speed = speed * math.clamp(0.6 - below, 0.15, 1) end
	end

	local vx, vz = 0, 0

	if dh > 0.01 then vx, vz = dx / dh * speed, dz / dh * speed end

	local distance = sqrt(dh * dh + dy * dy)
	watch_progress(gull, agent, tx, ty, tz, distance)
	local ax, ay, az

	if perception.Time < gull.escape_until then
		-- stuck: away and up for a moment before trying again
		ax, ay, az = fly_steer(
			gull,
			agent,
			definition,
			math.sin(gull.escape_heading) * 3,
			2.5,
			math.cos(gull.escape_heading) * 3,
			true,
			3
		)
	else
		ax, ay, az = fly_steer(gull, agent, definition, vx, vy, vz, dh < 4, distance - radius - 0.1)
	end

	-- hovering over the spot a while without settling onto it: comes down anyway
	if land and dh < 0.5 and math.abs(dy) < 1 then
		gull.hover_time = gull.hover_time + gull.think_dt
	else
		gull.hover_time = 0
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
			gull.hover_time > 3
		)
	then
		agent.flying = false
		gull.hover_time = 0
		return ax * 0.3, 0, az * 0.3, false
	end

	return ax, ay, az, not land and dh < arrive and math.abs(dy) < 0.6
end

-- flies along with no spot to land on: in a direction, at a height over the ground. reach, when given, is how far
-- off a point it is making for, to slow and turn in onto it
local function fly_toward(gull, agent, definition, dx, dz, height, speed, reach)
	if gull.flightless then
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		return accel_to(
			agent,
			dx / length * WALK_SPEED,
			0,
			dz / length * WALK_SPEED,
			WALK_GAIN,
			definition.WalkDamping
		)
	end

	agent.flying = true
	local length = sqrt(dx * dx + dz * dz)

	if length > 0.001 then dx, dz = dx / length * speed, dz / length * speed end

	local vy = math.clamp((gull.ground_y + height - agent.y) * 1.2, -2, 3)
	return fly_steer(gull, agent, definition, dx, vy, dz, reach ~= nil, reach)
end

------------------------------------------------------------------------------------------------------------------------
-- senses of its own: kin and people around, food and perches
local function sense(gull, agent)
	local kin, humans, chicks = gull.kin, gull.humans, gull.chicks
	list.clear(kin)
	list.clear(humans)
	list.clear(chicks)
	local items, count = perception.Gather(agent.x, agent.z, SENSE_RANGE)
	local owner = agent.Owner

	for i = 1, count, 4 do
		local entity = items[i]

		if entity ~= owner and is_alive(entity) then
			local other = entity.seagull_real

			if other then
				if other.brain_ready then
					kin[#kin + 1] = other

					if other.flightless and (other.mother == owner or other.father == owner) then
						chicks[#chicks + 1] = other
					end
				end
			elseif entity.character_movement then
				humans[#humans + 1] = entity
			end
		end
	end
end

local function nearest_human(gull, x, y, z)
	local best, best_distance = nil, math.huge

	for _, human in ipairs(gull.humans) do
		local position = position_of(human)
		local distance = sqrt(distance2(position.x, position.y + 0.9, position.z, x, y, z))

		if distance < best_distance then best, best_distance = human, distance end
	end

	return best, best_distance
end

local function scan_food(gull, agent)
	local now = perception.Time

	if now < gull.food_scan then return end

	gull.food_scan = now + FOOD_SCAN * randomf(0.8, 1.2)
	local best, best_score, guardian
	local toy, toy_distance = nil, math.huge
	gull.food_visible = false

	for _, rigid_body in ipairs(physics.QueryBodiesInRadius(Vec3(agent.x, agent.y, agent.z), FOOD_RANGE, gull.bodies)) do
		local entity = rigid_body.Owner

		if
			entity:IsValid() and
			rigid_body:IsDynamic() and
			not entity.seagull_real and
			not entity.health and
			not (
				entity.seagull_carrier and
				entity.seagull_carrier:IsValid() and
				entity.seagull_carrier ~= gull
			)
		then
			local position = rigid_body:GetPosition()
			local distance = sqrt(distance2(position.x, position.y, position.z, agent.x, agent.y, agent.z))

			if brain.IsFood(entity) and rigid_body:GetMass() <= MAX_FOOD_MASS then
				gull.food_visible = true
				local human, human_distance = nearest_human(gull, position.x, position.y, position.z)
				local guarded = human_distance < GUARD_DISTANCE
				local score = distance + (guarded and 30 or 0)

				if not best_score or score < best_score then
					best, best_score, guardian = entity, score, guarded and human or nil
				end
			elseif
				rigid_body:GetMass() < 0.3 and
				distance < toy_distance and
				not entity.character_movement
			then
				toy, toy_distance = entity, distance
			end
		end
	end

	gull.food = best
	gull.guardian = guardian
	gull.toy = toy
end

-- a surface high up is a perch, better with a drop next to it to look out over
local function perch_filter(entity)
	return not entity.seagull_real and
		not entity.character_movement and
		not brain.IsFood(entity)
end

-- a puddle to stand and bathe in, or water deep enough to sit on
local function remember_water(gull, x, y, z, depth)
	local waters = gull.waters

	for _, water in ipairs(waters) do
		if flat_distance(water.x, water.z, x, z) < 1.5 then return end
	end

	local home = gull.home
	local water = {
		x = x,
		y = y,
		z = z,
		depth = depth,
		distance = flat_distance(home.x, home.z, x, z),
		yaw = randomf(-math.pi, math.pi),
	}
	waters[#waters + 1] = water

	table.sort(waters, function(a, b)
		return a.distance < b.distance
	end)

	if #waters > WATER_MEMORY then waters[#waters] = nil end
end

local function probe_perch(gull, agent)
	local now = perception.Time

	if now < gull.perch_scan then return end

	gull.perch_scan = now + PERCH_SCAN * randomf(0.8, 1.2)
	local angle = randomf(0, 2 * math.pi)
	local distance = randomf(2, 25)
	local home = gull.home
	local cx, cz = home.x + math.sin(angle) * distance, home.z + math.cos(angle) * distance
	local top = max(agent.y, gull.ground_y) + 15
	local owner = agent.Owner
	local filter = perch_filter
	local hit = physics.RayCast(Vec3(cx, top, cz), DOWN, 40, owner, filter, PERCH_TRACE)
	local level = npc_motor.GetWaterLevelAt(cx, hit and hit.position.y or gull.ground_y, cz)

	if level and (not hit or level > hit.position.y + 0.01) then
		remember_water(gull, cx, level, cz, hit and level - hit.position.y or 10)
		return
	end

	if not hit or hit.normal.y < 0.85 then return end

	local p = hit.position

	-- room to stand and to come down onto it: nothing overhead
	if
		physics.RayCast(Vec3(p.x, p.y + 0.05, p.z), Vec3(0, 1, 0), 1.5, owner, filter, PERCH_TRACE) or
		is_blocked(gull, p.x, p.y, p.z)
	then
		return
	end

	if p.y < gull.ground_y then gull.ground_y = p.y end

	local height = p.y - gull.ground_y
	local edge_x, edge_z

	for i = 0, 3 do
		local a = i * math.pi / 2 + angle
		local ex, ez = math.sin(a), math.cos(a)
		local probe = physics.RayCast(
			Vec3(p.x + ex * 0.35, p.y + 0.2, p.z + ez * 0.35),
			DOWN,
			1.2,
			owner,
			filter,
			PERCH_TRACE
		)

		if not probe or probe.position.y < p.y - 0.8 then
			edge_x, edge_z = ex, ez

			break
		end
	end

	-- on an edge it stands with its toes at the lip and its body over the surface: finds the lip and steps back
	-- from it
	if edge_x then
		local inside, outside = 0, 0.35

		for _ = 1, 4 do
			local middle = (inside + outside) / 2
			local probe = physics.RayCast(
				Vec3(p.x + edge_x * middle, p.y + 0.2, p.z + edge_z * middle),
				DOWN,
				1.2,
				owner,
				filter,
				PERCH_TRACE
			)

			if probe and probe.position.y > p.y - 0.1 then
				inside = middle
			else
				outside = middle
			end
		end

		local back = inside - 0.12
		local x, z = p.x + edge_x * back, p.z + edge_z * back
		local probe = physics.RayCast(Vec3(x, p.y + 0.2, z), DOWN, 0.5, owner, filter, PERCH_TRACE)

		if not probe or math.abs(probe.position.y - p.y) > 0.05 then return end

		p = probe.position
	end

	local score = min(height, 6) * 0.6 + (edge_x and 2 or 0) + randomf(0, 0.5)

	if height < 0.5 and not edge_x then score = score - 1 end

	local perch = {
		x = p.x,
		y = p.y,
		z = p.z,
		yaw = edge_x and math.atan2(-edge_x, -edge_z) or randomf(-math.pi, math.pi),
		score = score,
		edge = edge_x ~= nil,
		out_x = edge_x,
		out_z = edge_z,
	}
	local perches = gull.perches

	for i = #perches, 1, -1 do
		local other = perches[i]

		if
			flat_distance(other.x, other.z, perch.x, perch.z) < 0.5 and
			math.abs(other.y - perch.y) < 0.3
		then
			if other.score >= perch.score then return end

			table.remove(perches, i)
		end
	end

	perches[#perches + 1] = perch

	table.sort(perches, function(a, b)
		return a.score > b.score
	end)

	if #perches > PERCH_MEMORY then perches[#perches] = nil end
end

-- somewhere on the ground below a point, to come down on when there is no perch in mind
local function ground_spot(gull, agent, x, z)
	local hit = physics.RayCast(
		Vec3(x, max(agent.y, gull.ground_y) + 2, z),
		DOWN,
		60,
		agent.Owner,
		nil,
		PERCH_TRACE
	)
	local y = hit and hit.position.y or gull.ground_y
	return {x = x, y = y, z = z, yaw = randomf(-math.pi, math.pi), score = 0}
end

local function perch_taken(gull, perch)
	for _, other in ipairs(gull.kin) do
		local position = other:GetPosition()

		if
			flat_distance(position.x, position.z, perch.x, perch.z) < 0.45 and
			math.abs(position.y - perch.y) < 0.6 and
			other.dominance >= gull.dominance
		then
			return true
		end

		local target = other.perch

		if
			target and
			target ~= perch and
			flat_distance(target.x, target.z, perch.x, perch.z) < 0.45 and
			other.dominance >= gull.dominance
		then
			return true
		end
	end

	return false
end

local function choose_perch(gull)
	local nest = gull.nest

	-- a nesting bird keeps near its nest
	if nest and nest:IsValid() then
		local p = nest.transform:GetPosition()

		for _, perch in ipairs(gull.perches) do
			if
				flat_distance(perch.x, perch.z, p.x, p.z) < 8 and
				flat_distance(perch.x, perch.z, p.x, p.z) > 0.5 and
				not perch_taken(gull, perch)
				and
				not is_blocked(gull, perch.x, perch.y, perch.z)
			then
				return perch
			end
		end
	end

	for _, perch in ipairs(gull.perches) do
		if
			not perch_taken(gull, perch) and
			not is_blocked(gull, perch.x, perch.y, perch.z)
			and
			random() < 0.8
		then
			return perch
		end
	end
end

local function kin_carrying_food(gull, agent, range)
	for _, other in ipairs(gull.kin) do
		local carried = other.Carried

		if carried:IsValid() and brain.IsFood(carried) then
			local position = other:GetPosition()

			if flat_distance(position.x, position.z, agent.x, agent.z) < range then
				return other
			end
		end
	end
end

local function gaze_on(human, x, y, z)
	local movement = human.character_movement
	local forward = movement:GetCommand().view:GetForward()
	local eye = position_of(human) + movement:GetViewOffset()
	local dx, dy, dz = x - eye.x, y - eye.y, z - eye.z
	local distance = sqrt(dx * dx + dy * dy + dz * dz)
	return (forward.x * dx + forward.y * dy + forward.z * dz) / max(distance, 0.001),
	distance
end

------------------------------------------------------------------------------------------------------------------------
-- carrying: the item follows the bill and touches nothing until it is dropped or eaten
function brain.Grab(gull, entity)
	brain.Drop(gull)
	local rigid_body = entity.rigid_body

	if not rigid_body then return end

	entity.seagull_carrier = gull
	gull.carry_mask = rigid_body:GetCollisionMask()
	gull.carry_gravity = rigid_body:GetGravityScale()
	rigid_body:SetCollisionMask(0)
	rigid_body:SetGravityScale(0)
	gull.Carried = entity
end

function brain.Drop(gull)
	local entity = gull.Carried

	if not entity:IsValid() then
		gull.Carried = NULL
		return
	end

	local rigid_body = entity.rigid_body

	if rigid_body and rigid_body:IsValid() then
		rigid_body:SetCollisionMask(gull.carry_mask or -1)
		rigid_body:SetGravityScale(gull.carry_gravity or 1)
		rigid_body:SetVelocity(gull:GetVelocity())
	end

	entity.seagull_carrier = nil
	gull.Carried = NULL
end

local function finish_food(gull, entity, amount)
	local agent = gull.Owner.ai_controller
	gull.thirst = min(gull.thirst + 0.1, 1)
	agent:SetHunger(max(agent.Hunger - amount, 0))

	if gull.Carried == entity then
		gull.Carried = NULL
		entity.seagull_carrier = nil
	end

	entity:Remove()
end

-- each bite takes some of a big item, until nothing is left
local function bite(gull, entity)
	local rigid_body = entity.rigid_body

	if not entity.seagull_bites then
		entity.seagull_bites = math.clamp(math.ceil(rigid_body:GetMass() * 25), 2, 60)
	end

	entity.seagull_bites = entity.seagull_bites - 1
	gull.thirst = min(gull.thirst + 0.01, 1)
	local agent = gull.Owner.ai_controller
	agent:SetHunger(max(agent.Hunger - PECK_HUNGER, 0))

	if entity.seagull_bites <= 0 then entity:Remove() end
end

------------------------------------------------------------------------------------------------------------------------
-- activities: start(gull, agent, ...) once, think(gull, agent, definition, dt) each tenth of a second returning the
-- acceleration, or nothing when done. priority decides what may interrupt what
local ACTIVITIES = {}
local GESTURES_REST = {"one_leg", "one_leg", "sit", "sleep"}
local GESTURES_IDLE = {
	"stand",
	"stand",
	"alert",
	"stand",
	"one_leg",
	"shake",
	"yawn",
	"stretch",
	"stretch_both",
	"grass_pull",
}
local GESTURES_UPKEEP = {"preen", "preen", "preen", "shake", "stretch", "stretch_both"}
local GESTURES_HOT = {"pant", "pant", "pant", "stand", "pant"}
local GESTURES_SUN = {"sunbathe", "sunbathe", "sunbathe", "preen", "shake"}
local GESTURES_WATER = {"float", "float", "float", "preen", "bathe", "sleep"}
-- what a gesture looks like on water, where it cannot stand on one leg or sit down
local ON_WATER = {
	one_leg = "float",
	sit = "float",
	stand = "float",
	alert = "float",
	stretch = "float",
	grass_pull = "float",
	sunbathe = "float",
	pant = "float",
}

local function start(gull, agent, name, ...)
	local activity = ACTIVITIES[name]
	local nest = gull.nest

	if nest and nest:IsValid() and nest.seagull_nest.sitter == gull then
		nest.seagull_nest.sitter = nil
	end

	gull.activity = name
	gull.activity_time = 0
	gull.priority = activity.priority
	gull.phase = nil
	gull.target = nil
	gull.Attention = NULL
	gull.perched = false

	if activity.start then activity.start(gull, agent, ...) end
end

-- staying put: idle gestures by what it needs, facing out from where it stands
ACTIVITIES.loaf = {
	priority = 0,
	start = function(gull, agent, duration, gestures)
		gull.until_time = duration or randomf(8, 25)
		gull.gestures = gestures
		gull.gesture_time = 0
	end,
	think = function(gull, agent, definition, dt)
		if gull.activity_time > gull.until_time then return end

		if not agent.on_ground and not agent.flying then return 0, 0, 0 end

		if agent.flying then return end

		gull.gesture_time = gull.gesture_time - dt

		if gull.gesture_time <= 0 then
			local list
			local sunny = read_conditions().SunY > 0.15

			if gull.gestures then
				list = gull.gestures
			elseif gull.on_water then
				list = GESTURES_WATER
			elseif gull.heat > HOT then
				list = GESTURES_HOT
			elseif sunny and gull.wet > 0.3 then
				list = GESTURES_SUN
			elseif gull.energy < 0.35 then
				list = GESTURES_REST
			elseif gull.upkeep > 0.6 then
				list = GESTURES_UPKEEP
			else
				list = GESTURES_IDLE
			end

			local gesture = list[random(#list)]

			if gesture == "sleep" and gull.energy > 0.25 then gesture = "one_leg" end

			if gesture == "sunbathe" and not sunny then gesture = "preen" end

			if gull.on_water then gesture = ON_WATER[gesture] or gesture end

			gull:SetPose(gull.Carried:IsValid() and "carry" or gesture)
			gull.gesture_time = (gesture == "shake" or gesture == "yawn") and 1.2 or randomf(2.5, 7)
		end

		local c = brain.Conditions
		local sun_yaw = math.atan2(-c.SunX, -c.SunZ)

		-- a hot bird faces the sun to show it the least of itself, a sunbathing one turns its back to it
		if gull.Pose == "pant" and c.SunY > 0 then
			gull.Yaw = sun_yaw
		elseif gull.Pose == "sunbathe" then
			gull.Yaw = sun_yaw + math.pi
		elseif gull.perch_yaw then
			gull.Yaw = gull.perch_yaw
		end

		return 0, 0, 0
	end,
}
-- goes to a perch (or stays where it is) and loafs there
ACTIVITIES.settle = {
	priority = 0,
	start = function(gull, agent, perch, duration, gestures)
		if perch == false then
			gull.perch = nil
		else
			gull.perch = perch or choose_perch(gull)
		end

		gull.until_time = duration or randomf(10, 30)
		gull.gestures = gestures
		gull.travel_time = 0
	end,
	think = function(gull, agent, definition, dt)
		local perch = gull.perch

		if not perch then
			if agent.flying then
				gull.perch = ground_spot(gull, agent, agent.x + agent.vx * 1.5, agent.z + agent.vz * 1.5)
				return 0, 0, 0
			end

			start(gull, agent, "loaf", gull.until_time, gull.gestures)
			return 0, 0, 0
		end

		gull.travel_time = gull.travel_time + dt

		if gull.travel_time > 25 then
			gull.perch = nil
			return
		end

		if perch_taken(gull, perch) then
			gull.perch = choose_perch(gull)
			return 0, 0, 0
		end

		local ax, ay, az, arrived = go_to(gull, agent, definition, perch.x, perch.y, perch.z, {walk = 3})
		gull:SetPose("stand")

		if arrived and not agent.flying then
			local gestures, duration = gull.gestures, gull.until_time
			start(gull, agent, "loaf", duration, gestures)
			gull.perched = true
			gull.perch = perch
			gull.perch_yaw = perch.yaw
		end

		return ax, ay, az
	end,
}
ACTIVITIES.rest = {
	priority = 0,
	start = function(gull, agent)
		local water = gull.waters[random(max(#gull.waters, 1))]

		if water and water.depth > FLOAT_DEPTH and random() < 0.35 then
			start(gull, agent, "settle", water, randomf(20, 50), GESTURES_WATER)
			return
		end

		start(gull, agent, "settle", nil, randomf(20, 50), GESTURES_REST)
	end,
}
-- lies down with its back to the sun and the wings let down, to dry and warm up
ACTIVITIES.sunbathe = {
	priority = 0,
	start = function(gull, agent)
		start(
			gull,
			agent,
			"settle",
			agent.flying and choose_perch(gull) or false,
			randomf(15, 40),
			GESTURES_SUN
		)
	end,
}
-- goes to water, dips and splashes in it, then shakes and preens somewhere dry
ACTIVITIES.bathe = {
	priority = 0,
	start = function(gull, agent, water)
		gull.spot = water
		gull.phase = "travel"
		gull.until_time = randomf(6, 14)
	end,
	think = function(gull, agent, definition, dt)
		local water = gull.spot

		if gull.phase == "travel" then
			if gull.activity_time > 30 then return end

			local ax, ay, az, arrived = go_to(gull, agent, definition, water.x, water.y, water.z, {walk = 4, radius = 0.3})
			gull:SetPose("stand")

			if gull.in_water and not agent.flying then
				gull.phase, gull.phase_time = "bathe", 0
			end

			return ax, ay, az
		end

		gull.phase_time = gull.phase_time + dt
		gull:SetPose("bathe")
		gull.wet = 1

		if gull.phase_time > gull.until_time then
			gull.upkeep = min(gull.upkeep + 0.4, 1)
			local gestures = read_conditions().SunY > 0.15 and
				random() < 0.5 and
				GESTURES_SUN or
				GESTURES_UPKEEP
			start(gull, agent, "settle", nil, randomf(15, 30), gestures)
			gull.gesture_time = 0
			gull:SetPose("shake")
			return 0, 0, 0
		end

		return 0, 0, 0
	end,
}
-- treads the ground on the spot to bring worms up, and pecks at what comes
ACTIVITIES.paddle = {
	priority = 0,
	start = function(gull, agent)
		local angle = randomf(0, 2 * math.pi)
		local distance = randomf(0.5, 3)
		gull.spot = ground_spot(
			gull,
			agent,
			agent.x + math.sin(angle) * distance,
			agent.z + math.cos(angle) * distance
		)
		gull.until_time = randomf(8, 20)
		gull.find_timer = randomf(1.5, 3)
		gull.swallow_time = 0
	end,
	think = function(gull, agent, definition, dt)
		if gull.activity_time > gull.until_time or agent.flying then return end

		local spot = gull.spot
		local ax, ay, az, arrived = go_to(gull, agent, definition, spot.x, spot.y, spot.z, {walk = 4})

		if not arrived then
			gull:SetPose("stand")
			return ax, ay, az
		end

		gull.swallow_time = gull.swallow_time - dt

		if gull.swallow_time > 0 then
			gull:SetPose("gulp")
			return 0, 0, 0
		end

		gull:SetPose("paddle")
		gull.find_timer = gull.find_timer - dt

		if gull.find_timer <= 0 then
			gull.find_timer = randomf(1.5, 3)
			local c = brain.Conditions
			local damp = max(c.Wetness, min(c.Rain / 3, 1))

			if random() < 0.12 + 0.45 * damp then
				agent:SetHunger(max(agent.Hunger - 0.05, 0))
				gull.swallow_time = 0.7
			end
		end

		return 0, 0, 0
	end,
}
-- carries a shell up and lets it fall onto something hard, then goes down to see whether it broke
ACTIVITIES.drop_shell = {
	priority = 3,
	start = function(gull, agent)
		local perch = random() < 0.5 and choose_perch(gull)
		gull.spot = perch or
			ground_spot(gull, agent, agent.x + randomf(-3, 3), agent.z + randomf(-3, 3))
		-- the young have not learnt how high is high enough
		gull.drop_height = is_juvenile(gull) and randomf(1, 7) or randomf(4, 8)
		gull.phase = "climb"
		gull.phase_time = 0
	end,
	think = function(gull, agent, definition, dt)
		gull.phase_time = gull.phase_time + dt

		if gull.phase == "climb" then
			local food = gull.Carried

			if not food:IsValid() then return end

			local spot = gull.spot
			local release = spot.y + gull.drop_height
			local dx, dz = spot.x - agent.x, spot.z - agent.z
			local distance = sqrt(dx * dx + dz * dz)
			gull:SetPose("carry")
			local ax, ay, az = fly_toward(
				gull,
				agent,
				definition,
				dx,
				dz,
				release - gull.ground_y,
				min(4, distance * 1.5),
				distance
			)
			-- hangs almost still over the spot before letting go, so the shell falls straight
			local still = agent.vx * agent.vx + agent.vz * agent.vz < 1.2

			if (agent.y > release - 0.4 and distance < 1.5 and still) or gull.phase_time > 20 then
				brain.Drop(gull)
				food.seagull_drop_y = food.transform:GetPosition().y
				food.seagull_drops = (food.seagull_drops or 0) + 1
				gull.target = food
				gull.phase, gull.phase_time = "follow", 0
			end

			return ax, ay, az
		end

		local food = gull.target

		if not food:IsValid() or food.seagull_carrier or gull.phase_time > 10 then
			return
		end

		local rigid_body = food.rigid_body
		local p = rigid_body:GetPosition()
		gull.Attention = food
		gull:SetPose("stand")

		if gull.phase_time > 0.5 and rigid_body:GetVelocity():GetLength() < 0.3 then
			local fall = food.seagull_drop_y - p.y

			if fall > CRACK_HEIGHT and random() < min((fall - CRACK_HEIGHT * 0.6) / 4, 0.9) then
				food.seagull_cracked = true
				food.seagull_bites = 3
			end

			start(gull, agent, "eat", food)
			return 0, 0, 0
		end

		return go_to(gull, agent, definition, p.x, p.y, p.z, {land = false, radius = 0.5})
	end,
}
ACTIVITIES.preen = {
	priority = 0,
	start = function(gull, agent)
		start(
			gull,
			agent,
			"settle",
			agent.flying and choose_perch(gull) or false,
			randomf(10, 20),
			GESTURES_UPKEEP
		)
	end,
}
-- walks about the ground pecking at things
ACTIVITIES.wander = {
	priority = 0,
	start = function(gull, agent)
		gull.until_time = randomf(6, 15)
		gull.spot = nil
	end,
	think = function(gull, agent, definition, dt)
		if gull.activity_time > gull.until_time or agent.flying then return end

		if not gull.spot then
			local angle = randomf(0, 2 * math.pi)
			local distance = gull.perched and randomf(0.2, 0.5) or randomf(0.8, 3)
			local x, z = agent.x + math.sin(angle) * distance, agent.z + math.cos(angle) * distance
			local hit = physics.RayCast(Vec3(x, agent.y + 0.3, z), DOWN, 1, agent.Owner, nil, PERCH_TRACE)

			if not hit or math.abs(hit.position.y - (agent.y - agent.radius)) > 0.12 then
				return 0, 0, 0
			end

			gull.spot = hit.position
			gull.peck_time = randomf(0.5, 2.5)
		end

		local spot = gull.spot
		local ax, ay, az, arrived = go_to(gull, agent, definition, spot.x, spot.y, spot.z, {walk = 4})

		if arrived then
			gull:SetPose("peck")
			gull.peck_time = gull.peck_time - dt

			if gull.peck_time <= 0 then gull.spot = nil end
		else
			gull:SetPose("stand")
		end

		return ax, ay, az
	end,
}
-- circles about over its home for a while
ACTIVITIES.soar = {
	priority = 1,
	start = function(gull, agent)
		gull.until_time = randomf(10, 30)
		gull.orbit = randomf(0, 2 * math.pi)
		gull.orbit_radius = randomf(6, 16)
		gull.orbit_height = randomf(5, 12)
		gull.orbit_direction = random() < 0.5 and 1 or -1
	end,
	think = function(gull, agent, definition, dt)
		if gull.activity_time > gull.until_time then
			start(gull, agent, "settle")
			return 0, 0, 0
		end

		gull.orbit = gull.orbit + dt * gull.orbit_direction * 5 / gull.orbit_radius
		local home = gull.home
		local tx = home.x + math.sin(gull.orbit) * gull.orbit_radius
		local tz = home.z + math.cos(gull.orbit) * gull.orbit_radius
		gull:SetPose("stand")
		return fly_toward(gull, agent, definition, tx - agent.x, tz - agent.z, gull.orbit_height, 6)
	end,
}
-- throws the head back and laughs; others nearby may join in
ACTIVITIES.long_call = {
	priority = 2,
	start = function(gull, agent)
		gull.call_wait = randomf(0.1, 0.8)
	end,
	think = function(gull, agent, definition, dt)
		if agent.flying then return end

		if gull.call_wait > 0 then
			gull.call_wait = gull.call_wait - dt

			if gull.call_wait <= 0 then
				gull:SetPose("long_call")
				gull:Say("long_call")
				gull.long_call_at = perception.Time
				gull.call_cooldown = randomf(20, 90)
			end

			return 0, 0, 0
		end

		if not gull:IsCalling() then return end

		return 0, 0, 0
	end,
}
-- goes for food: carries off what it can lift, pecks at what it cannot
ACTIVITIES.eat = {
	priority = 3,
	start = function(gull, agent, food)
		gull.target = food
		gull.until_time = 40
	end,
	think = function(gull, agent, definition, dt)
		local food = gull.target

		if not food or not food:IsValid() or gull.activity_time > gull.until_time then
			return
		end

		local carrier = food.seagull_carrier

		if carrier and carrier:IsValid() and carrier ~= gull then return end

		if gull.Carried == food then
			start(gull, agent, "carry_off")
			return 0, 0, 0
		end

		local rigid_body = food.rigid_body
		local p = rigid_body:GetPosition()
		local bounds = rigid_body:GetBroadphaseAABB()
		local half = max(bounds.max_x - bounds.min_x, bounds.max_z - bounds.min_z) * 0.5
		local size = gull:GetTraits().size
		gull.Attention = food
		local dx, dz = agent.x - p.x, agent.z - p.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		-- it stands beside the food with the bill over it, never walking into it
		local stand = half + 0.14 * size
		local within = length < stand + 0.12 * size and
			math.abs(bounds.min_y - (agent.y - agent.radius)) < 0.25
		local ax, ay, az, arrived = go_to(
			gull,
			agent,
			definition,
			p.x + dx / length * stand,
			bounds.min_y,
			p.z + dz / length * stand,
			{radius = 0.08, run = true, walk = 6}
		)

		if not (arrived or within and not agent.flying) then
			gull:SetPose("stand")
			return ax, ay, az
		end

		gull:Face(p.x, p.z)

		if rigid_body:GetMass() <= CARRY_MASS * gull:GetTraits().size then
			local opened = brain.IsHard(food) and not is_closed(food)
			brain.Grab(gull, food)

			-- a broken shell is picked clean where it fell
			if opened then
				start(gull, agent, "carry_off", true)
				return 0, 0, 0
			end

			gull:SetPose("carry")
			return 0, 0, 0
		end

		gull:SetPose("eat")
		gull.peck_timer = (gull.peck_timer or 0) - dt

		if gull.peck_timer <= 0 then
			gull.peck_timer = PECK_INTERVAL * randomf(0.8, 1.2)
			bite(gull, food)

			if agent.Hunger < 0.05 then return end
		end

		return 0, 0, 0
	end,
}
-- takes what it holds somewhere quiet and swallows it there, hurrying when others chase it
ACTIVITIES.carry_off = {
	priority = 3,
	start = function(gull, agent, here)
		gull.swallow = randomf(2, 5)

		if here then
			gull.phase, gull.phase_time = "swallow", 0
			return
		end

		if is_closed(gull.Carried) then
			start(gull, agent, "drop_shell")
			return
		end

		local perch = choose_perch(gull)

		if not perch or random() < 0.3 then
			local angle = randomf(0, 2 * math.pi)
			perch = {
				x = agent.x + math.sin(angle) * randomf(4, 10),
				y = gull.ground_y,
				z = agent.z + math.cos(angle) * randomf(4, 10),
				yaw = randomf(-math.pi, math.pi),
			}
		end

		gull.spot = perch
		gull.phase = "travel"
	end,
	think = function(gull, agent, definition, dt)
		local food = gull.Carried

		if not food:IsValid() then return end

		local chased = false

		for _, other in ipairs(gull.kin) do
			if other.activity == "steal" and other.target == gull then chased = true end
		end

		if gull.phase == "travel" then
			gull:SetPose("carry")
			local spot = gull.spot
			local ax, ay, az, arrived = go_to(gull, agent, definition, spot.x, spot.y, spot.z, {walk = 2})

			if (arrived and not agent.flying) or gull.activity_time > 20 then
				gull.phase = "swallow"
				gull.phase_time = 0
			end

			if chased and not agent.flying then
				gull.phase, gull.phase_time = "swallow", 0
			end

			return ax, ay, az
		end

		gull:SetPose("gulp")
		gull.phase_time = gull.phase_time + dt * (chased and 3 or 1)

		if gull.phase_time > gull.swallow then
			finish_food(gull, food, GULP_HUNGER)
			return
		end

		return hold(gull, agent, definition)
	end,
}
-- watches food someone guards from a few metres, edging closer
ACTIVITIES.watch = {
	priority = 1,
	start = function(gull, agent, food, guardian)
		gull.target = food
		gull.guardian_entity = guardian
		gull.until_time = randomf(10, 25)
		gull.keep = randomf(2.5, 5)
	end,
	think = function(gull, agent, definition, dt)
		local food, guardian = gull.target, gull.guardian_entity

		if
			not food:IsValid() or
			not guardian:IsValid()
			or
			gull.activity_time > gull.until_time
		then
			return
		end

		local p = food.transform:GetPosition()
		local g = position_of(guardian)

		if flat_distance(p.x, p.z, g.x, g.z) > GUARD_DISTANCE + 0.5 then
			start(gull, agent, "eat", food)
			return 0, 0, 0
		end

		gull.Attention = food
		gull.keep = max(gull.keep - dt * 0.05, agent.definition.ScareDistance + 0.3)
		local dx, dz = agent.x - p.x, agent.z - p.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		local ax, ay, az, arrived = go_to(
			gull,
			agent,
			definition,
			p.x + dx / length * gull.keep,
			gull.ground_y,
			p.z + dz / length * gull.keep,
			{radius = 0.5, walk = 8}
		)

		if arrived then
			gull:SetPose("watch")
			gull:Face(p.x, p.z)
		end

		return ax, ay, az
	end,
}
-- a bold bird comes in from where the guard is not looking, grabs the food and flies off with it
ACTIVITIES.snatch = {
	priority = 3,
	start = function(gull, agent, food, guardian)
		gull.target = food
		gull.guardian_entity = guardian
		gull.phase = "stalk"
		gull.phase_time = 0
		gull.daring = true
	end,
	think = function(gull, agent, definition, dt)
		local food, guardian = gull.target, gull.guardian_entity

		if not food:IsValid() or not guardian:IsValid() or gull.activity_time > 30 then
			return
		end

		if gull.Carried == food then
			gull.daring = false
			start(gull, agent, "carry_off")
			gull.spot = choose_perch(gull) or gull.spot
			return 0, 0, 0
		end

		local p = food.transform:GetPosition()
		local g = position_of(guardian)
		local watched, distance = gaze_on(guardian, agent.x, agent.y, agent.z)
		gull.phase_time = gull.phase_time + dt
		gull.Attention = guardian

		if gull.phase == "stalk" then
			-- circle to the side the guard turns its back on
			local forward = guardian.character_movement:GetCommand().view:GetForward()
			local tx, tz = g.x - forward.x * 3, g.z - forward.z * 3
			local ax, ay, az, arrived = go_to(gull, agent, definition, tx, gull.ground_y, tz, {radius = 0.8, walk = 6})
			gull:SetPose("stand")

			if watched < 0.8 and gull.phase_time > 1.5 and (arrived or distance < 4) then
				gull.phase = "dash"
				gull.phase_time = 0
			end

			return ax, ay, az
		end

		if watched > 0.9 and distance < 6 and gull.phase_time < 0.6 then
			gull.phase = "stalk"
			gull.phase_time = -randomf(1, 3)
			gull:SetPose("alert")
			return 0, 0, 0
		end

		gull:SetPose("carry")
		local ax, ay, az = go_to(gull, agent, definition, p.x, p.y, p.z, {land = false, fly = true, radius = 0.25})

		if
			sqrt(distance2(p.x, p.y, p.z, agent.x, agent.y, agent.z)) < 0.35 * gull:GetTraits().size + 0.2
		then
			brain.Grab(gull, food)
			gull:Say("alarm")
		end

		return ax, ay, az
	end,
}
-- chases a bird carrying food and tries to make it drop it
ACTIVITIES.steal = {
	priority = 3,
	start = function(gull, agent, victim)
		gull.target = victim
		gull.until_time = randomf(6, 12)
		gull.try_time = 0
	end,
	think = function(gull, agent, definition, dt)
		local victim = gull.target

		if not victim:IsValid() or gull.activity_time > gull.until_time then return end

		local food = victim.Carried

		if gull.Carried:IsValid() then
			start(gull, agent, "carry_off")
			return 0, 0, 0
		end

		if not food:IsValid() then
			if gull.loot and gull.loot:IsValid() and not gull.loot.seagull_carrier then
				start(gull, agent, "eat", gull.loot)
				return 0, 0, 0
			end

			return
		end

		gull.loot = food
		local v = victim:GetPosition()
		gull.Attention = victim.Owner
		local victim_flying = victim.Owner.ai_controller.flying
		local ax, ay, az = go_to(
			gull,
			agent,
			definition,
			v.x,
			v.y - agent.radius,
			v.z,
			{land = false, fly = victim_flying, run = true, radius = 0.2, walk = 4}
		)
		gull:SetPose("threat")
		gull.try_time = gull.try_time - dt

		if
			gull.try_time <= 0 and
			sqrt(distance2(v.x, v.y, v.z, agent.x, agent.y, agent.z)) < 0.45
		then
			gull.try_time = 0.5
			gull:Say("attack")
			local odds = gull.dominance / (
					gull.dominance + victim.dominance
				) * (
					victim_flying and
					0.6 or
					0.9
				)

			if random() < odds then
				brain.Drop(victim)
				victim.robbed_by = gull
			end
		end

		return ax, ay, az
	end,
}
-- a young bird hunches in front of an adult, whines and pecks at its bill
ACTIVITIES.beg = {
	priority = 2,
	start = function(gull, agent, adult)
		gull.target = adult
		gull.until_time = gull.flightless and randomf(20, 35) or randomf(8, 16)
		gull.call_timer = 0
		gull.phase = "approach"
	end,
	think = function(gull, agent, definition, dt)
		local adult = gull.target

		if not adult:IsValid() or gull.activity_time > gull.until_time then return end

		if gull.rebuffed then
			gull.rebuffed = nil
			start(gull, agent, "retreat", adult, 1.5)
			return 0, 0, 0
		end

		if gull.fed_time and perception.Time < gull.fed_time then
			gull:SetPose("gulp")
			gull.phase = "gulping"
			return 0, 0, 0
		end

		if gull.phase == "gulping" and agent.Hunger < 0.2 then return end

		local a = adult:GetPosition()
		gull.Attention = adult.Owner
		local dx, dz = agent.x - a.x, agent.z - a.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)

		-- a chick that cannot reach its parent cries where it is, for the parent to come
		if gull.flightless and (math.abs(a.y - agent.y) > 0.6 or length > 4) then
			gull.phase = "calling"
			gull:Face(a.x, a.z)
			gull:SetPose(gull.activity_time % 3 < 2 and "beg" or "head_toss")
			gull.call_timer = gull.call_timer - dt

			if gull.call_timer <= 0 then
				gull.call_timer = randomf(0.8, 1.6)
				gull:Say("beg")
			end

			return 0, 0, 0
		end

		local ax, ay, az, arrived = go_to(
			gull,
			agent,
			definition,
			a.x + dx / length * 0.3,
			a.y - adult.Owner.ai_controller.radius,
			a.z + dz / length * 0.3,
			{radius = 0.12, walk = 8}
		)

		if not arrived then
			gull:SetPose("stand")
			return ax, ay, az
		end

		gull.phase = "begging"
		gull:Face(a.x, a.z)
		gull:SetPose(gull.activity_time % 4 < 2.5 and "beg" or "head_toss")
		gull.call_timer = gull.call_timer - dt

		if gull.call_timer <= 0 then
			gull.call_timer = randomf(1.5, 2.8)
			gull:Say("beg")
		end

		return 0, 0, 0
	end,
}
-- steps or flies away from something for a moment
ACTIVITIES.retreat = {
	priority = 2,
	start = function(gull, agent, from, distance)
		local p = from:GetPosition()
		local dx, dz = agent.x - p.x, agent.z - p.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		gull.spot = {
			x = agent.x + dx / length * distance,
			y = agent.y - agent.radius,
			z = agent.z + dz / length * distance,
		}
		gull.until_time = 4
	end,
	think = function(gull, agent, definition, dt)
		if gull.activity_time > gull.until_time then return end

		local spot = gull.spot
		local ax, ay, az, arrived = go_to(gull, agent, definition, spot.x, spot.y, spot.z, {run = true, radius = 0.2})
		gull:SetPose("stand")

		if arrived then return end

		return ax, ay, az
	end,
}
-- an adult answers a begging young bird: its own gets fed, others get pecked away
ACTIVITIES.answer_young = {
	priority = 2,
	start = function(gull, agent, young)
		gull.target = young
		local own = young.parent == gull.Owner or young.father == gull.Owner
		gull.feeds = own and (young.flightless or agent.Hunger < 0.6)
		gull.until_time = gull.feeds and 2.5 or 1.2
		gull.reached = false
	end,
	think = function(gull, agent, definition, dt)
		local young = gull.target

		if not young:IsValid() or young.activity ~= "beg" then return end

		local y = young:GetPosition()

		-- flies down or walks over to a chick crying somewhere it cannot come from
		if not gull.reached then
			local dx, dz = agent.x - y.x, agent.z - y.z
			local length = max(sqrt(dx * dx + dz * dz), 0.001)
			local ax, ay, az, arrived = go_to(
				gull,
				agent,
				definition,
				y.x + dx / length * 0.3,
				y.y - young.Owner.ai_controller.radius,
				y.z + dz / length * 0.3,
				{radius = 0.2, walk = 4}
			)

			if arrived and not agent.flying then
				gull.reached = true
				gull.activity_time = 0
			elseif gull.activity_time > 25 then
				return
			else
				gull:SetPose("stand")
				return ax, ay, az
			end
		end

		gull:Face(y.x, y.z)
		gull.Attention = young.Owner

		if gull.activity_time > gull.until_time then
			if gull.feeds then
				local their = young.Owner.ai_controller
				their:SetHunger(max(their.Hunger - GULP_HUNGER, 0))
				young.thirst = max(young.thirst - 0.4, 0)
				young.fed_time = perception.Time + 2
			else
				young.rebuffed = true
			end

			return
		end

		if gull.feeds then
			gull:SetPose("regurgitate")
		else
			gull:SetPose("threat")

			if gull.activity_time < 0.15 then gull:Say("attack") end
		end

		return 0, 0, 0
	end,
}
-- an unpaired adult approaches one of the other sex with mews and choking; when both do it they pair
ACTIVITIES.pair = {
	priority = 2,
	start = function(gull, agent, other)
		gull.target = other
		gull.until_time = randomf(10, 18)
		gull.phase = "approach"
	end,
	think = function(gull, agent, definition, dt)
		local other = gull.target

		if not other:IsValid() or gull.activity_time > gull.until_time or gull.mate then
			return
		end

		if other.mate and other.mate ~= gull.Owner then
			gull.rejected[other] = perception.Time
			return
		end

		local o = other:GetPosition()
		gull.Attention = other.Owner
		local dx, dz = agent.x - o.x, agent.z - o.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		local ax, ay, az, arrived = go_to(
			gull,
			agent,
			definition,
			o.x + dx / length * 0.5,
			o.y - other.Owner.ai_controller.radius,
			o.z + dz / length * 0.5,
			{radius = 0.2, walk = 8}
		)

		if not arrived then
			gull:SetPose("stand")
			return ax, ay, az
		end

		gull:Face(o.x, o.z)

		if gull.phase == "approach" then
			gull.phase = "display"
			gull.phase_time = 0
			gull:SetPose("mew")
			gull:Say("mew")
		end

		gull.phase_time = gull.phase_time + dt

		if gull.phase_time > 1.5 and gull.Pose == "mew" then
			gull:SetPose("choke")
			gull:Say("choke")
		end

		if
			other.activity == "pair" and
			other.target == gull and
			other.phase == "display" and
			gull.phase_time > 3
		then
			gull.mate = other.Owner
			other.mate = gull.Owner
			gull.breeding = gull.breeding * 0.8
			return
		end

		return 0, 0, 0
	end,
}
-- a paired female begs her mate for food with head tossing, the start of courtship
ACTIVITIES.court = {
	priority = 3,
	start = function(gull, agent)
		gull.target = gull.mate.seagull_real
		gull.until_time = randomf(14, 22)
		gull.phase = "approach"
		gull.call_timer = 0
	end,
	think = function(gull, agent, definition, dt)
		local mate = gull.target

		if not mate or not mate:IsValid() or gull.activity_time > gull.until_time then
			return
		end

		local m = mate:GetPosition()
		gull.Attention = mate.Owner

		if mate.activity == "answer_mate" then
			if mate.phase == "feed" then
				gull:SetPose("gulp")
			elseif mate.phase == "mount" then
				gull:SetPose("mounted")
				gull.Yaw = mate.Yaw
			elseif mate.phase == "choke" then
				gull:SetPose("choke")
			end

			return 0, 0, 0
		elseif gull.phase == "answered" then
			return
		end

		local dx, dz = agent.x - m.x, agent.z - m.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		local ax, ay, az, arrived = go_to(
			gull,
			agent,
			definition,
			m.x + dx / length * 0.32,
			m.y - mate.Owner.ai_controller.radius,
			m.z + dz / length * 0.32,
			{radius = 0.12, walk = 10}
		)

		if not arrived then
			gull:SetPose("stand")
			return ax, ay, az
		end

		gull.phase = "solicit"
		gull:Face(m.x, m.z)
		gull:SetPose("head_toss")
		gull.call_timer = gull.call_timer - dt

		if gull.call_timer <= 0 then
			gull.call_timer = randomf(2, 3)
			gull:Say("beg")
		end

		return 0, 0, 0
	end,
}
-- the male answers: feeds her, mounts her calling, then both choke together
ACTIVITIES.answer_mate = {
	priority = 3,
	start = function(gull, agent, female)
		gull.target = female
		gull.phase = agent.Hunger < 0.7 and "feed" or "mount"
		gull.phase_time = 0
		female.phase = "answered"
	end,
	think = function(gull, agent, definition, dt)
		local female = gull.target

		if not female:IsValid() then return end

		local f = female:GetPosition()
		gull.phase_time = gull.phase_time + dt
		gull.Attention = female.Owner

		if gull.phase == "feed" then
			gull:Face(f.x, f.z)
			gull:SetPose("regurgitate")

			if gull.phase_time > 2.5 then
				local their = female.Owner.ai_controller
				their:SetHunger(max(their.Hunger - 0.2, 0))
				gull.phase, gull.phase_time = "mount", 0
			end

			return 0, 0, 0
		end

		if gull.phase == "mount" then
			if random() > gull.breeding + 0.3 and gull.phase_time < 0.15 then
				gull.phase, gull.phase_time = "choke", 0
				return 0, 0, 0
			end

			local top = f.y + female.Owner.ai_controller.radius + agent.radius * 0.7
			agent.flying = true
			gull:SetPose("mount")
			gull.Yaw = female.Yaw
			local ax, ay, az = accel_to(
				agent,
				(f.x - agent.x) * 4,
				(top - agent.y) * 5,
				(f.z - agent.z) * 4,
				FLY_GAIN * 2,
				definition.FlyDamping
			)

			if
				not gull.mounted and
				sqrt(distance2(f.x, top, f.z, agent.x, agent.y, agent.z)) < 0.08
			then
				gull.mounted = perception.Time
				gull:Say("copulation")
			end

			if gull.mounted and perception.Time - gull.mounted > 4 then
				gull.mounted = nil
				gull.phase, gull.phase_time = "dismount", 0
			end

			if gull.phase_time > 10 then gull.phase, gull.phase_time = "dismount", 0 end

			return ax, ay, az
		end

		if gull.phase == "dismount" then
			local ax, ay, az, arrived = go_to(
				gull,
				agent,
				definition,
				f.x + 0.4,
				f.y - female.Owner.ai_controller.radius,
				f.z,
				{radius = 0.15, walk = 1}
			)
			gull:SetPose("stand")

			if (arrived and not agent.flying) or gull.phase_time > 5 then
				gull.phase, gull.phase_time = "choke", 0
				gull.breeding = max(gull.breeding - 0.7, 0)
				female.breeding = max(female.breeding - 0.7, 0)
			end

			return ax, ay, az
		end

		gull:Face(f.x, f.z)
		gull:SetPose(gull.phase_time < 3 and "choke" or "mew")

		if gull.phase_time > 0.1 and gull.phase_time < 0.25 then gull:Say("choke") end

		if gull.phase_time > 3 and gull.phase_time < 3.15 then gull:Say("mew") end

		if gull.phase_time > 4.5 then return end

		return 0, 0, 0
	end,
}
-- a male keeps other males off its spot: upright threat, then a charge
ACTIVITIES.threat = {
	priority = 2,
	start = function(gull, agent, intruder)
		gull.target = intruder
		gull.phase = "display"
		gull.phase_time = 0
	end,
	think = function(gull, agent, definition, dt)
		local intruder = gull.target

		if not intruder:IsValid() or gull.activity_time > 10 then return end

		local i = intruder:GetPosition()
		local distance = flat_distance(i.x, i.z, agent.x, agent.z)
		gull.phase_time = gull.phase_time + dt
		gull.Attention = intruder.Owner

		if distance > 2 then return end

		if gull.phase == "display" then
			gull:Face(i.x, i.z)
			gull:SetPose(gull.phase_time % 3 < 1.5 and "threat" or "grass_pull")

			if gull.phase_time > 1 and gull.phase_time < 1.15 then gull:Say("choke") end

			if gull.phase_time > 3.5 then gull.phase, gull.phase_time = "charge", 0 end

			return 0, 0, 0
		end

		gull:SetPose("threat")

		if gull.phase_time < 0.15 then gull:Say("attack") end

		local ax, ay, az, arrived = go_to(
			gull,
			agent,
			definition,
			i.x,
			i.y - agent.radius,
			i.z,
			{run = true, radius = 0.25, walk = 3}
		)

		if arrived or distance < 0.3 then
			intruder.pushed_by = gull

			if gull.phase_time > 1 then return end
		end

		return ax, ay, az
	end,
}
-- frightened: takes off and gets away, circling until it calms down
ACTIVITIES.flee = {
	priority = 5,
	start = function(gull, agent)
		gull.calm_time = 0
	end,
	think = function(gull, agent, definition, dt)
		if gull.flightless then
			start(gull, agent, "hide")
			return 0, 0, 0
		end

		local fx, fz = agent.flee_ax or 0, agent.flee_az or 0

		if fx * fx + fz * fz < 0.01 then fx, fz = agent.vx, agent.vz end

		if agent.Fear < 0.65 and not agent.flying and agent.on_ground then
			-- a city bird does not take off for a slow walker, it walks away
			if agent.Fear < 0.2 then return end

			local length = max(sqrt(fx * fx + fz * fz), 0.001)
			gull:SetPose("alert")
			return accel_to(
				agent,
				fx / length * RUN_SPEED,
				0,
				fz / length * RUN_SPEED,
				WALK_GAIN,
				definition.WalkDamping
			)
		end

		if agent.Fear < 0.15 then
			gull.calm_time = gull.calm_time + dt

			if gull.calm_time > 3 then
				start(gull, agent, "settle")
				return 0, 0, 0
			end
		end

		gull:SetPose("stand")
		return fly_toward(gull, agent, definition, fx, fz, randomf(5, 9), 8)
	end,
}
-- angry: dives at whoever hurt it or its kin, again and again
ACTIVITIES.mob = {
	priority = 4,
	start = function(gull, agent)
		gull.phase = "climb"
		gull.phase_time = 0
	end,
	think = function(gull, agent, definition, dt)
		local grudge = agent:GetValidGrudge()

		if not grudge or agent.Mood ~= "angry" then return end

		local g = position_of(grudge)
		gull.phase_time = gull.phase_time + dt
		gull.Attention = grudge
		gull:SetPose("stand")

		if gull.phase == "climb" then
			local dx, dz = agent.x - g.x, agent.z - g.z
			local ax, ay, az = fly_toward(
				gull,
				agent,
				definition,
				dx + randomf(-1, 1),
				dz + randomf(-1, 1),
				g.y - gull.ground_y + 4,
				6
			)

			if agent.y > g.y + 3 and gull.phase_time > 1.5 then
				gull.phase, gull.phase_time = "dive", 0
				gull:Say("attack")
			end

			return ax, ay, az
		end

		agent.flying = true
		local dx, dy, dz = g.x - agent.x, g.y + 1.7 - agent.y, g.z - agent.z
		local length = max(sqrt(dx * dx + dy * dy + dz * dz), 0.001)

		if length < 0.6 or gull.phase_time > 4 then
			gull.phase, gull.phase_time = "climb", 0
		end

		return accel_to(
			agent,
			dx / length * 9,
			dy / length * 9,
			dz / length * 9,
			FLY_GAIN,
			definition.FlyDamping
		)
	end,
}
-- a young bird picks up something light, flies up with it and lets it fall
ACTIVITIES.play = {
	priority = 1,
	start = function(gull, agent, toy)
		gull.target = toy
		gull.phase = "fetch"
		gull.phase_time = 0
	end,
	think = function(gull, agent, definition, dt)
		local toy = gull.target

		if not toy:IsValid() or gull.activity_time > 25 then
			brain.Drop(gull)
			return
		end

		gull.phase_time = gull.phase_time + dt

		if gull.phase == "fetch" then
			if gull.Carried == toy then
				gull.phase, gull.phase_time = "lift", 0
				return 0, 0, 0
			end

			local p = toy.transform:GetPosition()
			local ax, ay, az, arrived = go_to(gull, agent, definition, p.x, p.y, p.z, {radius = 0.15, walk = 6})

			if arrived then brain.Grab(gull, toy) end

			return ax, ay, az
		end

		gull:SetPose("carry")
		local ax, ay, az = fly_toward(
			gull,
			agent,
			definition,
			math.sin(gull.phase_time),
			math.cos(gull.phase_time),
			5,
			3
		)

		if gull.phase_time > 4 then
			brain.Drop(gull)
			start(gull, agent, "settle")
		end

		return ax, ay, az
	end,
}
------------------------------------------------------------------------------------------------------------------------
-- nests, chicks and drinking
local GESTURES_CHICK = {
	"stand",
	"sit",
	"sit",
	"sleep",
	"preen",
	"peck",
	"stretch_both",
	"flap_practice",
	"stand",
}

local function has_brood(gull)
	local nest = gull.nest
	return (nest and nest:IsValid() and nest.seagull_nest.Eggs > 0) or gull.chicks[1] ~= nil
end

local function defend_range(gull)
	local traits = gull:GetTraits()
	return (
			traits.male and
			DEFEND_RANGE_FATHER or
			DEFEND_RANGE_MOTHER
		) * (
			0.75 + 0.5 * traits.boldness
		)
end

-- whichever of its nest and its chicks a point is nearest to, and how near
local function guarded_spot(gull, x, z)
	local best_x, best_z, best
	local nest = gull.nest

	if nest and nest:IsValid() and nest.seagull_nest.Eggs > 0 then
		local p = nest.transform:GetPosition()
		best_x, best_z, best = p.x, p.z, flat_distance(p.x, p.z, x, z)
	end

	for _, chick in ipairs(gull.chicks) do
		local c = chick:GetPosition()
		local distance = flat_distance(c.x, c.z, x, z)

		if not best or distance < best then best_x, best_z, best = c.x, c.z, distance end
	end

	return best_x, best_z, best
end

-- a high, flat spot away from other nests, or the ground where it is when there is none
local function nest_site(gull, agent)
	for _, perch in ipairs(gull.perches) do
		local site = perch

		-- back from the edge, on the flat behind it
		if perch.edge then
			local x, z = perch.x - perch.out_x * 0.7, perch.z - perch.out_z * 0.7
			local hit = physics.RayCast(Vec3(x, perch.y + 0.3, z), DOWN, 1, agent.Owner, perch_filter, PERCH_TRACE)
			site = hit and
				math.abs(hit.position.y - perch.y) < 0.1 and
				{x = x, y = perch.y, z = z} or
				nil
		end

		if site and perch.y - gull.ground_y > 1.2 and not perch_taken(gull, perch) then
			local free = true

			for _, nest in ipairs(Nest.Instances) do
				local p = nest:GetPosition()

				if
					flat_distance(p.x, p.z, site.x, site.z) < NEST_SPACING and
					math.abs(p.y - site.y) < 1
				then
					free = false

					break
				end
			end

			if free then return site end
		end
	end

	return ground_spot(gull, agent, gull.home.x, gull.home.z)
end

-- the pair heap up grass and twigs at the site: pulled from the ground, carried there and trodden into a cup
ACTIVITIES.build_nest = {
	priority = 2,
	start = function(gull, agent)
		gull.phase = "gather"
		gull.phase_time = 0
		gull.spot = nil
	end,
	think = function(gull, agent, definition, dt)
		local nest = gull.nest

		if not nest or not nest:IsValid() then
			local mate = gull.mate

			if gull:GetTraits().male or not mate or not mate:IsValid() then return end

			local site = nest_site(gull, agent)
			nest = Entity.New{
				Name = "seagull nest",
				transform = {Position = Vec3(site.x, site.y, site.z)},
				seagull_nest = {},
				network = SERVER and {} or nil,
			}
			nest.seagull_nest:SetMother(gull.Owner)
			gull.nest = nest
			mate.seagull_real.nest = nest
		end

		local n = nest.seagull_nest

		if n.Progress >= 1 or gull.activity_time > 90 then return end

		gull.phase_time = gull.phase_time + dt
		local p = n:GetPosition()

		if gull.phase == "gather" then
			if not gull.spot then
				local angle = randomf(0, 2 * math.pi)
				local distance = randomf(3, 9)
				gull.spot = ground_spot(gull, agent, p.x + math.sin(angle) * distance, p.z + math.cos(angle) * distance)
			end

			local spot = gull.spot
			local ax, ay, az, arrived = go_to(gull, agent, definition, spot.x, spot.y, spot.z, {walk = 3})
			gull:SetPose("stand")

			if arrived and not agent.flying then gull.phase, gull.phase_time = "pull", 0 end

			if gull.phase_time > 25 then gull.spot, gull.phase_time = nil, 0 end

			return ax, ay, az
		end

		if gull.phase == "pull" then
			gull:SetPose("grass_pull")

			if gull.phase_time > 2.5 then gull.phase, gull.phase_time = "bring", 0 end

			return 0, 0, 0
		end

		if gull.phase == "bring" then
			local ax, ay, az, arrived = go_to(gull, agent, definition, p.x, p.y, p.z, {walk = 3, radius = 0.12})
			gull:SetPose("carry")

			if arrived and not agent.flying then gull.phase, gull.phase_time = "shape", 0 end

			if gull.phase_time > 30 then return end

			return ax, ay, az
		end

		gull:SetPose("build")

		if gull.phase_time > 4 then
			n:SetProgress(min(n.Progress + 0.2, 1))
			gull.phase, gull.phase_time, gull.spot = "gather", 0, nil
		end

		return 0, 0, 0
	end,
}
-- sits on the nest, laying while the clutch is not complete, until its mate comes to take over
ACTIVITIES.incubate = {
	priority = 2,
	start = function(gull, agent)
		gull.phase = "approach"
		gull.phase_time = 0
		gull.until_time = randomf(60, 150)
	end,
	think = function(gull, agent, definition, dt)
		local nest = gull.nest

		if not nest or not nest:IsValid() then return end

		local n = nest.seagull_nest
		local p = n:GetPosition()
		gull.phase_time = gull.phase_time + dt

		if gull.phase == "approach" then
			local sitter = n.sitter

			if sitter and sitter ~= gull and sitter:IsValid() and sitter.phase == "sit" then
				-- waits beside the nest, calling to its mate, until it gets off
				local ax, ay, az, arrived = go_to(gull, agent, definition, p.x + 0.45, p.y, p.z, {walk = 3, radius = 0.15})

				if arrived and not agent.flying then
					gull:Face(p.x, p.z)
					gull:SetPose("choke")
					return 0, 0, 0
				end

				gull:SetPose("stand")

				if gull.phase_time > 30 then return end

				return ax, ay, az
			end

			local ax, ay, az, arrived = go_to(gull, agent, definition, p.x, p.y, p.z, {walk = 3, radius = 0.08})
			gull:SetPose("stand")

			if arrived and not agent.flying then
				gull.phase, gull.phase_time = "sit", 0
				n.sitter = gull
			end

			if gull.phase_time > 30 then return end

			return ax, ay, az
		end

		n.sitter = gull
		gull:SetPose("incubate")

		if
			not gull:GetTraits().male and
			n.Eggs < gull.clutch and
			perception.Time > gull.next_lay
		then
			n:SetEggs(n.Eggs + 1)
			gull.next_lay = perception.Time + randomf(40, 80)
		end

		local mate = gull.mate and gull.mate:IsValid() and gull.mate.seagull_real

		if
			mate and
			mate.activity == "incubate" and
			mate.phase == "approach" and
			gull.phase_time > 15
		then
			local m = mate:GetPosition()

			if flat_distance(m.x, m.z, p.x, p.z) < 0.9 then return end
		end

		if gull.phase_time > gull.until_time then return end

		-- keeps on the cup
		local dx, dz = p.x - agent.x, p.z - agent.z
		return accel_to(agent, dx * 2, 0, dz * 2, WALK_GAIN, definition.WalkDamping)
	end,
}
-- a parent sees a person too near its nest or chicks: it circles calling the alarm, then swoops at the head from
-- behind, again and again, and strikes when the person is right by what it guards
ACTIVITIES.defend = {
	priority = 4,
	start = function(gull, agent, human)
		gull.target = human
		gull.phase = "alarm"
		gull.phase_time = 0
		gull.call_timer = 0
		gull.away_time = 0
		gull.orbit = randomf(0, 2 * math.pi)
		gull.daring = true
	end,
	think = function(gull, agent, definition, dt)
		local human = gull.target

		if not human:IsValid() or not is_alive(human) then return end

		local h = position_of(human)
		local gx, gz, distance = guarded_spot(gull, h.x, h.z)

		if not gx then return end

		local range = defend_range(gull)
		gull.daring = true
		gull.phase_time = gull.phase_time + dt
		gull.call_timer = gull.call_timer - dt
		gull.Attention = human
		gull:SetPose("stand")

		if distance > range + 3 then
			gull.away_time = gull.away_time + dt

			if gull.away_time > 5 then return end
		else
			gull.away_time = 0
		end

		local head = h.y + 1.75

		if gull.phase == "alarm" then
			if gull.call_timer <= 0 then
				gull.call_timer = randomf(1.2, 2.2)
				gull:Say("alarm")
			end

			gull.orbit = gull.orbit + dt * 0.9

			if distance < range * 0.65 and gull.phase_time > 2 then
				gull.phase, gull.phase_time = "climb", 0
			end

			local tx, tz = gx + math.sin(gull.orbit) * 3, gz + math.cos(gull.orbit) * 3
			return fly_toward(gull, agent, definition, tx - agent.x, tz - agent.z, head + 3 - gull.ground_y, 5)
		end

		if gull.phase == "climb" then
			-- gets behind the person, where it is not looked at, and above
			local forward = human.character_movement:GetCommand().view:GetForward()
			local length = max(sqrt(forward.x * forward.x + forward.z * forward.z), 0.001)
			local bx, bz = h.x - forward.x / length * 6, h.z - forward.z / length * 6
			local ax, ay, az = fly_toward(
				gull,
				agent,
				definition,
				bx - agent.x,
				bz - agent.z,
				head + 3.5 - gull.ground_y,
				7
			)

			if
				(
					flat_distance(agent.x, agent.z, bx, bz) < 2 and
					agent.y > head + 2
				)
				or
				gull.phase_time > 8
			then
				gull.phase, gull.phase_time = "dive", 0
				gull.struck = false
				gull:Say("attack")
			end

			if distance > range * 0.85 then gull.phase = "alarm" end

			return ax, ay, az
		end

		if gull.phase == "dive" then
			agent.flying = true
			local dx, dy, dz = h.x - agent.x, head + 0.45 - agent.y, h.z - agent.z
			local length = max(sqrt(dx * dx + dy * dy + dz * dz), 0.001)

			if length < 0.8 or gull.phase_time > 4 then
				if not gull.struck and distance < 2.5 and random() < 0.4 then
					agent:Strike(human, definition.Attack)
					gull.struck = true
				end

				gull.passes = (gull.passes or 0) + 1
				gull.pass_x, gull.pass_z = agent.vx, agent.vz
				gull.phase, gull.phase_time = "pass", 0
			end

			return accel_to(
				agent,
				dx / length * 9,
				dy / length * 9,
				dz / length * 9,
				FLY_GAIN * 1.5,
				definition.FlyDamping
			)
		end

		-- carries on over the head and away before turning back
		if gull.phase_time > 1.6 then gull.phase, gull.phase_time = "climb", 0 end

		return fly_toward(gull, agent, definition, gull.pass_x, gull.pass_z, head + 3 - gull.ground_y, 8)
	end,
}
-- stays by a chick that is away from the nest, where it fell or wandered, watching over it
ACTIVITIES.tend = {
	priority = 1,
	start = function(gull, agent, chick)
		gull.target = chick
		gull.until_time = randomf(20, 45)
		gull.side = randomf(0, 2 * math.pi)
	end,
	think = function(gull, agent, definition, dt)
		local chick = gull.target

		if not chick:IsValid() or gull.activity_time > gull.until_time then return end

		local c = chick:GetPosition()
		local tx, tz = c.x + math.sin(gull.side) * 0.8, c.z + math.cos(gull.side) * 0.8
		local ax, ay, az, arrived = go_to(
			gull,
			agent,
			definition,
			tx,
			c.y - chick.Owner.ai_controller.radius,
			tz,
			{walk = 4, radius = 0.25}
		)
		gull.Attention = chick.Owner

		if arrived and not agent.flying then
			gull:Face(c.x, c.z)
			gull:SetPose(gull.activity_time % 9 < 6 and "alert" or "one_leg")
			return 0, 0, 0
		end

		gull:SetPose("stand")
		return ax, ay, az
	end,
}
-- goes to water and drinks: bill dipped, head raised to swallow
ACTIVITIES.drink = {
	priority = 1,
	start = function(gull, agent, water)
		gull.spot = water
		gull.phase = "travel"
	end,
	think = function(gull, agent, definition, dt)
		local water = gull.spot

		if gull.phase == "travel" then
			if gull.activity_time > 30 then return end

			local ax, ay, az, arrived = go_to(gull, agent, definition, water.x, water.y, water.z, {walk = 4, radius = 0.4})
			gull:SetPose("stand")

			if (gull.in_water or arrived) and not agent.flying then
				gull.phase, gull.phase_time = "drink", 0
			end

			return ax, ay, az
		end

		gull.phase_time = gull.phase_time + dt
		gull:SetPose("drink")
		gull.thirst = max(gull.thirst - dt * 0.12, 0)

		if gull.thirst <= 0.02 or gull.phase_time > 12 then return end

		return 0, 0, 0
	end,
}
-- a chick toddles about near home, pecking at things, and does not mind an edge as it should
ACTIVITIES.toddle = {
	priority = 0,
	start = function(gull, agent)
		gull.until_time = randomf(5, 12)
		gull.spot = nil
	end,
	think = function(gull, agent, definition, dt)
		if gull.activity_time > gull.until_time then return end

		local feet = agent.y - agent.radius

		if not gull.spot then
			local home = gull.home
			local cx, cz = agent.x, agent.z

			if flat_distance(cx, cz, home.x, home.z) > 2.5 then
				cx, cz = (cx + home.x) / 2, (cz + home.z) / 2
			end

			local angle = randomf(0, 2 * math.pi)
			local distance = randomf(0.3, 1.4)
			local x, z = cx + math.sin(angle) * distance, cz + math.cos(angle) * distance
			local hit = physics.RayCast(Vec3(x, feet + 0.3, z), DOWN, 30, agent.Owner, perch_filter, PERCH_TRACE)

			if not hit or (math.abs(hit.position.y - feet) > 0.12 and random() > gull.clumsy) then
				return 0, 0, 0
			end

			gull.spot = hit.position
			gull.peck_time = randomf(0.5, 2)
		end

		local spot = gull.spot
		local ax, ay, az, arrived = go_to(gull, agent, definition, spot.x, spot.y, spot.z, {radius = 0.08})

		if arrived then
			gull:SetPose("peck")
			gull.peck_time = gull.peck_time - dt

			if gull.peck_time <= 0 then gull.spot = nil end

			return 0, 0, 0
		end

		gull:SetPose("stand")
		return ax, ay, az
	end,
}
-- a chick presses itself flat and keeps still, and only runs when someone is right on it
ACTIVITIES.hide = {
	priority = 3,
	start = function(gull, agent)
		gull.until_time = randomf(8, 20)
	end,
	think = function(gull, agent, definition, dt)
		if gull.activity_time > gull.until_time then return end

		local human, distance = nearest_human(gull, agent.x, agent.y, agent.z)

		if human and distance < 1.3 then
			local h = position_of(human)
			local dx, dz = agent.x - h.x, agent.z - h.z
			local length = max(sqrt(dx * dx + dz * dz), 0.001)
			gull.activity_time = 0
			gull:SetPose("stand")
			return accel_to(
				agent,
				dx / length * RUN_SPEED * 0.6,
				0,
				dz / length * RUN_SPEED * 0.6,
				WALK_GAIN,
				definition.WalkDamping
			)
		end

		gull:SetPose("crouch")
		return 0, 0, 0
	end,
}

-- how uneasy a person makes it: being near, nearer than it likes, and being stared at
local function unease_of(gull, agent, human)
	local scare = agent.definition.ScareDistance
	local boldness = gull:GetTraits().boldness
	local gaze, distance = gaze_on(human, agent.x, agent.y, agent.z)
	local range = scare * (2.4 - boldness * 0.6)
	local unease = math.clamp((range - distance) / (range - scare), 0, 1)

	-- held in someone's eyes: a stare it feels from much further than a passer-by
	if gaze > 0.96 and distance < 9 - boldness * 4 then
		unease = unease + 0.35 + 0.35 * math.clamp((9 - distance) / 6, 0, 1)
	end

	-- someone who has stood about for a while without coming on or staring stops mattering much
	if gull.used_to == human then unease = unease - gull.ease end

	return unease, distance, gaze > 0.96
end

-- uneasy about a person who is close-ish or staring: stands tall facing them muttering soft warnings, steps back
-- when they keep coming, and gives the loud alarm and leaves when they come on or stare too long
ACTIVITIES.wary = {
	priority = 1,
	start = function(gull, agent, human, heard)
		gull.target = human
		gull.call_timer = heard and randomf(0.6, 2) or randomf(0, 0.4)
		gull.calm_time = 0
		gull.stare_time = 0
		gull.min_time = randomf(2.5, 5)
		gull.last_distance = nil
		gull.phase = "watch"
	end,
	think = function(gull, agent, definition, dt)
		local human = gull.target

		if not human:IsValid() or not is_alive(human) then return end

		local h = position_of(human)
		local unease, distance, stared = unease_of(gull, agent, human)
		local closing = gull.last_distance and gull.last_distance - distance > dt * 0.3
		gull.last_distance = distance
		gull.Attention = human

		if gull.phase == "leave" then
			if gull.activity_time > gull.leave_time then
				start(gull, agent, "settle")
				return 0, 0, 0
			end

			gull:SetPose("stand")
			return fly_toward(gull, agent, definition, agent.x - h.x, agent.z - h.z, randomf(3, 6), 6)
		end

		gull.stare_time = stared and gull.stare_time + dt or max(gull.stare_time - dt * 2, 0)

		if gull.used_to ~= human then gull.used_to, gull.ease = human, 0 end

		if closing or stared then
			gull.ease = max(gull.ease - dt * 0.3, 0)
		else
			gull.ease = min(gull.ease + dt / (15 + 25 * (1 - gull:GetTraits().boldness)), 1.2)
		end

		gull.calm_time = unease < 0.15 and gull.calm_time + dt or 0

		if gull.calm_time > 3 and gull.activity_time > gull.min_time then
			gull.next_wary = perception.Time + randomf(4, 10)
			return
		end

		-- comes on regardless, or will not look away: the loud alarm, and off
		local scare = definition.ScareDistance
		local boldness = gull:GetTraits().boldness

		if (closing and distance < scare * 0.6) or gull.stare_time > 6 + boldness * 8 then
			gull:Say("alarm")
			gull.phase = "leave"
			gull.leave_time = gull.activity_time + randomf(2.5, 5)
			agent.flying = true
			return 0, 0, 0
		end

		gull:Face(h.x, h.z)
		gull:SetPose("alert")
		gull.call_timer = gull.call_timer - dt

		if unease > 0.25 and gull.call_timer <= 0 then
			gull:Say("warn")
			gull.call_timer = math.lerp(math.min(unease, 1), randomf(4, 6), randomf(1.4, 2.2))
		end

		-- edges back from someone still closing in, and hurries out of the way of one nearly on it
		if closing and distance < scare * 1.6 and agent.on_ground and not gull.on_water then
			local dx, dz = agent.x - h.x, agent.z - h.z
			local length = max(sqrt(dx * dx + dz * dz), 0.001)
			local speed = distance < scare and RUN_SPEED or WALK_SPEED * 0.7
			return accel_to(
				agent,
				dx / length * speed,
				0,
				dz / length * speed,
				WALK_GAIN,
				definition.WalkDamping
			)
		end

		return 0, 0, 0
	end,
}

------------------------------------------------------------------------------------------------------------------------
-- what it does next when nothing presses: each choice scored by need, with some whim
local function choose(gull, agent)
	local hunger = agent.Hunger
	local traits = gull:GetTraits()
	local adult = is_adult(gull)
	local juvenile = is_juvenile(gull)
	local best, best_score, best_args = "loaf", 0.3 * randomf(0.7, 1.3), {}

	local function consider(name, score, ...)
		score = score * randomf(0.7, 1.3)

		if score > best_score then best, best_score, best_args = name, score, {...} end
	end

	if gull.Carried:IsValid() then return "carry_off", {} end

	local water = gull.waters[1]

	if water and gull.thirst > 0.2 then
		consider("drink", gull.thirst ^ 1.5 * 1.8, water)
	end

	-- a chick stays about home, begs from its parents and sleeps a lot
	if gull.flightless then
		best, best_args = "loaf", {randomf(5, 15), GESTURES_CHICK}
		consider("toddle", 0.3 * (0.5 + traits.curiosity))
		local need = hunger + gull.thirst

		for _, parent in ipairs{gull.mother, gull.father} do
			if parent and parent:IsValid() and need > 0.3 then
				local p = parent.transform:GetPosition()

				if flat_distance(p.x, p.z, agent.x, agent.z) < 25 then
					consider("beg", need * 1.2, parent.seagull_real)
				end
			end
		end

		return best, best_args
	end

	local nest = gull.nest

	if nest and nest:IsValid() then
		local n = nest.seagull_nest

		if n.Progress < 1 then
			consider("build_nest", 0.7)
		else
			local sitter = n.sitter
			local sitting = sitter and
				sitter:IsValid() and
				sitter.activity == "incubate" and
				sitter.phase == "sit"

			if not sitting then
				if n.Eggs > 0 then
					consider("incubate", 1.1)
				elseif not traits.male and n.Eggs < gull.clutch then
					consider("incubate", 0.55)
				end
			elseif sitter ~= gull and sitter.phase_time > 60 then
				consider("incubate", 0.5)
			end
		end
	elseif
		adult and
		not traits.male and
		gull.mate and
		gull.mate:IsValid() and
		gull.breeding > 0.45
	then
		consider("build_nest", 0.4 + 0.3 * gull.breeding)
	end

	-- a parent goes to stay by a chick that is off the nest
	for _, chick in ipairs(gull.chicks) do
		local c = chick:GetPosition()
		local away = chick.fell

		if not away then
			local home = nest and nest:IsValid() and nest.transform:GetPosition() or chick.home
			away = flat_distance(c.x, c.z, home.x, home.z) > 3
		end

		if away then consider("tend", traits.male and 0.4 or 1, chick) end
	end

	local food = gull.food

	if food and food:IsValid() and hunger > 0.25 then
		local guardian = gull.guardian

		if guardian and guardian:IsValid() then
			if gull.thief and hunger > 0.35 then
				consider("snatch", hunger * traits.boldness * 1.8, food, guardian)
			end

			consider("watch", hunger * 0.7, food, guardian)
		else
			consider("eat", hunger * 1.3, food)
		end
	end

	if hunger > 0.3 then
		local carrier = kin_carrying_food(gull, agent, 12)

		if carrier and (gull.thief or gull.dominance > carrier.dominance * 1.2) then
			consider("steal", hunger * (gull.thief and 1.3 or 0.6), carrier)
		end
	end

	if juvenile and hunger > 0.2 then
		local adult_kin, nearest = nil, math.huge

		for _, other in ipairs(gull.kin) do
			if is_adult(other) then
				local p = other:GetPosition()
				local d = flat_distance(p.x, p.z, agent.x, agent.z) * (
						other.Owner == gull.parent and
						0.3 or
						1
					)

				if d < nearest and d < 12 then adult_kin, nearest = other, d end
			end
		end

		if adult_kin then consider("beg", hunger * 1.2, adult_kin) end
	end

	if adult then
		local mate = gull.mate

		if mate and mate:IsValid() then
			if not traits.male and gull.breeding > 0.55 then
				local m = position_of(mate)

				if flat_distance(m.x, m.z, agent.x, agent.z) < 20 then
					consider("court", gull.breeding * 1.1)
				end
			end
		elseif gull.breeding > 0.35 then
			for _, other in ipairs(gull.kin) do
				if
					is_adult(other) and
					other:GetTraits().male ~= traits.male and
					not other.mate and
					(
						not gull.rejected[other] or
						perception.Time - gull.rejected[other] > 120
					)
				then
					consider("pair", gull.breeding * 0.7, other)

					break
				end
			end
		end
	end

	if gull.energy < 0.5 then consider("rest", (1 - gull.energy) ^ 1.5 * 1.4) end

	if gull.upkeep > 0.4 then consider("preen", gull.upkeep * 0.9) end

	local c = brain.Conditions
	local water = gull.waters[1]

	if water and not gull.in_water and gull.wet < 0.5 then
		if random() < 0.4 then water = gull.waters[random(#gull.waters)] end

		consider(
			"bathe",
			0.12 + gull.upkeep * 0.4 + gull.heat * 0.5 + (c.Temperature > 20 and 0.08 or 0),
			water
		)
	end

	if c.SunY > 0.15 and gull.heat < HOT then
		consider("sunbathe", gull.wet * 0.9 + (c.Temperature < 20 and 0.25 or 0))
	end

	if not gull.in_water and agent.y - agent.radius - gull.ground_y < 0.3 then
		local damp = max(c.Wetness, min(c.Rain / 3, 1))
		consider("paddle", 0.1 + hunger * 0.8 * (0.3 + damp))
	end

	consider("wander", 0.25 * (0.5 + traits.curiosity))
	consider("soar", 0.18 * gull.energy * (juvenile and 1.3 or 1))

	if not gull.perched and #gull.perches > 0 then consider("settle", 0.35) end

	if not juvenile and gull.call_cooldown <= 0 and not agent.flying then
		consider("long_call", (adult and traits.male) and 0.35 or 0.22)
	end

	if juvenile and gull.toy and gull.toy:IsValid() then
		consider("play", 0.15 + 0.2 * traits.curiosity, gull.toy)
	end

	return best, best_args
end

-- what others do to it, noticed between activities
local function react(gull, agent)
	local priority = gull.priority
	local now = perception.Time
	local traits = gull:GetTraits()

	-- a chick hides when its parents call the alarm or go for someone, or when someone comes close
	if gull.flightless then
		if priority >= 3 then return end

		for _, other in ipairs(gull.kin) do
			if other.activity == "defend" or (other.call_kind == "alarm" and other:IsCalling()) then
				start(gull, agent, "hide")
				return
			end
		end

		local human, distance = nearest_human(gull, agent.x, agent.y, agent.z)

		if human and distance < 3.5 then start(gull, agent, "hide") end

		return
	end

	-- uneasy about someone near or staring, or hearing a neighbour's warning about them
	if priority < 1 and not agent.flying and now > gull.next_wary then
		gull.next_wary = now + 0.5
		local worst, worst_unease = nil, 0.3

		for _, human in ipairs(gull.humans) do
			local unease = unease_of(gull, agent, human)

			if unease > worst_unease then worst, worst_unease = human, unease end
		end

		if worst then
			start(gull, agent, "wary", worst)
			return
		end

		for _, other in ipairs(gull.kin) do
			if other.activity == "wary" and other.call_kind == "warn" and other:IsCalling() then
				local o = other:GetPosition()

				if flat_distance(o.x, o.z, agent.x, agent.z) < 8 and other.target:IsValid() then
					start(gull, agent, "wary", other.target, true)
					return
				end
			end
		end
	end

	-- a resting mother keeps an eye on her chicks and goes to one that is off the nest
	if priority < 1 and not traits.male and gull.chicks[1] and now > gull.next_tend then
		gull.next_tend = now + randomf(3, 6)
		local nest = gull.nest
		local home = nest and nest:IsValid() and nest.transform:GetPosition()

		for _, chick in ipairs(gull.chicks) do
			local c = chick:GetPosition()

			if chick.fell or (home and flat_distance(c.x, c.z, home.x, home.z) > 3) then
				start(gull, agent, "tend", chick)
				return
			end
		end
	end

	-- a parent goes for people near its nest or chicks: the mother readily, the father when it is bold
	if priority < 4 and has_brood(gull) and (not traits.male or traits.boldness > 0.35) then
		local range = defend_range(gull)

		for _, human in ipairs(gull.humans) do
			local h = position_of(human)
			local gx, gz, distance = guarded_spot(gull, h.x, h.z)

			if gx and distance < range then
				start(gull, agent, "defend", human)
				return
			end
		end
	end

	if gull.pushed_by then
		local pusher = gull.pushed_by
		gull.pushed_by = nil

		if pusher:IsValid() and priority < 2 then
			start(gull, agent, "retreat", pusher, randomf(1, 2.5))
			return
		end
	end

	for _, other in ipairs(gull.kin) do
		local o = other:GetPosition()
		local distance = flat_distance(o.x, o.z, agent.x, agent.z)

		if
			other.activity == "beg" and
			other.target == gull and
			(
				other.phase == "begging" or
				other.phase == "calling"
			)
			and
			gull.activity ~= "answer_young" and
			priority < 3
		then
			start(gull, agent, "answer_young", other)
			return
		end

		if
			other.activity == "court" and
			other.target == gull and
			other.phase == "solicit" and
			priority < 3 and
			not agent.flying
		then
			start(gull, agent, "answer_mate", other)
			return
		end

		if
			other.activity == "pair" and
			other.target == gull and
			priority < 2 and
			not gull.mate and
			is_adult(gull) and
			other:GetTraits().male ~= traits.male
		then
			if gull.breeding > 0.2 then
				start(gull, agent, "pair", other)
			else
				start(gull, agent, "threat", other)
			end

			return
		end

		if
			other.long_call_at and
			other.long_call_at > (
				gull.heard[other] or
				-1
			)
			and
			now - other.long_call_at < 1
		then
			gull.heard[other] = other.long_call_at

			if
				priority < 2 and
				not is_juvenile(gull)
				and
				distance < 25 and
				random() < (
					is_adult(gull) and
					0.4 or
					0.15
				)
			then
				start(gull, agent, "long_call")
				return
			end
		end

		if
			traits.male and
			is_adult(gull) and
			gull.perched and
			priority < 2 and
			distance < 1.2 and
			other:GetTraits().male and
			is_adult(other) and
			other.Owner ~= gull.mate and
			other.dominance < gull.dominance * 1.1
		then
			start(gull, agent, "threat", other)
			return
		end

		-- personal space: the lesser bird gives way
		if
			priority < 1 and
			distance < 0.35 * traits.size and
			other.dominance > gull.dominance and
			not agent.flying
		then
			start(gull, agent, "retreat", other, randomf(0.5, 1))
			return
		end
	end

	if
		priority < 2 and
		gull.food_visible and
		agent.Hunger > 0.5 and
		gull.activity ~= "watch"
	then
		local name, args = choose(gull, agent)

		if ACTIVITIES[name].priority >= 1 then
			start(gull, agent, name, unpack(args))
			return
		end
	end

	if gull.robbed_by and priority < 3 then
		local thief = gull.robbed_by
		gull.robbed_by = nil

		if thief:IsValid() and random() < 0.5 then
			start(gull, agent, "steal", thief)
			return
		end
	end
end

------------------------------------------------------------------------------------------------------------------------
function brain.Init(gull, agent)
	local traits = gull:GetTraits()
	local position = gull:GetPosition()
	gull.brain_ready = true
	gull.kin, gull.humans, gull.bodies = {}, {}, {}
	gull.perches = {}
	gull.chicks = {}
	gull.thirst = randomf(0, 0.4)
	gull.clutch = random(2, 3)
	gull.next_lay = 0
	gull.next_tend = 0
	gull.next_wary = 0
	gull.ease = 0
	gull.waters = {}
	gull.heat = 0
	gull.wet = 0
	gull.in_water = false
	gull.on_water = false
	gull.heard = setmetatable({}, {__mode = "k"})
	gull.rejected = setmetatable({}, {__mode = "k"})
	gull.energy = randomf(0.4, 1)
	gull.upkeep = randomf(0, 0.6)
	gull.breeding = is_adult(gull) and randomf(0.2, 0.8) or 0
	gull.call_cooldown = randomf(3, 40)
	gull.thief = traits.boldness > 0.6
	gull.dominance = traits.size * (
			traits.male and
			1.1 or
			1
		) * (
			is_adult(gull) and
			1 or
			is_juvenile(gull) and
			0.6 or
			0.8
		) * (
			0.8 + 0.4 * traits.boldness
		) * (
			traits.age > 15 and
			1.1 or
			1
		)
	gull.home = position:Copy()
	gull.cruise_height = randomf(3, 7)
	gull.food_scan = randomf(0, FOOD_SCAN)
	gull.perch_scan = randomf(0, PERCH_SCAN)
	gull.feel_time = 0
	gull.veer, gull.climb, gull.slow, gull.push_x, gull.push_z = 0, 0, 1, 0, 0
	gull.veer_side, gull.veer_until = 0, 0
	gull.ceiling, gull.under_until = false, 0
	gull.stuck, gull.progress_time, gull.escape_until, gull.escape_heading = 0, 0, 0, 0
	gull.blocked = {}
	gull.hover_time = 0
	gull.walk_check = 0
	gull.think_dt = 0.1
	gull.avoid_x, gull.avoid_y, gull.avoid_z = 0, 0, 0
	local ground = physics.RayCast(position, DOWN, 50, agent.Owner, nil, PERCH_TRACE)
	gull.ground_y = ground and ground.position.y or position.y - 1
	local definition = agent:GetDefinition()
	-- bold birds let people come closer before they mind them
	agent.definition = setmetatable({ScareDistance = math.lerp(traits.boldness, 4, 1.2)}, {__index = definition})
	agent.flying = false

	-- a chick belongs to the nearest nest, or else to the nearest adult female
	if traits.chick then
		gull.flightless = true
		gull.clumsy = 0.35 - 0.2 * traits.age / body.ChickAge
		local best, nearest = nil, 30

		for _, nest in ipairs(Nest.Instances) do
			local distance = nest:GetPosition():Distance(position)

			if nest.Mother:IsValid() and distance < nearest then
				best, nearest = nest, distance
			end
		end

		local mother

		if best then
			mother = best.Mother
			gull.home = best:GetPosition():Copy()
		else
			nearest = 20
			local items, count = perception.Gather(position.x, position.z, 20)

			for k = 1, count, 4 do
				local other = items[k].seagull_real

				if
					other and
					other.brain_ready and
					is_adult(other) and
					not other:GetTraits().male
				then
					local distance = other:GetPosition():Distance(position)

					if distance < nearest then mother, nearest = other.Owner, distance end
				end
			end
		end

		gull.mother, gull.parent = mother, mother
		gull.father = mother and mother.seagull_real.mate
	elseif is_juvenile(gull) then
		local best, nearest = nil, 15
		local items, count = perception.Gather(position.x, position.z, 15)

		for k = 1, count, 4 do
			local other = items[k].seagull_real

			if other and other ~= gull and other.brain_ready and is_adult(other) then
				local distance = other:GetPosition():Distance(position)

				if distance < nearest then best, nearest = other.Owner, distance end
			end
		end

		if random() < 0.7 then gull.parent = best end
	end

	start(gull, agent, "loaf", randomf(1, 4))
end

function brain.OnHurt(gull, info)
	gull.daring = false
	gull.upkeep = min(gull.upkeep + 0.2, 1)
end

-- the senses and feelings of the shared npc brain come in, its own acceleration goes out
function brain.Behave(agent, definition, dt, ax, ay, az)
	local gull = agent.Owner.seagull_real

	if not gull or not gull.brain_ready then return ax, ay, az end

	local traits = gull:GetTraits()
	gull.think_dt = dt
	gull.activity_time = gull.activity_time + dt
	sense(gull, agent)
	scan_food(gull, agent)
	probe_perch(gull, agent)
	local flying = agent.flying
	gull.energy = math.clamp(
		gull.energy + dt * (
				(
					gull.Pose == "sleep" and
					1 / 25
				)
				or
				(
					(
						gull.Pose == "one_leg" or
						gull.Pose == "sit" or
						gull.Pose == "float" or
						gull.Pose == "sunbathe"
					)
					and
					1 / 40
				)
				or
				(
					flying and
					-1 / 300
				)
				or
				-1 / 200
			) * (
				traits.age > 15 and
				1.3 or
				1
			),
		0,
		1
	)
	gull.upkeep = math.clamp(gull.upkeep + dt * (gull.Pose == "preen" and -1 / 12 or 1 / 150), 0, 1)

	if is_adult(gull) then gull.breeding = min(gull.breeding + dt / 400, 1) end

	gull.thirst = min(gull.thirst + dt / 600 * (1 + gull.heat * 2 + (flying and 0.5 or 0)), 1)

	if brain.Conditions.Rain > 0.5 then
		gull.thirst = max(gull.thirst - dt / 120, 0)
	end

	-- a chick that has come down from where it lived lives where it landed now
	if gull.flightless and agent.on_ground and agent.y - agent.radius < gull.home.y - 1 then
		gull.fell = true
		gull.home = Vec3(agent.x, agent.y - agent.radius, agent.z)
	end

	-- in water when it is above its feet, afloat when there is nothing under them to stand on
	local c = read_conditions()
	local level = npc_motor.GetWaterLevel(agent)
	gull.in_water = level ~= nil and level > agent.y - agent.radius - 0.02
	gull.on_water = gull.in_water and not agent.on_ground
	local heat = math.clamp((c.Temperature - 24) / 10, 0, 1) + (
			c.Temperature > 18 and
			max(c.SunY, 0) * 0.3 or
			0
		) + (
			flying and
			0.1 or
			0
		)

	if gull.in_water then heat = 0 end

	gull.heat = gull.heat + (heat - gull.heat) * min(dt / (gull.in_water and 5 or 30), 1)

	if gull.in_water and gull.Pose == "bathe" then
		gull.wet = 1
	elseif c.Rain > 0.5 then
		gull.wet = max(gull.wet, min(c.Rain / 5, 1))
	else
		gull.wet = max(
			gull.wet - dt / 240 * (
					1 + max(c.SunY, 0) + gull.heat + (
						gull.Pose == "sunbathe" and
						2 or
						0
					)
				),
			0
		)
	end

	gull.call_cooldown = gull.call_cooldown - dt

	if gull.food_visible then
		agent:SetHunger(min(agent.Hunger + dt * 0.003, agent.HungerCap))
	end

	-- a bird that dares to snatch keeps its nerve, and so does not look scared to the flock around it
	if gull.daring then agent:SetFear(min(agent.Fear, 0.3)) end

	local mood = agent.Mood

	if mood == "afraid" and gull.activity ~= "flee" and not gull.daring then
		start(gull, agent, "flee")
	elseif
		mood == "angry" and
		gull.activity ~= "mob" and
		agent:GetValidGrudge() and
		gull.priority < 4
	then
		start(gull, agent, "mob")
	else
		react(gull, agent)
	end

	local activity = ACTIVITIES[gull.activity]
	local rx, ry, rz = activity.think(gull, agent, definition, dt)

	-- could not get where it was going: somewhere else, unless it is fleeing or fighting
	if gull.give_up then
		gull.give_up = nil
		gull.goal_x = nil

		if gull.priority < 3 then
			start(gull, agent, "settle")
			rx, ry, rz = ACTIVITIES[gull.activity].think(gull, agent, definition, dt)
		end
	end

	if not rx then
		gull.daring = false
		local name, args = choose(gull, agent)
		start(gull, agent, name, unpack(args))
		rx, ry, rz = ACTIVITIES[gull.activity].think(gull, agent, definition, dt)
		rx, ry, rz = rx or 0, ry or 0, rz or 0
	end

	-- out of the air when it has nothing to fly for
	if (agent.flying and gull.priority == 0 and gull.activity == "loaf") or gull.flightless then
		agent.flying = false
	end

	return rx, ry, rz
end

-- every frame on the authority: what it carries stays in its bill
function brain.Update(gull, dt)
	local carried = gull.Carried

	if not carried:IsValid() then return end

	local rigid_body = carried.rigid_body

	if not rigid_body or not rigid_body:IsValid() then
		gull.Carried = NULL
		return
	end

	rigid_body:SetPosition(gull:GetBillTip())
	rigid_body:SetVelocity(gull:GetVelocity())
end

return brain
