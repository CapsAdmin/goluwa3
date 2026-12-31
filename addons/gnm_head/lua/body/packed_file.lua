local ffi = require("ffi")
local json = import("goluwa/codecs/json.lua")
local deflate = import("goluwa/codecs/deflate.lua")
-- files of goluwa-assets that are a line of json and then arrays after each other, packed with zlib: people
-- (models/gnm/source/gnm_body.py) and hair (lua/hair/strips.lua)
local packed_file = {}
local META = {}
META.__index = META

function packed_file.Open(data, version)
	local line, start = data:match("^([^\n]+)\n()")
	local header = json.decode(line)
	assert(header.version == version, "unknown version of a packed file")
	local buffer, size = deflate.Decode(data:sub(start), "zlib")
	return setmetatable({Header = header, bytes = buffer:ReadBytes(size), offset = 0}, META)
end

function META:Take(type_name, count)
	local array = ffi.new(type_name .. "[?]", count)
	ffi.copy(array, ffi.cast("const uint8_t *", self.bytes) + self.offset, ffi.sizeof(array))
	self.offset = self.offset + ffi.sizeof(array)
	return array
end

function META:Close()
	assert(self.offset == #self.bytes, "a packed file is not as long as it says")
end

return packed_file
