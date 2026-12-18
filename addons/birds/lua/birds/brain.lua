local physics = import("goluwa/physics.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local perception = import("lua/npc_perception.lua")
local spatial = import("goluwa/entities/spatial.lua")
local npc_motor = import("lua/npc_motor.lua")
local Entity = import("goluwa/entities/entity.lua")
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
local WALK_GAIN = 6
local FLY_GAIN = 3
local PECK_INTERVAL = 0.7
local PECK_HUNGER = 0.04
local GULP_HUNGER = 0.35
local PERCH_TRACE = {IgnoreRigidBodies = false}
local DOWN = Vec3(0, -1, 0)
local WATER_MEMORY = 4
local FLOAT_DEPTH = 0.12
local HOT = 0.45

local function model_name(entity)
	local name = (entity.Name or ""):lower()
	local rigid_body = entity.rigid_body

	if rigid_body then
		name = name .. " " .. rigid_body:GetShapeModelPath():lower()
	end

	return name
end

local function name_has(name, words)
	for _, word in ipairs(words) do
		if name:find(word, 1, true) then return true end
	end

	return false
end

-- a shell, nut or egg the species cannot open with its bill, so it drops it from a height onto something hard
function brain.IsHard(species, entity)
	local cache = species.hard_cache
	local cached = cache[entity]

	if cached ~= nil then return cached end

	local hard = name_has(model_name(entity), species.Diet.Hard)
	cache[entity] = hard
	return hard
end

-- still needs breaking open before it can be eaten
local function is_closed(species, entity)
	return brain.IsHard(species, entity) and
		not entity.bird_cracked and
		(
			entity.bird_drops or
			0
		) < species.MaxDrops
end

-- a species' own rule for what is food, which settles it either way for what it knows (a caught fish is food, a
-- hook is not, living or not, whatever their names say) and leaves the rest to the words in their names
local function accepted(species, entity)
	local accepts = species.Diet.Accepts

	if accepts then return accepts(entity) end
end

-- a rigid body the species eats, going by its own rule or else by the words in its model's name
function brain.IsFood(species, entity)
	local cache = species.food_cache
	local cached = cache[entity]

	if cached ~= nil then return cached end

	local food = accepted(species, entity)

	if food == nil then food = name_has(model_name(entity), species.Diet.Food) end

	food = food and not entity.bird and not entity.character_movement
	cache[entity] = food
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

local function is_adult(bird)
	return bird:GetTraits().age >= 3.5
end

local function is_juvenile(bird)
	return bird:GetTraits().age < 1
end

------------------------------------------------------------------------------------------------------------------------
-- movement: desired velocities turned into the acceleration the wings motor follows
local function accel_to(agent, vx, vy, vz, gain, damping)
	return (vx - agent.vx) * gain + agent.vx * damping,
	(vy - agent.vy) * gain + agent.vy * damping,
	(vz - agent.vz) * gain + agent.vz * damping
end

local function hold(bird, agent, definition)
	if agent.flying then
		return accel_to(agent, 0, 0, 0, FLY_GAIN, definition.FlyDamping)
	end

	return 0, 0, 0
end

-- the species of the bird tracing, for the filters, which are called with only the entity
local tracing

-- what it can walk into: not other birds, people or its food, which move or get out of the way
local function solid_filter(entity)
	return not entity.bird and
		not entity.character_movement and
		not brain.IsFood(tracing, entity)
end

local function feel(agent, x, y, z, dx, dy, dz, length)
	tracing = agent.Owner.bird.species
	local hit = physics.RayCast(Vec3(x, y, z), Vec3(dx, dy, dz), length, agent.Owner, solid_filter, PERCH_TRACE)
	return hit and hit.distance or length, hit
end

local function wrap_angle(angle)
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

-- flies toward a velocity, drifting a little when cruising; the wings motor turns it in arcs and round what is
-- ahead. reach is how far off the spot it is making for is: it slows so its turning circle fits the spot, and the
-- motor does not shy from what the spot is on
local function fly_steer(bird, agent, definition, vx, vy, vz, precise, reach)
	local now = perception.Time
	local speed = sqrt(vx * vx + vz * vz)
	local want = math.atan2(vx, vz)

	if not precise and speed > 3 then
		local seed = bird:GetTraits().seed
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

	return accel_to(
		agent,
		math.sin(want) * speed,
		vy,
		math.cos(want) * speed,
		FLY_GAIN,
		definition.FlyDamping
	)
end

-- makes progress toward a fixed spot or is stuck: after a few tries it backs off and climbs, and in the end
-- gives the spot up for good
local function watch_progress(bird, agent, tx, ty, tz, distance)
	local now = perception.Time

	if
		bird.goal_x and
		flat_distance(bird.goal_x, bird.goal_z, tx, tz) < 0.5 and
		math.abs(bird.goal_y - ty) < 0.5
	then
		if now > bird.progress_time then
			-- slow and getting nowhere: held by something, not just circling in
			if
				bird.goal_distance - distance < 0.4 and
				sqrt(agent.vx * agent.vx + agent.vz * agent.vz) < 2
			then
				bird.stuck = bird.stuck + 1
				bird.escape_until = now + 1.2
				bird.escape_heading = math.atan2(agent.x - tx, agent.z - tz) + randomf(-0.8, 0.8)

				if bird.stuck >= 3 then
					local blocked = bird.blocked
					table.insert(blocked, 1, {x = tx, y = ty, z = tz})
					blocked[9] = nil
					bird.give_up = true
				end
			else
				bird.stuck = 0
			end

			bird.goal_distance, bird.progress_time = distance, now + 2
		end
	else
		bird.goal_x, bird.goal_y, bird.goal_z = tx, ty, tz
		bird.goal_distance, bird.progress_time = distance, now + 2
		bird.stuck = 0
	end
end

local function is_blocked(bird, x, y, z)
	for _, spot in ipairs(bird.blocked) do
		if flat_distance(spot.x, spot.z, x, z) < 1 and math.abs(spot.y - y) < 1 then
			return true
		end
	end

	return false
end

-- goes to a spot on a surface: walks when it is near and level, flies otherwise, and lands on it unless
-- options.land is false. returns the acceleration and whether it is there
local function go_to(bird, agent, definition, tx, ty, tz, options)
	local radius = agent.radius
	local dx, dz = tx - agent.x, tz - agent.z
	local dh = sqrt(dx * dx + dz * dz)
	local feet = agent.y - radius
	local dy = ty - feet
	local arrive = options and options.radius or 0.15

	if not agent.flying and not bird.flightless then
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
		if agent.on_ground and perception.Time > bird.walk_check then
			bird.walk_check = perception.Time + 0.3
			local blocked = feel(agent, agent.x, agent.y - radius * 0.3, agent.z, ux, 0, uz, radius + 0.25) < radius + 0.25
			bird.walk_blocked = blocked and min(dh, 5) > radius + 0.25

			if bird.walk_blocked and not bird.flightless then agent.flying = true end
		end

		if bird.walk_blocked and bird.flightless then return 0, 0, 0, false end

		local speed = min(
			(options and options.run) and bird.species.RunSpeed or bird.species.WalkSpeed,
			dh * 2 + 0.1
		)
		local ax, ay, az = accel_to(agent, ux * speed, 0, uz * speed, WALK_GAIN, definition.WalkDamping)
		return ax, ay, az, false
	end

	local land = not (options and options.land == false)
	local hover = ty + radius + (land and 0.3 or 0.05)
	local vy, speed

	if dh > 5 then
		-- a short hop goes up and over in a low arc, a long flight at its cruising height
		local arc = math.min(bird.cruise_height, 1 + dh * 0.35)
		local cruise = max(
			ty + radius + 1.5,
			bird.ground_y + arc,
			min(agent.y - 0.5, bird.ground_y + bird.cruise_height)
		)
		vy = math.clamp((cruise - agent.y) * 1.2, -2, 3)
		speed = min(bird.species.CruiseSpeed, dh * 0.8 + 1.5)
	else
		vy = math.clamp((hover - agent.y) * 1.8, -2.5, 2.5)
		speed = min(bird.species.CruiseSpeed, dh * 1.4 + (land and 0 or 3))
		-- a spot above it is reached by climbing first and coming in over it, not by flying at its underside
		local below = ty + radius - agent.y

		if below > -0.1 then speed = speed * math.clamp(0.6 - below, 0.15, 1) end
	end

	local vx, vz = 0, 0

	if dh > 0.01 then vx, vz = dx / dh * speed, dz / dh * speed end

	local distance = sqrt(dh * dh + dy * dy)
	watch_progress(bird, agent, tx, ty, tz, distance)
	local ax, ay, az

	if perception.Time < bird.escape_until then
		-- stuck: away and up for a moment before trying again
		ax, ay, az = fly_steer(
			bird,
			agent,
			definition,
			math.sin(bird.escape_heading) * 3,
			2.5,
			math.cos(bird.escape_heading) * 3,
			true,
			3
		)
	else
		ax, ay, az = fly_steer(bird, agent, definition, vx, vy, vz, dh < 4, distance - radius - 0.1)
	end

	-- hovering over the spot a while without settling onto it: comes down anyway
	if land and dh < 0.5 and math.abs(dy) < 1 then
		bird.hover_time = bird.hover_time + bird.think_dt
	else
		bird.hover_time = 0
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
			bird.hover_time > 3
		)
	then
		agent.flying = false
		bird.hover_time = 0
		return ax * 0.3, 0, az * 0.3, false
	end

	return ax, ay, az, not land and dh < arrive and math.abs(dy) < 0.6
end

-- flies along with no spot to land on: in a direction, at a height over the ground. reach, when given, is how far
-- off a point it is making for, to slow and turn in onto it
local function fly_toward(bird, agent, definition, dx, dz, height, speed, reach)
	if bird.flightless then
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		return accel_to(
			agent,
			dx / length * bird.species.WalkSpeed,
			0,
			dz / length * bird.species.WalkSpeed,
			WALK_GAIN,
			definition.WalkDamping
		)
	end

	agent.flying = true
	local length = sqrt(dx * dx + dz * dz)

	if length > 0.001 then dx, dz = dx / length * speed, dz / length * speed end

	local vy = math.clamp((bird.ground_y + height - agent.y) * 1.2, -2, 3)
	return fly_steer(bird, agent, definition, dx, vy, dz, reach ~= nil, reach)
end

------------------------------------------------------------------------------------------------------------------------
-- senses of its own: kin and people around, food and perches
local function sense(bird, agent)
	local kin, humans, chicks = bird.kin, bird.humans, bird.chicks
	list.clear(kin)
	list.clear(humans)
	list.clear(chicks)
	local items, count = perception.Gather(agent.x, agent.z, SENSE_RANGE)
	local owner = agent.Owner

	for i = 1, count, 4 do
		local entity = items[i]

		if entity ~= owner and is_alive(entity) then
			local other = entity.bird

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

local function nearest_human(bird, x, y, z)
	local best, best_distance = nil, math.huge

	for _, human in ipairs(bird.humans) do
		local position = position_of(human)
		local distance = sqrt(distance2(position.x, position.y + 0.9, position.z, x, y, z))

		if distance < best_distance then best, best_distance = human, distance end
	end

	return best, best_distance
end

-- deeper than a bird dipping its head from the surface reaches
local function under_water(position)
	local level = npc_motor.GetWaterLevelAt(position.x, position.y, position.z)
	return level ~= nil and position.y < level - 0.5
end

local function scan_food(bird, agent)
	local now = perception.Time

	if now < bird.food_scan then return end

	bird.food_scan = now + FOOD_SCAN * randomf(0.8, 1.2)
	local best, best_score, guardian
	local toy, toy_distance = nil, math.huge
	bird.food_visible = false
	local bodies, count = spatial.Gather("rigid_body", agent.x, agent.z, FOOD_RANGE)
	local range2 = FOOD_RANGE * FOOD_RANGE

	for i = 1, count, 4 do
		local rigid_body = bodies[i]
		local entity = rigid_body.Owner

		if
			distance2(bodies[i + 1], bodies[i + 2], bodies[i + 3], agent.x, agent.y, agent.z) <= range2 and
			rigid_body:IsDynamic() and
			not entity.bird and
			(
				not entity.health or
				accepted(bird.species, entity) == true
			)
			and
			not (
				entity.bird_carrier and
				entity.bird_carrier:IsValid() and
				entity.bird_carrier ~= bird
			)
		then
			local position = rigid_body:GetPosition()
			local distance = sqrt(distance2(position.x, position.y, position.z, agent.x, agent.y, agent.z))

			if
				brain.IsFood(bird.species, entity) and
				rigid_body:GetMass() <= bird.species.MaxFoodMass and
				not under_water(position)
			then
				bird.food_visible = true
				local human, human_distance = nearest_human(bird, position.x, position.y, position.z)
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

	bird.food = best
	bird.guardian = guardian
	bird.toy = toy
end

-- a surface high up is a perch, better with a drop next to it to look out over
local function perch_filter(entity)
	return not entity.bird and
		not entity.character_movement and
		not brain.IsFood(tracing, entity)
end

-- a puddle to stand and bathe in, or water deep enough to sit on
local function remember_water(bird, x, y, z, depth)
	local waters = bird.waters

	for _, water in ipairs(waters) do
		if flat_distance(water.x, water.z, x, z) < 1.5 then return end
	end

	local home = bird.home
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

-- the probe's rays: the drop onto the spot, headroom over it, the four ways round it, and steps along an edge
local DROP, HEADROOM, ROUND, ALONG = 1, 2, 3, 7
-- steps out from the spot toward an edge, from a little behind it to past the lip
local STEP, STEPS_BACK, STEPS_OUT = 0.04, 3, 9
-- perch probes need no answer at once: birds and what they carry are skipped by the physics state, the rest by a
-- filter of the species, which runs when the answer comes
local PERCH_LATER = {IgnoreRigidBodies = false, GroupMask = bit.bnot(usercmd.HELD_COLLISION_GROUP)}
local perch_filters = setmetatable({}, {__mode = "k"})

local function perch_filter_of(species)
	local filter = perch_filters[species]

	if not filter then
		filter = function(entity)
			return not entity.character_movement and not brain.IsFood(species, entity)
		end
		perch_filters[species] = filter
	end

	return filter
end

local function probe_ray(bird, agent, index, x, y, z, dx, dy, dz, length)
	local probe = bird.perch_probe
	local rays = probe.rays
	local query = rays[index]

	if not query then
		query = {}
		rays[index] = query
	end

	physics.QueueRayCast(
		query,
		Vec3(x, y, z),
		Vec3(dx, dy, dz),
		length,
		agent.Owner,
		probe.filter,
		PERCH_LATER
	)
	probe.waiting[#probe.waiting + 1] = query
end

local function probe_answered(probe)
	for i = 1, #probe.waiting do
		if not probe.waiting[i].done then return false end
	end

	table.clear(probe.waiting)
	return true
end

local function add_perch(bird, p, height, edge_x, edge_z)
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
	local perches = bird.perches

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

-- looks for somewhere to perch round its home, a spot at a time, over a few thinks: drops a ray onto a random spot,
-- then looks for headroom over it and an edge round it, then for the lip of the edge. Each step's rays ride one
-- physics job and are read once answered
local function probe_perch(bird, agent)
	local probe = bird.perch_probe

	if not probe then
		probe = {rays = {}, waiting = {}, filter = perch_filter_of(bird.species)}
		bird.perch_probe = probe
	end

	local rays = probe.rays

	if not probe.stage then
		local now = perception.Time

		if now < bird.perch_scan then return end

		bird.perch_scan = now + PERCH_SCAN * randomf(0.8, 1.2)
		local angle = randomf(0, 2 * math.pi)
		local distance = randomf(2, 25)
		local home = bird.home
		probe.angle = angle
		probe.x, probe.z = home.x + math.sin(angle) * distance, home.z + math.cos(angle) * distance
		probe_ray(
			bird,
			agent,
			DROP,
			probe.x,
			max(agent.y, bird.ground_y) + 15,
			probe.z,
			0,
			-1,
			0,
			40
		)
		probe.stage = "drop"
	end

	if not probe_answered(probe) then return end

	if probe.stage == "drop" then
		probe.stage = nil
		local hit = rays[DROP].result
		local cx, cz = probe.x, probe.z
		local level = npc_motor.GetWaterLevelAt(cx, hit and hit.position.y or bird.ground_y, cz)

		if level and (not hit or level > hit.position.y + 0.01) then
			remember_water(bird, cx, level, cz, hit and level - hit.position.y or 10)
			return
		end

		if not hit or hit.normal.y < 0.85 then return end

		local p = hit.position

		if is_blocked(bird, p.x, p.y, p.z) then return end

		probe.p = p:Copy()
		-- room to stand and to come down onto it: nothing overhead
		probe_ray(bird, agent, HEADROOM, p.x, p.y + 0.05, p.z, 0, 1, 0, 1.5)

		for i = 0, 3 do
			local a = i * math.pi / 2 + probe.angle
			probe_ray(
				bird,
				agent,
				ROUND + i,
				p.x + math.sin(a) * 0.35,
				p.y + 0.2,
				p.z + math.cos(a) * 0.35,
				0,
				-1,
				0,
				1.2
			)
		end

		probe.stage = "look"
		return
	end

	local p = probe.p

	if probe.stage == "look" then
		probe.stage = nil

		if rays[HEADROOM].result then return end

		if p.y < bird.ground_y then bird.ground_y = p.y end

		for i = 0, 3 do
			local found = rays[ROUND + i].result

			if not found or found.position.y < p.y - 0.8 then
				local a = i * math.pi / 2 + probe.angle
				probe.edge_x, probe.edge_z = math.sin(a), math.cos(a)

				-- on an edge it stands with its toes at the lip and its body over the surface: finds the lip in steps
				-- toward it and stands a little back from it
				for step = -STEPS_BACK, STEPS_OUT do
					local out = step * STEP
					probe_ray(
						bird,
						agent,
						ALONG + STEPS_BACK + step,
						p.x + probe.edge_x * out,
						p.y + 0.2,
						p.z + probe.edge_z * out,
						0,
						-1,
						0,
						1.2
					)
				end

				probe.stage = "edge"
				return
			end
		end

		add_perch(bird, p, p.y - bird.ground_y)
		return
	end

	probe.stage = nil
	-- the last step out still on the surface
	local inside = 0

	for step = 1, STEPS_OUT do
		local found = rays[ALONG + STEPS_BACK + step].result

		if not found or found.position.y <= p.y - 0.1 then break end

		inside = step
	end

	-- three steps back from the lip, which must be level with the spot
	local back = rays[ALONG + STEPS_BACK + inside - 3].result

	if not back or math.abs(back.position.y - p.y) > 0.05 then return end

	add_perch(bird, back.position, p.y - bird.ground_y, probe.edge_x, probe.edge_z)
end

-- somewhere on the ground below a point, to come down on when there is no perch in mind
local function ground_spot(bird, agent, x, z)
	local hit = physics.RayCast(
		Vec3(x, max(agent.y, bird.ground_y) + 2, z),
		DOWN,
		60,
		agent.Owner,
		nil,
		PERCH_TRACE
	)
	local y = hit and hit.position.y or bird.ground_y
	return {x = x, y = y, z = z, yaw = randomf(-math.pi, math.pi), score = 0}
end

local function perch_taken(bird, perch)
	for _, other in ipairs(bird.kin) do
		local position = other:GetPosition()

		if
			flat_distance(position.x, position.z, perch.x, perch.z) < 0.45 and
			math.abs(position.y - perch.y) < 0.6 and
			other.dominance >= bird.dominance
		then
			return true
		end

		local target = other.perch

		if
			target and
			target ~= perch and
			flat_distance(target.x, target.z, perch.x, perch.z) < 0.45 and
			other.dominance >= bird.dominance
		then
			return true
		end
	end

	return false
end

local function choose_perch(bird)
	local nest = bird.nest

	-- a nesting bird keeps near its nest
	if nest and nest:IsValid() then
		local p = nest.transform:GetPosition()

		for _, perch in ipairs(bird.perches) do
			if
				flat_distance(perch.x, perch.z, p.x, p.z) < 8 and
				flat_distance(perch.x, perch.z, p.x, p.z) > 0.5 and
				not perch_taken(bird, perch)
				and
				not is_blocked(bird, perch.x, perch.y, perch.z)
			then
				return perch
			end
		end
	end

	for _, perch in ipairs(bird.perches) do
		if
			not perch_taken(bird, perch) and
			not is_blocked(bird, perch.x, perch.y, perch.z)
			and
			random() < 0.8
		then
			return perch
		end
	end
end

local function kin_carrying_food(bird, agent, range)
	for _, other in ipairs(bird.kin) do
		local carried = other.Carried

		if carried:IsValid() and brain.IsFood(bird.species, carried) then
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
function brain.Grab(bird, entity)
	brain.Drop(bird)
	local rigid_body = entity.rigid_body

	if not rigid_body then return end

	-- what being taken does to it, such as coming off a hook
	local grab = bird.species.OnGrab

	if grab then grab(bird, entity) end

	entity.bird_carrier = bird
	bird.carry_mask = rigid_body:GetCollisionMask()
	bird.carry_group = rigid_body:GetCollisionGroup()
	bird.carry_gravity = rigid_body:GetGravityScale()
	rigid_body:SetCollisionMask(0)
	-- held, so rays looking for ground or walls pass it
	rigid_body:SetCollisionGroup(usercmd.HELD_COLLISION_GROUP)
	rigid_body:SetGravityScale(0)
	bird.Carried = entity
end

function brain.Drop(bird)
	local entity = bird.Carried

	if not entity:IsValid() then
		bird.Carried = NULL
		return
	end

	local rigid_body = entity.rigid_body

	if rigid_body and rigid_body:IsValid() then
		rigid_body:SetCollisionMask(bird.carry_mask or -1)
		rigid_body:SetCollisionGroup(bird.carry_group or 1)
		rigid_body:SetGravityScale(bird.carry_gravity or 1)
		rigid_body:SetVelocity(bird:GetVelocity())
	end

	entity.bird_carrier = nil
	bird.Carried = NULL
end

local function finish_food(bird, entity, amount)
	local agent = bird.Owner.ai_controller
	bird.thirst = min(bird.thirst + 0.1, 1)
	agent:SetHunger(max(agent.Hunger - amount, 0))

	if bird.Carried == entity then
		bird.Carried = NULL
		entity.bird_carrier = nil
	end

	entity:Remove()
end

-- each bite takes some of a big item, until nothing is left
local function bite(bird, entity)
	local rigid_body = entity.rigid_body

	if not entity.bird_bites then
		entity.bird_bites = math.clamp(math.ceil(rigid_body:GetMass() * 25), 2, 60)
	end

	entity.bird_bites = entity.bird_bites - 1
	bird.thirst = min(bird.thirst + 0.01, 1)
	local agent = bird.Owner.ai_controller
	agent:SetHunger(max(agent.Hunger - PECK_HUNGER, 0))

	if entity.bird_bites <= 0 then entity:Remove() end
end

------------------------------------------------------------------------------------------------------------------------
-- activities: start(bird, agent, ...) once, think(bird, agent, definition, dt) each tenth of a second returning the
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

local function start(bird, agent, name, ...)
	local activity = ACTIVITIES[name]
	local nest = bird.nest

	if nest and nest:IsValid() and nest.bird_nest.sitter == bird then
		nest.bird_nest.sitter = nil
	end

	bird.activity = name
	bird.activity_time = 0
	bird.priority = activity.priority
	bird.phase = nil
	bird.target = nil
	bird.Attention = NULL
	bird.perched = false

	if activity.start then activity.start(bird, agent, ...) end
end

-- staying put: idle gestures by what it needs, facing out from where it stands
ACTIVITIES.loaf = {
	priority = 0,
	start = function(bird, agent, duration, gestures)
		bird.until_time = duration or randomf(8, 25)
		bird.gestures = gestures
		bird.gesture_time = 0
	end,
	think = function(bird, agent, definition, dt)
		if bird.activity_time > bird.until_time then return end

		if not agent.on_ground and not agent.flying then return 0, 0, 0 end

		if agent.flying then return end

		bird.gesture_time = bird.gesture_time - dt

		if bird.gesture_time <= 0 then
			local list
			local sunny = read_conditions().SunY > 0.15

			if bird.gestures then
				list = bird.gestures
			elseif bird.on_water then
				list = GESTURES_WATER
			elseif bird.heat > HOT then
				list = GESTURES_HOT
			elseif sunny and bird.wet > 0.3 then
				list = GESTURES_SUN
			elseif bird.energy < 0.35 then
				list = GESTURES_REST
			elseif bird.upkeep > 0.6 then
				list = GESTURES_UPKEEP
			else
				list = GESTURES_IDLE
			end

			local gesture = list[random(#list)]

			if gesture == "sleep" and bird.energy > 0.25 then gesture = "one_leg" end

			if gesture == "sunbathe" and not sunny then gesture = "preen" end

			if bird.on_water then gesture = ON_WATER[gesture] or gesture end

			bird:SetPose(bird.Carried:IsValid() and "carry" or gesture)
			bird.gesture_time = (gesture == "shake" or gesture == "yawn") and 1.2 or randomf(2.5, 7)
		end

		local c = brain.Conditions
		local sun_yaw = math.atan2(-c.SunX, -c.SunZ)

		-- a hot bird faces the sun to show it the least of itself, a sunbathing one turns its back to it
		if bird.Pose == "pant" and c.SunY > 0 then
			bird.Yaw = sun_yaw
		elseif bird.Pose == "sunbathe" then
			bird.Yaw = sun_yaw + math.pi
		elseif bird.perch_yaw then
			bird.Yaw = bird.perch_yaw
		end

		return 0, 0, 0
	end,
}
-- goes to a perch (or stays where it is) and loafs there
ACTIVITIES.settle = {
	priority = 0,
	start = function(bird, agent, perch, duration, gestures)
		if perch == false then
			bird.perch = nil
		else
			bird.perch = perch or choose_perch(bird)
		end

		bird.until_time = duration or randomf(10, 30)
		bird.gestures = gestures
		bird.travel_time = 0
	end,
	think = function(bird, agent, definition, dt)
		local perch = bird.perch

		if not perch then
			if agent.flying then
				bird.perch = ground_spot(bird, agent, agent.x + agent.vx * 1.5, agent.z + agent.vz * 1.5)
				return 0, 0, 0
			end

			start(bird, agent, "loaf", bird.until_time, bird.gestures)
			return 0, 0, 0
		end

		bird.travel_time = bird.travel_time + dt

		if bird.travel_time > 25 then
			bird.perch = nil
			return
		end

		if perch_taken(bird, perch) then
			bird.perch = choose_perch(bird)
			return 0, 0, 0
		end

		local ax, ay, az, arrived = go_to(bird, agent, definition, perch.x, perch.y, perch.z, {walk = 3})
		bird:SetPose("stand")

		if arrived and not agent.flying then
			local gestures, duration = bird.gestures, bird.until_time
			start(bird, agent, "loaf", duration, gestures)
			bird.perched = true
			bird.perch = perch
			bird.perch_yaw = perch.yaw
		end

		return ax, ay, az
	end,
}
ACTIVITIES.rest = {
	priority = 0,
	start = function(bird, agent)
		local water = bird.waters[random(max(#bird.waters, 1))]

		if water and water.depth > FLOAT_DEPTH and random() < 0.35 then
			start(bird, agent, "settle", water, randomf(20, 50), GESTURES_WATER)
			return
		end

		start(bird, agent, "settle", nil, randomf(20, 50), GESTURES_REST)
	end,
}
-- lies down with its back to the sun and the wings let down, to dry and warm up
ACTIVITIES.sunbathe = {
	priority = 0,
	start = function(bird, agent)
		start(
			bird,
			agent,
			"settle",
			agent.flying and choose_perch(bird) or false,
			randomf(15, 40),
			GESTURES_SUN
		)
	end,
}
-- goes to water, dips and splashes in it, then shakes and preens somewhere dry
ACTIVITIES.bathe = {
	priority = 0,
	start = function(bird, agent, water)
		bird.spot = water
		bird.phase = "travel"
		bird.until_time = randomf(6, 14)
	end,
	think = function(bird, agent, definition, dt)
		local water = bird.spot

		if bird.phase == "travel" then
			if bird.activity_time > 30 then return end

			local ax, ay, az, arrived = go_to(bird, agent, definition, water.x, water.y, water.z, {walk = 4, radius = 0.3})
			bird:SetPose("stand")

			if bird.in_water and not agent.flying then
				bird.phase, bird.phase_time = "bathe", 0
			end

			return ax, ay, az
		end

		bird.phase_time = bird.phase_time + dt
		bird:SetPose("bathe")
		bird.wet = 1

		if bird.phase_time > bird.until_time then
			bird.upkeep = min(bird.upkeep + 0.4, 1)
			local gestures = read_conditions().SunY > 0.15 and
				random() < 0.5 and
				GESTURES_SUN or
				GESTURES_UPKEEP
			start(bird, agent, "settle", nil, randomf(15, 30), gestures)
			bird.gesture_time = 0
			bird:SetPose("shake")
			return 0, 0, 0
		end

		return 0, 0, 0
	end,
}
-- treads the ground on the spot to bring worms up, and pecks at what comes
ACTIVITIES.paddle = {
	priority = 0,
	start = function(bird, agent)
		local angle = randomf(0, 2 * math.pi)
		local distance = randomf(0.5, 3)
		bird.spot = ground_spot(
			bird,
			agent,
			agent.x + math.sin(angle) * distance,
			agent.z + math.cos(angle) * distance
		)
		bird.until_time = randomf(8, 20)
		bird.find_timer = randomf(1.5, 3)
		bird.swallow_time = 0
	end,
	think = function(bird, agent, definition, dt)
		if bird.activity_time > bird.until_time or agent.flying then return end

		local spot = bird.spot
		local ax, ay, az, arrived = go_to(bird, agent, definition, spot.x, spot.y, spot.z, {walk = 4})

		if not arrived then
			bird:SetPose("stand")
			return ax, ay, az
		end

		bird.swallow_time = bird.swallow_time - dt

		if bird.swallow_time > 0 then
			bird:SetPose("gulp")
			return 0, 0, 0
		end

		bird:SetPose("paddle")
		bird.find_timer = bird.find_timer - dt

		if bird.find_timer <= 0 then
			bird.find_timer = randomf(1.5, 3)
			local c = brain.Conditions
			local damp = max(c.Wetness, min(c.Rain / 3, 1))

			if random() < 0.12 + 0.45 * damp then
				agent:SetHunger(max(agent.Hunger - 0.05, 0))
				bird.swallow_time = 0.7
			end
		end

		return 0, 0, 0
	end,
}
-- carries a shell up and lets it fall onto something hard, then goes down to see whether it broke
ACTIVITIES.drop_shell = {
	priority = 3,
	start = function(bird, agent)
		local perch = random() < 0.5 and choose_perch(bird)
		bird.spot = perch or
			ground_spot(bird, agent, agent.x + randomf(-3, 3), agent.z + randomf(-3, 3))
		-- the young have not learnt how high is high enough
		bird.drop_height = is_juvenile(bird) and randomf(1, 7) or randomf(4, 8)
		bird.phase = "climb"
		bird.phase_time = 0
	end,
	think = function(bird, agent, definition, dt)
		bird.phase_time = bird.phase_time + dt

		if bird.phase == "climb" then
			local food = bird.Carried

			if not food:IsValid() then return end

			local spot = bird.spot
			local release = spot.y + bird.drop_height
			local dx, dz = spot.x - agent.x, spot.z - agent.z
			local distance = sqrt(dx * dx + dz * dz)
			bird:SetPose("carry")
			local ax, ay, az = fly_toward(
				bird,
				agent,
				definition,
				dx,
				dz,
				release - bird.ground_y,
				min(4, distance * 1.5),
				distance
			)
			-- hangs almost still over the spot before letting go, so the shell falls straight
			local still = agent.vx * agent.vx + agent.vz * agent.vz < 1.2

			if (agent.y > release - 0.4 and distance < 1.5 and still) or bird.phase_time > 20 then
				brain.Drop(bird)
				food.bird_drop_y = food.transform:GetPosition().y
				food.bird_drops = (food.bird_drops or 0) + 1
				bird.target = food
				bird.phase, bird.phase_time = "follow", 0
			end

			return ax, ay, az
		end

		local food = bird.target

		if not food:IsValid() or food.bird_carrier or bird.phase_time > 10 then
			return
		end

		local rigid_body = food.rigid_body
		local p = rigid_body:GetPosition()
		bird.Attention = food
		bird:SetPose("stand")

		if bird.phase_time > 0.5 and rigid_body:GetVelocity():GetLength() < 0.3 then
			local fall = food.bird_drop_y - p.y

			if
				fall > bird.species.CrackHeight and
				random() < min((fall - bird.species.CrackHeight * 0.6) / 4, 0.9)
			then
				food.bird_cracked = true
				food.bird_bites = 3
			end

			start(bird, agent, "eat", food)
			return 0, 0, 0
		end

		return go_to(bird, agent, definition, p.x, p.y, p.z, {land = false, radius = 0.5})
	end,
}
ACTIVITIES.preen = {
	priority = 0,
	start = function(bird, agent)
		start(
			bird,
			agent,
			"settle",
			agent.flying and choose_perch(bird) or false,
			randomf(10, 20),
			GESTURES_UPKEEP
		)
	end,
}
-- walks about the ground pecking at things
ACTIVITIES.wander = {
	priority = 0,
	start = function(bird, agent)
		bird.until_time = randomf(6, 15)
		bird.spot = nil
	end,
	think = function(bird, agent, definition, dt)
		if bird.activity_time > bird.until_time or agent.flying then return end

		if not bird.spot then
			local angle = randomf(0, 2 * math.pi)
			local distance = bird.perched and randomf(0.2, 0.5) or randomf(0.8, 3)
			local x, z = agent.x + math.sin(angle) * distance, agent.z + math.cos(angle) * distance
			local hit = physics.RayCast(Vec3(x, agent.y + 0.3, z), DOWN, 1, agent.Owner, nil, PERCH_TRACE)

			if not hit or math.abs(hit.position.y - (agent.y - agent.radius)) > 0.12 then
				return 0, 0, 0
			end

			bird.spot = hit.position
			bird.peck_time = randomf(0.5, 2.5)
		end

		local spot = bird.spot
		local ax, ay, az, arrived = go_to(bird, agent, definition, spot.x, spot.y, spot.z, {walk = 4})

		if arrived then
			bird:SetPose("peck")
			bird.peck_time = bird.peck_time - dt

			if bird.peck_time <= 0 then bird.spot = nil end
		else
			bird:SetPose("stand")
		end

		return ax, ay, az
	end,
}
-- circles about over its home for a while
ACTIVITIES.soar = {
	priority = 1,
	start = function(bird, agent)
		bird.until_time = randomf(10, 30)
		bird.orbit = randomf(0, 2 * math.pi)
		bird.orbit_radius = randomf(6, 16)
		bird.orbit_height = randomf(5, 12)
		bird.orbit_direction = random() < 0.5 and 1 or -1
	end,
	think = function(bird, agent, definition, dt)
		if bird.activity_time > bird.until_time then
			start(bird, agent, "settle")
			return 0, 0, 0
		end

		bird.orbit = bird.orbit + dt * bird.orbit_direction * 5 / bird.orbit_radius
		local home = bird.home
		local tx = home.x + math.sin(bird.orbit) * bird.orbit_radius
		local tz = home.z + math.cos(bird.orbit) * bird.orbit_radius
		bird:SetPose("stand")
		return fly_toward(bird, agent, definition, tx - agent.x, tz - agent.z, bird.orbit_height, 6)
	end,
}
-- throws the head back and laughs; others nearby may join in
ACTIVITIES.long_call = {
	priority = 2,
	start = function(bird, agent)
		bird.call_wait = randomf(0.1, 0.8)
	end,
	think = function(bird, agent, definition, dt)
		if agent.flying then return end

		if bird.call_wait > 0 then
			bird.call_wait = bird.call_wait - dt

			if bird.call_wait <= 0 then
				bird:SetPose("long_call")
				bird:Say("long_call")
				bird.long_call_at = perception.Time
				bird.call_cooldown = randomf(20, 90)
			end

			return 0, 0, 0
		end

		if not bird:IsCalling() then return end

		return 0, 0, 0
	end,
}
-- goes for food: carries off what it can lift, pecks at what it cannot
ACTIVITIES.eat = {
	priority = 3,
	start = function(bird, agent, food)
		bird.target = food
		bird.until_time = 40
	end,
	think = function(bird, agent, definition, dt)
		local food = bird.target

		if not food or not food:IsValid() or bird.activity_time > bird.until_time then
			return
		end

		local carrier = food.bird_carrier

		if carrier and carrier:IsValid() and carrier ~= bird then return end

		if bird.Carried == food then
			start(bird, agent, "carry_off")
			return 0, 0, 0
		end

		local rigid_body = food.rigid_body
		local p = rigid_body:GetPosition()
		local bounds = rigid_body:GetBroadphaseAABB()
		local half = max(bounds.max_x - bounds.min_x, bounds.max_z - bounds.min_z) * 0.5
		local size = bird:GetTraits().size
		bird.Attention = food
		local dx, dz = agent.x - p.x, agent.z - p.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		-- what floats is taken from the surface it floats at
		local floor = bounds.min_y
		local level = npc_motor.GetWaterLevelAt(p.x, p.y, p.z)

		if level and floor < level then floor = level end

		-- it stands beside the food with the bill over it, never walking into it
		local stand = half + 0.14 * size
		local within = length < stand + 0.12 * size and
			math.abs(floor - (agent.y - agent.radius)) < 0.25
		local ax, ay, az, arrived = go_to(
			bird,
			agent,
			definition,
			p.x + dx / length * stand,
			floor,
			p.z + dz / length * stand,
			{radius = 0.08, run = true, walk = 6}
		)

		if not (arrived or within and not agent.flying) then
			bird:SetPose("stand")
			return ax, ay, az
		end

		bird:Face(p.x, p.z)

		if rigid_body:GetMass() <= bird.species.CarryMass * bird:GetTraits().size then
			local opened = brain.IsHard(bird.species, food) and not is_closed(bird.species, food)
			brain.Grab(bird, food)

			-- a broken shell is picked clean where it fell
			if opened then
				start(bird, agent, "carry_off", true)
				return 0, 0, 0
			end

			bird:SetPose("carry")
			return 0, 0, 0
		end

		bird:SetPose("eat")
		bird.peck_timer = (bird.peck_timer or 0) - dt

		if bird.peck_timer <= 0 then
			bird.peck_timer = PECK_INTERVAL * randomf(0.8, 1.2)
			bite(bird, food)

			if agent.Hunger < 0.05 then return end
		end

		return 0, 0, 0
	end,
}
-- takes what it holds somewhere quiet and swallows it there, hurrying when others chase it
ACTIVITIES.carry_off = {
	priority = 3,
	start = function(bird, agent, here)
		bird.swallow = randomf(2, 5)

		if here then
			bird.phase, bird.phase_time = "swallow", 0
			return
		end

		if is_closed(bird.species, bird.Carried) then
			start(bird, agent, "drop_shell")
			return
		end

		local perch = choose_perch(bird)

		if not perch or random() < 0.3 then
			local angle = randomf(0, 2 * math.pi)
			local near, far = bird.species.CarryDistance[1], bird.species.CarryDistance[2]
			perch = {
				x = agent.x + math.sin(angle) * randomf(near, far),
				y = bird.ground_y,
				z = agent.z + math.cos(angle) * randomf(near, far),
				yaw = randomf(-math.pi, math.pi),
			}
		end

		bird.spot = perch
		bird.phase = "travel"
	end,
	think = function(bird, agent, definition, dt)
		local food = bird.Carried

		if not food:IsValid() then return end

		local chased = false

		for _, other in ipairs(bird.kin) do
			if other.activity == "steal" and other.target == bird then chased = true end
		end

		if bird.phase == "travel" then
			bird:SetPose("carry")
			local spot = bird.spot
			local ax, ay, az, arrived = go_to(bird, agent, definition, spot.x, spot.y, spot.z, {walk = 2})

			if (arrived and not agent.flying) or bird.activity_time > 20 then
				bird.phase = "swallow"
				bird.phase_time = 0
			end

			if chased and not agent.flying then
				bird.phase, bird.phase_time = "swallow", 0
			end

			return ax, ay, az
		end

		bird:SetPose("gulp")
		bird.phase_time = bird.phase_time + dt * (chased and 3 or 1)

		if bird.phase_time > bird.swallow then
			finish_food(bird, food, GULP_HUNGER)
			return
		end

		return hold(bird, agent, definition)
	end,
}
-- watches food someone guards from a few metres, edging closer
ACTIVITIES.watch = {
	priority = 1,
	start = function(bird, agent, food, guardian)
		bird.target = food
		bird.guardian_entity = guardian
		bird.until_time = randomf(10, 25)
		bird.keep = randomf(2.5, 5)
	end,
	think = function(bird, agent, definition, dt)
		local food, guardian = bird.target, bird.guardian_entity

		if
			not food:IsValid() or
			not guardian:IsValid()
			or
			bird.activity_time > bird.until_time
		then
			return
		end

		local p = food.transform:GetPosition()
		local g = position_of(guardian)

		if flat_distance(p.x, p.z, g.x, g.z) > GUARD_DISTANCE + 0.5 then
			start(bird, agent, "eat", food)
			return 0, 0, 0
		end

		bird.Attention = food
		bird.keep = max(bird.keep - dt * 0.05, agent.definition.ScareDistance + 0.3)
		local dx, dz = agent.x - p.x, agent.z - p.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		local ax, ay, az, arrived = go_to(
			bird,
			agent,
			definition,
			p.x + dx / length * bird.keep,
			bird.ground_y,
			p.z + dz / length * bird.keep,
			{radius = 0.5, walk = 8}
		)

		if arrived then
			bird:SetPose("watch")
			bird:Face(p.x, p.z)
		end

		return ax, ay, az
	end,
}
-- a bold bird comes in from where the guard is not looking, grabs the food and flies off with it
ACTIVITIES.snatch = {
	priority = 3,
	start = function(bird, agent, food, guardian)
		bird.target = food
		bird.guardian_entity = guardian
		bird.phase = "stalk"
		bird.phase_time = 0
		bird.daring = true
	end,
	think = function(bird, agent, definition, dt)
		local food, guardian = bird.target, bird.guardian_entity

		if not food:IsValid() or not guardian:IsValid() or bird.activity_time > 30 then
			return
		end

		if bird.Carried == food then
			bird.daring = false
			start(bird, agent, "carry_off")
			bird.spot = choose_perch(bird) or bird.spot
			return 0, 0, 0
		end

		local p = food.transform:GetPosition()
		local g = position_of(guardian)
		local watched, distance = gaze_on(guardian, agent.x, agent.y, agent.z)
		bird.phase_time = bird.phase_time + dt
		bird.Attention = guardian

		if bird.phase == "stalk" then
			-- circle to the side the guard turns its back on
			local forward = guardian.character_movement:GetCommand().view:GetForward()
			local tx, tz = g.x - forward.x * 3, g.z - forward.z * 3
			local ax, ay, az, arrived = go_to(bird, agent, definition, tx, bird.ground_y, tz, {radius = 0.8, walk = 6})
			bird:SetPose("stand")

			if watched < 0.8 and bird.phase_time > 1.5 and (arrived or distance < 4) then
				bird.phase = "dash"
				bird.phase_time = 0
			end

			return ax, ay, az
		end

		if watched > 0.9 and distance < 6 and bird.phase_time < 0.6 then
			bird.phase = "stalk"
			bird.phase_time = -randomf(1, 3)
			bird:SetPose("alert")
			return 0, 0, 0
		end

		bird:SetPose("carry")
		local ax, ay, az = go_to(bird, agent, definition, p.x, p.y, p.z, {land = false, fly = true, radius = 0.25})

		if
			sqrt(distance2(p.x, p.y, p.z, agent.x, agent.y, agent.z)) < 0.35 * bird:GetTraits().size + 0.2
		then
			brain.Grab(bird, food)
			bird:Say("alarm")
		end

		return ax, ay, az
	end,
}
-- chases a bird carrying food and tries to make it drop it
ACTIVITIES.steal = {
	priority = 3,
	start = function(bird, agent, victim)
		bird.target = victim
		bird.until_time = randomf(6, 12)
		bird.try_time = 0
	end,
	think = function(bird, agent, definition, dt)
		local victim = bird.target

		if not victim:IsValid() or bird.activity_time > bird.until_time then return end

		local food = victim.Carried

		if bird.Carried:IsValid() then
			start(bird, agent, "carry_off")
			return 0, 0, 0
		end

		if not food:IsValid() then
			if bird.loot and bird.loot:IsValid() and not bird.loot.bird_carrier then
				start(bird, agent, "eat", bird.loot)
				return 0, 0, 0
			end

			return
		end

		bird.loot = food
		local v = victim:GetPosition()
		bird.Attention = victim.Owner
		local victim_flying = victim.Owner.ai_controller.flying
		local ax, ay, az = go_to(
			bird,
			agent,
			definition,
			v.x,
			v.y - agent.radius,
			v.z,
			{land = false, fly = victim_flying, run = true, radius = 0.2, walk = 4}
		)
		bird:SetPose("threat")
		bird.try_time = bird.try_time - dt

		if
			bird.try_time <= 0 and
			sqrt(distance2(v.x, v.y, v.z, agent.x, agent.y, agent.z)) < 0.45
		then
			bird.try_time = 0.5
			bird:Say("attack")
			local odds = bird.dominance / (
					bird.dominance + victim.dominance
				) * (
					victim_flying and
					0.6 or
					0.9
				)

			if random() < odds then
				brain.Drop(victim)
				victim.robbed_by = bird
			end
		end

		return ax, ay, az
	end,
}
-- a young bird hunches in front of an adult, whines and pecks at its bill
ACTIVITIES.beg = {
	priority = 2,
	start = function(bird, agent, adult)
		bird.target = adult
		bird.until_time = bird.flightless and randomf(20, 35) or randomf(8, 16)
		bird.call_timer = 0
		bird.phase = "approach"
	end,
	think = function(bird, agent, definition, dt)
		local adult = bird.target

		if not adult:IsValid() or bird.activity_time > bird.until_time then return end

		if bird.rebuffed then
			bird.rebuffed = nil
			start(bird, agent, "retreat", adult, 1.5)
			return 0, 0, 0
		end

		if bird.fed_time and perception.Time < bird.fed_time then
			bird:SetPose("gulp")
			bird.phase = "gulping"
			return 0, 0, 0
		end

		if bird.phase == "gulping" and agent.Hunger < 0.2 then return end

		local a = adult:GetPosition()
		bird.Attention = adult.Owner
		local dx, dz = agent.x - a.x, agent.z - a.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)

		-- a chick that cannot reach its parent cries where it is, for the parent to come
		if bird.flightless and (math.abs(a.y - agent.y) > 0.6 or length > 4) then
			bird.phase = "calling"
			bird:Face(a.x, a.z)
			bird:SetPose(bird.activity_time % 3 < 2 and "beg" or "head_toss")
			bird.call_timer = bird.call_timer - dt

			if bird.call_timer <= 0 then
				bird.call_timer = randomf(0.8, 1.6)
				bird:Say("beg")
			end

			return 0, 0, 0
		end

		local ax, ay, az, arrived = go_to(
			bird,
			agent,
			definition,
			a.x + dx / length * 0.3,
			a.y - adult.Owner.ai_controller.radius,
			a.z + dz / length * 0.3,
			{radius = 0.12, walk = 8}
		)

		if not arrived then
			bird:SetPose("stand")
			return ax, ay, az
		end

		bird.phase = "begging"
		bird:Face(a.x, a.z)
		bird:SetPose(bird.activity_time % 4 < 2.5 and "beg" or "head_toss")
		bird.call_timer = bird.call_timer - dt

		if bird.call_timer <= 0 then
			bird.call_timer = randomf(1.5, 2.8)
			bird:Say("beg")
		end

		return 0, 0, 0
	end,
}
-- steps or flies away from something for a moment
ACTIVITIES.retreat = {
	priority = 2,
	start = function(bird, agent, from, distance)
		local p = from:GetPosition()
		local dx, dz = agent.x - p.x, agent.z - p.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		bird.spot = {
			x = agent.x + dx / length * distance,
			y = agent.y - agent.radius,
			z = agent.z + dz / length * distance,
		}
		bird.until_time = 4
	end,
	think = function(bird, agent, definition, dt)
		if bird.activity_time > bird.until_time then return end

		local spot = bird.spot
		local ax, ay, az, arrived = go_to(bird, agent, definition, spot.x, spot.y, spot.z, {run = true, radius = 0.2})
		bird:SetPose("stand")

		if arrived then return end

		return ax, ay, az
	end,
}
-- an adult answers a begging young bird: its own gets fed, others get pecked away
ACTIVITIES.answer_young = {
	priority = 2,
	start = function(bird, agent, young)
		bird.target = young
		local own = young.parent == bird.Owner or young.father == bird.Owner
		bird.feeds = own and (young.flightless or agent.Hunger < 0.6)
		bird.until_time = bird.feeds and 2.5 or 1.2
		bird.reached = false
	end,
	think = function(bird, agent, definition, dt)
		local young = bird.target

		if not young:IsValid() or young.activity ~= "beg" then return end

		local y = young:GetPosition()

		-- flies down or walks over to a chick crying somewhere it cannot come from
		if not bird.reached then
			local dx, dz = agent.x - y.x, agent.z - y.z
			local length = max(sqrt(dx * dx + dz * dz), 0.001)
			local ax, ay, az, arrived = go_to(
				bird,
				agent,
				definition,
				y.x + dx / length * 0.3,
				y.y - young.Owner.ai_controller.radius,
				y.z + dz / length * 0.3,
				{radius = 0.2, walk = 4}
			)

			if arrived and not agent.flying then
				bird.reached = true
				bird.activity_time = 0
			elseif bird.activity_time > 25 then
				return
			else
				bird:SetPose("stand")
				return ax, ay, az
			end
		end

		bird:Face(y.x, y.z)
		bird.Attention = young.Owner

		if bird.activity_time > bird.until_time then
			if bird.feeds then
				local their = young.Owner.ai_controller
				their:SetHunger(max(their.Hunger - GULP_HUNGER, 0))
				young.thirst = max(young.thirst - 0.4, 0)
				young.fed_time = perception.Time + 2
			else
				young.rebuffed = true
			end

			return
		end

		if bird.feeds then
			bird:SetPose("regurgitate")
		else
			bird:SetPose("threat")

			if bird.activity_time < 0.15 then bird:Say("attack") end
		end

		return 0, 0, 0
	end,
}
-- an unpaired adult approaches one of the other sex with mews and choking; when both do it they pair
ACTIVITIES.pair = {
	priority = 2,
	start = function(bird, agent, other)
		bird.target = other
		bird.until_time = randomf(10, 18)
		bird.phase = "approach"
	end,
	think = function(bird, agent, definition, dt)
		local other = bird.target

		if not other:IsValid() or bird.activity_time > bird.until_time or bird.mate then
			return
		end

		if other.mate and other.mate ~= bird.Owner then
			bird.rejected[other] = perception.Time
			return
		end

		local o = other:GetPosition()
		bird.Attention = other.Owner
		local dx, dz = agent.x - o.x, agent.z - o.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		local ax, ay, az, arrived = go_to(
			bird,
			agent,
			definition,
			o.x + dx / length * 0.5,
			o.y - other.Owner.ai_controller.radius,
			o.z + dz / length * 0.5,
			{radius = 0.2, walk = 8}
		)

		if not arrived then
			bird:SetPose("stand")
			return ax, ay, az
		end

		bird:Face(o.x, o.z)

		if bird.phase == "approach" then
			bird.phase = "display"
			bird.phase_time = 0
			bird:SetPose("mew")
			bird:Say("mew")
		end

		bird.phase_time = bird.phase_time + dt

		if bird.phase_time > 1.5 and bird.Pose == "mew" then
			bird:SetPose("choke")
			bird:Say("choke")
		end

		if
			other.activity == "pair" and
			other.target == bird and
			other.phase == "display" and
			bird.phase_time > 3
		then
			bird.mate = other.Owner
			other.mate = bird.Owner
			bird.breeding = bird.breeding * 0.8
			return
		end

		return 0, 0, 0
	end,
}
-- a paired female begs her mate for food with head tossing, the start of courtship
ACTIVITIES.court = {
	priority = 3,
	start = function(bird, agent)
		bird.target = bird.mate.bird
		bird.until_time = randomf(14, 22)
		bird.phase = "approach"
		bird.call_timer = 0
	end,
	think = function(bird, agent, definition, dt)
		local mate = bird.target

		if not mate or not mate:IsValid() or bird.activity_time > bird.until_time then
			return
		end

		local m = mate:GetPosition()
		bird.Attention = mate.Owner

		if mate.activity == "answer_mate" then
			if mate.phase == "feed" then
				bird:SetPose("gulp")
			elseif mate.phase == "mount" then
				bird:SetPose("mounted")
				bird.Yaw = mate.Yaw
			elseif mate.phase == "choke" then
				bird:SetPose("choke")
			end

			return 0, 0, 0
		elseif bird.phase == "answered" then
			return
		end

		local dx, dz = agent.x - m.x, agent.z - m.z
		local length = max(sqrt(dx * dx + dz * dz), 0.001)
		local ax, ay, az, arrived = go_to(
			bird,
			agent,
			definition,
			m.x + dx / length * 0.32,
			m.y - mate.Owner.ai_controller.radius,
			m.z + dz / length * 0.32,
			{radius = 0.12, walk = 10}
		)

		if not arrived then
			bird:SetPose("stand")
			return ax, ay, az
		end

		bird.phase = "solicit"
		bird:Face(m.x, m.z)
		bird:SetPose("head_toss")
		bird.call_timer = bird.call_timer - dt

		if bird.call_timer <= 0 then
			bird.call_timer = randomf(2, 3)
			bird:Say("beg")
		end

		return 0, 0, 0
	end,
}
-- the male answers: feeds her, mounts her calling, then both choke together
ACTIVITIES.answer_mate = {
	priority = 3,
	start = function(bird, agent, female)
		bird.target = female
		bird.phase = agent.Hunger < 0.7 and "feed" or "mount"
		bird.phase_time = 0
		female.phase = "answered"
	end,
	think = function(bird, agent, definition, dt)
		local female = bird.target

		if not female:IsValid() then return end

		local f = female:GetPosition()
		bird.phase_time = bird.phase_time + dt
		bird.Attention = female.Owner

		if bird.phase == "feed" then
			bird:Face(f.x, f.z)
			bird:SetPose("regurgitate")

			if bird.phase_time > 2.5 then
				local their = female.Owner.ai_controller
				their:SetHunger(max(their.Hunger - 0.2, 0))
				bird.phase, bird.phase_time = "mount", 0
			end

			return 0, 0, 0
		end

		if bird.phase == "mount" then
			if random() > bird.breeding + 0.3 and bird.phase_time < 0.15 then
				bird.phase, bird.phase_time = "choke", 0
				return 0, 0, 0
			end

			local top = f.y + female.Owner.ai_controller.radius + agent.radius * 0.7
			agent.flying = true
			bird:SetPose("mount")
			bird.Yaw = female.Yaw
			local ax, ay, az = accel_to(
				agent,
				(f.x - agent.x) * 4,
				(top - agent.y) * 5,
				(f.z - agent.z) * 4,
				FLY_GAIN * 2,
				definition.FlyDamping
			)

			if
				not bird.mounted and
				sqrt(distance2(f.x, top, f.z, agent.x, agent.y, agent.z)) < 0.08
			then
				bird.mounted = perception.Time
				bird:Say("copulation")
			end

			if bird.mounted and perception.Time - bird.mounted > 4 then
				bird.mounted = nil
				bird.phase, bird.phase_time = "dismount", 0
			end

			if bird.phase_time > 10 then bird.phase, bird.phase_time = "dismount", 0 end

			return ax, ay, az
		end

		if bird.phase == "dismount" then
			local ax, ay, az, arrived = go_to(
				bird,
				agent,
				definition,
				f.x + 0.4,
				f.y - female.Owner.ai_controller.radius,
				f.z,
				{radius = 0.15, walk = 1}
			)
			bird:SetPose("stand")

			if (arrived and not agent.flying) or bird.phase_time > 5 then
				bird.phase, bird.phase_time = "choke", 0
				bird.breeding = max(bird.breeding - 0.7, 0)
				female.breeding = max(female.breeding - 0.7, 0)
			end

			return ax, ay, az
		end

		bird:Face(f.x, f.z)
		bird:SetPose(bird.phase_time < 3 and "choke" or "mew")

		if bird.phase_time > 0.1 and bird.phase_time < 0.25 then bird:Say("choke") end

		if bird.phase_time > 3 and bird.phase_time < 3.15 then bird:Say("mew") end

		if bird.phase_time > 4.5 then return end

		return 0, 0, 0
	end,
}
-- a male keeps other males off its spot: upright threat, then a charge
ACTIVITIES.threat = {
	priority = 2,
	start = function(bird, agent, intruder)
		bird.target = intruder
		bird.phase = "display"
		bird.phase_time = 0
	end,
	think = function(bird, agent, definition, dt)
		local intruder = bird.target

		if not intruder:IsValid() or bird.activity_time > 10 then return end

		local i = intruder:GetPosition()
		local distance = flat_distance(i.x, i.z, agent.x, agent.z)
		bird.phase_time = bird.phase_time + dt
		bird.Attention = intruder.Owner

		if distance > 2 then return end

		if bird.phase == "display" then
			bird:Face(i.x, i.z)
			bird:SetPose(bird.phase_time % 3 < 1.5 and "threat" or "grass_pull")

			if bird.phase_time > 1 and bird.phase_time < 1.15 then bird:Say("choke") end

			if bird.phase_time > 3.5 then bird.phase, bird.phase_time = "charge", 0 end

			return 0, 0, 0
		end

		bird:SetPose("threat")

		if bird.phase_time < 0.15 then bird:Say("attack") end

		local ax, ay, az, arrived = go_to(
			bird,
			agent,
			definition,
			i.x,
			i.y - agent.radius,
			i.z,
			{run = true, radius = 0.25, walk = 3}
		)

		if arrived or distance < 0.3 then
			intruder.pushed_by = bird

			if bird.phase_time > 1 then return end
		end

		return ax, ay, az
	end,
}
-- frightened: takes off and gets away, circling until it calms down
ACTIVITIES.flee = {
	priority = 5,
	start = function(bird, agent)
		bird.calm_time = 0
	end,
	think = function(bird, agent, definition, dt)
		if bird.flightless then
			start(bird, agent, "hide")
			return 0, 0, 0
		end

		local fx, fz = agent.flee_ax or 0, agent.flee_az or 0

		if fx * fx + fz * fz < 0.01 then fx, fz = agent.vx, agent.vz end

		if agent.Fear < 0.65 and not agent.flying and agent.on_ground then
			-- a city bird does not take off for a slow walker, it walks away
			if agent.Fear < 0.2 then return end

			local length = max(sqrt(fx * fx + fz * fz), 0.001)
			bird:SetPose("alert")
			return accel_to(
				agent,
				fx / length * bird.species.RunSpeed,
				0,
				fz / length * bird.species.RunSpeed,
				WALK_GAIN,
				definition.WalkDamping
			)
		end

		if agent.Fear < 0.15 then
			bird.calm_time = bird.calm_time + dt

			if bird.calm_time > 3 then
				start(bird, agent, "settle")
				return 0, 0, 0
			end
		end

		bird:SetPose("stand")
		return fly_toward(bird, agent, definition, fx, fz, randomf(5, 9), 8)
	end,
}
-- angry: dives at whoever hurt it or its kin, again and again
ACTIVITIES.mob = {
	priority = 4,
	start = function(bird, agent)
		bird.phase = "climb"
		bird.phase_time = 0
	end,
	think = function(bird, agent, definition, dt)
		local grudge = agent:GetValidGrudge()

		if not grudge or agent.Mood ~= "angry" then return end

		local g = position_of(grudge)
		bird.phase_time = bird.phase_time + dt
		bird.Attention = grudge
		bird:SetPose("stand")

		if bird.phase == "climb" then
			local dx, dz = agent.x - g.x, agent.z - g.z
			local ax, ay, az = fly_toward(
				bird,
				agent,
				definition,
				dx + randomf(-1, 1),
				dz + randomf(-1, 1),
				g.y - bird.ground_y + 4,
				6
			)

			if agent.y > g.y + 3 and bird.phase_time > 1.5 then
				bird.phase, bird.phase_time = "dive", 0
				bird:Say("attack")
			end

			return ax, ay, az
		end

		agent.flying = true
		local dx, dy, dz = g.x - agent.x, g.y + 1.7 - agent.y, g.z - agent.z
		local length = max(sqrt(dx * dx + dy * dy + dz * dz), 0.001)

		if length < 0.6 or bird.phase_time > 4 then
			bird.phase, bird.phase_time = "climb", 0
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
	start = function(bird, agent, toy)
		bird.target = toy
		bird.phase = "fetch"
		bird.phase_time = 0
	end,
	think = function(bird, agent, definition, dt)
		local toy = bird.target

		if not toy:IsValid() or bird.activity_time > 25 then
			brain.Drop(bird)
			return
		end

		bird.phase_time = bird.phase_time + dt

		if bird.phase == "fetch" then
			if bird.Carried == toy then
				bird.phase, bird.phase_time = "lift", 0
				return 0, 0, 0
			end

			local p = toy.transform:GetPosition()
			local ax, ay, az, arrived = go_to(bird, agent, definition, p.x, p.y, p.z, {radius = 0.15, walk = 6})

			if arrived then brain.Grab(bird, toy) end

			return ax, ay, az
		end

		bird:SetPose("carry")
		local ax, ay, az = fly_toward(
			bird,
			agent,
			definition,
			math.sin(bird.phase_time),
			math.cos(bird.phase_time),
			5,
			3
		)

		if bird.phase_time > 4 then
			brain.Drop(bird)
			start(bird, agent, "settle")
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

local function has_brood(bird)
	local nest = bird.nest
	return (nest and nest:IsValid() and nest.bird_nest.Eggs > 0) or bird.chicks[1] ~= nil
end

local function defend_range(bird)
	local traits = bird:GetTraits()
	return (
			traits.male and
			bird.species.DefendRange.father or
			bird.species.DefendRange.mother
		) * (
			0.75 + 0.5 * traits.boldness
		)
end

-- whichever of its nest and its chicks a point is nearest to, and how near
local function guarded_spot(bird, x, z)
	local best_x, best_z, best
	local nest = bird.nest

	if nest and nest:IsValid() and nest.bird_nest.Eggs > 0 then
		local p = nest.transform:GetPosition()
		best_x, best_z, best = p.x, p.z, flat_distance(p.x, p.z, x, z)
	end

	for _, chick in ipairs(bird.chicks) do
		local c = chick:GetPosition()
		local distance = flat_distance(c.x, c.z, x, z)

		if not best or distance < best then best_x, best_z, best = c.x, c.z, distance end
	end

	return best_x, best_z, best
end

-- a high, flat spot away from other nests, or the ground where it is when there is none
local function nest_site(bird, agent)
	for _, perch in ipairs(bird.perches) do
		local site = perch

		-- back from the edge, on the flat behind it
		if perch.edge then
			local x, z = perch.x - perch.out_x * 0.7, perch.z - perch.out_z * 0.7
			tracing = bird.species
			local hit = physics.RayCast(Vec3(x, perch.y + 0.3, z), DOWN, 1, agent.Owner, perch_filter, PERCH_TRACE)
			site = hit and
				math.abs(hit.position.y - perch.y) < 0.1 and
				{x = x, y = perch.y, z = z} or
				nil
		end

		if site and perch.y - bird.ground_y > 1.2 and not perch_taken(bird, perch) then
			local free = true
			local nests, count = spatial.Gather("bird_nest", site.x, site.z, bird.species.NestSpacing)

			for i = 1, count, 4 do
				if math.abs(nests[i + 2] - site.y) < 1 then
					free = false

					break
				end
			end

			if free then return site end
		end
	end

	return ground_spot(bird, agent, bird.home.x, bird.home.z)
end

-- the pair heap up grass and twigs at the site: pulled from the ground, carried there and trodden into a cup
ACTIVITIES.build_nest = {
	priority = 2,
	start = function(bird, agent)
		bird.phase = "gather"
		bird.phase_time = 0
		bird.spot = nil
	end,
	think = function(bird, agent, definition, dt)
		local nest = bird.nest

		if not nest or not nest:IsValid() then
			local mate = bird.mate

			if bird:GetTraits().male or not mate or not mate:IsValid() then return end

			local site = nest_site(bird, agent)
			nest = Entity.New{
				Name = "nest",
				transform = {Position = Vec3(site.x, site.y, site.z)},
				bird_nest = {},
				network = SERVER and {} or nil,
			}
			nest.bird_nest:SetMother(bird.Owner)
			bird.nest = nest
			mate.bird.nest = nest
		end

		local n = nest.bird_nest

		if n.Progress >= 1 or bird.activity_time > 90 then return end

		bird.phase_time = bird.phase_time + dt
		local p = n:GetPosition()

		if bird.phase == "gather" then
			if not bird.spot then
				local angle = randomf(0, 2 * math.pi)
				local distance = randomf(3, 9)
				bird.spot = ground_spot(bird, agent, p.x + math.sin(angle) * distance, p.z + math.cos(angle) * distance)
			end

			local spot = bird.spot
			local ax, ay, az, arrived = go_to(bird, agent, definition, spot.x, spot.y, spot.z, {walk = 3})
			bird:SetPose("stand")

			if arrived and not agent.flying then bird.phase, bird.phase_time = "pull", 0 end

			if bird.phase_time > 25 then bird.spot, bird.phase_time = nil, 0 end

			return ax, ay, az
		end

		if bird.phase == "pull" then
			bird:SetPose("grass_pull")

			if bird.phase_time > 2.5 then bird.phase, bird.phase_time = "bring", 0 end

			return 0, 0, 0
		end

		if bird.phase == "bring" then
			local ax, ay, az, arrived = go_to(bird, agent, definition, p.x, p.y, p.z, {walk = 3, radius = 0.12})
			bird:SetPose("carry")

			if arrived and not agent.flying then bird.phase, bird.phase_time = "shape", 0 end

			if bird.phase_time > 30 then return end

			return ax, ay, az
		end

		bird:SetPose("build")

		if bird.phase_time > 4 then
			n:SetProgress(min(n.Progress + 0.2, 1))
			bird.phase, bird.phase_time, bird.spot = "gather", 0, nil
		end

		return 0, 0, 0
	end,
}
-- sits on the nest, laying while the clutch is not complete, until its mate comes to take over
ACTIVITIES.incubate = {
	priority = 2,
	start = function(bird, agent)
		bird.phase = "approach"
		bird.phase_time = 0
		bird.until_time = randomf(60, 150)
	end,
	think = function(bird, agent, definition, dt)
		local nest = bird.nest

		if not nest or not nest:IsValid() then return end

		local n = nest.bird_nest
		local p = n:GetPosition()
		bird.phase_time = bird.phase_time + dt

		if bird.phase == "approach" then
			local sitter = n.sitter

			if sitter and sitter ~= bird and sitter:IsValid() and sitter.phase == "sit" then
				-- waits beside the nest, calling to its mate, until it gets off
				local ax, ay, az, arrived = go_to(bird, agent, definition, p.x + 0.45, p.y, p.z, {walk = 3, radius = 0.15})

				if arrived and not agent.flying then
					bird:Face(p.x, p.z)
					bird:SetPose("choke")
					return 0, 0, 0
				end

				bird:SetPose("stand")

				if bird.phase_time > 30 then return end

				return ax, ay, az
			end

			local ax, ay, az, arrived = go_to(bird, agent, definition, p.x, p.y, p.z, {walk = 3, radius = 0.08})
			bird:SetPose("stand")

			if arrived and not agent.flying then
				bird.phase, bird.phase_time = "sit", 0
				n.sitter = bird
			end

			if bird.phase_time > 30 then return end

			return ax, ay, az
		end

		n.sitter = bird
		bird:SetPose("incubate")

		if
			not bird:GetTraits().male and
			n.Eggs < bird.clutch and
			perception.Time > bird.next_lay
		then
			n:SetEggs(n.Eggs + 1)
			bird.next_lay = perception.Time + randomf(40, 80)
		end

		local mate = bird.mate and bird.mate:IsValid() and bird.mate.bird

		if
			mate and
			mate.activity == "incubate" and
			mate.phase == "approach" and
			bird.phase_time > 15
		then
			local m = mate:GetPosition()

			if flat_distance(m.x, m.z, p.x, p.z) < 0.9 then return end
		end

		if bird.phase_time > bird.until_time then return end

		-- keeps on the cup
		local dx, dz = p.x - agent.x, p.z - agent.z
		return accel_to(agent, dx * 2, 0, dz * 2, WALK_GAIN, definition.WalkDamping)
	end,
}
-- a parent sees a person too near its nest or chicks: it circles calling the alarm, then swoops at the head from
-- behind, again and again, and strikes when the person is right by what it guards
ACTIVITIES.defend = {
	priority = 4,
	start = function(bird, agent, human)
		bird.target = human
		bird.phase = "alarm"
		bird.phase_time = 0
		bird.call_timer = 0
		bird.away_time = 0
		bird.orbit = randomf(0, 2 * math.pi)
		bird.daring = true
	end,
	think = function(bird, agent, definition, dt)
		local human = bird.target

		if not human:IsValid() or not is_alive(human) then return end

		local h = position_of(human)
		local gx, gz, distance = guarded_spot(bird, h.x, h.z)

		if not gx then return end

		local range = defend_range(bird)
		bird.daring = true
		bird.phase_time = bird.phase_time + dt
		bird.call_timer = bird.call_timer - dt
		bird.Attention = human
		bird:SetPose("stand")

		if distance > range + 3 then
			bird.away_time = bird.away_time + dt

			if bird.away_time > 5 then return end
		else
			bird.away_time = 0
		end

		local head = h.y + 1.75

		if bird.phase == "alarm" then
			if bird.call_timer <= 0 then
				bird.call_timer = randomf(1.2, 2.2)
				bird:Say("alarm")
			end

			bird.orbit = bird.orbit + dt * 0.9

			if distance < range * 0.65 and bird.phase_time > 2 then
				bird.phase, bird.phase_time = "climb", 0
			end

			local tx, tz = gx + math.sin(bird.orbit) * 3, gz + math.cos(bird.orbit) * 3
			return fly_toward(bird, agent, definition, tx - agent.x, tz - agent.z, head + 3 - bird.ground_y, 5)
		end

		if bird.phase == "climb" then
			-- gets behind the person, where it is not looked at, and above
			local forward = human.character_movement:GetCommand().view:GetForward()
			local length = max(sqrt(forward.x * forward.x + forward.z * forward.z), 0.001)
			local bx, bz = h.x - forward.x / length * 6, h.z - forward.z / length * 6
			local ax, ay, az = fly_toward(
				bird,
				agent,
				definition,
				bx - agent.x,
				bz - agent.z,
				head + 3.5 - bird.ground_y,
				7
			)

			if
				(
					flat_distance(agent.x, agent.z, bx, bz) < 2 and
					agent.y > head + 2
				)
				or
				bird.phase_time > 8
			then
				bird.phase, bird.phase_time = "dive", 0
				bird.struck = false
				bird:Say("attack")
			end

			if distance > range * 0.85 then bird.phase = "alarm" end

			return ax, ay, az
		end

		if bird.phase == "dive" then
			agent.flying = true
			local dx, dy, dz = h.x - agent.x, head + 0.45 - agent.y, h.z - agent.z
			local length = max(sqrt(dx * dx + dy * dy + dz * dz), 0.001)

			if length < 0.8 or bird.phase_time > 4 then
				if not bird.struck and distance < 2.5 and random() < 0.4 then
					agent:Strike(human, definition.Attack)
					bird.struck = true
				end

				bird.passes = (bird.passes or 0) + 1
				bird.pass_x, bird.pass_z = agent.vx, agent.vz
				bird.phase, bird.phase_time = "pass", 0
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
		if bird.phase_time > 1.6 then bird.phase, bird.phase_time = "climb", 0 end

		return fly_toward(bird, agent, definition, bird.pass_x, bird.pass_z, head + 3 - bird.ground_y, 8)
	end,
}
-- stays by a chick that is away from the nest, where it fell or wandered, watching over it
ACTIVITIES.tend = {
	priority = 1,
	start = function(bird, agent, chick)
		bird.target = chick
		bird.until_time = randomf(20, 45)
		bird.side = randomf(0, 2 * math.pi)
	end,
	think = function(bird, agent, definition, dt)
		local chick = bird.target

		if not chick:IsValid() or bird.activity_time > bird.until_time then return end

		local c = chick:GetPosition()
		local tx, tz = c.x + math.sin(bird.side) * 0.8, c.z + math.cos(bird.side) * 0.8
		local ax, ay, az, arrived = go_to(
			bird,
			agent,
			definition,
			tx,
			c.y - chick.Owner.ai_controller.radius,
			tz,
			{walk = 4, radius = 0.25}
		)
		bird.Attention = chick.Owner

		if arrived and not agent.flying then
			bird:Face(c.x, c.z)
			bird:SetPose(bird.activity_time % 9 < 6 and "alert" or "one_leg")
			return 0, 0, 0
		end

		bird:SetPose("stand")
		return ax, ay, az
	end,
}
-- goes to water and drinks: bill dipped, head raised to swallow
ACTIVITIES.drink = {
	priority = 1,
	start = function(bird, agent, water)
		bird.spot = water
		bird.phase = "travel"
	end,
	think = function(bird, agent, definition, dt)
		local water = bird.spot

		if bird.phase == "travel" then
			if bird.activity_time > 30 then return end

			local ax, ay, az, arrived = go_to(bird, agent, definition, water.x, water.y, water.z, {walk = 4, radius = 0.4})
			bird:SetPose("stand")

			if (bird.in_water or arrived) and not agent.flying then
				bird.phase, bird.phase_time = "drink", 0
			end

			return ax, ay, az
		end

		bird.phase_time = bird.phase_time + dt
		bird:SetPose("drink")
		bird.thirst = max(bird.thirst - dt * 0.12, 0)

		if bird.thirst <= 0.02 or bird.phase_time > 12 then return end

		return 0, 0, 0
	end,
}
-- a chick toddles about near home, pecking at things, and does not mind an edge as it should
ACTIVITIES.toddle = {
	priority = 0,
	start = function(bird, agent)
		bird.until_time = randomf(5, 12)
		bird.spot = nil
	end,
	think = function(bird, agent, definition, dt)
		if bird.activity_time > bird.until_time then return end

		local feet = agent.y - agent.radius

		if not bird.spot then
			local home = bird.home
			local cx, cz = agent.x, agent.z

			if flat_distance(cx, cz, home.x, home.z) > 2.5 then
				cx, cz = (cx + home.x) / 2, (cz + home.z) / 2
			end

			local angle = randomf(0, 2 * math.pi)
			local distance = randomf(0.3, 1.4)
			local x, z = cx + math.sin(angle) * distance, cz + math.cos(angle) * distance
			tracing = bird.species
			local hit = physics.RayCast(Vec3(x, feet + 0.3, z), DOWN, 30, agent.Owner, perch_filter, PERCH_TRACE)

			if not hit or (math.abs(hit.position.y - feet) > 0.12 and random() > bird.clumsy) then
				return 0, 0, 0
			end

			bird.spot = hit.position
			bird.peck_time = randomf(0.5, 2)
		end

		local spot = bird.spot
		local ax, ay, az, arrived = go_to(bird, agent, definition, spot.x, spot.y, spot.z, {radius = 0.08})

		if arrived then
			bird:SetPose("peck")
			bird.peck_time = bird.peck_time - dt

			if bird.peck_time <= 0 then bird.spot = nil end

			return 0, 0, 0
		end

		bird:SetPose("stand")
		return ax, ay, az
	end,
}
-- a chick presses itself flat and keeps still, and only runs when someone is right on it
ACTIVITIES.hide = {
	priority = 3,
	start = function(bird, agent)
		bird.until_time = randomf(8, 20)
	end,
	think = function(bird, agent, definition, dt)
		if bird.activity_time > bird.until_time then return end

		local human, distance = nearest_human(bird, agent.x, agent.y, agent.z)

		if human and distance < 1.3 then
			local h = position_of(human)
			local dx, dz = agent.x - h.x, agent.z - h.z
			local length = max(sqrt(dx * dx + dz * dz), 0.001)
			bird.activity_time = 0
			bird:SetPose("stand")
			return accel_to(
				agent,
				dx / length * bird.species.RunSpeed * 0.6,
				0,
				dz / length * bird.species.RunSpeed * 0.6,
				WALK_GAIN,
				definition.WalkDamping
			)
		end

		bird:SetPose("crouch")
		return 0, 0, 0
	end,
}

-- how uneasy a person makes it: being near, nearer than it likes, and being stared at
local function unease_of(bird, agent, human)
	local scare = agent.definition.ScareDistance
	local boldness = bird:GetTraits().boldness
	local gaze, distance = gaze_on(human, agent.x, agent.y, agent.z)
	local range = scare * (2.4 - boldness * 0.6)
	local unease = math.clamp((range - distance) / (range - scare), 0, 1)

	-- held in someone's eyes: a stare it feels from much further than a passer-by
	if gaze > 0.96 and distance < 9 - boldness * 4 then
		unease = unease + 0.35 + 0.35 * math.clamp((9 - distance) / 6, 0, 1)
	end

	-- someone who has stood about for a while without coming on or staring stops mattering much
	if bird.used_to == human then unease = unease - bird.ease end

	return unease, distance, gaze > 0.96
end

-- uneasy about a person who is close-ish or staring: stands tall facing them muttering soft warnings, steps back
-- when they keep coming, and gives the loud alarm and leaves when they come on or stare too long
ACTIVITIES.wary = {
	priority = 1,
	start = function(bird, agent, human, heard)
		bird.target = human
		bird.call_timer = heard and randomf(0.6, 2) or randomf(0, 0.4)
		bird.calm_time = 0
		bird.stare_time = 0
		bird.min_time = randomf(2.5, 5)
		bird.last_distance = nil
		bird.phase = "watch"
	end,
	think = function(bird, agent, definition, dt)
		local human = bird.target

		if not human:IsValid() or not is_alive(human) then return end

		local h = position_of(human)
		local unease, distance, stared = unease_of(bird, agent, human)
		local closing = bird.last_distance and bird.last_distance - distance > dt * 0.3
		bird.last_distance = distance
		bird.Attention = human

		if bird.phase == "leave" then
			if bird.activity_time > bird.leave_time then
				start(bird, agent, "settle")
				return 0, 0, 0
			end

			bird:SetPose("stand")
			return fly_toward(bird, agent, definition, agent.x - h.x, agent.z - h.z, randomf(3, 6), 6)
		end

		bird.stare_time = stared and bird.stare_time + dt or max(bird.stare_time - dt * 2, 0)

		if bird.used_to ~= human then bird.used_to, bird.ease = human, 0 end

		if closing or stared then
			bird.ease = max(bird.ease - dt * 0.3, 0)
		else
			bird.ease = min(bird.ease + dt / (15 + 25 * (1 - bird:GetTraits().boldness)), 1.2)
		end

		bird.calm_time = unease < 0.15 and bird.calm_time + dt or 0

		if bird.calm_time > 3 and bird.activity_time > bird.min_time then
			bird.next_wary = perception.Time + randomf(4, 10)
			return
		end

		-- comes on regardless, or will not look away: the loud alarm, and off
		local scare = definition.ScareDistance
		local boldness = bird:GetTraits().boldness

		if (closing and distance < scare * 0.6) or bird.stare_time > 6 + boldness * 8 then
			bird:Say("alarm")
			bird.phase = "leave"
			bird.leave_time = bird.activity_time + randomf(2.5, 5)
			agent.flying = true
			return 0, 0, 0
		end

		bird:Face(h.x, h.z)
		bird:SetPose("alert")
		bird.call_timer = bird.call_timer - dt

		if unease > 0.25 and bird.call_timer <= 0 then
			bird:Say("warn")
			bird.call_timer = math.lerp(math.min(unease, 1), randomf(4, 6), randomf(1.4, 2.2))
		end

		-- edges back from someone still closing in, and hurries out of the way of one nearly on it
		if closing and distance < scare * 1.6 and agent.on_ground and not bird.on_water then
			local dx, dz = agent.x - h.x, agent.z - h.z
			local length = max(sqrt(dx * dx + dz * dz), 0.001)
			local speed = distance < scare and bird.species.RunSpeed or bird.species.WalkSpeed * 0.7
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
local function choose(bird, agent)
	local hunger = agent.Hunger
	local traits = bird:GetTraits()
	local adult = is_adult(bird)
	local juvenile = is_juvenile(bird)
	local best, best_score, best_args = "loaf", 0.3 * randomf(0.7, 1.3), {}

	local function consider(name, score, ...)
		score = score * randomf(0.7, 1.3)

		if score > best_score then best, best_score, best_args = name, score, {...} end
	end

	if bird.Carried:IsValid() then return "carry_off", {} end

	local water = bird.waters[1]

	if water and bird.thirst > 0.2 then
		consider("drink", bird.thirst ^ 1.5 * 1.8, water)
	end

	-- a chick stays about home, begs from its parents and sleeps a lot
	if bird.flightless then
		best, best_args = "loaf", {randomf(5, 15), GESTURES_CHICK}
		consider("toddle", 0.3 * (0.5 + traits.curiosity))
		local need = hunger + bird.thirst

		for _, parent in ipairs{bird.mother, bird.father} do
			if parent and parent:IsValid() and need > 0.3 then
				local p = parent.transform:GetPosition()

				if flat_distance(p.x, p.z, agent.x, agent.z) < 25 then
					consider("beg", need * 1.2, parent.bird)
				end
			end
		end

		return best, best_args
	end

	local nest = bird.nest

	if nest and nest:IsValid() then
		local n = nest.bird_nest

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
				elseif not traits.male and n.Eggs < bird.clutch then
					consider("incubate", 0.55)
				end
			elseif sitter ~= bird and sitter.phase_time > 60 then
				consider("incubate", 0.5)
			end
		end
	elseif
		adult and
		not traits.male and
		bird.mate and
		bird.mate:IsValid() and
		bird.breeding > 0.45
	then
		consider("build_nest", 0.4 + 0.3 * bird.breeding)
	end

	-- a parent goes to stay by a chick that is off the nest
	for _, chick in ipairs(bird.chicks) do
		local c = chick:GetPosition()
		local away = chick.fell

		if not away then
			local home = nest and nest:IsValid() and nest.transform:GetPosition() or chick.home
			away = flat_distance(c.x, c.z, home.x, home.z) > 3
		end

		if away then consider("tend", traits.male and 0.4 or 1, chick) end
	end

	local food = bird.food

	if food and food:IsValid() and hunger > 0.25 then
		local guardian = bird.guardian

		if guardian and guardian:IsValid() then
			if bird.thief and hunger > 0.35 then
				consider("snatch", hunger * traits.boldness * 1.8, food, guardian)
			end

			consider("watch", hunger * 0.7, food, guardian)
		else
			consider("eat", hunger * 1.3, food)
		end
	end

	if hunger > 0.3 then
		local carrier = kin_carrying_food(bird, agent, 12)

		if carrier and (bird.thief or bird.dominance > carrier.dominance * 1.2) then
			consider("steal", hunger * (bird.thief and 1.3 or 0.6), carrier)
		end
	end

	if juvenile and hunger > 0.2 then
		local adult_kin, nearest = nil, math.huge

		for _, other in ipairs(bird.kin) do
			if is_adult(other) then
				local p = other:GetPosition()
				local d = flat_distance(p.x, p.z, agent.x, agent.z) * (
						other.Owner == bird.parent and
						0.3 or
						1
					)

				if d < nearest and d < 12 then adult_kin, nearest = other, d end
			end
		end

		if adult_kin then consider("beg", hunger * 1.2, adult_kin) end
	end

	if adult then
		local mate = bird.mate

		if mate and mate:IsValid() then
			if not traits.male and bird.breeding > 0.55 then
				local m = position_of(mate)

				if flat_distance(m.x, m.z, agent.x, agent.z) < 20 then
					consider("court", bird.breeding * 1.1)
				end
			end
		elseif bird.breeding > 0.35 then
			for _, other in ipairs(bird.kin) do
				if
					is_adult(other) and
					other:GetTraits().male ~= traits.male and
					not other.mate and
					(
						not bird.rejected[other] or
						perception.Time - bird.rejected[other] > 120
					)
				then
					consider("pair", bird.breeding * 0.7, other)

					break
				end
			end
		end
	end

	if bird.energy < 0.5 then consider("rest", (1 - bird.energy) ^ 1.5 * 1.4) end

	if bird.upkeep > 0.4 then consider("preen", bird.upkeep * 0.9) end

	local c = brain.Conditions
	local water = bird.waters[1]

	if water and not bird.in_water and bird.wet < 0.5 then
		if random() < 0.4 then water = bird.waters[random(#bird.waters)] end

		consider(
			"bathe",
			0.12 + bird.upkeep * 0.4 + bird.heat * 0.5 + (c.Temperature > 20 and 0.08 or 0),
			water
		)
	end

	if c.SunY > 0.15 and bird.heat < HOT then
		consider("sunbathe", bird.wet * 0.9 + (c.Temperature < 20 and 0.25 or 0))
	end

	if not bird.in_water and agent.y - agent.radius - bird.ground_y < 0.3 then
		local damp = max(c.Wetness, min(c.Rain / 3, 1))
		consider("paddle", 0.1 + hunger * 0.8 * (0.3 + damp))
	end

	consider("wander", 0.25 * (0.5 + traits.curiosity))
	consider("soar", 0.18 * bird.energy * (juvenile and 1.3 or 1))

	if not bird.perched and #bird.perches > 0 then consider("settle", 0.35) end

	if not juvenile and bird.call_cooldown <= 0 and not agent.flying then
		consider("long_call", (adult and traits.male) and 0.35 or 0.22)
	end

	if juvenile and bird.toy and bird.toy:IsValid() then
		consider("play", 0.15 + 0.2 * traits.curiosity, bird.toy)
	end

	return best, best_args
end

-- what others do to it, noticed between activities
local function react(bird, agent)
	local priority = bird.priority
	local now = perception.Time
	local traits = bird:GetTraits()

	-- a chick hides when its parents call the alarm or go for someone, or when someone comes close
	if bird.flightless then
		if priority >= 3 then return end

		for _, other in ipairs(bird.kin) do
			if other.activity == "defend" or (other.call_kind == "alarm" and other:IsCalling()) then
				start(bird, agent, "hide")
				return
			end
		end

		local human, distance = nearest_human(bird, agent.x, agent.y, agent.z)

		if human and distance < 3.5 then start(bird, agent, "hide") end

		return
	end

	-- uneasy about someone near or staring, or hearing a neighbour's warning about them
	if priority < 1 and not agent.flying and now > bird.next_wary then
		bird.next_wary = now + 0.5
		local worst, worst_unease = nil, 0.3

		for _, human in ipairs(bird.humans) do
			local unease = unease_of(bird, agent, human)

			if unease > worst_unease then worst, worst_unease = human, unease end
		end

		if worst then
			start(bird, agent, "wary", worst)
			return
		end

		for _, other in ipairs(bird.kin) do
			if other.activity == "wary" and other.call_kind == "warn" and other:IsCalling() then
				local o = other:GetPosition()

				if flat_distance(o.x, o.z, agent.x, agent.z) < 8 and other.target:IsValid() then
					start(bird, agent, "wary", other.target, true)
					return
				end
			end
		end
	end

	-- a resting mother keeps an eye on her chicks and goes to one that is off the nest
	if priority < 1 and not traits.male and bird.chicks[1] and now > bird.next_tend then
		bird.next_tend = now + randomf(3, 6)
		local nest = bird.nest
		local home = nest and nest:IsValid() and nest.transform:GetPosition()

		for _, chick in ipairs(bird.chicks) do
			local c = chick:GetPosition()

			if chick.fell or (home and flat_distance(c.x, c.z, home.x, home.z) > 3) then
				start(bird, agent, "tend", chick)
				return
			end
		end
	end

	-- a parent goes for people near its nest or chicks: the mother readily, the father when it is bold
	if priority < 4 and has_brood(bird) and (not traits.male or traits.boldness > 0.35) then
		local range = defend_range(bird)

		for _, human in ipairs(bird.humans) do
			local h = position_of(human)
			local gx, gz, distance = guarded_spot(bird, h.x, h.z)

			if gx and distance < range then
				start(bird, agent, "defend", human)
				return
			end
		end
	end

	if bird.pushed_by then
		local pusher = bird.pushed_by
		bird.pushed_by = nil

		if pusher:IsValid() and priority < 2 then
			start(bird, agent, "retreat", pusher, randomf(1, 2.5))
			return
		end
	end

	for _, other in ipairs(bird.kin) do
		local o = other:GetPosition()
		local distance = flat_distance(o.x, o.z, agent.x, agent.z)

		if
			other.activity == "beg" and
			other.target == bird and
			(
				other.phase == "begging" or
				other.phase == "calling"
			)
			and
			bird.activity ~= "answer_young" and
			priority < 3
		then
			start(bird, agent, "answer_young", other)
			return
		end

		if
			other.activity == "court" and
			other.target == bird and
			other.phase == "solicit" and
			priority < 3 and
			not agent.flying
		then
			start(bird, agent, "answer_mate", other)
			return
		end

		if
			other.activity == "pair" and
			other.target == bird and
			priority < 2 and
			not bird.mate and
			is_adult(bird) and
			other:GetTraits().male ~= traits.male
		then
			if bird.breeding > 0.2 then
				start(bird, agent, "pair", other)
			else
				start(bird, agent, "threat", other)
			end

			return
		end

		if
			other.long_call_at and
			other.long_call_at > (
				bird.heard[other] or
				-1
			)
			and
			now - other.long_call_at < 1
		then
			bird.heard[other] = other.long_call_at

			if
				priority < 2 and
				not is_juvenile(bird)
				and
				distance < 25 and
				random() < (
					is_adult(bird) and
					0.4 or
					0.15
				)
			then
				start(bird, agent, "long_call")
				return
			end
		end

		if
			traits.male and
			is_adult(bird) and
			bird.perched and
			priority < 2 and
			distance < 1.2 and
			other:GetTraits().male and
			is_adult(other) and
			other.Owner ~= bird.mate and
			other.dominance < bird.dominance * 1.1
		then
			start(bird, agent, "threat", other)
			return
		end

		-- personal space: the lesser bird gives way
		if
			priority < 1 and
			distance < 0.35 * traits.size and
			other.dominance > bird.dominance and
			not agent.flying
		then
			start(bird, agent, "retreat", other, randomf(0.5, 1))
			return
		end
	end

	if
		priority < 2 and
		bird.food_visible and
		agent.Hunger > 0.5 and
		bird.activity ~= "watch"
	then
		local name, args = choose(bird, agent)

		if ACTIVITIES[name].priority >= 1 then
			start(bird, agent, name, unpack(args))
			return
		end
	end

	if bird.robbed_by and priority < 3 then
		local thief = bird.robbed_by
		bird.robbed_by = nil

		if thief:IsValid() and random() < 0.5 then
			start(bird, agent, "steal", thief)
			return
		end
	end
end

------------------------------------------------------------------------------------------------------------------------
function brain.Init(bird, agent)
	local traits = bird:GetTraits()
	local position = bird:GetPosition()
	bird.brain_ready = true
	bird.kin, bird.humans = {}, {}
	bird.perches = {}
	bird.chicks = {}
	bird.thirst = randomf(0, 0.4)
	bird.clutch = random(2, 3)
	bird.next_lay = 0
	bird.next_tend = 0
	bird.next_wary = 0
	bird.ease = 0
	bird.waters = {}
	bird.heat = 0
	bird.wet = 0
	bird.in_water = false
	bird.on_water = false
	bird.heard = setmetatable({}, {__mode = "k"})
	bird.rejected = setmetatable({}, {__mode = "k"})
	bird.energy = randomf(0.4, 1)
	bird.upkeep = randomf(0, 0.6)
	bird.breeding = is_adult(bird) and randomf(0.2, 0.8) or 0
	bird.call_cooldown = randomf(3, 40)
	bird.thief = traits.boldness > 0.6
	bird.dominance = traits.size * (
			traits.male and
			1.1 or
			1
		) * (
			is_adult(bird) and
			1 or
			is_juvenile(bird) and
			0.6 or
			0.8
		) * (
			0.8 + 0.4 * traits.boldness
		) * (
			traits.age > 15 and
			1.1 or
			1
		)
	bird.home = position:Copy()
	bird.cruise_height = randomf(3, 7)
	bird.food_scan = randomf(0, FOOD_SCAN)
	bird.perch_scan = randomf(0, PERCH_SCAN)
	bird.stuck, bird.progress_time, bird.escape_until, bird.escape_heading = 0, 0, 0, 0
	bird.blocked = {}
	bird.hover_time = 0
	bird.walk_check = 0
	bird.think_dt = 0.1
	bird.avoid_x, bird.avoid_y, bird.avoid_z = 0, 0, 0
	local ground = physics.RayCast(position, DOWN, 50, agent.Owner, nil, PERCH_TRACE)
	bird.ground_y = ground and ground.position.y or position.y - 1
	local definition = agent:GetDefinition()
	-- bold birds let people come closer before they mind them
	local scare = bird.species.ScareDistance
	agent.definition = setmetatable(
		{ScareDistance = math.lerp(traits.boldness, scare[1], scare[2])},
		{__index = definition}
	)
	agent.flying = false

	-- a chick belongs to the nearest nest, or else to the nearest adult female
	if traits.chick then
		bird.flightless = true
		bird.clumsy = 0.35 - 0.2 * traits.age / bird.species.body.ChickAge
		local best, nearest = nil, 30
		local nests, count = spatial.Gather("bird_nest", position.x, position.z, nearest)

		for i = 1, count, 4 do
			local nest = nests[i]
			local distance = sqrt(
				distance2(nests[i + 1], nests[i + 2], nests[i + 3], position.x, position.y, position.z)
			)

			if nest.Mother:IsValid() and distance < nearest then
				best, nearest = nest, distance
			end
		end

		local mother

		if best then
			mother = best.Mother
			bird.home = best:GetPosition():Copy()
		else
			nearest = 20
			local items, count = perception.Gather(position.x, position.z, 20)

			for k = 1, count, 4 do
				local other = items[k].bird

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

		bird.mother, bird.parent = mother, mother
		bird.father = mother and mother.bird.mate
	elseif is_juvenile(bird) then
		local best, nearest = nil, 15
		local items, count = perception.Gather(position.x, position.z, 15)

		for k = 1, count, 4 do
			local other = items[k].bird

			if other and other ~= bird and other.brain_ready and is_adult(other) then
				local distance = other:GetPosition():Distance(position)

				if distance < nearest then best, nearest = other.Owner, distance end
			end
		end

		if random() < 0.7 then bird.parent = best end
	end

	start(bird, agent, "loaf", randomf(1, 4))
end

function brain.OnHurt(bird, info)
	bird.daring = false
	bird.upkeep = min(bird.upkeep + 0.2, 1)
end

-- the senses and feelings of the shared npc brain come in, its own acceleration goes out
function brain.Behave(agent, definition, dt, ax, ay, az)
	local bird = agent.Owner.bird

	if not bird or not bird.brain_ready then return ax, ay, az end

	local traits = bird:GetTraits()
	bird.think_dt = dt
	agent.feel_reach = nil
	bird.activity_time = bird.activity_time + dt
	sense(bird, agent)
	scan_food(bird, agent)
	probe_perch(bird, agent)
	local flying = agent.flying
	bird.energy = math.clamp(
		bird.energy + dt * (
				(
					bird.Pose == "sleep" and
					1 / 25
				)
				or
				(
					(
						bird.Pose == "one_leg" or
						bird.Pose == "sit" or
						bird.Pose == "float" or
						bird.Pose == "sunbathe"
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
	bird.upkeep = math.clamp(bird.upkeep + dt * (bird.Pose == "preen" and -1 / 12 or 1 / 150), 0, 1)

	if is_adult(bird) then bird.breeding = min(bird.breeding + dt / 400, 1) end

	bird.thirst = min(bird.thirst + dt / 600 * (1 + bird.heat * 2 + (flying and 0.5 or 0)), 1)

	if brain.Conditions.Rain > 0.5 then
		bird.thirst = max(bird.thirst - dt / 120, 0)
	end

	-- a chick that has come down from where it lived lives where it landed now
	if bird.flightless and agent.on_ground and agent.y - agent.radius < bird.home.y - 1 then
		bird.fell = true
		bird.home = Vec3(agent.x, agent.y - agent.radius, agent.z)
	end

	-- in water when it is above its feet, afloat when there is nothing under them to stand on
	local c = read_conditions()
	local level = npc_motor.GetWaterLevel(agent)
	bird.in_water = level ~= nil and level > agent.y - agent.radius - 0.02
	bird.on_water = bird.in_water and not agent.on_ground
	local heat = math.clamp((c.Temperature - 24) / 10, 0, 1) + (
			c.Temperature > 18 and
			max(c.SunY, 0) * 0.3 or
			0
		) + (
			flying and
			0.1 or
			0
		)

	if bird.in_water then heat = 0 end

	bird.heat = bird.heat + (heat - bird.heat) * min(dt / (bird.in_water and 5 or 30), 1)

	if bird.in_water and bird.Pose == "bathe" then
		bird.wet = 1
	elseif c.Rain > 0.5 then
		bird.wet = max(bird.wet, min(c.Rain / 5, 1))
	else
		bird.wet = max(
			bird.wet - dt / 240 * (
					1 + max(c.SunY, 0) + bird.heat + (
						bird.Pose == "sunbathe" and
						2 or
						0
					)
				),
			0
		)
	end

	bird.call_cooldown = bird.call_cooldown - dt

	if bird.food_visible then
		agent:SetHunger(min(agent.Hunger + dt * 0.003, agent.HungerCap))
	end

	-- a bird that dares to snatch keeps its nerve, and so does not look scared to the flock around it
	if bird.daring then agent:SetFear(min(agent.Fear, 0.3)) end

	local mood = agent.Mood

	if mood == "afraid" and bird.activity ~= "flee" and not bird.daring then
		start(bird, agent, "flee")
	elseif
		mood == "angry" and
		bird.activity ~= "mob" and
		agent:GetValidGrudge() and
		bird.priority < 4
	then
		start(bird, agent, "mob")
	else
		react(bird, agent)
	end

	local activity = ACTIVITIES[bird.activity]
	local rx, ry, rz = activity.think(bird, agent, definition, dt)

	-- could not get where it was going: somewhere else, unless it is fleeing or fighting
	if bird.give_up then
		bird.give_up = nil
		bird.goal_x = nil

		if bird.priority < 3 then
			start(bird, agent, "settle")
			rx, ry, rz = ACTIVITIES[bird.activity].think(bird, agent, definition, dt)
		end
	end

	if not rx then
		bird.daring = false
		local name, args = choose(bird, agent)
		start(bird, agent, name, unpack(args))
		rx, ry, rz = ACTIVITIES[bird.activity].think(bird, agent, definition, dt)
		rx, ry, rz = rx or 0, ry or 0, rz or 0
	end

	-- out of the air when it has nothing to fly for
	if (agent.flying and bird.priority == 0 and bird.activity == "loaf") or bird.flightless then
		agent.flying = false
	end

	return rx, ry, rz
end

-- every frame on the authority: what it carries stays in its bill
function brain.Update(bird, dt)
	local carried = bird.Carried

	if not carried:IsValid() then return end

	local rigid_body = carried.rigid_body

	if not rigid_body or not rigid_body:IsValid() then
		bird.Carried = NULL
		return
	end

	rigid_body:SetPosition(bird:GetBillTip())
	rigid_body:SetVelocity(bird:GetVelocity())
end

return brain
