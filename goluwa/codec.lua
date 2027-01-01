local ffi = require("ffi")
local vfs = import("goluwa/vfs.lua")
local fs = import("goluwa/filesystem/fs.lua")
local Buffer = import("goluwa/structs/buffer.lua")
local codec = {}
local codec_modules

local function import_codec(lib)
	if fs.is_file("goluwa/codecs/" .. lib .. ".lua") then
		return import("goluwa/codecs/" .. lib .. ".lua")
	end

	return import("lua/codecs/" .. lib .. ".lua")
end

local function get_codec_modules()
	if codec_modules then return codec_modules end

	codec_modules = {}
	local directories = {{path = "goluwa/codecs/", import_prefix = "goluwa/codecs/"}}

	for _, root in ipairs(vfs.GetAddonLuaRoots()) do
		directories[#directories + 1] = {path = root .. "codecs/", import_prefix = "lua/codecs/"}
	end

	for _, directory in ipairs(directories) do
		for _, name in ipairs(fs.get_files(directory.path) or {}) do
			if not name:ends_with(".lua") then goto continue end

			local module_name = name:sub(1, -5)
			codec_modules[#codec_modules + 1] = {
				name = module_name,
				mod = import(directory.import_prefix .. module_name .. ".lua"),
			}

			::continue::
		end
	end

	return codec_modules
end

local function path_matches_extension(path, mod)
	if type(path) ~= "string" or not mod.file_extensions then return false end

	local lower_path = path:lower()

	for _, ext in ipairs(mod.file_extensions) do
		if lower_path:ends_with("." .. ext:lower()) then return true end
	end

	return false
end

local function data_matches_magic(path, file_content, mod)
	local can_decode = mod.CanDecodeData or mod.can_decode_data

	if can_decode then
		local ok, matches = pcall(can_decode, file_content, path)

		if ok and matches then return true end
	end

	if mod.magic_headers then
		for _, header in ipairs(mod.magic_headers) do
			if file_content:sub(1, #header) == header then return true end
		end
	end

	return false
end

local function collect_decoder_candidates(path, file_content)
	local candidates = {}
	local seen = {}

	local function add(name, mod)
		if not mod or seen[name] then return end

		seen[name] = true
		candidates[#candidates + 1] = {
			name = name,
			mod = mod,
		}
	end

	for _, info in ipairs(get_codec_modules()) do
		if path_matches_extension(path, info.mod) then add(info.name, info.mod) end
	end

	for _, info in ipairs(get_codec_modules()) do
		if data_matches_magic(path, file_content, info.mod) then
			add(info.name, info.mod)
		end
	end

	return candidates
end

function codec.AttachBlob(img, blob)
	img.blob = blob
	img.data = blob.ptr

	if img.data_size then
		img.buffer = Buffer.New(blob.ptr, math.min(img.data_size, blob.len))
	end

	local attached = img.attached_image

	if attached then
		local ptr = blob.ptr + attached.data_offset
		attached.blob = blob
		attached.data = ptr
		attached.buffer = Buffer.New(ptr, attached.data_size)
	end

	return img
end

-- frees the bytes behind a decoded image that came from a worker, its data and buffer must not be used afterwards
function codec.ReleaseBlob(img)
	local blob = img.blob

	if not blob then return end

	import("goluwa/bindings/threads.lua").release_blob(blob)
	img.data = nil
	img.buffer = nil

	if img.attached_image then
		img.attached_image.data = nil
		img.attached_image.buffer = nil
	end
end

function codec.DecodeWithModule(path, file_content, mod)
	local decode = mod.decode_buffer or mod.DecodeBuffer
	local decoded, extra

	if decode then
		decoded, extra = decode(Buffer.New(file_content, #file_content), path)
	else
		decode = mod.decode or mod.Decode

		if not decode then
			return nil, "decoder has no Decode or DecodeBuffer for " .. tostring(path)
		end

		decoded, extra = decode(file_content, path)
	end

	if decoded and mod.returns_blob then
		return codec.AttachBlob(decoded, {ptr = extra, len = ffi.sizeof(extra), owner = extra})
	end

	return decoded, extra
end

function codec.GetLibrary(name)
	return codec.libraries[name] and codec.libraries[name].lib
end

function codec.Encode(lib, ...)
	local data = import_codec(lib)
	local encode = data.encode or data.Encode
	return encode(...)
end

function codec.Decode(lib, ...)
	local data = import_codec(lib)
	local decode = data.decode or data.Decode
	return decode(...)
end

function codec.GuessFormatFromPath(path)
	for _, info in ipairs(get_codec_modules()) do
		if path_matches_extension(path, info.mod) then return info.mod end
	end
end

function codec.GuessFormat(path, file_content)
	local candidate = collect_decoder_candidates(path, file_content)[1]
	return candidate and candidate.mod or nil
end

function codec.DecodeFile(path, lib)
	local file = assert(vfs.Open(path))
	local file_content = file:ReadAll()

	if not file_content then
		file:Close()
		error("File is empty")
	end

	file:Close()
	return codec.DecodeData(path, file_content, lib)
end

function codec.DecodeData(path, file_content, lib)
	if lib then
		return codec.DecodeWithModule(path, file_content, import_codec(lib))
	end

	local candidates = collect_decoder_candidates(path, file_content)

	if #candidates == 0 then
		return nil, "no decoder found for " .. tostring(path)
	end

	local last_err

	for _, candidate in ipairs(candidates) do
		local ok, decoded, err = pcall(codec.DecodeWithModule, path, file_content, candidate.mod)

		if ok then
			if decoded ~= nil then return decoded, err end

			last_err = err or ("decoder rejected " .. tostring(path) .. ": " .. candidate.name)
		else
			last_err = decoded
		end
	end

	return nil, last_err or ("no decoder accepted " .. tostring(path))
end

local range_job_sources = {}

local function get_range_job_source(mod)
	local source = range_job_sources[mod]

	if not source then
		source = [[
			local source = ...
			local read_mips = ]] .. string.format("%q", mod.mips_job or "") .. [[

			if read_mips ~= "" and not source.inflated then
				local file = assert(io.open(source.path, "rb"))
				local meta, data = assert(load(read_mips, "=thread_pool_job"))(file, source.offset, source.size, source.max_size)
				file:close()

				if meta then return meta, data end
			end

			return assert(load(]] .. string.format("%q", mod.thread_job) .. [[, "=thread_pool_job"))(
				import("goluwa/filesystem/file_source.lua").Read(source)
			)
		]]
		range_job_sources[mod] = source
	end

	return source
end

local decode_file_async

-- a file on disk or inside an archive is read by the worker that decodes it, so the main thread never copies its bytes.
-- With max_size the mips of a texture that are larger than that may be left out: the result has all of them in mip_info, and the
-- data starts with the one after first_mip
function codec.DecodeFileAsync(path, callback, max_size)
	local thread_pool = import("goluwa/thread_pool.lua")
	local file_path, offset, size, inflated_size = vfs.GetReadLocation(path, true)
	local mod = file_path and codec.GuessFormatFromPath(path)

	if
		mod and
		mod.thread_job and
		thread_pool.GetMaxThreads() > 0 and
		size >= thread_pool.inline_threshold
	then
		thread_pool.Run(
			get_range_job_source(mod),
			{
				path = file_path,
				offset = offset,
				stored_size = size,
				inflated = inflated_size ~= nil,
				size = inflated_size or size,
				max_size = max_size or 2 ^ 20,
			},
			size
		):OnDone(function(job)
			if job.err or not job.meta then
				decode_file_async(path, callback)
			else
				callback(codec.AttachBlob(job.meta, job.blob))
			end
		end)

		return
	end

	decode_file_async(path, callback)
end

function decode_file_async(path, callback)
	vfs.Prefetch(path, function()
		local file_content = vfs.Read(path)
		local mod = file_content and codec.GuessFormat(path, file_content)

		if not file_content then
			local ok, decoded, err = pcall(codec.DecodeFile, path)

			if ok then callback(decoded, err) else callback(nil, decoded) end

			return
		end

		if not (mod and mod.thread_job) then
			local ok, decoded, err = pcall(codec.DecodeData, path, file_content)

			if ok then callback(decoded, err) else callback(nil, decoded) end

			return
		end

		local cost = mod.ThreadCost and mod.ThreadCost(file_content) or #file_content

		import("goluwa/thread_pool.lua").Run(mod.thread_job, file_content, cost):OnDone(function(job)
			if job.err or not job.meta then
				local ok, decoded, err = pcall(codec.DecodeData, path, file_content)

				if ok then callback(decoded, err) else callback(nil, decoded) end
			else
				callback(codec.AttachBlob(job.meta, job.blob))
			end
		end)
	end)
end

do
	function codec.WriteFile(lib, path, ...)
		return vfs.Write(path, codec.Encode(lib, ...))
	end

	function codec.ReadFile(lib, path, ...)
		local str, err = vfs.Read(path)

		if str then return codec.Decode(lib, str) end

		return false, err
	end

	function codec.StoreInFile(lib, path, key, value)
		local tbl = codec.ReadFile(lib, path) or {}
		tbl[key] = value
		codec.WriteFile(lib, path, tbl)
	end

	function codec.GetKeyValuesInFile(lib, path)
		local tbl = codec.ReadFile(lib, path) or {}
		return tbl
	end

	function codec.LookupInFile(lib, path, key, def)
		local tbl = codec.ReadFile(lib, path)

		if tbl then
			local val = codec.ReadFile(lib, path)[key]

			if val == nil then return def end

			return val
		end

		return def
	end

	function codec.AppendToFile(lib, path, value)
		local tbl = codec.ReadFile(lib, path) or {}
		list.insert(tbl, value)
		codec.WriteFile(lib, path, tbl)
	end
end

return codec
