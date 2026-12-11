local ffi = require("ffi")
local fs = import("goluwa/bindings/filesystem.lua")
local get_time = import("goluwa/bindings/time.lua")
local CreateInfo = ffi.typeof([[struct {
	uint32_t sType;
	const void *pNext;
	uint32_t flags;
	size_t initialDataSize;
	const void *pInitialData;
}]])
local HandleBox = ffi.typeof("void *[1]")
local SizeBox = ffi.typeof("size_t[1]")
local Bytes = ffi.typeof("uint8_t[?]")
local CreatePipelines = ffi.typeof("int (*)(void *, void *, uint32_t, const void *, const void *, void *)")
local CreateRayTracingPipelines = ffi.typeof("int (*)(void *, void *, void *, uint32_t, const void *, const void *, void *)")
local CreatePipelineCache = ffi.typeof("int (*)(void *, const void *, const void *, void **)")
local GetPipelineCacheData = ffi.typeof("int (*)(void *, void *, size_t *, void *)")
local DestroyPipelineCache = ffi.typeof("void (*)(void *, void *, const void *)")
local VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO = 17

local function read_file(path)
	local file = fs.fopen(path, "rb")

	if not file then return nil, 0 end

	fs.fseek(file, 0, fs.SEEK_END)
	local size = fs.ftell(file)
	fs.fseek(file, 0, fs.SEEK_SET)
	local data = Bytes(size)
	local read = tonumber(ffi.C.fread(data, 1, size, file))
	fs.fclose(file)

	if read ~= size then return nil, 0 end

	return data, size
end

local function write_file(path, temp_path, data, size)
	local file = assert(fs.fopen(temp_path, "wb"))
	local written, err = fs.fwrite(file, data, 1, size)
	fs.fclose(file)

	if not written then
		os.remove(temp_path)
		error("failed to write " .. temp_path .. ": " .. tostring(err))
	end

	-- windows does not rename over an existing file
	if not os.rename(temp_path, path) then
		os.remove(path)
		assert(os.rename(temp_path, path))
	end
end

-- each pipeline has its own small cache file, so a compile reads and writes only its own entries
return function(input)
	local device = ffi.cast("void *", input.device)
	local cache
	local size_box = SizeBox()
	local cached_size = 0

	if input.path then
		local data, size = read_file(input.path)
		local box = HandleBox()
		local result = ffi.cast(CreatePipelineCache, input.create_cache)(
			device,
			CreateInfo(VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO, nil, 0, size, data),
			nil,
			box
		)

		if result ~= 0 then
			error("failed to create pipeline cache: VkResult " .. result)
		end

		cache = box[0]
		ffi.cast(GetPipelineCacheData, input.get_cache_data)(device, cache, size_box, nil)
		cached_size = size_box[0]
	end

	local start = get_time()
	local result

	if input.ray_tracing then
		result = ffi.cast(CreateRayTracingPipelines, input.create)(
			device,
			nil,
			cache,
			1,
			ffi.cast("void *", input.info),
			nil,
			ffi.cast("void *", input.out)
		)
	else
		result = ffi.cast(CreatePipelines, input.create)(
			device,
			cache,
			1,
			ffi.cast("void *", input.info),
			nil,
			ffi.cast("void *", input.out)
		)
	end

	local milliseconds = (get_time() - start) * 1000

	if cache then
		local get_data = ffi.cast(GetPipelineCacheData, input.get_cache_data)

		if result == 0 then
			get_data(device, cache, size_box, nil)

			if size_box[0] ~= cached_size then
				local data = Bytes(size_box[0])
				get_data(device, cache, size_box, data)
				write_file(input.path, input.temp_path, data, size_box[0])
			end
		end

		ffi.cast(DestroyPipelineCache, input.destroy_cache)(device, cache, nil)
	end

	if result ~= 0 then error("failed to create pipeline: VkResult " .. result) end

	return milliseconds
end
