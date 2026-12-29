local ffi = require("ffi")
local json = import("goluwa/codecs/json.lua")
local deflate = import("goluwa/codecs/deflate.lua")
-- files of goluwa-assets that are a line of json and then arrays after each other, packed with zlib: those that models/body/source/makehuman.py makes, and hair
-- (lua/hair/strips.lua)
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

-- numbers that are written as how much they are above the one before
function META:TakeDifferences(count)
	local array = self:Take("uint16_t", count)

	for i = 1, count - 1 do
		array[i] = array[i] + array[i - 1]
	end

	return array
end

-- the points that a shape moves, and how far, all x first
function META:TakeShape(count)
	return {
		count = count,
		points = self:TakeDifferences(count),
		vectors = self:Take("int16_t", count * 3),
	}
end

function META:Close()
	assert(self.offset == #self.bytes, "a packed file is not as long as it says")
end

return packed_file
