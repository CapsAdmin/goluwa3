local fluid = import("goluwa/physics/fluid.lua")
local spatial = import("goluwa/entities/spatial.lua")
local perception = import("lua/npc_perception.lua")
local npc_motor = import("lua/npc_motor.lua")
-- places an npc knows of, by kind ("water"), each forgotten FORGET seconds after it last saw or heard of it. It finds
-- water by looking around now and then, and by seeing kin drink, which also makes it a little thirsty
local memory = {}
local FORGET = 600
local SAME_PLACE = 3
local MAX_PLACES = 8
local LOOK_INTERVAL = 2
local LOOK_DISTANCE = {3, 12}
local SHORE_STEPS = 5
-- how far below its feet a water surface may be and still be one it can reach
local WATER_BELOW = 2
local KIN_RANGE = 15
local KIN_THIRST = 0.05

function memory.Remember(agent, kind, x, y, z)
	local places = agent.memory[kind]

	if not places then
		places = {}
		agent.memory[kind] = places
	end

	local now = perception.Time

	for _, place in ipairs(places) do
		local dx, dz = place.x - x, place.z - z

		if
			dx * dx + dz * dz < SAME_PLACE * SAME_PLACE and
			math.abs(place.y - y) < SAME_PLACE
		then
			place.time = now
			return place
		end
	end

	local place = {x = x, y = y, z = z, time = now}
	table.insert(places, 1, place)
	places[MAX_PLACES + 1] = nil
	return place
end

function memory.Forget(agent, kind, place)
	list.remove_value(agent.memory[kind], place)
end

function memory.Nearest(agent, kind)
	local places = agent.memory[kind]

	if not places then return end

	local stale = perception.Time - FORGET
	local best, best_distance

	for i = #places, 1, -1 do
		local place = places[i]

		if place.time < stale then
			table.remove(places, i)
		else
			local dx, dy, dz = place.x - agent.x, place.y - agent.y, place.z - agent.z
			local distance = dx * dx + dy * dy + dz * dz

			if not best or distance < best_distance then
				best, best_distance = place, distance
			end
		end
	end

	return best
end

local function is_water(x, feet, z)
	local level = npc_motor.GetWaterLevelAt(x, feet, z)
	return level ~= nil and level > feet - WATER_BELOW, level
end

-- a flier knows the water it is over; a walker glances somewhere around it and remembers the dry edge of what it saw
local function look_for_water(agent)
	local x, z = agent.x, agent.z

	if not agent.motor or agent.motor.Flat then
		local feet = agent.y - agent.radius

		if is_water(x, feet, z) then
			memory.Remember(agent, "water", x, feet, z)
			return
		end

		local angle = math.randomf(0, math.pi * 2)
		local distance = math.randomf(LOOK_DISTANCE[1], LOOK_DISTANCE[2])
		local dx, dz = math.sin(angle) * distance, math.cos(angle) * distance

		if not is_water(x + dx, feet, z + dz) then return end

		local dry, wet = 0, 1

		for _ = 1, SHORE_STEPS do
			local t = (dry + wet) / 2

			if is_water(x + dx * t, feet, z + dz * t) then wet = t else dry = t end
		end

		memory.Remember(agent, "water", x + dx * dry, feet, z + dz * dry)
		return
	end

	local level = npc_motor.GetWaterLevelAt(x, agent.y, z)

	if level and level > agent.ground_y then
		memory.Remember(agent, "water", x, level, z)
	end
end

-- kin seen drinking: where they drink is water, and seeing it is catching
local function watch_kin(agent)
	local items, count = spatial.Gather("health", agent.x, agent.z, KIN_RANGE)

	for i = 1, count, 4 do
		local other = items[i].Owner.ai_controller
		local mind = other and other ~= agent and other.mind

		if
			mind and
			mind.activity == "drink" and
			mind.phase == "drink" and
			other.herd == agent.herd
		then
			memory.Remember(agent, "water", mind.spot.x, mind.spot.y, mind.spot.z)
			local seen = agent.seen_drinking

			if seen[other] ~= mind.started then
				seen[other] = mind.started
				local thirst = agent.drives.Thirst

				if thirst then agent.drives.Thirst = math.min(thirst + KIN_THIRST, 1) end
			end
		end
	end
end

function memory.Look(agent)
	local now = perception.Time

	if now < agent.next_look then return end

	agent.next_look = now + LOOK_INTERVAL * math.randomf(0.8, 1.2)

	if fluid.HasRegions() then look_for_water(agent) end

	watch_kin(agent)
end

function memory.Setup(agent)
	agent.memory = {}
	agent.seen_drinking = setmetatable({}, {__mode = "k"})
	agent.next_look = 0
end

return memory
