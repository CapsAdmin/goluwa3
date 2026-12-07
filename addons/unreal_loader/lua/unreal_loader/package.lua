local ffi = require("ffi")
local Buffer = import("goluwa/structs/buffer.lua")
local fs = import("goluwa/filesystem/fs.lua")
local deflate = import("goluwa/codecs/deflate.lua")
local package = {}
package.PACKAGE_FILE_TAG = 0x9E2A83C1
package.PKG_FILTER_EDITOR_ONLY = 0x80000000
package.BULKDATA_PAYLOAD_AT_END_OF_FILE = 0x1
package.BULKDATA_SERIALIZE_COMPRESSED_ZLIB = 0x2
package.BULKDATA_UNUSED = 0x20
package.BULKDATA_PAYLOAD_IN_SEPARATE_FILE = 0x100
package.BULKDATA_SIZE_64BIT = 0x2000
package.BULKDATA_BAD_DATA_VERSION = 0x8000
package.BULKDATA_NO_OFFSET_FIXUP = 0x10000
package.CUSTOM_VERSIONS = {
	editor = "ed68b0e4e94294f40bda31a241bb462e",
	release = "4ce49a21a0154f97b1c2a12d4f7e9ea3",
	ue5_main = "697dd5812e64f34a9e9b1fd36b4bac5c",
	rendering = "eadd8e12b14bfa4eab0279ec9b6d7c51",
	framework = "cf2a41cfe6dd4ab9a46e6dacf87b8ca1",
}
local META = {}
META.__index = META

local function guid_hex(bytes)
	return (bytes:gsub(".", function(c)
		return string.format("%02x", c:byte())
	end))
end

local function utf16_to_utf8(bytes)
	local out = {}

	for i = 1, #bytes - 1, 2 do
		local code = bytes:byte(i) + bytes:byte(i + 1) * 256

		if code < 0x80 then
			out[#out + 1] = string.char(code)
		elseif code < 0x800 then
			out[#out + 1] = string.char(0xC0 + bit.rshift(code, 6), 0x80 + bit.band(code, 0x3F))
		else
			out[#out + 1] = string.char(
				0xE0 + bit.rshift(code, 12),
				0x80 + bit.band(bit.rshift(code, 6), 0x3F),
				0x80 + bit.band(code, 0x3F)
			)
		end
	end

	return table.concat(out)
end

function package.ReadFString(buf)
	local length = buf:ReadI32()

	if length == 0 then return "" end

	if length < 0 then
		return utf16_to_utf8(buf:ReadBytes(-length * 2)):sub(1, -2)
	end

	return buf:ReadBytes(length):sub(1, -2)
end

function package.ReadGuid(buf)
	return guid_hex(buf:ReadBytes(16))
end

function package.ReadI64(buf)
	return tonumber(buf:ReadI64())
end

function META:ReadName(buf)
	local index = buf:ReadI32()
	local number = buf:ReadI32()
	local name = self.names[index + 1]

	if not name then
		error(
			string.format("%s: name index %d out of range at %d", self.path, index, buf:GetPosition() - 8),
			2
		)
	end

	if number > 0 then return name .. "_" .. (number - 1) end

	return name
end

function META:CustomVersion(key)
	return self.custom_versions[package.CUSTOM_VERSIONS[key] or key] or -1
end

function META:IsFilterEditorOnly()
	return bit.band(self.package_flags, package.PKG_FILTER_EDITOR_ONLY) ~= 0
end

function META:ReadSummary()
	local buf = self.buf
	local tag = buf:ReadU32()

	if tag ~= package.PACKAGE_FILE_TAG then
		error(self.path .. ": not an unreal package", 2)
	end

	self.legacy_version = buf:ReadI32()

	if self.legacy_version ~= -4 then buf:ReadI32() end

	self.ue4_version = buf:ReadI32()
	self.ue5_version = self.legacy_version <= -8 and buf:ReadI32() or 0
	self.licensee_version = buf:ReadI32()
	self.custom_versions = {}

	if self.legacy_version <= -2 then
		for _ = 1, buf:ReadI32() do
			if self.legacy_version == -2 then
				local key = tostring(buf:ReadI32())
				self.custom_versions[key] = buf:ReadI32()
			elseif self.legacy_version >= -5 then
				local key = package.ReadGuid(buf)
				self.custom_versions[key] = buf:ReadI32()
				package.ReadFString(buf)
			else
				local key = package.ReadGuid(buf)
				self.custom_versions[key] = buf:ReadI32()
			end
		end
	end

	if self.ue4_version == 0 then
		error(self.path .. ": unversioned packages are not supported", 2)
	end

	local ue4, ue5 = self.ue4_version, self.ue5_version
	self.total_header_size = buf:ReadI32()
	self.folder_name = package.ReadFString(buf)
	self.package_flags = buf:ReadU32()
	self.name_count = buf:ReadI32()
	self.name_offset = buf:ReadI32()

	if ue5 >= 1008 then
		self.soft_object_path_count = buf:ReadI32()
		self.soft_object_path_offset = buf:ReadI32()
	end

	if not self:IsFilterEditorOnly() and ue4 >= 516 then package.ReadFString(buf) end

	if ue4 >= 459 then
		buf:ReadI32()
		buf:ReadI32()
	end

	self.export_count = buf:ReadI32()
	self.export_offset = buf:ReadI32()
	self.import_count = buf:ReadI32()
	self.import_offset = buf:ReadI32()

	if ue5 >= 1015 then buf:Advance(16) end

	buf:ReadI32()

	if ue4 >= 384 then
		buf:ReadI32()
		buf:ReadI32()
	end

	if ue4 >= 510 then buf:ReadI32() end

	buf:ReadI32()

	if ue5 >= 1016 then buf:Advance(20) else package.ReadGuid(buf) end

	if not self:IsFilterEditorOnly() then
		if ue4 >= 518 then package.ReadGuid(buf) end

		if ue4 >= 518 and ue4 < 520 then package.ReadGuid(buf) end
	end

	for _ = 1, buf:ReadI32() do
		buf:ReadI32()
		buf:ReadI32()
	end

	if ue4 >= 336 then
		self.engine_version = {
			buf:ReadU16(),
			buf:ReadU16(),
			buf:ReadU16(),
			buf:ReadU32(),
			package.ReadFString(buf),
		}
	else
		buf:ReadU32()
	end

	if ue4 >= 444 then
		buf:ReadU16()
		buf:ReadU16()
		buf:ReadU16()
		buf:ReadU32()
		package.ReadFString(buf)
	end

	if buf:ReadU32() ~= 0 then
		error(self.path .. ": compressed packages are not supported", 2)
	end

	if buf:ReadI32() ~= 0 then
		error(self.path .. ": compressed packages are not supported", 2)
	end

	buf:ReadU32()

	for _ = 1, buf:ReadI32() do
		package.ReadFString(buf)
	end

	if self.legacy_version > -7 then buf:ReadI32() end

	buf:ReadI32()
	self.bulk_data_start_offset = package.ReadI64(buf)

	if ue4 >= 224 then buf:ReadI32() end

	if ue4 >= 326 then
		for _ = 1, buf:ReadI32() do
			buf:ReadI32()
		end
	elseif ue4 >= 278 then
		buf:ReadI32()
	end

	if ue4 >= 507 then
		buf:ReadI32()
		buf:ReadI32()
	end

	if ue5 >= 1001 then buf:ReadI32() end

	self.payload_toc_offset = ue5 >= 1002 and package.ReadI64(buf) or -1

	if ue5 >= 1009 then buf:ReadI32() end
end

function META:ReadNameTable()
	local buf = self.buf
	buf:SetPosition(self.name_offset)
	local names = {}

	for i = 1, self.name_count do
		names[i] = package.ReadFString(buf)

		if self.ue4_version >= 504 then buf:ReadU32() end
	end

	self.names = names
end

function META:ReadImportTable()
	local buf = self.buf
	buf:SetPosition(self.import_offset)
	local imports = {}

	for i = 1, self.import_count do
		local import_info = {
			class_package = self:ReadName(buf),
			class_name = self:ReadName(buf),
			outer_index = buf:ReadI32(),
			object_name = self:ReadName(buf),
		}

		if self.ue4_version >= 520 and not self:IsFilterEditorOnly() then
			self:ReadName(buf)
		end

		if self.ue5_version >= 1003 then buf:ReadI32() end

		imports[i] = import_info
	end

	self.imports = imports
end

function META:ReadExportTable()
	local buf = self.buf
	local ue4, ue5 = self.ue4_version, self.ue5_version
	buf:SetPosition(self.export_offset)
	local exports = {}

	for i = 1, self.export_count do
		local export = {index = i}
		export.class_index = buf:ReadI32()
		export.super_index = buf:ReadI32()

		if ue4 >= 508 then export.template_index = buf:ReadI32() end

		export.outer_index = buf:ReadI32()
		export.object_name = self:ReadName(buf)
		export.object_flags = buf:ReadU32()

		if ue4 >= 511 then
			export.serial_size = package.ReadI64(buf)
			export.serial_offset = package.ReadI64(buf)
		else
			export.serial_size = buf:ReadI32()
			export.serial_offset = buf:ReadI32()
		end

		buf:ReadI32()
		buf:ReadI32()
		buf:ReadI32()

		if ue5 < 1005 then buf:Advance(16) end

		if ue5 >= 1006 then buf:ReadI32() end

		buf:ReadU32()

		if ue4 >= 365 then buf:ReadI32() end

		if ue4 >= 485 then export.is_asset = buf:ReadI32() ~= 0 end

		if ue5 >= 1003 then buf:ReadI32() end

		if ue4 >= 507 then buf:Advance(20) end

		if ue5 >= 1010 then buf:Advance(16) end

		exports[i] = export
	end

	self.exports = exports
end

function package.OpenData(data, path)
	local self = setmetatable({}, META)
	self.path = path or "?"
	self.data = data
	self.buf = Buffer.New(data, #data)
	self:ReadSummary()
	self:ReadNameTable()
	self:ReadImportTable()
	self:ReadExportTable()

	for _, export in ipairs(self.exports) do
		export.class_name = self:GetObjectName(export.class_index)
	end

	return self
end

function package.Open(path)
	return package.OpenData(assert(fs.read_file(path)), path)
end

function META:GetObjectName(index)
	if index == 0 then return nil end

	if index < 0 then return self.imports[-index].object_name end

	return self.exports[index].object_name
end

function META:GetObject(index)
	if index < 0 then return self.imports[-index] end

	if index > 0 then return self.exports[index] end
end

function META:GetObjectPath(index)
	local parts = {}

	while index ~= 0 do
		local object = self:GetObject(index)
		table.insert(parts, 1, object.object_name)
		index = object.outer_index
	end

	return parts
end

function META:GetImportPackageAndName(index)
	local parts = self:GetObjectPath(index)
	return parts[1], parts[#parts], parts
end

function META:FindExports(class_name)
	local out = {}

	for _, export in ipairs(self.exports) do
		if export.class_name == class_name then out[#out + 1] = export end
	end

	return out
end

function META:FindMainExport(class_name)
	local package_name = self.path:match("([^/]+)%.u[a-z]+$")

	for _, export in ipairs(self.exports) do
		if
			export.outer_index == 0 and
			(
				not class_name or
				export.class_name == class_name
			)
			and
			(
				export.is_asset or
				export.object_name == package_name
			)
		then
			return export
		end
	end
end

function META:GetExportOuter(export)
	if export.outer_index > 0 then return self.exports[export.outer_index] end
end

do
	local function read_vector(self, buf, size, count)
		local double = size == count * 8
		local out = {}

		for i = 1, count do
			out[i] = double and buf:ReadDouble() or buf:ReadFloat()
		end

		return out
	end

	local native_structs = {}
	native_structs.Vector = function(self, buf, size)
		local v = read_vector(self, buf, size, 3)
		return {x = v[1], y = v[2], z = v[3]}
	end
	native_structs.Vector3f = native_structs.Vector
	native_structs.Vector2D = function(self, buf, size)
		local v = read_vector(self, buf, size, 2)
		return {x = v[1], y = v[2]}
	end
	native_structs.Vector4 = function(self, buf, size)
		local v = read_vector(self, buf, size, 4)
		return {x = v[1], y = v[2], z = v[3], w = v[4]}
	end
	native_structs.Quat = native_structs.Vector4
	native_structs.Plane = native_structs.Vector4
	native_structs.Rotator = function(self, buf, size)
		local v = read_vector(self, buf, size, 3)
		return {pitch = v[1], yaw = v[2], roll = v[3]}
	end
	native_structs.LinearColor = function(self, buf)
		return {
			r = buf:ReadFloat(),
			g = buf:ReadFloat(),
			b = buf:ReadFloat(),
			a = buf:ReadFloat(),
		}
	end
	native_structs.Color = function(self, buf)
		local b, g, r, a = buf:ReadU8(), buf:ReadU8(), buf:ReadU8(), buf:ReadU8()
		return {r = r / 255, g = g / 255, b = b / 255, a = a / 255}
	end
	native_structs.Guid = function(self, buf)
		return package.ReadGuid(buf)
	end
	native_structs.IntPoint = function(self, buf)
		return {x = buf:ReadI32(), y = buf:ReadI32()}
	end
	native_structs.IntVector = function(self, buf)
		return {x = buf:ReadI32(), y = buf:ReadI32(), z = buf:ReadI32()}
	end
	native_structs.Box = function(self, buf, size)
		local v = read_vector(self, buf, size - 1, 6)
		return {
			min = {x = v[1], y = v[2], z = v[3]},
			max = {x = v[4], y = v[5], z = v[6]},
			valid = buf:ReadU8() ~= 0,
		}
	end
	native_structs.Box2D = function(self, buf, size)
		local v = read_vector(self, buf, size - 1, 4)
		return {
			min = {x = v[1], y = v[2]},
			max = {x = v[3], y = v[4]},
			valid = buf:ReadU8() ~= 0,
		}
	end
	native_structs.SoftObjectPath = function(self, buf)
		return self:ReadSoftObjectPath(buf)
	end
	native_structs.SoftClassPath = native_structs.SoftObjectPath
	native_structs.StringAssetReference = native_structs.SoftObjectPath
	native_structs.PerPlatformFloat = function(self, buf)
		buf:ReadU32()
		return buf:ReadFloat()
	end
	native_structs.PerPlatformInt = function(self, buf)
		buf:ReadU32()
		return buf:ReadI32()
	end
	native_structs.PerPlatformBool = function(self, buf)
		buf:ReadU32()
		return buf:ReadU32() ~= 0
	end
	native_structs.FrameNumber = function(self, buf)
		return buf:ReadI32()
	end
	native_structs.DateTime = function(self, buf)
		return package.ReadI64(buf)
	end
	native_structs.Timespan = native_structs.DateTime
	local expression_input_fields = {
		Expression = true,
		OutputIndex = true,
		InputName = true,
		Mask = true,
		MaskR = true,
		MaskG = true,
		MaskB = true,
		MaskA = true,
		UseConstant = true,
		Constant = true,
		ExpressionName = true,
		None = true,
	}

	local function is_expression_input(struct_name)
		return struct_name == "ExpressionInput" or
			struct_name:find("MaterialInput$") or
			struct_name:find("MaterialInputVector$") or
			struct_name == "MaterialAttributesInput"
	end

	function META:LooksLikeTag(buf)
		local pos = buf:GetPosition()
		local name = self.names[buf:ReadI32() + 1]
		local number = buf:ReadI32()
		local type_name = self.names[buf:ReadI32() + 1]
		buf:SetPosition(pos)
		return name ~= nil and
			number == 0 and
			expression_input_fields[name] and
			(
				name == "None" or
				type_name ~= nil and
				type_name:ends_with("Property")
			)
	end

	function META:LooksLikePropertyTag(buf)
		local pos = buf:GetPosition()
		local name = self.names[buf:ReadI32() + 1]
		local number = buf:ReadI32()
		local type_name = self.names[buf:ReadI32() + 1]
		buf:SetPosition(pos)
		return name ~= nil and
			number >= 0 and
			number < 65536 and
			(
				name == "None" or
				(
					type_name ~= nil and
					type_name:ends_with("Property")
				)
			)
	end

	function META:ReadExpressionInput(buf, size)
		if self:LooksLikeTag(buf) then return self:ReadProperties(buf) end

		local input = {Expression = buf:ReadI32(), OutputIndex = buf:ReadI32()}

		if size and size >= 36 then
			buf:Advance(8)
			input.Mask = buf:ReadI32()
			input.MaskR = buf:ReadI32()
			input.MaskG = buf:ReadI32()
			input.MaskB = buf:ReadI32()
			input.MaskA = buf:ReadI32()
		end

		return input
	end

	function META:ReadSoftObjectPath(buf)
		if self.ue5_version >= 1007 then
			local package_name = self:ReadName(buf)
			local asset_name = self:ReadName(buf)
			local sub_path = package.ReadFString(buf)
			return {
				path = asset_name == "None" and package_name or (package_name .. "." .. asset_name),
				sub_path = sub_path,
			}
		end

		if self.ue4_version >= 514 then
			return {path = self:ReadName(buf), sub_path = package.ReadFString(buf)}
		end

		return {path = package.ReadFString(buf), sub_path = ""}
	end

	function META:ReadStruct(buf, struct_name, size)
		local native = native_structs[struct_name]

		if native then return native(self, buf, size) end

		if is_expression_input(struct_name) then
			return self:ReadExpressionInput(buf, size)
		end

		local ok, value = pcall(self.ReadProperties, self, buf)

		if ok then return value end
	end

	function META:ReadPropertyValue(buf, type_name, tag, size, in_container)
		if type_name == "IntProperty" then
			return buf:ReadI32()
		elseif type_name == "FloatProperty" then
			return buf:ReadFloat()
		elseif type_name == "DoubleProperty" then
			return buf:ReadDouble()
		elseif type_name == "BoolProperty" then
			if in_container then return buf:ReadU8() ~= 0 end

			return tag.bool_value
		elseif type_name == "ByteProperty" then
			if in_container then
				if size and size >= 8 then return self:ReadName(buf) end

				return buf:ReadU8()
			end

			if tag.enum_name and tag.enum_name ~= "None" then
				return self:ReadName(buf)
			end

			return buf:ReadU8()
		elseif type_name == "EnumProperty" then
			return self:ReadName(buf)
		elseif type_name == "NameProperty" then
			return self:ReadName(buf)
		elseif type_name == "StrProperty" then
			return package.ReadFString(buf)
		elseif
			type_name == "ObjectProperty" or
			type_name == "ClassProperty" or
			type_name == "InterfaceProperty" or
			type_name == "WeakObjectProperty"
		then
			return buf:ReadI32()
		elseif
			type_name == "SoftObjectProperty" or
			type_name == "AssetObjectProperty" or
			type_name == "SoftClassProperty"
		then
			return self:ReadSoftObjectPath(buf)
		elseif type_name == "UInt32Property" then
			return buf:ReadU32()
		elseif type_name == "Int64Property" then
			return package.ReadI64(buf)
		elseif type_name == "UInt64Property" then
			return tonumber(buf:ReadU64())
		elseif type_name == "Int16Property" then
			return buf:ReadI16()
		elseif type_name == "UInt16Property" then
			return buf:ReadU16()
		elseif type_name == "Int8Property" then
			local v = buf:ReadU8()
			return v >= 128 and v - 256 or v
		elseif type_name == "StructProperty" then
			return self:ReadStruct(buf, tag.struct_name, size)
		elseif type_name == "ArrayProperty" then
			local count = buf:ReadI32()
			local inner_type = tag.inner_type
			local out = {}

			if inner_type == "StructProperty" then
				if self.ue4_version < 500 then
					local element_size = count > 0 and (tag.size - 4) / count or 0

					for i = 1, count do
						local start = buf:GetPosition()

						if self:LooksLikePropertyTag(buf) then
							out[i] = self:ReadStruct(buf, "", element_size)
						else
							out[i] = false
							buf:SetPosition(start + element_size)
						end
					end

					return out
				end

				self:ReadName(buf)
				self:ReadName(buf)
				local inner_size = buf:ReadI32()
				buf:ReadI32()
				local struct_name = self:ReadName(buf)

				if self.ue4_version >= 441 then buf:Advance(16) end

				if self.ue4_version >= 503 and buf:ReadU8() ~= 0 then buf:Advance(16) end

				local element_size = count > 0 and inner_size / count or 0

				for i = 1, count do
					local start = buf:GetPosition()
					out[i] = self:ReadStruct(buf, struct_name, element_size)

					if native_structs[struct_name] == nil and out[i] == nil then
						buf:SetPosition(start + element_size)
					end
				end

				return out
			end

			local element_size = count > 0 and tag.size and ((tag.size - 4) / count) or nil

			for i = 1, count do
				out[i] = self:ReadPropertyValue(buf, inner_type, {}, element_size, true)
			end

			return out
		elseif type_name == "TextProperty" then
			return self:ReadText(buf)
		end

		return nil, "skip"
	end

	function META:ReadText(buf)
		buf:ReadU32()
		local history = buf:ReadU8()

		if history == 255 then
			if self.ue4_version >= 512 and buf:ReadU32() ~= 0 then
				return package.ReadFString(buf)
			end

			return ""
		elseif history == 0 then
			package.ReadFString(buf)
			package.ReadFString(buf)
			return package.ReadFString(buf)
		end
	end

	function META:ReadPropertyTag(buf)
		local tag = {}
		tag.name = self:ReadName(buf)

		if tag.name == "None" then return nil end

		tag.type = self:ReadName(buf)
		tag.size = buf:ReadI32()
		tag.array_index = buf:ReadI32()
		local type_name = tag.type

		if type_name == "StructProperty" then
			tag.struct_name = self:ReadName(buf)

			if self.ue4_version >= 441 then buf:Advance(16) end
		elseif type_name == "BoolProperty" then
			tag.bool_value = buf:ReadU8() ~= 0
		elseif type_name == "ByteProperty" or type_name == "EnumProperty" then
			tag.enum_name = self:ReadName(buf)
		elseif type_name == "ArrayProperty" then
			if self.ue4_version >= 282 then tag.inner_type = self:ReadName(buf) end
		elseif type_name == "SetProperty" then
			tag.inner_type = self:ReadName(buf)
		elseif type_name == "MapProperty" then
			tag.inner_type = self:ReadName(buf)
			tag.value_type = self:ReadName(buf)
		end

		if self.ue4_version >= 503 and buf:ReadU8() ~= 0 then buf:Advance(16) end

		return tag
	end

	function META:ReadProperties(buf)
		local props = {}

		while true do
			local tag = self:ReadPropertyTag(buf)

			if not tag then break end

			local start = buf:GetPosition()
			local value = self:ReadPropertyValue(buf, tag.type, tag, tag.size)
			buf:SetPosition(start + tag.size)

			if tag.array_index > 0 or props[tag.name] ~= nil then
				if type(props[tag.name]) ~= "table" or not props[tag.name].__static_array then
					props[tag.name] = {__static_array = true, [0] = props[tag.name]}
				end

				props[tag.name][tag.array_index] = value
			else
				props[tag.name] = value
			end
		end

		return props
	end
end

function META:ReadExport(export)
	if export.properties then return export.properties, export.native_offset end

	local buf = self.buf
	buf:SetPosition(export.serial_offset)
	export.properties = self:ReadProperties(buf)

	if not export.class_name or not export.class_name:find("^Default__") then
		if
			export.class_index ~= 0 and
			buf:GetPosition() + 4 <= export.serial_offset + export.serial_size
		then
			if buf:ReadI32() ~= 0 then buf:Advance(16) end
		end
	end

	export.native_offset = buf:GetPosition()
	return export.properties, export.native_offset
end

function META:GetExportReader(export)
	self:ReadExport(export)
	self.buf:SetPosition(export.native_offset)
	return self.buf, export.serial_offset + export.serial_size
end

function META:ReadBulkData(buf)
	local flags = buf:ReadU32()
	local element_count, size_on_disk

	if bit.band(flags, package.BULKDATA_SIZE_64BIT) ~= 0 then
		element_count = package.ReadI64(buf)
		size_on_disk = package.ReadI64(buf)
	else
		element_count = buf:ReadI32()
		size_on_disk = buf:ReadI32()
	end

	local offset = package.ReadI64(buf)

	if bit.band(flags, package.BULKDATA_BAD_DATA_VERSION) ~= 0 then buf:ReadU16() end

	local bulk = {flags = flags, element_count = element_count, size_on_disk = size_on_disk}

	if bit.band(flags, package.BULKDATA_UNUSED) ~= 0 or element_count == 0 then
		bulk.empty = true
		return bulk
	end

	if bit.band(flags, package.BULKDATA_PAYLOAD_IN_SEPARATE_FILE) ~= 0 then
		error(self.path .. ": bulk data in a separate file is not supported")
	end

	if bit.band(flags, package.BULKDATA_PAYLOAD_AT_END_OF_FILE) ~= 0 then
		if bit.band(flags, package.BULKDATA_NO_OFFSET_FIXUP) == 0 then
			offset = offset + self.bulk_data_start_offset
		end
	else
		offset = buf:GetPosition()
		buf:Advance(size_on_disk)
	end

	bulk.offset = offset
	return bulk
end

function META:GetBulkDataBytes(bulk)
	if bulk.empty then return "" end

	local raw = self.data:sub(bulk.offset + 1, bulk.offset + bulk.size_on_disk)

	if bit.band(bulk.flags, package.BULKDATA_SERIALIZE_COMPRESSED_ZLIB) ~= 0 then
		return package.DecompressChunked(raw)
	end

	return raw
end

function package.DecompressChunked(raw)
	local buf = Buffer.New(raw, #raw)
	local tag = package.ReadI64(buf)

	if tag ~= package.PACKAGE_FILE_TAG then
		error("bad compressed chunk tag " .. tostring(tag))
	end

	local chunk_size = package.ReadI64(buf)
	local compressed_total = package.ReadI64(buf)
	local uncompressed_total = package.ReadI64(buf)
	local chunk_count = math.ceil(uncompressed_total / chunk_size)
	local chunks = {}

	for i = 1, chunk_count do
		chunks[i] = {package.ReadI64(buf), package.ReadI64(buf)}
	end

	local out = {}

	for i, chunk in ipairs(chunks) do
		local compressed = buf:ReadBytes(chunk[1])
		local result, size = deflate.Decode(compressed, "zlib")
		out[i] = ffi.string(result.Buffer, size)
	end

	return table.concat(out)
end

do
	local MAGIC = "\xb7\x75\x63\x62"

	local function be32(s, i)
		local a, b, c, d = s:byte(i, i + 3)
		return a * 16777216 + b * 65536 + c * 256 + d
	end

	-- ue5 editor payloads live in the package trailer as FCompressedBuffers, found here by their header
	function META:GetPayloads()
		if self.payloads then return self.payloads end

		local payloads = {}
		local data = self.data
		local pos = math.max(self.bulk_data_start_offset, 0) + 1

		while true do
			local i = data:find(MAGIC, pos, true)

			if not i then break end

			local method = data:byte(i + 8)
			local block_count = be32(data, i + 12)
			local raw_size = be32(data, i + 16) * 4294967296 + be32(data, i + 20)
			local compressed_size = be32(data, i + 24) * 4294967296 + be32(data, i + 28)

			if
				method <= 4 and
				raw_size > 0 and
				block_count > 0 and
				i - 1 + compressed_size <= #data
			then
				payloads[#payloads + 1] = {offset = i - 1, raw_size = raw_size, size = compressed_size}
				pos = i + compressed_size
			else
				pos = i + 4
			end
		end

		self.payloads = payloads
		return payloads
	end

	function META:GetPayloadBytes(payload)
		return self.data:sub(payload.offset + 1, payload.offset + payload.size)
	end

	function package.DecompressBuffer(bytes)
		local oodle = import("lua/unreal_loader/oodle.lua")
		local lz4 = import("goluwa/codecs/lz4.lua")
		local src = ffi.cast("const uint8_t *", bytes)
		local method = bytes:byte(9)
		local block_size_exponent = bytes:byte(12)
		local block_count = be32(bytes, 13)
		local raw_size = be32(bytes, 17) * 4294967296 + be32(bytes, 21)

		if method == 0 then return bytes:sub(65, 64 + raw_size) end

		local out = ffi.new("uint8_t[?]", raw_size)
		local block_size = 2 ^ block_size_exponent
		local pos = 64 + block_count * 4
		local dst = 0

		for b = 1, block_count do
			local compressed = be32(bytes, 65 + (b - 1) * 4)
			local raw_block = math.min(block_size, raw_size - dst)

			if compressed == raw_block then
				ffi.copy(out + dst, src + pos, raw_block)
			elseif method == 3 then
				oodle.Decompress(src + pos, compressed, raw_block, out + dst)
			elseif method == 4 then
				ffi.copy(out + dst, lz4.DecodeBlock(src, pos, pos + compressed, raw_block), raw_block)
			else
				error("unsupported compressed buffer method " .. method)
			end

			pos = pos + compressed
			dst = dst + raw_block
		end

		return ffi.string(out, raw_size)
	end
end

package.META = META
return package
