-- what the test runner may use of the machine's memory and of the gpu's. a file is only started next to others when what
-- it took the last time it ran fits beside what they took, as the sum of 16 render files is more than most gpus have and
-- running out fails tests at random
local system = import("goluwa/system.lua")
local test_budget = {}
local GB = 1024 ^ 3
local MIN_MEMORY_HEADROOM = 4 * GB
local MAX_MEMORY_SHARE = 0.5
local MIN_GPU_HEADROOM = 1 * GB
local GPU_HEADROOM_SHARE = 1 / 8
-- a file that took less than the last time is not trusted at once, it may have been interrupted or skipped tests
local DECAY = 0.9
-- of files that have not been measured, by what their source calls
local UNKNOWN_COSTS = {
	{pattern = "Test3D", memory = 2 * GB, gpu_memory = 2.5 * GB},
	{pattern = "Test2D", memory = 0.75 * GB, gpu_memory = 0.75 * GB},
	{pattern = "", memory = 0.5 * GB, gpu_memory = 0},
}
local Budget = {}
Budget.__index = Budget

local function get_free_memory()
	local info = system.GetMemoryInfo()

	if not info then return nil end

	return info.limit - info.used, info.limit
end

-- config.memory and config.gpu_memory are limits in bytes, by default they come from what there is and what is free of it.
-- config.get_free_memory and config.get_free_gpu_memory return how much is free and how much there is, nil if unknown
function test_budget.New(config)
	local self = setmetatable({running = {}, costs = config.costs or {}}, Budget)
	self.get_free_memory = config.get_free_memory or get_free_memory
	self.get_free_gpu_memory = config.get_free_gpu_memory or function() end
	local free, total = self.get_free_memory()

	if free then
		self.memory = config.memory or
			math.max(math.min(free - MIN_MEMORY_HEADROOM, total * MAX_MEMORY_SHARE), 0)
	end

	local gpu_free, gpu_total = self.get_free_gpu_memory()

	if gpu_free then
		self.gpu_headroom = math.max(MIN_GPU_HEADROOM, gpu_total * GPU_HEADROOM_SHARE)
		self.gpu_memory = config.gpu_memory or math.max(gpu_free - self.gpu_headroom, 0)
	end

	self:Refresh()
	return self
end

-- asks again how much is free, before files are started
function Budget:Refresh()
	self.free_memory = self.get_free_memory()
	self.free_gpu_memory = self.get_free_gpu_memory()
end

function Budget:GetCost(name, source)
	local cost = self.costs[name]

	if not cost then
		for _, guess in ipairs(UNKNOWN_COSTS) do
			if source:find(guess.pattern, 1, true) then
				cost = guess

				break
			end
		end
	end

	return {
		memory = cost.memory,
		gpu_memory = cost.gpu_memory,
		alone = source:find("T.RunAlone()", 1, true) ~= nil,
	}
end

-- cost is what the file is expected to take, job.memory what its process takes now
function Budget:Fits(cost)
	if not next(self.running) then return true end

	if cost.alone or next(self.running).cost.alone then return false end

	if self.memory then
		local expected, missing = 0, 0

		for job in pairs(self.running) do
			expected = expected + math.max(job.cost.memory, job.memory)
			missing = missing + math.max(job.cost.memory - job.memory, 0)
		end

		if expected + cost.memory > self.memory then return false end

		-- other programs take from it as well
		if self.free_memory - missing - cost.memory < MIN_MEMORY_HEADROOM then
			return false
		end
	end

	if self.gpu_memory and cost.gpu_memory > 0 then
		local expected = 0

		for job in pairs(self.running) do
			expected = expected + job.cost.gpu_memory
		end

		if expected + cost.gpu_memory > self.gpu_memory then return false end

		if self.free_gpu_memory - cost.gpu_memory < self.gpu_headroom then
			return false
		end
	end

	return true
end

function Budget:Start(job)
	job.memory = 0
	job.peak_memory = 0
	self.running[job] = true
end

function Budget:SetMemory(job, bytes)
	job.memory = bytes
	job.peak_memory = math.max(job.peak_memory, bytes)
end

-- complete is whether all of the file ran, gpu_memory is nil when it can't tell
function Budget:Finish(job, complete, gpu_memory)
	self.running[job] = nil

	if not complete and not self.costs[job.test_name] then return end

	if job.peak_memory == 0 then return end

	local old = self.costs[job.test_name] or {memory = 0, gpu_memory = 0}
	local decay = complete and DECAY or 1
	self.costs[job.test_name] = {
		memory = math.max(job.peak_memory, old.memory * decay),
		gpu_memory = gpu_memory and
			math.max(gpu_memory, old.gpu_memory * decay) or
			old.gpu_memory,
	}
end

return test_budget
