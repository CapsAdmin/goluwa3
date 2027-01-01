local ffi = require("ffi")
local buffer = require("string.buffer")
local LuaState = import("goluwa/bindings/luajit.lua")
local threads = import("goluwa/bindings/threads.lua")
local get_time = import("goluwa/bindings/time.lua")
local wire = import("goluwa/physics/wire.lua")
local body_rows = import("goluwa/physics/body_rows.lua")
local remote = {}
local queue = buffer.new()
local job_queue = buffer.new()
local reply = buffer.new()
local job_reply = buffer.new()
local channel = ffi.new(wire.Channel)
local control
local dispatch
local thread_id
local job_running = false
local job_finished = false
-- how much of the longest recent job time is left after each job
local JOB_TIME_DECAY = 0.95
local job_time = 0
remote.bodies = {}
remote.dirty_bodies = {}
remote.written_bodies = {}
local owner_ids = setmetatable({}, {__mode = "k"})
local owners = setmetatable({}, {__mode = "v"})
local next_owner_id = 0
local next_handle = 0
local free_handles = {}
local released_handles = {}
local job_released_handles = {}
local chunks = {}
local BOOT = [[
	local config = require("string.buffer").decode(...)
	require("goluwa.global_environment")
	PHYSICS_STATE = true
	return import("goluwa/physics/worker.lua").Start(config)
]]

function wire.ResolveBody(handle)
	return remote.bodies[handle]
end

-- this state holds the mutex whenever no job runs
function remote.Start(config)
	remote.state = LuaState.New()
	local entry_points = ffi.cast(wire.EntryPointsPointer, remote.state:Run(BOOT, buffer.encode(wire.Pack(config))))
	dispatch = ffi.cast(wire.DispatchCallback, entry_points.dispatch)
	control = wire.ThreadControl()
	threads.init_mutex(control.mutex)
	threads.init_condition(control.work)
	threads.init_condition(control.done)
	thread_id = threads.run_thread(ffi.cast(threads.thread_entry_t, entry_points.thread), control)
	threads.lock_mutex(control.mutex)

	while control.started == 0 do
		threads.wait_condition(control.done, control.mutex)
	end
end

function remote.Stop()
	if not thread_id then return end

	remote.Sync()
	control.pending = wire.STOP_THREAD
	threads.signal_condition(control.work)
	threads.unlock_mutex(control.mutex)
	threads.join_thread(thread_id)
	thread_id = nil
	dispatch = nil
	threads.destroy_condition(control.done)
	threads.destroy_condition(control.work)
	threads.destroy_mutex(control.mutex)
	remote.state:Close()
	remote.state = nil
end

function remote.IsRunning()
	return dispatch ~= nil
end

function remote.Send(op, ...)
	queue:encode(op)

	for i = 1, select("#", ...) do
		queue:encode((select(i, ...)))
	end
end

-- a write the mirror made is kept over the state a job brings back until the physics state has received it
local function mark_sent()
	local written = remote.written_bodies

	for i = 1, #written do
		written[i].WrittenFields = 0
		written[i] = nil
	end
end

-- transforms changed since the last request reach the physics state before the step or query that follows them; a body removed since is NULL by now and no longer dirty
local function send_dirty_poses()
	local dirty = remote.dirty_bodies

	for i = 1, #dirty do
		local body = dirty[i]
		dirty[i] = nil

		if body.TransformDirty then body:SendPose() end
	end
end

local function finish_job()
	job_running = false
	job_time = math.max(control.job_time, job_time * JOB_TIME_DECAY)
	local job_channel = control.channel

	if job_channel.failed ~= 0 then
		error("physics state: " .. ffi.string(job_channel.output, job_channel.output_length), 3)
	end

	job_reply:set(job_channel.output, job_channel.output_length)
	job_finished = true
end

function remote.Sync()
	if not job_running then return end

	threads.lock_mutex(control.mutex)

	while control.pending ~= 0 do
		threads.wait_condition(control.done, control.mutex)
	end

	finish_job()
end

function remote.Poll()
	if not job_running then return true end

	if not threads.try_lock_mutex(control.mutex) then return false end

	if control.pending ~= 0 then
		threads.unlock_mutex(control.mutex)
		return false
	end

	finish_job()
	return true
end

-- how long a job can be expected to keep the physics thread busy: the longest of the recent ones, as steps with and without new contacts differ a lot
function remote.GetJobTime()
	return job_time
end

-- waits for the running job for at most this long and returns whether it is done. A job that is expected to take longer, going by the recent ones, is not waited for at all
function remote.WaitFor(seconds)
	if remote.Poll() then return true end

	if job_time > seconds then return false end

	local deadline = get_time() + seconds

	-- the physics thread holds the mutex while it works, so there is nothing to wait on with a timeout
	while get_time() < deadline do
		threads.sleep(0.05)

		if remote.Poll() then return true end
	end

	return false
end

-- a call now would not wait
function remote.IsIdle()
	return remote.Poll()
end

function remote.TakeReply()
	if not job_finished then return nil end

	job_finished = false
	return job_reply
end

function remote.Tick(op, ...)
	send_dirty_poses()
	remote.Send(op, ...)
end

function remote.Submit()
	assert(not job_running and not job_finished, "the last physics job has not been taken")
	queue, job_queue = job_queue, queue
	queue:reset()
	mark_sent()

	for i = 1, #released_handles do
		job_released_handles[#job_released_handles + 1] = released_handles[i]
		released_handles[i] = nil
	end

	local pointer, length = job_queue:ref()
	local job_channel = control.channel
	job_channel.input = pointer
	job_channel.input_length = length
	control.pending = wire.JOB_PENDING
	job_running = true
	threads.signal_condition(control.work)
	threads.unlock_mutex(control.mutex)
end

function remote.Request(op, ...)
	if job_running then
		control.wanted = 1
		remote.Sync()
		control.wanted = 0
	end

	send_dirty_poses()
	remote.Send(op, ...)
	local pointer, length = queue:ref()
	channel.input = pointer
	channel.input_length = length
	dispatch(channel)
	queue:reset()
	mark_sent()

	if channel.failed ~= 0 then
		error("physics state: " .. ffi.string(channel.output, channel.output_length), 2)
	end

	reply:set(channel.output, channel.output_length)
	return reply
end

function remote.Query(op, ...)
	return remote.Request(op, ...):decode()
end

-- the body rows live in chunks this state allocates and keeps alive; the physics state is told where each chunk is
function remote.NewHandle(body)
	local handle = table.remove(free_handles)

	if not handle then
		next_handle = next_handle + 1
		handle = next_handle
	end

	remote.bodies[handle] = body
	return handle
end

function remote.GetRow(handle)
	local chunk_index = math.floor((handle - 1) / body_rows.CHUNK_SIZE)
	local chunk = chunks[chunk_index]

	if not chunk then
		chunk = body_rows.RowArray(body_rows.CHUNK_SIZE)
		chunks[chunk_index] = chunk
		remote.Send("arena_chunk", chunk_index, tonumber(ffi.cast("uintptr_t", chunk)))
	end

	return chunk[(handle - 1) % body_rows.CHUNK_SIZE]
end

-- a removed body is let go of in the physics state by the next step, its handle and row are reused once the job carrying that step has been taken
function remote.FreeHandle(handle)
	remote.bodies[handle] = nil
	released_handles[#released_handles + 1] = handle
end

function remote.RecycleHandles()
	for i = #job_released_handles, 1, -1 do
		free_handles[#free_handles + 1] = job_released_handles[i]
		job_released_handles[i] = nil
	end
end

function remote.GetOwnerId(entity)
	if entity == nil then return nil end

	local id = owner_ids[entity]

	if not id then
		next_owner_id = next_owner_id + 1
		id = next_owner_id
		owner_ids[entity] = id
		owners[id] = entity
	end

	return id
end

function remote.FindOwnerId(entity)
	return entity and owner_ids[entity] or nil
end

function remote.GetOwner(id)
	return id and owners[id] or nil
end

return remote
