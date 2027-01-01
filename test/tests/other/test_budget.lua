local T = import("test/environment.lua")
local test_budget = import("goluwa/test_budget.lua")
local GB = 1024 ^ 3

local function create(memory, gpu_memory)
	local free = {memory = memory * GB, gpu_memory = gpu_memory and gpu_memory * GB}
	local budget = test_budget.New{
		get_free_memory = function()
			return free.memory, 64 * GB
		end,
		get_free_gpu_memory = function()
			return free.gpu_memory, 24 * GB
		end,
	}
	return budget, free
end

local function start(budget, name, memory, gpu_memory)
	local job = {test_name = name, cost = {memory = memory * GB, gpu_memory = gpu_memory * GB}}
	budget:Start(job)
	return job
end

T.Test("test files only run at once while what they take fits", function()
	local budget = create(50, 23)
	T(budget.memory)["=="](32 * GB)
	T(budget.gpu_memory)["=="](20 * GB)
	local render, other = {memory = 2 * GB, gpu_memory = 3 * GB}, {memory = 2 * GB, gpu_memory = 0}
	local jobs = {}

	while budget:Fits(render) do
		jobs[#jobs + 1] = start(budget, "render" .. #jobs, 2, 3)
	end

	T(#jobs)["=="](6)
	T(budget:Fits(other))["=="](true)
	budget:Finish(jobs[1], true, 3 * GB)
	T(budget:Fits(render))["=="](true)
end)

T.Test("test files wait while other programs have the memory, but one always runs", function()
	local budget, free = create(50, 23)
	free.memory, free.gpu_memory = 5 * GB, 1 * GB
	budget:Refresh()
	local render, other = {memory = 2 * GB, gpu_memory = 3 * GB}, {memory = 0.5 * GB, gpu_memory = 0}
	T(budget:Fits(render))["=="](true)
	local job = start(budget, "render", 2, 3)
	budget:SetMemory(job, 2 * GB)
	T(budget:Fits(render))["=="](false)
	T(budget:Fits(other))["=="](true)
	-- what the running one has yet to take is not free either
	budget:SetMemory(job, 1 * GB)
	T(budget:Fits(other))["=="](false)
end)

T.Test("a test file that runs alone waits for the others, and they for it", function()
	local budget = create(50, 23)
	local alone = budget:GetCost("a", "T.Run" .. "Alone()")
	T(alone.alone)["=="](true)
	local other = budget:GetCost("b", "")
	T(other.alone)["=="](false)
	local job = {test_name = "b", cost = other}
	budget:Start(job)
	T(budget:Fits(alone))["=="](false)
	T(budget:Fits(other))["=="](true)
	budget:Finish(job, true)
	T(budget:Fits(alone))["=="](true)
	budget:Start{test_name = "a", cost = alone}
	T(budget:Fits(other))["=="](false)
end)

T.Test("the next run knows what a test file took", function()
	local budget = create(50)
	T(budget:GetCost("a", "T.Test" .. "3D(").gpu_memory)[">"](GB)
	T(budget:GetCost("a", "T.Test(").gpu_memory)["=="](0)
	local job = start(budget, "a", 2, 2)
	budget:SetMemory(job, 4 * GB)
	budget:SetMemory(job, 1 * GB)
	budget:Finish(job, true, 3 * GB)
	T(budget:GetCost("a", "").memory)["=="](4 * GB)
	T(budget:GetCost("a", "").gpu_memory)["=="](3 * GB)
	-- killed early, which says nothing about the rest
	job = start(budget, "a", 2, 2)
	budget:SetMemory(job, 1 * GB)
	budget:Finish(job, false)
	T(budget:GetCost("a", "").memory)["=="](4 * GB)
	T(budget:GetCost("a", "").gpu_memory)["=="](3 * GB)
end)
