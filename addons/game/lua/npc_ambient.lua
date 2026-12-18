local activities = import("lua/npc_activities.lua")
local memory = import("lua/npc_memory.lua")
-- what any npc does with its time while calm: roams (its kind's usual wandering), drinks at water it knows of when
-- thirsty and rests when tired. A body that cannot stand still (Holds) drinks by passing over the water instead
local ACTIVITIES = {}
local DRINK_REACH = 1.5
local SKIM_REACH = 2.5
local DRINK_RATE = 0.12
local SKIM_RATE = 0.5
local DRINK_TIME = 12
local TRAVEL_TIME = 60
local PRESSING_THIRST = 0.6
local PRESSING_TIREDNESS = 0.2
local DRINK_OPTIONS = {radius = DRINK_REACH}
local SKIM_OPTIONS = {radius = SKIM_REACH}

local function can_hold(agent)
	return not agent.kinematic or agent.motor.Holds == true
end

ACTIVITIES.roam = {
	priority = 0,
	start = function(mind, agent)
		mind.until_time = math.randomf(10, 30)
	end,
	think = function(mind, agent, definition, dt, ax, ay, az)
		if mind.activity_time > mind.until_time then return end

		return agent:Roam(definition, dt, ax, ay, az)
	end,
}
ACTIVITIES.drink = {
	priority = 1,
	start = function(mind, agent, place)
		mind.spot = place
		mind.phase = "travel"
	end,
	think = function(mind, agent, definition, dt, ax, ay, az)
		local spot = mind.spot
		local drives = agent.drives

		if mind.phase == "travel" then
			if mind.activity_time > TRAVEL_TIME then return end

			local holds = can_hold(agent)
			local sx, sy, sz, arrived = agent:Seek(spot.x, spot.y, spot.z, holds and DRINK_OPTIONS or SKIM_OPTIONS)

			if arrived then
				if holds then
					mind.phase, mind.phase_time = "drink", 0
				else
					drives.Thirst = math.max(drives.Thirst - dt * SKIM_RATE, 0)

					if drives.Thirst <= 0.02 then return end
				end
			end

			return ax + sx, ay + sy, az + sz
		end

		mind.phase_time = mind.phase_time + dt
		drives.Thirst = math.max(drives.Thirst - dt * DRINK_RATE, 0)

		if drives.Thirst <= 0.02 or mind.phase_time > DRINK_TIME then return end

		agent:Hold()
		return ax, ay, az
	end,
}
ACTIVITIES.rest = {
	priority = 1,
	start = function(mind, agent)
		mind.until_time = math.randomf(20, 60)
	end,
	think = function(mind, agent, definition, dt, ax, ay, az)
		if agent.drives.Energy > 0.95 or mind.activity_time > mind.until_time then
			return
		end

		agent:Hold()
		agent.posture = "sleep"
		return ax, ay, az
	end,
}

local function choose(mind, agent)
	local best, best_args, best_score = "roam", {}, 0.3 * math.randomf(0.7, 1.3)

	local function consider(name, score, ...)
		score = score * math.randomf(0.7, 1.3)

		if score > best_score then best, best_args, best_score = name, {...}, score end
	end

	local drives = agent.drives
	local thirst = drives.Thirst

	if thirst and thirst > 0.2 then
		local water = memory.Nearest(agent, "water")

		if water then consider("drink", thirst ^ 1.5 * 1.8, water) end
	end

	local energy = drives.Energy

	if energy and energy < 0.5 and can_hold(agent) then
		consider("rest", (1 - energy) ^ 1.5 * 1.4)
	end

	return best, best_args, best_score
end

activities.RegisterSet(
	"ambient",
	{
		Activities = ACTIVITIES,
		Choose = choose,
		-- a pressing need breaks off roaming
		React = function(mind, agent)
			memory.Look(agent)

			if mind.priority > 0 then return end

			local drives = agent.drives

			if
				(
					drives.Thirst or
					0
				) > PRESSING_THIRST and
				memory.Nearest(agent, "water") or
				(
					(
						drives.Energy or
						1
					) < PRESSING_TIREDNESS and
					can_hold(agent)
				)
			then
				local name, args = activities.Choose(mind, agent)
				activities.Start(mind, agent, name, unpack(args))
			end
		end,
		GiveUp = function(mind, agent)
			if mind.activity == "drink" then memory.Forget(agent, "water", mind.spot) end

			return "roam"
		end,
	}
)
return ACTIVITIES
