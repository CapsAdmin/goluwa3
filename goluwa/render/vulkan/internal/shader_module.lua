local startup = import("goluwa/startup.lua")
local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local slang = import("goluwa/bindings/slang.lua")
local fs = import("goluwa/filesystem/fs.lua")
local threads = import("goluwa/bindings/threads.lua")
local crypto = import("goluwa/crypto.lua")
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

local shaders_disk_cache_dir = "./storage/cache/shaders/"
local shaders_disk_cache_dir_ready = false
local CACHE_MAGIC = "GLWSPV01"
local CACHE_HEADER = ffi.typeof("struct { char magic[8]; uint32_t spirv_size; uint32_t glsl_size; }")
local CACHE_HEADER_PTR = ffi.typeof("const $ *", CACHE_HEADER)
local CACHE_HEADER_SIZE = ffi.sizeof(CACHE_HEADER)
local SPIRV_MAGIC = 0x07230203

local function ensure_disk_cache_dir()
	if shaders_disk_cache_dir_ready then return end

	fs.create_directory_recursive(shaders_disk_cache_dir)
	shaders_disk_cache_dir_ready = true
end

local function get_source_key(glsl)
	return slang.identity .. (slang.debug_info and ":debug" or "") .. "\0" .. glsl
end

local function disk_cache_path(glsl, shader_type)
	local key = shader_type .. "|" .. get_source_key(glsl)
	return shaders_disk_cache_dir .. crypto.CRC32(key) .. "_" .. #key .. ".spv"
end

local function load_disk_cache(path, glsl)
	if not fs.is_file(path) then return nil, "not cached" end

	local data = fs.read_file(path)

	if not data or #data < CACHE_HEADER_SIZE then return nil, "file is truncated" end

	local header = ffi.cast(CACHE_HEADER_PTR, data)

	if ffi.string(header.magic, 8) ~= CACHE_MAGIC then
		return nil, "unknown format"
	end

	local spirv_size = header.spirv_size
	local glsl_size = header.glsl_size

	if #data ~= CACHE_HEADER_SIZE + spirv_size + glsl_size then
		return nil, "file is truncated"
	end

	if spirv_size < 20 or spirv_size % 4 ~= 0 then
		return nil, "invalid spir-v size"
	end

	local source_key = get_source_key(glsl)

	if
		glsl_size ~= #source_key or
		data:sub(CACHE_HEADER_SIZE + spirv_size + 1) ~= source_key
	then
		return nil,
		"made from other source or by another slang, a hash collision or a stale file"
	end

	local copy = ffi.new("uint8_t[?]", spirv_size)
	ffi.copy(copy, ffi.cast("const uint8_t *", data) + CACHE_HEADER_SIZE, spirv_size)

	if ffi.cast("const uint32_t *", copy)[0] ~= SPIRV_MAGIC then
		return nil, "invalid spir-v"
	end

	return copy, spirv_size
end

local legacy_removed = false

local function remove_legacy_files()
	if legacy_removed then return end

	legacy_removed = true
	local count = 0

	for _, name in ipairs(fs.get_files(shaders_disk_cache_dir) or {}) do
		if name:find("^%d+%.spv$") and os.remove(shaders_disk_cache_dir .. name) then
			count = count + 1
		end
	end

	if count > 0 then
		logf("[shader] removed %d cached shaders of the old format\n", count)
	end
end

-- written to a temporary file and renamed, so a reader (another process, a test worker) never
-- sees half a file
local function save_disk_cache(path, glsl, spirv_data, spirv_size)
	ensure_disk_cache_dir()
	remove_legacy_files()
	local header = CACHE_HEADER()
	ffi.copy(header.magic, CACHE_MAGIC, 8)
	header.spirv_size = spirv_size
	header.glsl_size = #get_source_key(glsl)
	local temp_path = path .. "." .. tostring(spirv_data):gsub("%W", "") .. ".tmp"
	local ok = fs.write_file(
		temp_path,
		ffi.string(header, CACHE_HEADER_SIZE) .. ffi.string(spirv_data, spirv_size) .. get_source_key(glsl)
	)

	if ok and os.rename(temp_path, path) then return end

	logf("[shader] could not write %s\n", path)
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

-- processes that miss the cache together (test workers, a client and its server) would all compile the same shader, so the
-- first takes a lock directory next to the cache file and the others wait for the file; a lock left by a crash goes stale
local LOCK_STALE_SECONDS = 60

local function compile_once(path, keyed_source, glsl, type, capabilities)
	ensure_disk_cache_dir()
	local lock = path .. ".lock"
	local waited

	while true do
		if fs.create_directory(lock) then
			local spirv_data, spirv_size = load_disk_cache(path, keyed_source)

			if spirv_data then
				fs.remove_directory(lock)
				return spirv_data, spirv_size, waited or 0
			end

			local ok, compiled_data, compiled_size = pcall(slang.compile, glsl, type, capabilities)

			if ok then save_disk_cache(path, keyed_source, compiled_data, compiled_size) end

			fs.remove_directory(lock)

			if not ok then error(compiled_data, 0) end

			return compiled_data, compiled_size
		end

		local spirv_data, spirv_size = load_disk_cache(path, keyed_source)

		if spirv_data then return spirv_data, spirv_size, waited or 0 end

		local attributes = fs.get_attributes(lock)

		if attributes and os.time() - attributes.last_modified > LOCK_STALE_SECONDS then
			fs.remove_directory(lock)
		else
			threads.sleep(10)
			waited = (waited or 0) + 10
		end
	end
end

-- slang emits the EXT reorder instructions unless told otherwise, and the device prefers NV
local NV_REORDER_CAPABILITIES = {"spvShaderInvocationReorderNV"}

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
	local path = disk_cache_path(keyed_source, type)
	local spirv_data, spirv_size = load_disk_cache(path, keyed_source)

	if not spirv_data then
		local reason = spirv_size
		local start = os.clock()
		local started = startup.Start()
		local waited
		spirv_data, spirv_size, waited = compile_once(path, keyed_source, glsl, type, capabilities)
		startup.Add("shader: slang compile", started)

		if waited then
			logf(
				"[shader] waited %d ms for another process to compile %s %s\n",
				waited,
				name or "unnamed",
				type
			)
		else
			logf(
				"[shader] slang compiled %s %s to spir-v %s (%d bytes of glsl) in %.0f ms%s\n",
				name or "unnamed",
				type,
				path:match("([^/]+)%.spv$"),
				#glsl,
				(os.clock() - start) * 1000,
				reason == "not cached" and "" or " because the cache is off: " .. reason
			)
		end
	end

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
		"failed to create shader module"
	)
	record = {
		ptr = ptr,
		device = device,
		type = type,
		glsl = glsl,
		ref_count = 0,
		spirv = spirv_data,
		spirv_size = spirv_size,
		path = path,
	}
	type_cache[glsl] = record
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

	local device_cache = shader_module_cache[record.device]
	local type_cache = device_cache and device_cache[record.type]

	if type_cache and type_cache[record.glsl] == record then
		type_cache[record.glsl] = nil

		if not next(type_cache) then device_cache[record.type] = nil end

		if not next(device_cache) then shader_module_cache[record.device] = nil end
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
