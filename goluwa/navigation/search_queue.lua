local event = import("goluwa/event.lua")
local physics = import("goluwa/physics.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local remote = import("goluwa/physics/remote.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- path searches that run on the physics thread (search_worker.lua), next to the bodies they probe: a sweep asked for from
-- here costs several times what it takes there. Each frame they get a share of its time, after the steps, and give way
-- when the main state waits for the physics state
local search_queue = {}
search_queue.FrameShare = 0.2
search_queue.MinTime = 0.002
search_queue.MaxTime = 0.008
local SOURCE = "return import(\"goluwa/navigation/search_worker.lua\").Run(...)"
local waiting = {}
local started = {}
local jobs = {}
local owners = setmetatable({}, {__mode = "k"})
local last_id = 0

local function pack_vec3(v)
	return {v.x, v.y, v.z}
end

-- owner has one search at a time, a new one takes the place of the last. search.path is there once it is done.
-- blocked: a set of GridNav.ColumnKey that are not stepped on
function search_queue.Begin(owner, nav, from, to, ignore_entity, blocked)
	local columns

	if blocked and next(blocked) then
		columns = {}

		for key in pairs(blocked) do
			columns[#columns + 1] = key
		end
	end

	last_id = last_id + 1
	local search = {id = last_id, nav = nav}
	local replaces = owners[owner]
	owners[owner] = last_id
	waiting[last_id] = search

	if replaces then waiting[replaces] = nil end

	started[#started + 1] = {
		id = last_id,
		replaces = replaces,
		kind = nav.kind,
		agent = nav.agent,
		from = pack_vec3(from),
		to = pack_vec3(to),
		ignore = remote.FindOwnerId(ignore_entity),
		blocked = columns,
	}
	return search
end

local function finish(result)
	local search = waiting[result.id]

	if not search then return end

	waiting[result.id] = nil
	local numbers, points = result.points, {}

	for i = 1, #numbers / 3 do
		points[i] = Vec3(numbers[i * 3 - 2], numbers[i * 3 - 1], numbers[i * 3])
	end

	result.points = points
	search.path = result
end

event.AddListener(
	"PhysicsUpdate",
	"navigation_searches",
	function()
		while jobs[1] and jobs[1].done do
			for _, result in ipairs(table.remove(jobs, 1).result) do
				finish(result)
			end
		end

		-- a step that the frame waits for is no place for them
		if not next(waiting) or physics.IsCatchingUp() then return end

		jobs[#jobs + 1] = physics.ExecDeferred(
			SOURCE,
			started,
			RigidBody.StaticVersion,
			math.clamp(
				physics.instance.FrameTime * search_queue.FrameShare,
				search_queue.MinTime,
				search_queue.MaxTime
			)
		)
		started = {}
	end,
	{priority = -1000}
)

return search_queue
