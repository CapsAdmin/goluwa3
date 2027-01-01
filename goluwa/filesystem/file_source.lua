-- a file as plain data that any thread can read the content of: workers have no mounts
local file_source = {}

function file_source.Get(path)
	local vfs = import("goluwa/filesystem/vfs.lua")
	local file_path, offset, size, inflated_size = vfs.GetReadLocation(path, true)

	if not file_path then
		local data = assert(vfs.Read(path))
		return {data = data, size = #data}
	end

	return {
		path = file_path,
		offset = offset,
		stored_size = size,
		inflated = inflated_size ~= nil,
		size = inflated_size or size,
	}
end

function file_source.Read(source)
	if source.data then return source.data end

	local file = assert(io.open(source.path, "rb"))
	file:seek("set", source.offset)
	local data = file:read(source.stored_size)
	file:close()
	assert(data and #data == source.stored_size, source.path .. " is truncated")

	if not source.inflated then return data end

	local ffi = require("ffi")
	local Buffer = import("goluwa/structs/buffer.lua")
	local out = Buffer.New(ffi.new("uint8_t[?]", source.size), source.size):MakeWritable()
	return import("goluwa/codecs/deflate.lua").Decode(data, "raw", out):ReadBytes(source.size)
end

return file_source
