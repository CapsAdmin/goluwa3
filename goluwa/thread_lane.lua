local threads = import("goluwa/bindings/threads.lua")
local event = import("goluwa/event.lua")
local thread_pool = import("goluwa/thread_pool.lua")
-- a thread of its own for jobs that share what takes long to load, one after the other. The jobs of thread_pool.lua run on any of
-- its threads, each of which would load it again. source is a chunk that gets the input of a job and returns its result and
-- a blob, and what it imports stays loaded until Reset
local thread_lane = {}
-- files are found and lua is compiled as in the game, and nothing in there starts threads of its own
local PRELUDE = [[
	if not _G.thread_pool_job then
		_G.thread_pool_job = true
		import("goluwa/jit/options.lua").SetOptimized()
		local vfs = import("goluwa/vfs.lua")
		vfs.Mount("os:" .. vfs.GetStorageDirectory("working_directory"))
		vfs.MountAddons(vfs.GetStorageDirectory("root") .. "addons/")
	end

]]
local META = {}
META.__index = META
local lanes = table.weak("k")
-- those with something to do stay until it is done
local busy = {}

function thread_lane.New(source)
	local self = setmetatable({source = PRELUDE .. source, queue = {}}, META)
	lanes[self] = true
	return self
end

-- not for those who chose to have no threads
function thread_lane.IsAvailable()
	return thread_pool.GetMaxThreads() > 0
end

-- done(result, err, blob) is called on this thread. It returns true to keep the blob, which it then has to give to threads.release_blob. The job
-- returned can be cancelled, then it is not called
function META:Run(input, done)
	local job = {input = input, done = done}
	table.insert(self.queue, job)
	busy[self] = true
	self:Update()
	return job
end

-- one that runs already ends, but nobody is told
function META:Cancel(job)
	job.done = nil

	for i, other in ipairs(self.queue) do
		if other == job then
			table.remove(self.queue, i)
			return
		end
	end
end

-- what the thread has loaded is out of date
function META:Reset()
	self.is_old = true
	self:Update()
end

function META:IsIdle()
	return not self.running and not self.queue[1]
end

function META:Update()
	local job = self.running

	if job then
		if not self.pool:is_done(1) then return end

		self.running = nil
		local result, err, blob = self.pool:wait(1)
		local is_kept = job.done and job.done(result, err, blob)

		if blob and not is_kept then threads.release_blob(blob) end

		-- the callback can have run another
		if self.running then return end
	end

	if self.is_old then
		self.is_old = nil
		self:Shutdown()
	end

	if self.queue[1] then
		self.pool = self.pool or threads.new_pool(self.source, 1)
		self.running = table.remove(self.queue, 1)
		self.pool:submit(1, self.running.input)
	else
		busy[self] = nil
	end
end

function META:Shutdown()
	if not self.pool then return end

	if self.running then
		self.pool:wait(1)
		self.running = nil
	end

	self.pool:shutdown()
	self.pool = nil
end

event.AddListener("Update", "thread_lane", function()
	-- a callback can make others busy, which must not be while going through them
	local now = {}

	for lane in pairs(busy) do
		now[#now + 1] = lane
	end

	for _, lane in ipairs(now) do
		lane:Update()
	end
end)

event.AddListener("ShutDown", "thread_lane", function()
	for lane in pairs(lanes) do
		lane.queue = {}
		lane:Shutdown()
	end
end)

return thread_lane
