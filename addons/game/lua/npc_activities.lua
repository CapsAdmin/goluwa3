-- what an npc is doing, one activity at a time, from the sets its kind lists in Activities. An activity has a
-- priority, start(mind, agent, ...) and think(mind, agent, definition, dt, ax, ay, az), which gets the acceleration the
-- npc would have without it and returns the one it wants, or nothing when it is done.
--
-- A set has Activities (name to activity) and Choose(mind, agent), which returns the activity it wants most, a list of
-- arguments for its start and a score: the highest score of all the mind's sets wins. It may have React(mind, agent),
-- called every think and free to start an activity, OnStart(mind, agent), called whenever an activity starts, OnDone,
-- called when one finishes by itself, and GiveUp(mind, agent), called when steering gave up on where it was going,
-- which may return an activity to start instead.
--
-- The mind keeps the activity (activity, priority, activity_time, phase, target): the bird component for a bird, whose
-- brain calls Think itself, otherwise the ai_controller
local activities = {}
activities.Sets = {}

function activities.RegisterSet(name, set)
	set.Name = name
	activities.Sets[name] = set
	return set
end

function activities.Attach(mind, names)
	local sets = {}

	for i, name in ipairs(names) do
		sets[i] = activities.Sets[name] or error("unknown activity set " .. name)
	end

	mind.activity_sets = sets
	mind.activity = nil
	mind.activity_time = 0
	mind.priority = 0
	mind.started = 0
end

function activities.Get(mind, name)
	for _, set in ipairs(mind.activity_sets) do
		local activity = set.Activities[name]

		if activity then return activity end
	end

	error("unknown activity " .. name)
end

function activities.Start(mind, agent, name, ...)
	local activity = activities.Get(mind, name)

	for _, set in ipairs(mind.activity_sets) do
		if set.OnStart then set.OnStart(mind, agent) end
	end

	mind.activity = name
	mind.started = mind.started + 1
	mind.current_activity = activity
	mind.activity_time = 0
	mind.priority = activity.priority
	mind.phase = nil
	mind.target = nil

	if activity.start then activity.start(mind, agent, ...) end
end

function activities.Choose(mind, agent)
	local best, best_args, best_score

	for _, set in ipairs(mind.activity_sets) do
		local name, args, score = set.Choose(mind, agent)

		if name and (not best_score or score > best_score) then
			best, best_args, best_score = name, args, score
		end
	end

	return best, best_args
end

local function start_chosen(mind, agent)
	local name, args = activities.Choose(mind, agent)
	activities.Start(mind, agent, name, unpack(args))
end

function activities.Think(mind, agent, definition, dt, ax, ay, az)
	if mind.activity then
		mind.activity_time = mind.activity_time + dt
	else
		start_chosen(mind, agent)
	end

	for _, set in ipairs(mind.activity_sets) do
		if set.React then set.React(mind, agent) end
	end

	local rx, ry, rz = mind.current_activity.think(mind, agent, definition, dt, ax, ay, az)

	if agent.give_up then
		agent.give_up = nil

		for _, set in ipairs(mind.activity_sets) do
			local instead = set.GiveUp and set.GiveUp(mind, agent)

			if instead then
				activities.Start(mind, agent, instead)
				rx, ry, rz = mind.current_activity.think(mind, agent, definition, dt, ax, ay, az)

				break
			end
		end
	end

	if not rx then
		for _, set in ipairs(mind.activity_sets) do
			if set.OnDone then set.OnDone(mind, agent) end
		end

		start_chosen(mind, agent)
		rx, ry, rz = mind.current_activity.think(mind, agent, definition, dt, ax, ay, az)
		rx, ry, rz = rx or 0, ry or 0, rz or 0
	end

	return rx, ry, rz
end

return activities
