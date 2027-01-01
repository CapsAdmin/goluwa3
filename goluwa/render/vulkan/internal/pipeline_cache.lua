local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local system = import("goluwa/system.lua")
local startup = import("goluwa/startup.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local event = import("goluwa/event.lua")
local crypto = import("goluwa/crypto.lua")
local fs = import("goluwa/filesystem/fs.lua")
local PipelineCache = objects.CreateTemplate("vulkan_pipeline_cache")
local COMPILING_NOTICE_SECONDS = 5
-- drivers match cached pipelines without fully hashing descriptor set layouts, so bump this when layout semantics change
local LAYOUT_VERSION = 3
local CREATE_JOB = [[return import("goluwa/render/vulkan/internal/pipeline_cache_job.lua")(...)]]

local function address(pointer)
	return tonumber(ffi.cast("uintptr_t", ffi.cast("void *", pointer)))
end

-- state is what tells pipelines with the same shaders apart, if the driver does not, see pipeline_cache_job.lua
function PipelineCache:RunCreate(create, info, out, kind, name, shader_modules, state)
	if self.device.capture_pipeline_statistics then
		info[0].flags = bit.bor(
			info[0].flags,
			vulkan.vk.VkPipelineCreateFlagBits.VK_PIPELINE_CREATE_CAPTURE_STATISTICS_BIT_KHR
		)
	end

	local shaders = {}

	for _, module in pairs(shader_modules) do
		shaders[#shaders + 1] = module:GetCachePath()
	end

	table.sort(shaders)
	self.temp_serial = self.temp_serial + 1
	local binaries = self.binary_functions or {}
	local job = thread_pool.Run(
		CREATE_JOB,
		{
			create = address(create),
			create_cache = address(vulkan.lib.vkCreatePipelineCache),
			get_cache_data = address(vulkan.lib.vkGetPipelineCacheData),
			destroy_cache = address(vulkan.lib.vkDestroyPipelineCache),
			device = address(self.device.ptr[0]),
			info = address(info),
			out = address(out),
			ray_tracing = kind == "ray_tracing",
			path = self.directory .. kind .. "_" .. crypto.CRC32(table.concat(shaders, "\0") .. (state or "")),
			temp_suffix = "." .. self.process_tag .. "_" .. self.temp_serial .. ".tmp",
			get_key = binaries.get_key,
			create_binaries = binaries.create_binaries,
			get_binary_data = binaries.get_binary_data,
			destroy_binary = binaries.destroy_binary,
			release_captured = binaries.release_captured,
		},
		math.huge,
		true
	)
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

	local is_slow = not job:IsDone()

	if is_slow then
		event.Call("PipelineWait", true, system.GetTime() - start)
		logf(
			"[pipeline] the driver is compiling %s pipeline %s, this can take a while...\n",
			kind,
			tostring(name)
		)
	end

	local milliseconds = job:Block()

	if is_slow then event.Call("PipelineWait", false, system.GetTime() - start) end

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

function PipelineCache.New(device, directory)
	local properties = device.physical_device:GetProperties()
	local uuid = ffi.string(properties.pipelineCacheUUID, 16):gsub(".", function(c)
		return ("%02x"):format(c:byte())
	end)
	local binary_functions

	if device.pipeline_binaries_supported then
		binary_functions = {
			get_key = address(device:GetExtension("vkGetPipelineKeyKHR")),
			create_binaries = address(device:GetExtension("vkCreatePipelineBinariesKHR")),
			get_binary_data = address(device:GetExtension("vkGetPipelineBinaryDataKHR")),
			destroy_binary = address(device:GetExtension("vkDestroyPipelineBinaryKHR")),
			release_captured = address(device:GetExtension("vkReleaseCapturedPipelineDataKHR")),
		}
	end

	directory = (
		"%s%d_%x_%x_%s/"
	):format(directory, LAYOUT_VERSION, properties.vendorID, properties.deviceID, uuid)
	assert(fs.create_directory_recursive(directory))
	return PipelineCache:CreateObject{
		device = device,
		binary_functions = binary_functions,
		directory = directory,
		process_tag = tostring(system.GetTimeNS()):strip_suffix("ULL"),
		temp_serial = 0,
		jobs = {},
		held_releases = {},
	}
end

do
	local function on_job_done(job)
		local cache = job.pipeline_cache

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

function PipelineCache:OnRemove()
	for _, job in ipairs(self.jobs) do
		pcall(job.Block, job)
	end
end

return PipelineCache:Register()
