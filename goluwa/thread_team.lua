local threads = import("goluwa/bindings/threads.lua")
local event = import("goluwa/event.lua")
local tasks = import("goluwa/tasks.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local thread_lane = import("goluwa/thread_lane.lua")
-- several threads that work on the same thing at the same time and wait for each other, which the threads of thread_pool.lua cannot do,
-- as some of them can be busy with something else. source is a chunk that gets {input = what Run got, me = which one it is
-- from 0 on, count = how many there are}. If one of them fails it has to see to it that the others do not wait for it
local thread_team = {}
local META = {}
META.__index = META
local teams = table.weak("k")
local MOST = 8

function thread_team.New(source)
	local self = setmetatable({source = thread_lane.Prelude .. source}, META)
	teams[self] = true
	return self
end

-- 1 for those who chose to have no threads. Others than x64 do not see what another thread wrote in the order it did
function thread_team.GetCount()
	if thread_pool.GetMaxThreads() == 0 or jit.arch ~= "x64" then return 1 end

	return math.max(math.min(math.floor(threads.get_thread_count() / 2), MOST), 1)
end

function META:Update()
	local run = self.running

	if not run then return end

	for i = 1, self.pool.num_threads do
		if not self.pool:is_done(i) then return end
	end

	local _, errors = self.pool:wait_all()
	local _, err = next(errors or {})
	run.err, run.done, self.running = err, true, nil
end

-- a task lets the game go on until then
local function wait()
	if tasks.GetActiveTask() then tasks.Wait() else threads.sleep(1) end
end

-- returns once all of them are done
function META:Run(input)
	-- that of another task
	while self.running do
		self:Update()

		if self.running then wait() end
	end

	self.pool = self.pool or threads.new_pool(self.source, thread_team.GetCount())
	local run = {}
	self.running = run

	for i = 1, self.pool.num_threads do
		self.pool:submit(i, {input = input, me = i - 1, count = self.pool.num_threads})
	end

	while not run.done do
		self:Update()

		if not run.done then wait() end
	end

	if run.err then error(run.err, 0) end
end

function META:Shutdown()
	if not self.pool then return end

	if self.running then
		self.pool:wait_all()
		self.running = nil
	end

	self.pool:shutdown()
	self.pool = nil
end

event.AddListener("ShutDown", "thread_team", function()
	for team in pairs(teams) do
		team:Shutdown()
	end
end)

return thread_team
