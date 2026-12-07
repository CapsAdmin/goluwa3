local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local package = {}
package.PACKAGE_FILE_TAG = 0x9E2A83C1
package.RF_HAS_STACK = 0x02000000
local u8_ptr = ffi.typeof("const uint8_t *")
local i16_ptr = ffi.typeof("const int16_t *")
local u16_ptr = ffi.typeof("const uint16_t *")
local i32_ptr = ffi.typeof("const int32_t *")
local u32_ptr = ffi.typeof("const uint32_t *")
local f32_ptr = ffi.typeof("const float *")
local Reader = {}
Reader.__index = Reader

function package.NewReader(data, path)
	return setmetatable(
		{
			data = data,
			ptr = ffi.cast(u8_ptr, data),
			pos = 0,
			size = #data,
			limit = #data,
			path = path,
		},
		Reader
	)
end

function Reader:OutOfBounds(n)
	error(
		string.format("%s: reading %d bytes at %d past %d", self.path, n, self.pos, self.limit),
		3
	)
end

function Reader:Seek(pos)
	if pos < 0 or pos > self.limit then
		error(string.format("%s: seek to %d outside of %d bytes", self.path, pos, self.limit), 2)
	end

	self.pos = pos
end

function Reader:Skip(n)
	self:Seek(self.pos + n)
end

function Reader:U8()
	if self.pos + 1 > self.limit then self:OutOfBounds(1) end

	local v = self.ptr[self.pos]
	self.pos = self.pos + 1
	return v
end

function Reader:I16()
	if self.pos + 2 > self.limit then self:OutOfBounds(2) end

	local v = ffi.cast(i16_ptr, self.ptr + self.pos)[0]
	self.pos = self.pos + 2
	return v
end

function Reader:U16()
	if self.pos + 2 > self.limit then self:OutOfBounds(2) end

	local v = ffi.cast(u16_ptr, self.ptr + self.pos)[0]
	self.pos = self.pos + 2
	return v
end

function Reader:I32()
	if self.pos + 4 > self.limit then self:OutOfBounds(4) end

	local v = ffi.cast(i32_ptr, self.ptr + self.pos)[0]
	self.pos = self.pos + 4
	return v
end

function Reader:U32()
	if self.pos + 4 > self.limit then self:OutOfBounds(4) end

	local v = ffi.cast(u32_ptr, self.ptr + self.pos)[0]
	self.pos = self.pos + 4
	return v
end

function Reader:F32()
	if self.pos + 4 > self.limit then self:OutOfBounds(4) end

	local v = ffi.cast(f32_ptr, self.ptr + self.pos)[0]
	self.pos = self.pos + 4
	return v
end

function Reader:Vector()
	return self:F32(), self:F32(), self:F32()
end

function Reader:Bytes(n)
	if n < 0 or self.pos + n > self.limit then self:OutOfBounds(n) end

	local s = ffi.string(self.ptr + self.pos, n)
	self.pos = self.pos + n
	return s
end

function Reader:Pointer()
	return self.ptr + self.pos
end

function Reader:Compact()
	local b = self:U8()
	local negative = b >= 0x80
	local value = b % 0x40

	if bit.band(b, 0x40) ~= 0 then
		local shift = 6

		repeat
			b = self:U8()
			value = value + bit.band(b, 0x7F) * 2 ^ shift
			shift = shift + 7		
		until b < 0x80 or shift > 27
	end

	return negative and -value or value
end

function Reader:FString()
	local length = self:Compact()

	if length == 0 then return "" end

	if self.pos + math.abs(length) * (length < 0 and 2 or 1) > self.limit then
		self:OutOfBounds(math.abs(length))
	end

	if length < 0 then
		local chars = {}

		for i = 1, -length do
			local code = self:U16()

			if code ~= 0 then
				chars[#chars + 1] = code < 0x80 and string.char(code) or "?"
			end
		end

		return table.concat(chars)
	end

	return self:Bytes(length):sub(1, -2)
end

function Reader:Array(read_element, ...)
	local out = {}

	for i = 1, self:Compact() do
		out[i] = read_element(self, ...)
	end

	return out
end

local META = {}
META.__index = META
package.META = META

function package.Open(path)
	local data = assert(fs.read_file(path))
	local self = setmetatable({path = path, name = path:match("([^/]+)%.[^./]+$")}, META)
	local r = package.NewReader(data, path)
	self.reader = r
	self.parses_from = {}
	self.property_count = 0
	self.struct_array_ends = {}

	if r:U32() ~= package.PACKAGE_FILE_TAG then
		error(path .. ": not an unreal package", 2)
	end

	self.version = r:U16()
	self.licensee = r:U16()
	self.flags = r:U32()
	local name_count, name_offset = r:I32(), r:I32()
	local export_count, export_offset = r:I32(), r:I32()
	local import_count, import_offset = r:I32(), r:I32()
	local names = {}
	r:Seek(name_offset)

	for i = 0, name_count - 1 do
		names[i] = r:FString()
		r:U32()
	end

	self.names = names
	local imports = {}
	r:Seek(import_offset)

	for i = 1, import_count do
		imports[i] = {
			class_package = names[r:Compact()],
			class_name = names[r:Compact()],
			outer_index = r:I32(),
			object_name = names[r:Compact()],
		}
	end

	self.imports = imports
	local exports = {}
	r:Seek(export_offset)

	for i = 1, export_count do
		local export = {
			index = i,
			class_index = r:Compact(),
			super_index = r:Compact(),
			outer_index = r:I32(),
			object_name = names[r:Compact()],
			object_flags = r:U32(),
		}
		export.serial_size = r:Compact()
		export.serial_offset = export.serial_size > 0 and r:Compact() or 0
		exports[i] = export
	end

	self.exports = exports

	for _, export in ipairs(exports) do
		export.class_name = export.class_index == 0 and "Class" or self:GetObjectName(export.class_index)
	end

	return self
end

function META:GetObject(index)
	if index < 0 then return self.imports[-index] end

	if index > 0 then return self.exports[index] end
end

function META:GetObjectName(index)
	local object = self:GetObject(index)
	return object and object.object_name
end

function META:GetObjectPath(index)
	local parts = {}

	while index ~= 0 do
		local object = self:GetObject(index)
		table.insert(parts, 1, object.object_name)
		index = object.outer_index
	end

	return table.concat(parts, ".")
end

function META:FindExports(class_name)
	local out = {}

	for _, export in ipairs(self.exports) do
		if export.class_name == class_name then out[#out + 1] = export end
	end

	return out
end

function META:FindExport(name, class_name)
	for _, export in ipairs(self.exports) do
		if
			export.object_name:lower() == name:lower() and
			(
				not class_name or
				export.class_name == class_name
			)
		then
			return export
		end
	end
end

function META:FindExportByPath(path, class_name)
	if not self.by_path then
		self.by_path = {}

		for _, export in ipairs(self.exports) do
			local key = self:GetObjectPath(export.index):lower()
			local list = self.by_path[key]

			if not list then
				list = {}
				self.by_path[key] = list
			end

			list[#list + 1] = export
		end
	end

	local list = self.by_path[path:lower()]

	if not list then return nil end

	if class_name then
		for _, export in ipairs(list) do
			if export.class_name == class_name then return export end
		end
	end

	return list[1]
end

-- property type ids of a UE2 tagged property
local BYTE, INT, BOOL, FLOAT, OBJECT, NAME, DELEGATE, CLASS, ARRAY, STRUCT, VECTOR, ROTATOR, STR, MAP, FIXED_ARRAY = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
local SIZES = {[0] = 1, 2, 4, 12, 16}
-- arrays of structs whose stored size is short have been seen a few bytes short
local MAX_ARRAY_SIZE_ERROR = 16

local function read_struct(self, r, struct_name, size)
	if struct_name == "Vector" then
		local x, y, z = r:Vector()
		return {x = x, y = y, z = z}
	elseif struct_name == "Rotator" then
		return {pitch = r:I32(), yaw = r:I32(), roll = r:I32()}
	elseif struct_name == "Color" then
		local b, g, red, a = r:U8(), r:U8(), r:U8(), r:U8()
		return {r = red, g = g, b = b, a = a}
	end

	local start, limit = r.pos, r.limit
	r.limit = math.min(limit, start + size)
	local ok, props = pcall(self.ReadProperties, self, r)
	r.limit = limit

	if ok and r.pos == start + size then return props end

	return {raw_offset = start, raw_size = size}
end

-- UE2 tagged properties: values that need the class definition (arrays, unknown structs) are kept as {raw_offset, raw_size}
function META:ReadProperties(r, export)
	local props = {}
	local names = self.names

	if export and bit.band(export.object_flags, package.RF_HAS_STACK) ~= 0 then
		local node = r:Compact()
		r:Compact()
		r:Skip(12)

		if node ~= 0 then r:Compact() end
	end

	while true do
		local name = names[r:Compact()]

		if name == "None" then break end

		local info = r:U8()
		local kind = bit.band(info, 0x0F)
		local size_code = bit.band(bit.rshift(info, 4), 7)
		local is_array = bit.band(info, 0x80) ~= 0
		local struct_name

		if kind == STRUCT then struct_name = names[r:Compact()] end

		local size = SIZES[size_code]

		if size_code == 5 then
			size = r:U8()
		elseif size_code == 6 then
			size = r:U16()
		elseif size_code == 7 then
			size = r:I32()
		end

		local index = 0

		if is_array and kind ~= BOOL then
			local b = r:U8()

			if b < 0x80 then
				index = b
			elseif b < 0xC0 then
				index = (b - 0x80) * 256 + r:U8()
			else
				index = (b - 0xC0) * 0x1000000 + r:U8() * 0x10000 + r:U8() * 0x100 + r:U8()
			end
		end

		local start = r.pos
		local value

		if kind == BYTE then
			value = r:U8()
		elseif kind == INT then
			value = r:I32()
		elseif kind == BOOL then
			value = is_array
		elseif kind == FLOAT then
			value = r:F32()
		elseif kind == OBJECT or kind == CLASS then
			value = r:Compact()
		elseif kind == NAME then
			value = names[r:Compact()]
		elseif kind == STR then
			value = r:FString()
		elseif kind == VECTOR then
			value = read_struct(self, r, "Vector", size)
		elseif kind == ROTATOR then
			value = read_struct(self, r, "Rotator", size)
		elseif kind == STRUCT then
			value = read_struct(self, r, struct_name, size)
		else
			value = {raw_offset = start, raw_size = size}
		end

		if kind == ARRAY then
			-- some arrays of structs store a size that is short of their data, the game reads them by their type
			local declared_end, properties = self:MeasureStructArray(r, start, start + size)

			if declared_end ~= start + size and properties > 0 then
				local array_end = self:MeasureStructArray(r, start, r.limit)

				if
					array_end and
					array_end > start + size and
					array_end <= start + size + MAX_ARRAY_SIZE_ERROR and
					self:ParsesFrom(r, array_end)
				then
					size = array_end - start
					value.raw_size = size
				end
			end
		end

		r:Seek(start + size)
		self.property_count = self.property_count + 1

		if
			index > 0 or
			props[name] ~= nil and
			type(props[name]) == "table" and
			props[name].is_static_array
		then
			local array = props[name]

			if type(array) ~= "table" or not array.is_static_array then
				array = {is_static_array = true, [0] = array}
				props[name] = array
			end

			array[index] = value
		else
			props[name] = value
		end
	end

	return props
end

function META:ParsesFrom(r, pos)
	local cache = self.parses_from

	if cache[pos] == nil then
		local saved = r.pos
		r.pos = pos
		cache[pos] = pcall(self.ReadProperties, self, r)
		r.pos = saved
	end

	return cache[pos]
end

-- where an array of tagged structs at pos ends when read up to limit, and how many properties were whole on the way
function META:MeasureStructArray(r, pos, limit)
	limit = math.min(limit, r.limit)
	local key = pos .. ":" .. limit
	local cache = self.struct_array_ends

	if cache[key] == nil then
		local saved_pos, saved_limit = r.pos, r.limit
		local properties = self.property_count
		r.limit = limit
		local ok = pcall(function()
			r:Seek(pos)

			for _ = 1, r:Compact() do
				self:ReadProperties(r)
			end
		end)
		cache[key] = {ok and r.pos or false, self.property_count - properties}
		r.pos, r.limit = saved_pos, saved_limit
	end

	return cache[key][1], cache[key][2]
end

function META:ReadExport(export)
	if export.props then return export.props, export.data_offset end

	local r = self.reader
	r:Seek(export.serial_offset)
	r.limit = export.serial_offset + export.serial_size
	local ok, props = pcall(self.ReadProperties, self, r, export)
	r.limit = r.size

	if not ok then error(props, 0) end

	export.props = props
	export.data_offset = r.pos
	return export.props, export.data_offset
end

function META:SeekData(export)
	local _, offset = self:ReadExport(export)
	self.reader:Seek(offset)
	return self.reader
end

-- a dynamic array property, kept raw because its element type is only in the class definition
function META:ReadObjectArray(value)
	local r = self.reader
	r:Seek(value.raw_offset)
	return r:Array(r.Compact)
end

function META:ReadStructArray(value)
	local r = self.reader
	r:Seek(value.raw_offset)
	r.limit = value.raw_offset + value.raw_size
	local ok, out = pcall(function()
		local out = {}

		for i = 1, r:Compact() do
			out[i] = self:ReadProperties(r)
		end

		return out
	end)
	r.limit = r.size

	if not ok then error(out, 0) end

	return out
end

return package
