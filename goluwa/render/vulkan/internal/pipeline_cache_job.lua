local ffi = require("ffi")
local fs = import("goluwa/bindings/filesystem.lua")
local get_time = import("goluwa/bindings/time.lua")
local process_lock = import("goluwa/process_lock.lua")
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
-- VK_KHR_pipeline_binary
local AnyCreateInfoPointer = ffi.typeof("struct { uint32_t sType; const void *pNext; uint32_t flags; } *")
local PipelineCreateInfo = ffi.typeof("struct { uint32_t sType; void *pNext; }")
local ObjectInfo = ffi.typeof("struct { uint32_t sType; void *pNext; void *object; }")
local Flags2 = ffi.typeof("struct { uint32_t sType; const void *pNext; uint64_t flags; }")
local BinaryInfo = ffi.typeof("struct { uint32_t sType; const void *pNext; uint32_t count; void *binaries; }")
local BinaryCreateInfo = ffi.typeof("struct { uint32_t sType; const void *pNext; const void *keys_and_data; void *pipeline; const void *info; }")
local KeysAndData = ffi.typeof("struct { uint32_t count; const void *keys; const void *data; }")
local BinaryKey = ffi.typeof("struct { uint32_t sType; void *pNext; uint32_t keySize; uint8_t key[32]; }")
local BinaryKeys = ffi.typeof("$[?]", BinaryKey)
local BinaryDatas = ffi.typeof("struct { size_t dataSize; void *pData; }[?]")
local Handles = ffi.typeof("void *[?]")
local FileEntry = ffi.typeof("struct { uint64_t data_size; uint32_t key_size; uint8_t key[36]; }")
local FileEntryPointer = ffi.typeof("$ *", FileEntry)
local UInt32Pair = ffi.typeof("uint32_t[2]")
local UInt32Pointer = ffi.typeof("uint32_t *")
local GetPipelineKey = ffi.typeof("int (*)(void *, const void *, void *)")
local CreatePipelineBinaries = ffi.typeof("int (*)(void *, const void *, const void *, void *)")
local GetPipelineBinaryData = ffi.typeof("int (*)(void *, const void *, void *, size_t *, void *)")
local DestroyPipelineBinary = ffi.typeof("void (*)(void *, void *, const void *)")
local ReleaseCapturedPipelineData = ffi.typeof("int (*)(void *, const void *, const void *)")
local VK_STRUCTURE_TYPE_PIPELINE_CREATE_FLAGS_2_CREATE_INFO = 1000470005
local VK_STRUCTURE_TYPE_PIPELINE_BINARY_CREATE_INFO_KHR = 1000483001
local VK_STRUCTURE_TYPE_PIPELINE_BINARY_INFO_KHR = 1000483002
local VK_STRUCTURE_TYPE_PIPELINE_BINARY_KEY_KHR = 1000483003
local VK_STRUCTURE_TYPE_RELEASE_CAPTURED_PIPELINE_DATA_INFO_KHR = 1000483005
local VK_STRUCTURE_TYPE_PIPELINE_BINARY_DATA_INFO_KHR = 1000483006
local VK_STRUCTURE_TYPE_PIPELINE_CREATE_INFO_KHR = 1000483007
local VK_STRUCTURE_TYPE_PIPELINE_BINARY_HANDLES_INFO_KHR = 1000483009
local VK_PIPELINE_CREATE_2_CAPTURE_DATA_BIT_KHR = 0x80000000ULL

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

-- while the nvidia driver has a disk cache of its own, it compresses what it puts in ours with a dictionary trained on that,
-- and adds the 2 mb of it to every file. without that disk cache, or once it has trained another dictionary, it can't read
-- them anymore, and as it does find the pipeline in there it never replaces them. they are made anew when it is turned off
local function read_cached(path)
	local data, size = read_file(path)

	if not data then return nil end

	if
		os.getenv("__GL_SHADER_DISK_CACHE") == "0" and
		ffi.string(data, size):find("_NVDICT_", 1, true)
	then
		return nil
	end

	return data, size
end

local function create_pipeline(input, cache)
	local device, info, out = ffi.cast("void *", input.device), ffi.cast("void *", input.info), ffi.cast("void *", input.out)

	if input.ray_tracing then
		return ffi.cast(CreateRayTracingPipelines, input.create)(device, nil, cache, 1, info, nil, out)
	end

	return ffi.cast(CreatePipelines, input.create)(device, cache, 1, info, nil, out)
end

local function create_with_cache(input, path, data, size)
	local device = ffi.cast("void *", input.device)
	local size_box = SizeBox()
	local box = HandleBox()
	local result = ffi.cast(CreatePipelineCache, input.create_cache)(
		device,
		CreateInfo(VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO, nil, 0, size or 0, data),
		nil,
		box
	)

	if result ~= 0 then
		error("failed to create pipeline cache: VkResult " .. result)
	end

	local cache = box[0]
	local get_data = ffi.cast(GetPipelineCacheData, input.get_cache_data)
	get_data(device, cache, size_box, nil)
	local cached_size = size_box[0]
	local start = get_time()
	result = create_pipeline(input, cache)
	local milliseconds = (get_time() - start) * 1000

	if result == 0 then
		get_data(device, cache, size_box, nil)

		if size_box[0] ~= cached_size then
			data = Bytes(size_box[0])
			get_data(device, cache, size_box, data)
			write_file(path, path .. input.temp_suffix, data, size_box[0])
		end
	end

	ffi.cast(DestroyPipelineCache, input.destroy_cache)(device, cache, nil)

	if result ~= 0 then error("failed to create pipeline: VkResult " .. result) end

	return milliseconds
end

local function check(result, what)
	if result ~= 0 then
		error("failed to " .. what .. ": VkResult " .. result)
	end
end

local function to_hex(key)
	local out = {}

	for i = 0, key.keySize - 1 do
		out[i + 1] = ("%02x"):format(key.key[i])
	end

	return table.concat(out)
end

-- what the driver tells pipelines apart by, and a device with other features. nvidia's has only zeros for a ray tracing
-- pipeline, see RayTracingPipeline, and overwrites its own stack when asked for the key of the device (620.85)
local function get_key(input)
	local key = BinaryKey(VK_STRUCTURE_TYPE_PIPELINE_BINARY_KEY_KHR)
	local info = PipelineCreateInfo(VK_STRUCTURE_TYPE_PIPELINE_CREATE_INFO_KHR, ffi.cast("void *", input.info))
	check(
		ffi.cast(GetPipelineKey, input.get_key)(ffi.cast("void *", input.device), info, key),
		"get the key of a pipeline"
	)
	return to_hex(key)
end

-- a file is the number of binaries, and for each its key, the size of its data and the data
local function parse_binaries(data, size)
	local count = size >= 8 and ffi.cast(UInt32Pointer, data)[0] or 0
	local keys, datas = BinaryKeys(count), BinaryDatas(count)
	local position = 8

	for i = 0, count - 1 do
		if position + ffi.sizeof(FileEntry) > size then return nil end

		local entry = ffi.cast(FileEntryPointer, data + position)
		position = position + ffi.sizeof(FileEntry)
		local data_size = tonumber(entry.data_size)

		if entry.key_size > 32 or position + data_size > size then return nil end

		keys[i].sType = VK_STRUCTURE_TYPE_PIPELINE_BINARY_KEY_KHR
		keys[i].keySize = entry.key_size
		ffi.copy(keys[i].key, entry.key, entry.key_size)
		datas[i].dataSize = data_size
		datas[i].pData = data + position
		position = position + bit.band(data_size + 7, bit.bnot(7))
	end

	if count == 0 then return nil end

	return count, keys, datas
end

local function destroy_binaries(input, handles, count)
	for i = 0, count - 1 do
		if handles[i] ~= nil then
			ffi.cast(DestroyPipelineBinary, input.destroy_binary)(ffi.cast("void *", input.device), handles[i], nil)
		end
	end
end

-- calls create_pipeline with something in front of the chain of its create info
local function create_chained(input, extension)
	local info = ffi.cast(AnyCreateInfoPointer, input.info)
	local next = info.pNext
	extension.pNext = next
	info.pNext = extension
	local result = create_pipeline(input, nil)
	info.pNext = next
	return result
end

-- whether the pipeline could be made from what is in the file
local function load_binaries(input, data, size)
	local count, keys, datas = parse_binaries(data, size)

	if not count then return false end

	local handles = Handles(count)
	local keys_and_data = KeysAndData(count, keys, datas)
	local result = ffi.cast(CreatePipelineBinaries, input.create_binaries)(
		ffi.cast("void *", input.device),
		BinaryCreateInfo(VK_STRUCTURE_TYPE_PIPELINE_BINARY_CREATE_INFO_KHR, nil, keys_and_data),
		nil,
		BinaryInfo(VK_STRUCTURE_TYPE_PIPELINE_BINARY_HANDLES_INFO_KHR, nil, count, handles)
	)

	if result == 0 then
		result = create_chained(input, BinaryInfo(VK_STRUCTURE_TYPE_PIPELINE_BINARY_INFO_KHR, nil, count, handles))
	end

	destroy_binaries(input, handles, count)
	return result == 0
end

-- the nvidia driver compresses binaries with zstd, each after the 4 bytes of its size. after some 40 mb of them in a
-- process it trains a dictionary, compresses with that from then on, and adds the 2 mb of it to every pipeline as one more
-- binary. it then refuses to make a pipeline from any of them, so they are stored without it
local function remove_dictionary(binaries)
	local zstd = import("goluwa/codecs/zstd.lua")
	local dictionary

	for i, binary in ipairs(binaries) do
		if zstd.IsDictionary(binary.data, binary.size) then
			dictionary = table.remove(binaries, i)

			break
		end
	end

	if not dictionary then return end

	for _, binary in ipairs(binaries) do
		local frame, frame_size = binary.data + 4, binary.size - 4

		if zstd.GetDictionaryID(frame, frame_size) ~= 0 then
			local size = ffi.cast(UInt32Pointer, binary.data)[0]
			local content = Bytes(size)
			local written = zstd.Decompress(frame, frame_size, content, size, dictionary.data, dictionary.size)
			assert(written == size, "a pipeline binary has another size than it says")
			local stored, stored_size = zstd.Store(content, size)
			local data = Bytes(stored_size + 4)
			ffi.copy(data, binary.data, 4)
			ffi.copy(data + 4, stored, stored_size)
			binary.data, binary.size = data, stored_size + 4
		end
	end
end

local function get_binaries(input, pipeline)
	local device = ffi.cast("void *", input.device)
	local create_binaries = ffi.cast(CreatePipelineBinaries, input.create_binaries)
	local get_data = ffi.cast(GetPipelineBinaryData, input.get_binary_data)
	local create_info = BinaryCreateInfo(VK_STRUCTURE_TYPE_PIPELINE_BINARY_CREATE_INFO_KHR, nil, nil, pipeline)
	local info = BinaryInfo(VK_STRUCTURE_TYPE_PIPELINE_BINARY_HANDLES_INFO_KHR)
	check(create_binaries(device, create_info, nil, info), "count the binaries of a pipeline")
	local count = info.count
	local handles = Handles(count)
	info.binaries = handles
	check(create_binaries(device, create_info, nil, info), "get the binaries of a pipeline")
	local binaries = {}

	for i = 0, count - 1 do
		local data_info = ObjectInfo(VK_STRUCTURE_TYPE_PIPELINE_BINARY_DATA_INFO_KHR, nil, handles[i])
		local key = BinaryKey(VK_STRUCTURE_TYPE_PIPELINE_BINARY_KEY_KHR)
		local size_box = SizeBox()
		check(get_data(device, data_info, key, size_box, nil), "get the size of a pipeline binary")
		local data = Bytes(size_box[0])
		check(get_data(device, data_info, key, size_box, data), "get the data of a pipeline binary")
		binaries[i + 1] = {key = key, data = data, size = tonumber(size_box[0])}
	end

	destroy_binaries(input, handles, count)
	return binaries
end

local function save_binaries(input, path, pipeline)
	local binaries = get_binaries(input, pipeline)
	remove_dictionary(binaries)
	local parts = {ffi.string(UInt32Pair(#binaries, 0), 8)}

	for _, binary in ipairs(binaries) do
		local entry = FileEntry(binary.size, binary.key.keySize)
		ffi.copy(entry.key, binary.key.key, binary.key.keySize)
		parts[#parts + 1] = ffi.string(entry, ffi.sizeof(entry))
		parts[#parts + 1] = ffi.string(binary.data, binary.size)
		parts[#parts + 1] = ("\0"):rep(-binary.size % 8)
	end

	local file = table.concat(parts)
	write_file(path, path .. input.temp_suffix, file, #file)
end

local function create_with_binaries(input, path, data, size)
	local start = get_time()

	if not data or not load_binaries(input, data, size) then
		local flags = bit.bor(
			ffi.cast("uint64_t", ffi.cast(AnyCreateInfoPointer, input.info).flags),
			VK_PIPELINE_CREATE_2_CAPTURE_DATA_BIT_KHR
		)
		check(
			create_chained(input, Flags2(VK_STRUCTURE_TYPE_PIPELINE_CREATE_FLAGS_2_CREATE_INFO, nil, flags)),
			"create pipeline"
		)
		local pipeline = ffi.cast("void **", input.out)[0]
		local saved, err = pcall(save_binaries, input, path, pipeline)

		-- the pipeline is fine without its file
		if not saved then print("[pipeline] could not store " .. path .. ": " .. err) end

		ffi.cast(ReleaseCapturedPipelineData, input.release_captured)(
			ffi.cast("void *", input.device),
			ObjectInfo(VK_STRUCTURE_TYPE_RELEASE_CAPTURED_PIPELINE_DATA_INFO_KHR, nil, pipeline),
			nil
		)
	end

	return (get_time() - start) * 1000
end

-- each pipeline has a small file of its own, so a compile reads and writes only what it needs. one that is not there
-- yet is made by one process while the others that need it wait, as some take the driver a minute
return function(input)
	local read, create = read_cached, create_with_cache
	local path = input.path

	if input.create_binaries then
		read, create = read_file, create_with_binaries
		path = path .. "_" .. get_key(input)
	end

	path = path .. ".bin"
	local locked, _, data, size = process_lock.Acquire(path, function()
		return read(path)
	end)
	local ok, result = pcall(create, input, path, data, size)

	if locked then process_lock.Release(path) end

	if not ok then error(result, 0) end

	return result
end
