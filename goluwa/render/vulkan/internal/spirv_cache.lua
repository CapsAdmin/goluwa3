local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local crypto = import("goluwa/crypto.lua")
local threads = import("goluwa/bindings/threads.lua")
local slang = import("goluwa/bindings/slang.lua")
local spirv_cache = {}
local shaders_disk_cache_dir = "./storage/cache/shaders/"
local shaders_disk_cache_dir_ready = false
local CACHE_MAGIC = "GLWSPV01"
local CACHE_HEADER = ffi.typeof("struct { char magic[8]; uint32_t spirv_size; uint32_t glsl_size; }")
local CACHE_HEADER_SIZE = ffi.sizeof(CACHE_HEADER)
local SPIRV_MAGIC = 0x07230203

local function ensure_disk_cache_dir()
	if shaders_disk_cache_dir_ready then return end

	fs.create_directory_recursive(shaders_disk_cache_dir)
	shaders_disk_cache_dir_ready = true
end

-- slang emits the EXT reorder instructions unless told otherwise, so what it was told is part of the source's key
local function get_key_prefix(capabilities)
	return slang.identity .. (
			slang.debug_info and
			":debug" or
			""
		) .. (
			slang.optimization_level == 0 and
			"" or
			":O" .. slang.optimization_level
		) .. "\0" .. (
			capabilities and
			capabilities[1] .. "\0" or
			""
		)
end

local function get_crc(str, previous)
	return crypto.CRC32Bytes(ffi.cast("const uint8_t *", str), #str, previous)
end

function spirv_cache.GetPath(glsl, shader_type, capabilities)
	local prefix = shader_type .. "|" .. get_key_prefix(capabilities)
	return shaders_disk_cache_dir .. get_crc(glsl, get_crc(prefix)) .. "_" .. #prefix + #glsl .. ".spv"
end

local function read_cached(file, glsl, capabilities)
	local size = file:seek("end")
	file:seek("set")

	if size < CACHE_HEADER_SIZE then return nil, "file is truncated" end

	local header = ffi.new(CACHE_HEADER)
	ffi.copy(header, file:read(CACHE_HEADER_SIZE), CACHE_HEADER_SIZE)

	if ffi.string(header.magic, 8) ~= CACHE_MAGIC then
		return nil, "unknown format"
	end

	local spirv_size = header.spirv_size
	local glsl_size = header.glsl_size

	if size ~= CACHE_HEADER_SIZE + spirv_size + glsl_size then
		return nil, "file is truncated"
	end

	if spirv_size < 20 or spirv_size % 4 ~= 0 then
		return nil, "invalid spir-v size"
	end

	local spirv = file:read(spirv_size)
	local prefix = get_key_prefix(capabilities)

	-- the source is read apart from its prefix, so what is read is the string that is already in memory
	if
		glsl_size ~= #prefix + #glsl or
		file:read(#prefix) ~= prefix or
		file:read(#glsl) ~= glsl
	then
		return nil,
		"made from other source or by another slang, a hash collision or a stale file"
	end

	if ffi.cast("const uint32_t *", spirv)[0] ~= SPIRV_MAGIC then
		return nil, "invalid spir-v"
	end

	return spirv, spirv_size
end

-- the spir-v as a string and its size, or nil and why not
function spirv_cache.Load(path, glsl, capabilities)
	local file = fs.is_file(path) and io.open(path, "rb")

	if not file then return nil, "not cached" end

	local spirv, spirv_size = read_cached(file, glsl, capabilities)
	file:close()
	return spirv, spirv_size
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
local function save_disk_cache(path, glsl, capabilities, spirv_data, spirv_size)
	ensure_disk_cache_dir()
	remove_legacy_files()
	local prefix = get_key_prefix(capabilities)
	local header = CACHE_HEADER()
	ffi.copy(header.magic, CACHE_MAGIC, 8)
	header.spirv_size = spirv_size
	header.glsl_size = #prefix + #glsl
	local temp_path = path .. "." .. tostring(spirv_data):gsub("%W", "") .. ".tmp"
	local ok = fs.write_file(
		temp_path,
		ffi.string(header, CACHE_HEADER_SIZE) .. ffi.string(spirv_data, spirv_size) .. prefix .. glsl
	)

	if ok and os.rename(temp_path, path) then return end

	logf("[shader] could not write %s\n", path)
end

-- processes that miss the cache together (test workers, a client and its server) would all compile the same shader, so the
-- first takes a lock directory next to the cache file and the others wait for the file; a lock left by a crash goes stale
local LOCK_STALE_SECONDS = 60

function spirv_cache.Compile(path, glsl, type, capabilities)
	ensure_disk_cache_dir()
	local lock = path .. ".lock"
	local waited

	while true do
		if fs.create_directory(lock) then
			local spirv_data, spirv_size = spirv_cache.Load(path, glsl, capabilities)

			if spirv_data then
				fs.remove_directory(lock)
				return spirv_data, spirv_size, waited or 0
			end

			local ok, compiled_data, compiled_size = pcall(slang.compile, glsl, type, capabilities)

			if ok then
				save_disk_cache(path, glsl, capabilities, compiled_data, compiled_size)
			end

			fs.remove_directory(lock)

			if not ok then error(compiled_data, 0) end

			return compiled_data, compiled_size
		end

		local spirv_data, spirv_size = spirv_cache.Load(path, glsl, capabilities)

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

return spirv_cache
