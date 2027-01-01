local ffi = require("ffi")
local threads = import("goluwa/bindings/threads.lua")
local event = import("goluwa/event.lua")
local tasks = import("goluwa/tasks.lua")
local pvars = import("goluwa/cli/pvars.lua")
local thread_pool = {}
thread_pool.inline_threshold = thread_pool.inline_threshold or 16384
local MAX_THREADS = 8
-- workers a background job never takes, so that a file someone waits for does not wait for one of those first
local FOREGROUND_THREADS = 2
local SHUT_DOWN_ERROR = "thread pool was shut down"

if thread_pool.pool then thread_pool.pool:shutdown() end

thread_pool.pool = nil
thread_pool.inflight = {}
thread_pool.inflight_count = 0
thread_pool.queue = {}
thread_pool.queue_head = 1
thread_pool.queue_tail = 0
thread_pool.background = {}
thread_pool.background_head = 1
thread_pool.background_tail = 0
thread_pool.background_inflight = 0
local dispatcher = [[
	local work = ...
	_G.thread_pool_job = true
	local cache = _G.thread_pool_job_cache

	if not cache then
		cache = {}
		_G.thread_pool_job_cache = cache
	end

	local fn = cache[work.source]

	if not fn then
		fn = assert(load(work.source, "=thread_pool_job"))
		cache[work.source] = fn
	end

	return fn(work.input)
]]
local job_meta = {}
job_meta.__index = job_meta
local inline_cache = {}

local function normalize_blob(blob)
	if blob == nil then return nil end

	if type(blob) == "string" then
		return {ptr = ffi.cast("const uint8_t *", blob), len = #blob, owner = blob}
	end

	return {ptr = blob, len = ffi.sizeof(blob), owner = blob}
end

local function on_error(err)
	return debug.traceback(tostring(err), 2)
end

local function finish(job, meta, err, blob)
	job.done = true
	job.meta = meta
	job.err = err
	job.blob = blob
	local callbacks = job.callbacks
	job.callbacks = nil

	if callbacks then
		for i = 1, #callbacks do
			local ok, callback_err = xpcall(callbacks[i], on_error, job)

			if not ok then print("thread_pool callback error:", callback_err) end
		end
	end
end

function thread_pool.GetMaxThreads()
	if _G.thread_pool_job then return 0 end

	return pvars.Get("r_codec_threads")
end

function thread_pool.Shutdown()
	local pool = thread_pool.pool
	-- a callback below can run another job, as a compiled shader does for its pipeline, which nothing would finish anymore
	thread_pool.shutting_down = true

	if pool then
		-- a running job cannot be cancelled and may own memory the caller is about to free, let it finish
		for thread_id = 1, pool.num_threads do
			local job = thread_pool.inflight[thread_id]

			if job then
				local meta, err, blob = pool:wait(thread_id)
				finish(job, meta, err, blob)
			end
		end

		pool:shutdown()
		thread_pool.pool = nil
	end

	for i = thread_pool.queue_head, thread_pool.queue_tail do
		finish(thread_pool.queue[i], nil, SHUT_DOWN_ERROR, nil)
	end

	for i = thread_pool.background_head, thread_pool.background_tail do
		finish(thread_pool.background[i], nil, SHUT_DOWN_ERROR, nil)
	end

	thread_pool.inflight = {}
	thread_pool.inflight_count = 0
	thread_pool.queue = {}
	thread_pool.queue_head = 1
	thread_pool.queue_tail = 0
	thread_pool.background = {}
	thread_pool.background_head = 1
	thread_pool.background_tail = 0
	thread_pool.background_inflight = 0
	thread_pool.shutting_down = false
end

local function has_queued()
	return thread_pool.queue_head <= thread_pool.queue_tail or
		thread_pool.background_head <= thread_pool.background_tail
end

local function pop_job(pool)
	if thread_pool.queue_head <= thread_pool.queue_tail then
		local job = thread_pool.queue[thread_pool.queue_head]
		thread_pool.queue[thread_pool.queue_head] = nil
		thread_pool.queue_head = thread_pool.queue_head + 1
		return job
	end

	if
		thread_pool.background_head <= thread_pool.background_tail and
		thread_pool.background_inflight < math.max(1, pool.num_threads - FOREGROUND_THREADS)
	then
		local job = thread_pool.background[thread_pool.background_head]
		thread_pool.background[thread_pool.background_head] = nil
		thread_pool.background_head = thread_pool.background_head + 1
		thread_pool.background_inflight = thread_pool.background_inflight + 1
		return job
	end
end

local function run_inline(job)
	local fn = inline_cache[job.source]

	if not fn then
		fn = assert(load(job.source, "=thread_pool_job"))
		inline_cache[job.source] = fn
	end

	local ok, meta, blob = xpcall(fn, on_error, job.input)

	if ok then
		finish(job, meta, nil, normalize_blob(blob))
	else
		finish(job, nil, meta, nil)
	end
end

function thread_pool.Update()
	local pool = thread_pool.pool

	if not pool then return end

	-- not with pairs, a callback can run another job, which adds to the table
	for thread_id = 1, pool.num_threads do
		local job = thread_pool.inflight[thread_id]

		if job and pool:is_done(thread_id) then
			thread_pool.inflight[thread_id] = nil
			thread_pool.inflight_count = thread_pool.inflight_count - 1

			if job.background then
				thread_pool.background_inflight = thread_pool.background_inflight - 1
			end

			local meta, err, blob = pool:wait(thread_id)
			finish(job, meta, err, blob)
		end
	end

	while has_queued() do
		local thread_id

		for i = 1, pool.num_threads do
			if not pool:is_busy(i) and pool:is_spawned(i) then
				thread_id = i

				break
			end
		end

		if not thread_id then
			for i = 1, pool.num_threads do
				if not pool:is_busy(i) then
					thread_id = i

					break
				end
			end
		end

		if not thread_id then break end

		local job = pop_job(pool)

		if not job then break end

		pool:submit(thread_id, {source = job.source, input = job.input})
		thread_pool.inflight[thread_id] = job
		thread_pool.inflight_count = thread_pool.inflight_count + 1
	end
end

-- kept out of the JIT: a trace that starts in the loop looking for a free thread goes on, after the break, to
-- index tables with a copy of the loop variable. LuaJIT then takes the loop's stop value from a stack slot the
-- loop no longer owns to decide the array bounds check, and the stores in submit write outside their tables
jit.off(thread_pool.Update)

-- urgent jobs go before everything queued
function thread_pool.Run(source, input, size, urgent, background)
	assert(type(source) == "string", "thread_pool.Run requires a job source string")
	local job = setmetatable({source = source, input = input, background = background, done = false}, job_meta)

	if thread_pool.shutting_down then
		finish(job, nil, SHUT_DOWN_ERROR, nil)
		return job
	end

	local max_threads = thread_pool.GetMaxThreads()
	size = size or (type(input) == "string" and #input) or math.huge

	if max_threads == 0 or size < thread_pool.inline_threshold then
		run_inline(job)
		return job
	end

	local pool = thread_pool.pool

	if not pool then
		pool = threads.new_pool(dispatcher, math.min(max_threads, MAX_THREADS))
		thread_pool.pool = pool
	end

	if urgent then
		thread_pool.queue_head = thread_pool.queue_head - 1
		thread_pool.queue[thread_pool.queue_head] = job
	elseif background then
		thread_pool.background_tail = thread_pool.background_tail + 1
		thread_pool.background[thread_pool.background_tail] = job
	else
		thread_pool.queue_tail = thread_pool.queue_tail + 1
		thread_pool.queue[thread_pool.queue_tail] = job
	end

	thread_pool.Update()
	return job
end

-- for work nothing waits for: runs once nothing else is queued, and leaves some workers free
function thread_pool.RunInBackground(source, input, size)
	return thread_pool.Run(source, input, size, false, true)
end

function job_meta:IsDone()
	return self.done
end

function job_meta:OnDone(callback)
	if self.done then
		callback(self)
		return self
	end

	self.callbacks = self.callbacks or {}
	table.insert(self.callbacks, callback)
	return self
end

function job_meta:Await()
	if not self.done then
		if tasks.GetActiveTask() then
			while not self.done do
				thread_pool.Update()

				if self.done then break end

				tasks.Wait()
			end
		else
			while not self.done do
				thread_pool.Update()

				if self.done then break end

				threads.sleep(1)
			end
		end
	end

	if self.err then error(self.err, 0) end

	return self.meta, self.blob
end

function job_meta:Block()
	while not self.done do
		thread_pool.Update()

		if self.done then break end

		threads.sleep(1)
	end

	if self.err then error(self.err, 0) end

	return self.meta, self.blob
end

pvars.StartGroup("Engine", "Threads", {prefix = "tasks_"})
pvars.Setup2{
	key = "tasks_enabled",
	default = true,
	help = "run loading work as cooperative tasks spread over frames, off runs each one to completion when it starts",
	callback = function(val)
		tasks.enabled = val
	end,
}
-- the callback comes some frames later, after what starts with the engine
tasks.enabled = pvars.Get("tasks_enabled")
pvars.StartGroup("Engine", "Threads", {prefix = "codec_"})
pvars.Setup2{
	key = "r_codec_threads",
	default = math.min(MAX_THREADS, math.max(1, threads.get_thread_count() - 1)),
	type = "number",
	min = 0,
	max = MAX_THREADS,
	integer = true,
	help = "number of worker threads for decoding assets, 0 decodes inline",
	callback = function(val)
		local pool = thread_pool.pool

		if
			pool and
			pool.num_threads ~= val and
			thread_pool.inflight_count == 0 and
			not has_queued()
		then
			thread_pool.Shutdown()
		end
	end,
}
pvars.EndGroup()

event.AddListener("Update", "thread_pool", function()
	if thread_pool.inflight_count > 0 or has_queued() then thread_pool.Update() end
end)

event.AddListener("ShutDown", "thread_pool", function()
	thread_pool.Shutdown()
end)

return thread_pool
