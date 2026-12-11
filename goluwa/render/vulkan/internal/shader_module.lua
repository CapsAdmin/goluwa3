local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local slang = import("goluwa/bindings/slang.lua")
local fs = import("goluwa/filesystem/fs.lua")
local threads = import("goluwa/bindings/threads.lua")
local crypto = import("goluwa/crypto.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local spirv_cache = import("goluwa/render/vulkan/internal/spirv_cache.lua")
local ray_query_emulation = import("goluwa/render/vulkan/internal/ray_query_emulation.lua")
local ShaderModule = objects.CreateTemplate("vulkan_shader_module")
local dump_glsl
local shader_module_cache = setmetatable({}, {__mode = "k"})
local VkShaderModuleBox = ffi.typeof("$[1]", vulkan.vk.VkShaderModule)

local function get_device_cache(device)
	local cache = shader_module_cache[device]

	if not cache then
		cache = {}
		shader_module_cache[device] = cache
	end

	return cache
end

do
	local dump_dir = "./storage/shader_source/"
	local enabled = os.getenv("GOLUWA_DUMP_SHADERS") == "1"
	local extensions = {
		vertex = "vert",
		fragment = "frag",
		compute = "comp",
		geometry = "geom",
		tess_control = "tesc",
		tess_evaluation = "tese",
		raygeneration = "rgen",
		closesthit = "rchit",
		miss = "rmiss",
		anyhit = "rahit",
		intersection = "rint",
		callable = "rcall",
		task = "task",
		mesh = "mesh",
	}
	local written = {}

	function dump_glsl(glsl, type, name)
		if not enabled then return end

		local base = (name or "unnamed"):gsub("[^%w_%-]", "_")
		local path = dump_dir .. base .. "." .. (extensions[type] or type)

		if written[path] == glsl then return end

		if written[path] then
			path = dump_dir .. base .. "_" .. crypto.CRC32(glsl) .. "." .. (
					extensions[type] or
					type
				)
		end

		written[path] = glsl
		fs.create_directory_recursive(dump_dir)
		fs.write_file(path, glsl)
	end
end

-- slang emits the EXT reorder instructions unless told otherwise, and the device prefers NV
local NV_REORDER_CAPABILITIES = {"spvShaderInvocationReorderNV"}
local SLANG_JOB = [[
	local ffi = require("ffi")
	local input = ...
	local slang = import("goluwa/bindings/slang.lua")

	if not slang.initialized then slang.Initialize(ffi.load(input.library)) end

	local spirv_cache = import("goluwa/render/vulkan/internal/spirv_cache.lua")
	local get_time = import("goluwa/bindings/time.lua")
	local start = get_time()
	local data, size, waited = spirv_cache.Compile(input.path, input.keyed_source, input.glsl, input.type, input.capabilities)
	return {milliseconds = (get_time() - start) * 1000, waited = waited}, ffi.string(data, size)
]]

local function create_vulkan_module(record)
	vulkan.assert(
		vulkan.lib.vkCreateShaderModule(
			record.device.ptr[0],
			vulkan.vk.s.ShaderModuleCreateInfo{
				codeSize = record.spirv_size,
				pCode = ffi.cast("const uint32_t*", record.spirv),
				flags = 0,
			},
			nil,
			record.ptr
		),
		"failed to create shader module"
	)
end

local function forget_record(record)
	local device_cache = shader_module_cache[record.device]
	local type_cache = device_cache and device_cache[record.type]

	if type_cache and type_cache[record.glsl] == record then
		type_cache[record.glsl] = nil

		if not next(type_cache) then device_cache[record.type] = nil end

		if not next(device_cache) then shader_module_cache[record.device] = nil end
	end
end

local function on_compiled(job)
	local record = job.shader_record
	record.job = nil

	if job.err then
		record.err = job.err
		forget_record(record)
		logf(
			"[shader] slang could not compile %s %s:%s\n",
			record.name or "unnamed",
			record.type,
			tostring(job.err)
		)
	else
		local blob = job.blob
		record.spirv_size = blob.len
		record.spirv = ffi.new("uint8_t[?]", blob.len)
		ffi.copy(record.spirv, blob.ptr, blob.len)
		threads.release_blob(blob)

		if job.meta.waited then
			logf(
				"[shader] waited %d ms for another process to compile %s %s\n",
				job.meta.waited,
				record.name or "unnamed",
				record.type
			)
		else
			logf(
				"[shader] slang compiled %s %s to spir-v %s (%d bytes of glsl) in %.0f ms\n",
				record.name or "unnamed",
				record.type,
				record.path:match("([^/]+)%.spv$"),
				#record.glsl,
				job.meta.milliseconds
			)
		end

		if not record.removed and record.device:IsValid() then
			create_vulkan_module(record)
		end
	end

	local waiters = record.waiters
	record.waiters = nil

	for i = 1, #waiters, 2 do
		waiters[i](waiters[i + 1])
	end
end

local function get_or_create_cached_module(device, glsl, type, name)
	local device_cache = get_device_cache(device)
	local type_cache = device_cache[type]

	if not type_cache then
		type_cache = {}
		device_cache[type] = type_cache
	end

	local record = type_cache[glsl]

	if record then return record end

	dump_glsl(glsl, type, name)
	local capabilities = device.ray_reorder == "nv" and NV_REORDER_CAPABILITIES or nil
	local keyed_source = capabilities and capabilities[1] .. "\0" .. glsl or glsl
	local path = spirv_cache.GetPath(keyed_source, type)
	record = {
		ptr = VkShaderModuleBox(),
		device = device,
		type = type,
		glsl = glsl,
		name = name,
		ref_count = 0,
		path = path,
	}
	type_cache[glsl] = record
	local spirv_data, spirv_size = spirv_cache.Load(path, keyed_source)

	if spirv_data then
		record.spirv = spirv_data
		record.spirv_size = spirv_size
		create_vulkan_module(record)
		return record
	end

	if spirv_size ~= "not cached" then
		logf(
			"[shader] the cached spir-v of %s %s is not used: %s\n",
			name or "unnamed",
			type,
			spirv_size
		)
	end

	record.waiters = {}
	record.job = thread_pool.Run(
		SLANG_JOB,
		{
			library = slang.library_path,
			path = path,
			keyed_source = keyed_source,
			glsl = glsl,
			type = type,
			capabilities = capabilities,
		},
		#glsl,
		true
	)
	record.job.shader_record = record
	record.job:OnDone(on_compiled)
	return record
end

function ShaderModule.New(device, glsl, type, name)
	if
		device.ray_query_emulated and
		glsl:find("RaytracingAccelerationStructure", 1, true)
	then
		glsl = ray_query_emulation.Rewrite(glsl)
	end

	local record = get_or_create_cached_module(device, glsl, type, name)
	record.ref_count = record.ref_count + 1
	return ShaderModule:CreateObject{ptr = record.ptr, device = device, cache_record = record}
end

do
	local function on_module_ready(pending)
		pending.count = pending.count - 1

		if pending.count == 0 then pending.callback(pending.arg) end
	end

	function ShaderModule.WhenReady(modules, callback, arg)
		local pending = {count = 0, callback = callback, arg = arg}

		for _, module in pairs(modules) do
			local record = module.cache_record

			if record and record.job then
				pending.count = pending.count + 1
				list.insert(record.waiters, on_module_ready)
				list.insert(record.waiters, pending)
			end
		end

		if pending.count == 0 then callback(arg) end
	end
end

function ShaderModule:GetError()
	return self.cache_record and self.cache_record.err
end

function ShaderModule:Wait()
	local record = self.cache_record

	if record and record.job then record.job:Block() end

	if record and record.err then error(record.err, 0) end
end

function ShaderModule.FromSPIRV(device, spirv_data, spirv_size)
	local ptr = VkShaderModuleBox()
	vulkan.assert(
		vulkan.lib.vkCreateShaderModule(
			device.ptr[0],
			vulkan.vk.s.ShaderModuleCreateInfo{
				codeSize = spirv_size,
				pCode = ffi.cast("const uint32_t*", spirv_data),
				flags = 0,
			},
			nil,
			ptr
		),
		"failed to create shader module from SPIR-V"
	)
	return ShaderModule:CreateObject{ptr = ptr, device = device}
end

function ShaderModule:GetCachePath()
	return self.cache_record and self.cache_record.path
end

function ShaderModule:Data()
	local record = self.cache_record

	if not record then return nil, 0 end

	return record.spirv, record.spirv_size
end

do
	local OP_DECORATE = 71
	local OP_VARIABLE = 59
	local DECORATION_LOCATION = 30
	local STORAGE_CLASS_INPUT = 1

	function ShaderModule:GetInputLocations()
		local record = self.cache_record

		if record.input_locations then return record.input_locations end

		local words = ffi.cast("const uint32_t *", record.spirv)
		local count = record.spirv_size / 4
		local locations = {}
		local inputs = {}
		local i = 5

		while i < count do
			local word_count = bit.rshift(words[i], 16)
			local opcode = bit.band(words[i], 0xffff)

			if opcode == OP_DECORATE and words[i + 2] == DECORATION_LOCATION then
				locations[words[i + 1]] = words[i + 3]
			elseif opcode == OP_VARIABLE and words[i + 3] == STORAGE_CLASS_INPUT then
				inputs[words[i + 2]] = true
			end

			i = i + word_count
		end

		local input_locations = {}

		for id in pairs(inputs) do
			if locations[id] then input_locations[locations[id]] = true end
		end

		record.input_locations = input_locations
		return input_locations
	end
end

function ShaderModule:OnRemove()
	local record = self.cache_record

	if not record then
		if self.device:IsValid() then
			local device = self.device
			local device_ptr = device.ptr[0]
			local shader_module_ptr = self.ptr[0]
			self.ptr[0] = nil

			device:DeferPipelineRelease(function()
				vulkan.lib.vkDestroyShaderModule(device_ptr, shader_module_ptr, nil)
			end)
		end

		return
	end

	self.cache_record = nil
	record.ref_count = math.max((record.ref_count or 1) - 1, 0)

	if record.ref_count > 0 then return end

	forget_record(record)

	if record.job then
		record.removed = true
		return
	end

	if record.device:IsValid() then
		local device = record.device
		local device_ptr = device.ptr[0]
		local shader_module_ptr = record.ptr[0]
		record.ptr[0] = nil

		device:DeferPipelineRelease(function()
			vulkan.lib.vkDestroyShaderModule(device_ptr, shader_module_ptr, nil)
		end)
	end
end

return ShaderModule:Register()
