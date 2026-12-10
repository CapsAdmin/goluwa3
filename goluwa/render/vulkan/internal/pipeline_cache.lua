local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local system = import("goluwa/system.lua")
local startup = import("goluwa/startup.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local event = import("goluwa/event.lua")
local PipelineCache = objects.CreateTemplate("vulkan_pipeline_cache")
local VkPipelineCacheBox = ffi.typeof("$[1]", vulkan.vk.VkPipelineCache)
local SizeBox = ffi.typeof("size_t[1]")
local ByteArray = ffi.typeof("uint8_t[?]")
local HeaderPtr = ffi.typeof("const $*", vulkan.vk.VkPipelineCacheHeaderVersionOne)
local SLOW_PIPELINE_SECONDS = 0.05
local COMPILING_NOTICE_SECONDS = 5

function PipelineCache.GetTime()
	return system.GetTime()
end

function PipelineCache.LogIfSlow(kind, name, start)
	local seconds = system.GetTime() - start

	if seconds >= SLOW_PIPELINE_SECONDS then
		logf(
			"[pipeline] the driver compiled %s pipeline %s in %.0f ms (not in the pipeline cache)\n",
			kind,
			tostring(name),
			seconds * 1000
		)
	end
end

local function address(pointer)
	return tostring(ffi.cast("uint64_t", ffi.cast("uintptr_t", pointer)))
end

-- vkCreateGraphicsPipelines and vkCreateComputePipelines block for as long as the driver compiles, so they run on a worker thread and the
-- pipeline is waited for when it is bound
local CREATE_JOB = [[
	local ffi = require("ffi")
	local input = ...
	local create = ffi.cast("int (*)(void *, void *, uint32_t, const void *, const void *, void *)", input.create)

	if input.ray_tracing then
		local create_ray_tracing = ffi.cast("int (*)(void *, void *, void *, uint32_t, const void *, const void *, void *)", input.create)
		create = function(device, cache, count, info, allocator, out)
			return create_ray_tracing(device, nil, cache, count, info, allocator, out)
		end
	end

	local function handle(text)
		return ffi.cast("void *", loadstring("return " .. text)())
	end

	local get_time = import("goluwa/bindings/time.lua")
	local start = get_time()
	local result = create(handle(input.device), handle(input.cache), 1, handle(input.info), nil, handle(input.out))

	if result ~= 0 then error("failed to create pipeline: VkResult " .. result) end

	return (get_time() - start) * 1000
]]

function PipelineCache:RunCreate(create, info, out, kind, name, shader_modules)
	if self.device.capture_pipeline_statistics then
		info[0].flags = bit.bor(
			info[0].flags,
			vulkan.vk.VkPipelineCreateFlagBits.VK_PIPELINE_CREATE_CAPTURE_STATISTICS_BIT_KHR
		)
	end

	local job = thread_pool.Run(
		CREATE_JOB,
		{
			create = tonumber(ffi.cast("uintptr_t", ffi.cast("void *", create))),
			device = address(self.device.ptr[0]),
			cache = address(self.ptr[0]),
			info = address(info),
			out = address(out),
			ray_tracing = kind == "ray_tracing",
		},
		math.huge,
		true
	)
	local shaders = {}

	for _, module in pairs(shader_modules) do
		shaders[#shaders + 1] = module:GetCachePath()
	end

	table.sort(shaders)
	job.pipeline_kind = kind
	job.pipeline_name = name
	job.pipeline_shaders = shaders
	self:AddJob(job)
	return job
end

function PipelineCache:WaitForJob(job, kind, name)
	local start = system.GetTime()

	while not job:IsDone() and system.GetTime() - start < COMPILING_NOTICE_SECONDS do
		thread_pool.Update()
	end

	if not job:IsDone() then
		logf(
			"[pipeline] the driver is compiling %s pipeline %s, this can take a while...\n",
			kind,
			tostring(name)
		)
	end

	local milliseconds = job:Block()
	startup.Add("pipeline: " .. kind .. " wait", start)

	if milliseconds >= 50 then
		logf(
			"[pipeline] the driver compiled %s pipeline %s in %.0f ms (not in the pipeline cache)\n",
			kind,
			tostring(name),
			milliseconds
		)
	end
end

local function is_compatible(device, data)
	if #data < ffi.sizeof(vulkan.vk.VkPipelineCacheHeaderVersionOne) then
		return false
	end

	local header = ffi.cast(HeaderPtr, data)
	local properties = device.physical_device:GetProperties()
	return header.headerVersion == vulkan.vk.VkPipelineCacheHeaderVersion.VK_PIPELINE_CACHE_HEADER_VERSION_ONE and
		header.vendorID == properties.vendorID and
		header.deviceID == properties.deviceID and
		ffi.string(header.pipelineCacheUUID, 16) == ffi.string(properties.pipelineCacheUUID, 16)
end

function PipelineCache.New(device, initial_data)
	if initial_data and not is_compatible(device, initial_data) then
		logn("[vulkan] ignoring pipeline cache from another device or driver")
		initial_data = nil
	end

	local ptr = VkPipelineCacheBox()
	vulkan.assert(
		vulkan.lib.vkCreatePipelineCache(
			device.ptr[0],
			vulkan.vk.s.PipelineCacheCreateInfo{
				initialDataSize = initial_data and #initial_data or 0,
				pInitialData = initial_data and ffi.cast("const void*", initial_data) or nil,
			},
			nil,
			ptr
		),
		"failed to create pipeline cache"
	)
	return PipelineCache:CreateObject{
		device = device,
		ptr = ptr,
		generation = 0,
		jobs = {},
		held_releases = {},
	}
end

do
	local function on_job_done(job)
		local cache = job.pipeline_cache
		cache.generation = cache.generation + 1

		if not cache:HasJobsInFlight() and cache.held_releases[1] then
			local held = cache.held_releases
			cache.held_releases = {}

			for _, callback in ipairs(held) do
				cache.device:DeferRelease(callback)
			end
		end

		event.Call("PipelineCompiled", job)
	end

	function PipelineCache:AddJob(job)
		job.pipeline_cache = self
		table.insert(self.jobs, job)
		job:OnDone(on_job_done)
	end
end

function PipelineCache:HasJobsInFlight()
	local jobs = self.jobs

	for i = #jobs, 1, -1 do
		if jobs[i]:IsDone() then table.remove(jobs, i) end
	end

	return #jobs > 0
end

function PipelineCache:GetDataSize()
	local size = SizeBox()
	vulkan.assert(
		vulkan.lib.vkGetPipelineCacheData(self.device.ptr[0], self.ptr[0], size, nil),
		"failed to get pipeline cache size"
	)
	return tonumber(size[0])
end

function PipelineCache:GetData()
	local size = SizeBox()

	while true do
		vulkan.assert(
			vulkan.lib.vkGetPipelineCacheData(self.device.ptr[0], self.ptr[0], size, nil),
			"failed to get pipeline cache size"
		)
		local data = ByteArray(size[0])
		local result = vulkan.lib.vkGetPipelineCacheData(self.device.ptr[0], self.ptr[0], size, data)

		-- pipelines compiling on other threads can grow the cache between the size query and the read
		if bit.tobit(result) ~= vulkan.vk.VkResult.VK_INCOMPLETE then
			vulkan.assert(result, "failed to get pipeline cache data")
			return ffi.string(data, size[0])
		end
	end
end

function PipelineCache:OnRemove()
	for _, job in ipairs(self.jobs) do
		pcall(job.Block, job)
	end

	if self.device:IsValid() then
		vulkan.lib.vkDestroyPipelineCache(self.device.ptr[0], self.ptr[0], nil)
	end
end

return PipelineCache:Register()
