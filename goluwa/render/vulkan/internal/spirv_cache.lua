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
local CACHE_HEADER_PTR = ffi.typeof("const $ *", CACHE_HEADER)
local CACHE_HEADER_SIZE = ffi.sizeof(CACHE_HEADER)
local SPIRV_MAGIC = 0x07230203

local function ensure_disk_cache_dir()
	if shaders_disk_cache_dir_ready then return end

	fs.create_directory_recursive(shaders_disk_cache_dir)
	shaders_disk_cache_dir_ready = true
end

local function get_source_key(glsl)
	return slang.identity .. (
			slang.debug_info and
			":debug" or
			""
		) .. (
			slang.optimization_level == 0 and
			"" or
			":O" .. slang.optimization_level
		) .. "\0" .. glsl
end

function spirv_cache.GetPath(glsl, shader_type)
	local key = shader_type .. "|" .. get_source_key(glsl)
	return shaders_disk_cache_dir .. crypto.CRC32(key) .. "_" .. #key .. ".spv"
end

function spirv_cache.Load(path, glsl)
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

-- processes that miss the cache together (test workers, a client and its server) would all compile the same shader, so the
-- first takes a lock directory next to the cache file and the others wait for the file; a lock left by a crash goes stale
local LOCK_STALE_SECONDS = 60

function spirv_cache.Compile(path, keyed_source, glsl, type, capabilities)
	ensure_disk_cache_dir()
	local lock = path .. ".lock"
	local waited

	while true do
		if fs.create_directory(lock) then
			local spirv_data, spirv_size = spirv_cache.Load(path, keyed_source)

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

		local spirv_data, spirv_size = spirv_cache.Load(path, keyed_source)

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
