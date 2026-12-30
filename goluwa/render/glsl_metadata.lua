local ffi = require("ffi")
local FlagSet = import("goluwa/render/flag_set.lua")
local typeof
local FIELD_TYPE_BYTE_SIZE = {
	float = 4,
	int = 4,
	bool = 4,
	boolean = 4,
	vec2 = 8,
	vec3 = 12,
	vec4 = 16,
	ivec2 = 8,
	ivec3 = 12,
	ivec4 = 16,
	mat4 = 64,
	uint64_t = 8,
}
local GLSL_TO_FFI = {
	mat4 = "float",
	vec4 = "float",
	vec3 = "float",
	vec2 = "float",
	float = "float",
	bool = "int",
	boolean = "int",
	int = "int",
	ivec4 = "int",
	ivec3 = "int",
	ivec2 = "int",
	uint64_t = "uint64_t",
}
local GLSL_TO_ARRAY_SIZE = {
	mat4 = 16,
	vec4 = 4,
	vec3 = 3,
	vec2 = 2,
	ivec4 = 4,
	ivec3 = 3,
	ivec2 = 2,
	uint64_t = 1,
}
local GLSL_TO_LUA_TYPE = {
	mat4 = ffi.typeof("float[16]"),
	vec4 = ffi.typeof("float[4]"),
	vec3 = ffi.typeof("float[3]"),
	vec2 = ffi.typeof("float[2]"),
	float = ffi.typeof("float"),
	int = ffi.typeof("int"),
	ivec4 = ffi.typeof("int[4]"),
	ivec3 = ffi.typeof("int[3]"),
	ivec2 = ffi.typeof("int[2]"),
	uint64_t = ffi.typeof("uint64_t"),
}

local function flatten_fields(fields, out)
	out = out or {}

	for _, field in ipairs(fields) do
		if type(field[1]) == "table" then
			flatten_fields(field, out)
		elseif getmetatable(field[2]) == FlagSet then
			flatten_fields(field[2]:GetBlockFields(field[1]), out)
		else
			table.insert(out, field)
		end
	end

	return out
end

local function collect_block_writers(fields, out, seen)
	out = out or {}
	seen = seen or {}

	for _, field in ipairs(fields) do
		if type(field[1]) == "table" then
			if field.Write and not seen[field.Write] then
				seen[field.Write] = true
				out[#out + 1] = field.Write
			end

			collect_block_writers(field, out, seen)
		end
	end

	return out
end

local function get_field_info(field)
	local glsl_type = field[2]
	local array_size = type(field[3]) == "number" and field[3] or nil
	return {
		name = field[1],
		glsl_type = glsl_type,
		array_size = array_size,
		is_struct = type(glsl_type) == "table",
	}
end

local function get_layout_info(layout, glsl_type, array_size)
	layout = layout or "scalar"
	local base_alignment = 4
	local size = 4

	if type(glsl_type) == "table" then
		local struct_size = 0
		local max_alignment = 4

		for _, field in ipairs(glsl_type) do
			local field_alignment, field_size = get_layout_info(layout, field[2], field[3])
			max_alignment = math.max(max_alignment, field_alignment)
			struct_size = math.ceil(struct_size / field_alignment) * field_alignment
			struct_size = struct_size + field_size
		end

		struct_size = math.ceil(struct_size / max_alignment) * max_alignment
		base_alignment = max_alignment
		size = struct_size
	elseif
		glsl_type == "float" or
		glsl_type == "int" or
		glsl_type == "bool" or
		glsl_type == "boolean"
	then
		base_alignment = 4
		size = 4
	elseif glsl_type == "vec2" then
		base_alignment = 8
		size = 8
	elseif glsl_type == "vec3" then
		base_alignment = 16
		size = 12
	elseif glsl_type == "vec4" then
		base_alignment = 16
		size = 16
	elseif glsl_type == "mat4" then
		base_alignment = 16
		size = 64
	elseif glsl_type == "uint64_t" then
		base_alignment = 8
		size = 8
	end

	if layout == "scalar" then
		if
			glsl_type == "vec2" or
			glsl_type == "vec3" or
			glsl_type == "vec4" or
			glsl_type == "mat4"
		then
			base_alignment = 4
		end
	end

	if layout == "std140" then
		if array_size then
			base_alignment = math.max(base_alignment, 16)
			size = math.max(size, 16) * array_size
		end
	elseif array_size then
		size = size * array_size
	end

	return base_alignment, size
end

local function build_ffi_struct(layout, fields)
	layout = layout or "scalar"
	local local_struct_counter = 0
	local ffi_code = "struct __attribute__((packed)) {\n"
	local current_offset = 0
	local max_alignment = 16
	local struct_definitions = {}

	for _, field in ipairs(fields) do
		local info = get_field_info(field)
		local ffi_type = GLSL_TO_FFI[info.glsl_type] or info.glsl_type
		local base_size = GLSL_TO_ARRAY_SIZE[info.glsl_type]

		if info.is_struct then
			local_struct_counter = local_struct_counter + 1
			local struct_code = "struct __attribute__((packed)) {\n"
			local struct_offset = 0
			local struct_max_align = 4

			for _, struct_field in ipairs(info.glsl_type) do
				local sf_name = struct_field[1]
				local sf_type = struct_field[2]
				local sf_array_size = struct_field[3]
				local sf_ffi_type = GLSL_TO_FFI[sf_type] or sf_type
				local sf_base_size = GLSL_TO_ARRAY_SIZE[sf_type]
				local sf_base_alignment, sf_size = get_layout_info(layout, sf_type, sf_array_size)
				struct_max_align = math.max(struct_max_align, sf_base_alignment)
				local sf_aligned_offset = math.ceil(struct_offset / sf_base_alignment) * sf_base_alignment

				if sf_aligned_offset > struct_offset then
					struct_code = struct_code .. string.format("    char _pad_%d[%d];\n", struct_offset, sf_aligned_offset - struct_offset)
				end

				if sf_array_size and sf_base_size and sf_base_size > 1 then
					struct_code = struct_code .. string.format("    %s %s[%d][%d];\n", sf_ffi_type, sf_name, sf_array_size, sf_base_size)
				elseif sf_array_size or (sf_base_size and sf_base_size > 1) then
					struct_code = struct_code .. string.format("    %s %s[%d];\n", sf_ffi_type, sf_name, sf_array_size or sf_base_size)
				else
					struct_code = struct_code .. string.format("    %s %s;\n", sf_ffi_type, sf_name)
				end

				struct_offset = sf_aligned_offset + sf_size
			end

			local struct_final_size = math.ceil(struct_offset / struct_max_align) * struct_max_align

			if struct_final_size > struct_offset then
				struct_code = struct_code .. string.format("    char _pad_end[%d];\n", struct_final_size - struct_offset)
			end

			struct_code = struct_code .. "}"
			table.insert(struct_definitions, struct_code)
			ffi_type = "$"
			base_size = nil
			local base_alignment = struct_max_align
			local size = struct_final_size

			if info.array_size then size = size * info.array_size end

			max_alignment = math.max(max_alignment, base_alignment)
			local aligned_offset = math.ceil(current_offset / base_alignment) * base_alignment

			if aligned_offset > current_offset then
				ffi_code = ffi_code .. string.format("    char _pad_%d[%d];\n", current_offset, aligned_offset - current_offset)
			end

			if info.array_size then
				ffi_code = ffi_code .. string.format("    %s %s[%d];\n", ffi_type, info.name, info.array_size)
			else
				ffi_code = ffi_code .. string.format("    %s %s;\n", ffi_type, info.name)
			end

			current_offset = aligned_offset + size
		else
			local base_alignment, size = get_layout_info(layout, info.glsl_type, info.array_size)
			max_alignment = math.max(max_alignment, base_alignment)
			local aligned_offset = math.ceil(current_offset / base_alignment) * base_alignment

			if aligned_offset > current_offset then
				ffi_code = ffi_code .. string.format("    char _pad_%d[%d];\n", current_offset, aligned_offset - current_offset)
			end

			if info.array_size and base_size and base_size > 1 then
				ffi_code = ffi_code .. string.format("    %s %s[%d][%d];\n", ffi_type, info.name, info.array_size, base_size)
			elseif info.array_size or (base_size and base_size > 1) then
				ffi_code = ffi_code .. string.format("    %s %s[%d];\n", ffi_type, info.name, info.array_size or base_size)
			else
				ffi_code = ffi_code .. string.format("    %s %s;\n", ffi_type, info.name)
			end

			current_offset = aligned_offset + size
		end
	end

	local final_size = math.ceil(current_offset / max_alignment) * max_alignment

	if final_size > current_offset then
		ffi_code = ffi_code .. string.format("    char _pad_end[%d];\n", final_size - current_offset)
	end

	ffi_code = ffi_code .. "}"

	if #struct_definitions > 0 then
		ffi_code = table.concat(struct_definitions, "\n") .. "\n" .. ffi_code
	end

	return ffi_code
end

local function verify_layout(layout, struct_name, fields, ctype)
	layout = layout or "scalar"
	local current_offset = 0
	local max_alignment = (layout == "std140" or layout == "std430") and 16 or 4

	for _, field in ipairs(fields) do
		local info = get_field_info(field)
		local base_alignment, size = get_layout_info(layout, info.glsl_type, info.array_size)
		max_alignment = math.max(max_alignment, base_alignment)
		current_offset = math.ceil(current_offset / base_alignment) * base_alignment
		local ffi_offset = tonumber(ffi.offsetof(ctype, info.name))

		if ffi_offset ~= current_offset then
			error(
				string.format(
					"Uniform buffer/Push constant '%s' field '%s' has incorrect alignment for layout '%s'!\nGLSL expected offset: %d\nFFI (C) actual offset: %d\nType: %s%s",
					struct_name,
					info.name,
					layout,
					current_offset,
					ffi_offset,
					info.glsl_type,
					info.array_size and ("[" .. info.array_size .. "]") or ""
				),
				3
			)
		end

		current_offset = current_offset + size
	end

	local expected_total_size = math.ceil(current_offset / max_alignment) * max_alignment

	if layout == "std140" then
		expected_total_size = math.ceil(expected_total_size / 16) * 16
	end

	if ffi.sizeof(ctype) < expected_total_size then
		error(
			string.format(
				"Uniform buffer/Push constant '%s' has incorrect total size for layout '%s'!\nGLSL expected size: %d\nFFI (C) actual size: %d\nFFI (C) actual alignment: %d",
				struct_name,
				layout,
				expected_total_size,
				ffi.sizeof(ctype),
				ffi.alignof(ctype)
			),
			3
		)
	end
end

do
	local cache = {}

	-- luajit never frees an anonymous struct type, so building pipelines again (hot reload)
	-- would run its type table out. the same declaration gives the same type instead
	function typeof(decl, ...)
		local key = decl

		for i = 1, select("#", ...) do
			key = key .. "\0" .. tostring((select(i, ...)))
		end

		local ctype = cache[key]

		if not ctype then
			ctype = ffi.typeof(decl, ...)
			cache[key] = ctype
		end

		return ctype
	end
end

local function build_ffi_type(layout, struct_name, fields)
	layout = layout or "scalar"
	struct_name = struct_name or "AnonymousLayout"
	fields = fields or {}
	local flat_fields = flatten_fields(fields)
	local ctype = typeof(build_ffi_struct(layout, flat_fields))
	verify_layout(layout, struct_name, flat_fields, ctype)
	return ctype
end

local function normalize_block_type_name(name)
	local type_name = name:sub(1, 1):upper() .. name:sub(2)

	if type_name == name then type_name = type_name .. "_t" end

	return type_name
end

-- config blocks and attributes name types the glsl way, shaders take slang's names
local function slang_type(name)
	return (
		name:gsub("^([iubd]?)vec([234])$", function(prefix, size)
			return (
					{[""] = "float", i = "int", u = "uint", b = "bool", d = "double"}
				)[prefix] .. size
		end):gsub("^mat([234])$", "float%1x%1"):gsub("^mat([234])x([234])$", "float%1x%2")
	)
end

local function build_glsl_fields(fields)
	local glsl_fields = ""
	local struct_definitions = {}

	for _, field in ipairs(fields) do
		local info = get_field_info(field)
		local type_name = not info.is_struct and slang_type(info.glsl_type)

		if info.is_struct then
			local struct_name = info.name .. "_t"
			local struct_code = "struct " .. struct_name .. " {\n"

			for _, struct_field in ipairs(info.glsl_type) do
				local sf_name = struct_field[1]
				local sf_type = struct_field[2]
				local sf_array_size = struct_field[3]

				if sf_array_size then
					struct_code = struct_code .. string.format("    %s %s[%d];\n", slang_type(sf_type), sf_name, sf_array_size)
				else
					struct_code = struct_code .. string.format("    %s %s;\n", slang_type(sf_type), sf_name)
				end
			end

			struct_code = struct_code .. "};\n"
			table.insert(struct_definitions, struct_code)
			type_name = struct_name
		end

		if info.array_size then
			glsl_fields = glsl_fields .. string.format("    %s %s[%d];\n", type_name, info.name, info.array_size)
		else
			glsl_fields = glsl_fields .. string.format("    %s %s;\n", type_name, info.name)
		end
	end

	return glsl_fields, table.concat(struct_definitions, "")
end

local function get_scalar_field_size(field)
	local field_type = field[2]
	local field_size

	if type(field_type) == "table" then
		-- as a member it ends at its own alignment, not at the 16 bytes a whole block is rounded up to
		local _, struct_size = get_layout_info("scalar", field_type)
		field_size = struct_size
	else
		field_size = FIELD_TYPE_BYTE_SIZE[field_type]
	end

	assert(field_size, "unknown scalar field size for type " .. tostring(field_type))

	if type(field[3]) == "number" then field_size = field_size * field[3] end

	return field_size
end

local function build_field_descriptors(struct_ctype, fields)
	local descriptors = {}

	for i = 1, #fields do
		local field = fields[i]
		descriptors[i] = {
			name = field[1],
			offset = ffi.offsetof(struct_ctype, field[1]),
			size = get_scalar_field_size(field),
		}
	end

	return descriptors
end

local function get_scalar_layout_alignment(glsl_type)
	if type(glsl_type) == "table" then
		local max_alignment = 4

		for _, field in ipairs(glsl_type) do
			max_alignment = math.max(max_alignment, get_scalar_layout_alignment(field[2]))
		end

		return max_alignment
	end

	if glsl_type == "uint64_t" then return 8 end

	return 4
end

local function get_scalar_block_alignment(fields)
	local max_alignment = 4

	for _, field in ipairs(fields) do
		max_alignment = math.max(max_alignment, get_scalar_layout_alignment(field[2]))
	end

	return max_alignment
end

local function align_offset(offset, alignment)
	return math.ceil(offset / alignment) * alignment
end

-- Adreno reads a uint64_t at an offset of 8 modulo 16 in a uniform block as the one after it
local function pad_uniform_buffer_uint64(fields)
	local padded = {}
	local offset = 0

	for _, field in ipairs(fields) do
		if field[2] == "uint64_t" and offset % 16 ~= 0 then
			for _ = 1, (16 - offset % 16) / 4 do
				table.insert(padded, {"_uint64_pad_" .. #padded, "int"})
			end

			offset = align_offset(offset, 16)
		end

		offset = align_offset(offset, get_scalar_layout_alignment(field[2])) + get_scalar_field_size(field)
		table.insert(padded, field)
	end

	return padded
end

local function clone_constant_block(block)
	local copy = {}

	for key, value in pairs(block) do
		copy[key] = value
	end

	return copy
end

local function hoist_inline_block_metadata(block)
	local inline_block = block.Block

	if type(inline_block) ~= "table" then return end

	if block.Write == nil and inline_block.Write ~= nil then
		block.Write = inline_block.Write
	end

	if block.Source == nil and inline_block.Source ~= nil then
		block.Source = inline_block.Source
	end
end

local function normalize_block_source(block, size, alignment, kind)
	local source = block.Source

	if source == nil then return nil end

	if source._normalized then return source end

	if type(source) ~= "table" then
		error(string.format("%s '%s' source must be a table", kind, tostring(block.Name)), 3)
	end

	if type(source.get) ~= "function" then
		error(
			string.format("%s '%s' source.get must be a function", kind, tostring(block.Name)),
			3
		)
	end

	local source_ctype = source.ctype or source.struct

	if not source_ctype then
		error(
			string.format("%s '%s' source must provide ctype or struct", kind, tostring(block.Name)),
			3
		)
	end

	if source.field ~= nil and source.offset ~= nil then
		error(
			string.format(
				"%s '%s' source must specify either field or offset, not both",
				kind,
				tostring(block.Name)
			),
			3
		)
	end

	local offset = 0

	if source.field ~= nil then
		local ok, resolved_offset = pcall(ffi.offsetof, source_ctype, source.field)

		if not ok then
			error(
				string.format(
					"%s '%s' source field '%s' is invalid",
					kind,
					tostring(block.Name),
					tostring(source.field)
				),
				3
			)
		end

		offset = tonumber(resolved_offset)
	else
		offset = tonumber(source.offset) or 0
	end

	if offset < 0 then
		error(string.format("%s '%s' source offset must be >= 0", kind, tostring(block.Name)), 3)
	end

	local source_size = ffi.sizeof(source_ctype)

	if offset + size > source_size then
		error(
			string.format(
				"%s '%s' source slice [%d, %d) exceeds source size %d",
				kind,
				tostring(block.Name),
				offset,
				offset + size,
				source_size
			),
			3
		)
	end

	if offset % math.max(alignment or 1, 1) ~= 0 then
		error(
			string.format(
				"%s '%s' source offset %d is not aligned to %d bytes",
				kind,
				tostring(block.Name),
				offset,
				alignment or 1
			),
			3
		)
	end

	local normalized = clone_constant_block(source)
	normalized.ctype = source_ctype
	normalized.offset = offset
	normalized.size = source_size
	normalized._normalized = true
	return normalized
end

local function sanitize_color_blend_attachments(attachments)
	if not attachments or not attachments[1] then return nil end

	local result = {attachments = {}}

	for i, info in ipairs(attachments) do
		local attachment_info = type(info) == "table" and table.copy(info) or info

		if i == 1 and type(attachment_info) == "table" then
			attachment_info.blend = nil
			attachment_info.src_color_blend_factor = nil
			attachment_info.dst_color_blend_factor = nil
			attachment_info.color_blend_op = nil
			attachment_info.src_alpha_blend_factor = nil
			attachment_info.dst_alpha_blend_factor = nil
			attachment_info.alpha_blend_op = nil
			attachment_info.color_write_mask = nil
		end

		result.attachments[i] = attachment_info
	end

	return result
end

local function build_device_defines(device)
	return (
			device.cluster_acceleration_structure_supported and
			"#define DEVICE_CLUSTER_ACCELERATION_STRUCTURE 1\n" or
			""
		) .. (
			device.opacity_micromap_supported and
			"#define DEVICE_OPACITY_MICROMAP 1\n" or
			""
		) .. (
			device.buffer_int64_atomics_supported and
			"#define DEVICE_BUFFER_INT64_ATOMICS 1\n" or
			""
		)
end

local PRELUDE = [[
uint64_t packUint2x32(uint2 v) { return uint64_t(v.x) | (uint64_t(v.y) << 32); }
uint2 unpackUint2x32(uint64_t v) { return uint2(uint(v), uint(v >> 32)); }
extension matrix<float, 4, 4> { __init(matrix<float, 3, 3> m) { this = float4x4(float4(m[0], 0.0), float4(m[1], 0.0), float4(m[2], 0.0), float4(0.0, 0.0, 0.0, 1.0)); } }
// slang's RAY_FLAG_FORCE_OMM_2_STATE does not declare the capability it needs
uint ray_flag_force_opacity_micromap_2_state() { spirv_asm { OpCapability RayTracingOpacityMicromapEXT; OpExtension "SPV_EXT_opacity_micromap"; }; return 1024u; }
static const int CLUSTER_ID_NONE = -1;
[ForceInline] RayDesc ray_desc(float3 origin, float tmin, float3 direction, float tmax) { RayDesc ray; ray.Origin = origin; ray.TMin = tmin; ray.Direction = direction; ray.TMax = tmax; return ray; }
[ForceInline] int2 image_size<T : ITexelElement>(readonly writeonly RWTexture2D<T> image) { uint2 size; image.GetDimensions(size.x, size.y); return int2(size); }
[ForceInline] int3 image_size<T : ITexelElement>(readonly writeonly RWTexture2DArray<T> image) { uint3 size; image.GetDimensions(size.x, size.y, size.z); return int3(size); }
[ForceInline] int3 image_size<T : ITexelElement>(readonly writeonly RWTexture3D<T> image) { uint3 size; image.GetDimensions(size.x, size.y, size.z); return int3(size); }
[ForceInline] uint image_atomic_add(RWTexture2D<uint> image, int2 at, uint value) { uint original; InterlockedAdd(image[at], value, original); return original; }
[ForceInline] uint image_atomic_max(RWTexture2D<uint> image, int2 at, uint value) { uint original; InterlockedMax(image[at], value, original); return original; }
[ForceInline] uint image_atomic_min(RWTexture2D<uint> image, int2 at, uint value) { uint original; InterlockedMin(image[at], value, original); return original; }
[ForceInline] T fetch_texel<T : ITexelElement>(Sampler2D<T> s, int2 p, int lod) { return s.Load(int3(p, lod)); }
[ForceInline] T fetch_texel<T : ITexelElement>(Sampler2DArray<T> s, int3 p, int lod) { return s.Load(int4(p, lod)); }
[ForceInline] T fetch_texel<T : ITexelElement>(Sampler3D<T> s, int3 p, int lod) { return s.Load(int4(p, lod)); }
[ForceInline] int2 texture_size<T : ITexelElement>(Sampler2D<T> s, int lod) { uint2 size; uint levels; s.GetDimensions(uint(lod), size.x, size.y, levels); return int2(size); }
[ForceInline] int2 texture_size<T : ITexelElement>(SamplerCube<T> s, int lod) { uint2 size; uint levels; s.GetDimensions(uint(lod), size.x, size.y, levels); return int2(size); }
[ForceInline] int3 texture_size<T : ITexelElement>(Sampler2DArray<T> s, int lod) { uint3 size; uint levels; s.GetDimensions(uint(lod), size.x, size.y, size.z, levels); return int3(size); }
[ForceInline] int3 texture_size<T : ITexelElement>(Sampler3D<T> s, int lod) { uint3 size; uint levels; s.GetDimensions(uint(lod), size.x, size.y, size.z, levels); return int3(size); }
[ForceInline] int texture_levels<T : ITexelElement>(Sampler2D<T> s) { uint2 size; uint levels; s.GetDimensions(0u, size.x, size.y, levels); return int(levels); }
[ForceInline] int texture_levels<T : ITexelElement>(SamplerCube<T> s) { uint2 size; uint levels; s.GetDimensions(0u, size.x, size.y, levels); return int(levels); }
[ForceInline] int texture_levels<T : ITexelElement>(Sampler2DArray<T> s) { uint3 size; uint levels; s.GetDimensions(0u, size.x, size.y, size.z, levels); return int(levels); }
[ForceInline] int texture_levels<T : ITexelElement>(Sampler3D<T> s) { uint3 size; uint levels; s.GetDimensions(0u, size.x, size.y, size.z, levels); return int(levels); }
[ForceInline] uint atomic_add(__ref uint memory, uint value) { uint original; InterlockedAdd(memory, value, original); return original; }
[ForceInline] uint atomic_max(__ref uint memory, uint value) { uint original; InterlockedMax(memory, value, original); return original; }
[ForceInline] uint atomic_min(__ref uint memory, uint value) { uint original; InterlockedMin(memory, value, original); return original; }
[ForceInline] uint atomic_or(__ref uint memory, uint value) { uint original; InterlockedOr(memory, value, original); return original; }
[ForceInline] uint atomic_and(__ref uint memory, uint value) { uint original; InterlockedAnd(memory, value, original); return original; }
[ForceInline] uint atomic_xor(__ref uint memory, uint value) { uint original; InterlockedXor(memory, value, original); return original; }
[ForceInline] uint atomic_exchange(__ref uint memory, uint value) { uint original; InterlockedExchange(memory, value, original); return original; }
[ForceInline] uint atomic_comp_swap(__ref uint memory, uint compare, uint value) { uint original; InterlockedCompareExchange(memory, compare, value, original); return original; }
[ForceInline] int atomic_add(__ref int memory, int value) { int original; InterlockedAdd(memory, value, original); return original; }
[ForceInline] int atomic_max(__ref int memory, int value) { int original; InterlockedMax(memory, value, original); return original; }
[ForceInline] int atomic_min(__ref int memory, int value) { int original; InterlockedMin(memory, value, original); return original; }
[ForceInline] int atomic_or(__ref int memory, int value) { int original; InterlockedOr(memory, value, original); return original; }
[ForceInline] int atomic_and(__ref int memory, int value) { int original; InterlockedAnd(memory, value, original); return original; }
[ForceInline] int atomic_xor(__ref int memory, int value) { int original; InterlockedXor(memory, value, original); return original; }
[ForceInline] int atomic_exchange(__ref int memory, int value) { int original; InterlockedExchange(memory, value, original); return original; }
[ForceInline] int atomic_comp_swap(__ref int memory, int compare, int value) { int original; InterlockedCompareExchange(memory, compare, value, original); return original; }
[ForceInline] uint64_t atomic_add(__ref uint64_t memory, uint64_t value) { uint64_t original; InterlockedAdd(memory, value, original); return original; }
[ForceInline] uint64_t atomic_max(__ref uint64_t memory, uint64_t value) { uint64_t original; InterlockedMax(memory, value, original); return original; }
[ForceInline] uint64_t atomic_min(__ref uint64_t memory, uint64_t value) { uint64_t original; InterlockedMin(memory, value, original); return original; }
[ForceInline] uint64_t atomic_or(__ref uint64_t memory, uint64_t value) { uint64_t original; InterlockedOr(memory, value, original); return original; }
[ForceInline] uint64_t atomic_and(__ref uint64_t memory, uint64_t value) { uint64_t original; InterlockedAnd(memory, value, original); return original; }
[ForceInline] uint64_t atomic_xor(__ref uint64_t memory, uint64_t value) { uint64_t original; InterlockedXor(memory, value, original); return original; }
[ForceInline] uint64_t atomic_exchange(__ref uint64_t memory, uint64_t value) { uint64_t original; InterlockedExchange(memory, value, original); return original; }
[ForceInline] uint64_t atomic_comp_swap(__ref uint64_t memory, uint64_t compare, uint64_t value) { uint64_t original; InterlockedCompareExchange(memory, compare, value, original); return original; }
[ForceInline] int64_t atomic_add(__ref int64_t memory, int64_t value) { int64_t original; InterlockedAdd(memory, value, original); return original; }
[ForceInline] int64_t atomic_max(__ref int64_t memory, int64_t value) { int64_t original; InterlockedMax(memory, value, original); return original; }
[ForceInline] int64_t atomic_min(__ref int64_t memory, int64_t value) { int64_t original; InterlockedMin(memory, value, original); return original; }
[ForceInline] int64_t atomic_or(__ref int64_t memory, int64_t value) { int64_t original; InterlockedOr(memory, value, original); return original; }
[ForceInline] int64_t atomic_and(__ref int64_t memory, int64_t value) { int64_t original; InterlockedAnd(memory, value, original); return original; }
[ForceInline] int64_t atomic_xor(__ref int64_t memory, int64_t value) { int64_t original; InterlockedXor(memory, value, original); return original; }
[ForceInline] int64_t atomic_exchange(__ref int64_t memory, int64_t value) { int64_t original; InterlockedExchange(memory, value, original); return original; }
[ForceInline] int64_t atomic_comp_swap(__ref int64_t memory, int64_t compare, int64_t value) { int64_t original; InterlockedCompareExchange(memory, compare, value, original); return original; }
[ForceInline] matrix<T, R, C> outer_product<T : __BuiltinFloatingPointType, let C : int, let R : int>(vector<T, C> c, vector<T, R> r) { return spirv_asm { result:$$matrix<T, R, C> = OpOuterProduct $c $r }; }
[ForceInline] matrix<T, N, N> matrix_inverse<T : __BuiltinFloatingPointType, let N : int>(matrix<T, N, N> m) { return spirv_asm { OpExtInst $$matrix<T, N, N> result glsl450 MatrixInverse $m }; }
[ForceInline] T floored_mod<T : __BuiltinFloatingPointType>(T x, T y) { return spirv_asm { result:$$T = OpFMod $x $y }; }
[ForceInline] vector<T, N> floored_mod<T : __BuiltinFloatingPointType, let N : int>(vector<T, N> x, vector<T, N> y) { return spirv_asm { result:$$vector<T, N> = OpFMod $x $y }; }
[ForceInline] vector<T, N> floored_mod<T : __BuiltinFloatingPointType, let N : int>(vector<T, N> x, T y) { return floored_mod(x, vector<T, N>(y)); }
#ifndef sample_texture
#define sample_texture(s, uv) (s).SampleLevel(uv, 0.0)
#endif
]]

local function build_shader_header(
	bindless_texture_capacity,
	bindless_cubemap_capacity,
	extra_extensions,
	bindless_view_capacity,
	bindless_sampler_capacity,
	device
)
	local header = build_device_defines(device) .. PRELUDE .. string.format(
			[=[
	[vk::binding(0, 1)] Sampler2D textures[%d];
	[vk::binding(1, 1)] SamplerCube cubemaps[%d];
	[vk::binding(2, 1)] Texture2D texture_views[%d];
	[vk::binding(3, 1)] SamplerState texture_samplers[%d];
	#define TEXTURE(idx) textures[NonUniformResourceIndex(max(idx, 0))]
	#define CUBEMAP(idx) cubemaps[NonUniformResourceIndex(max(idx, 0))]]=],
			bindless_texture_capacity,
			bindless_cubemap_capacity,
			bindless_view_capacity or 256,
			bindless_sampler_capacity or 32
		)

	if extra_extensions then
		for _, ext in ipairs(extra_extensions) do
			header = header .. "\n" .. ext
		end
	end

	-- some loaded textures stop their mips above 1x1 (source 2 at 8x4): a read of the smallest mip at one point is a corner, not the mean, so each bilinear tap averages a 2x2 block of it
	return header .. [[

	float4 texture_average(int idx) {
		int level = texture_levels(TEXTURE(idx)) - 1;
		int2 taps = clamp(texture_size(TEXTURE(idx), level) / 2, int2(1), int2(4));
		float4 sum = float4(0.0);

		for (int y = 0; y < taps.y; y++) {
			for (int x = 0; x < taps.x; x++) {
				sum += TEXTURE(idx).SampleLevel((float2(x, y) + 0.5) / float2(taps), float(level));
			}
		}

		return sum / float(taps.x * taps.y);
	}
]]
end

local function build_base_descriptor_sets(
	bindless_texture_capacity,
	bindless_cubemap_capacity,
	bindless_view_capacity,
	bindless_sampler_capacity
)
	return {
		{
			type = "combined_image_sampler",
			binding_index = 0,
			count = bindless_texture_capacity,
			set_index = 1,
		},
		{
			type = "combined_image_sampler",
			binding_index = 1,
			count = bindless_cubemap_capacity,
			set_index = 1,
		},
		{
			type = "sampled_image",
			binding_index = 2,
			count = bindless_view_capacity or 256,
			set_index = 1,
		},
		{
			type = "sampler",
			binding_index = 3,
			count = bindless_sampler_capacity or 32,
			set_index = 1,
		},
	}
end

local function get_nested_property_path(info)
	local path = info.path:split(".")

	if
		path[1] == "color_blend" and
		path[3] == nil and
		path[2] ~= "logic_op_enabled" and
		path[2] ~= "logic_op" and
		path[2] ~= "constants"
	then
		return {"color_blend", "attachments", 1, path[2]},
		"color_blend.attachments[1]." .. path[2]
	end

	return path, info.path
end

local function has_nested_value(tbl, path)
	local value = tbl

	for i = 1, #path do
		if type(value) ~= "table" then return false end

		value = value[path[i]]

		if value == nil then return false end
	end

	return true
end

local get_constant_stage_config

do
	local config_key_of_stage = {
		vertex = "Vertex",
		fragment = "Fragment",
		tessellation_control = "TessellationControl",
		tessellation_evaluation = "TessellationEvaluation",
		mesh = "Mesh",
		task = "Task",
		mesh_ext = "Mesh",
		task_ext = "Task",
	}

	function get_constant_stage_config(config, stage_name)
		return config[config_key_of_stage[stage_name]]
	end
end

local function escape_lua_pattern(str)
	return (str:gsub("([^%w])", "%%%1"))
end

local function build_passthrough_vertex_shader(vertex_config, shader_outputs, shader_inputs)
	local passthrough = vertex_config.Passthrough

	if not passthrough then return nil end

	local logical_inputs = vertex_config.Attributes

	if not logical_inputs and vertex_config.Bindings then
		logical_inputs = {}

		for _, binding in ipairs(vertex_config.Bindings) do
			for _, attribute in ipairs(binding.attributes or {}) do
				logical_inputs[#logical_inputs + 1] = attribute
			end
		end
	end

	local position = assert(
		passthrough.position,
		"EasyPipeline.New: Vertex.Passthrough.position is required when Vertex.Shader is omitted"
	)

	for _, attribute in ipairs(logical_inputs or {}) do
		if attribute[2] == "mat4" then
			position = position:gsub(
				"%f[%a_]" .. escape_lua_pattern("in_" .. attribute[1]) .. "%f[^%w_]",
				string.format(
					"float4x4(in_%s_row_0, in_%s_row_1, in_%s_row_2, in_%s_row_3)",
					attribute[1],
					attribute[1],
					attribute[1],
					attribute[1]
				)
			)
		end
	end

	local input_names = {}
	local lines = {
		"void main() {",
		"\tclip_position = " .. position .. ";",
	}
	local fields = passthrough.fields or shader_outputs
	-- what an output is instead of the input with its name
	local values = passthrough.values or {}

	for _, attribute in ipairs(shader_inputs) do
		input_names[attribute[1]] = true
	end

	for _, field in ipairs(fields) do
		local name = type(field) == "table" and field[1] or field

		if not values[name] and not input_names[name] then
			error(
				"EasyPipeline.New: Vertex.Passthrough field '" .. tostring(name) .. "' has no matching input",
				3
			)
		end

		lines[#lines + 1] = "\tout_" .. name .. " = " .. (values[name] or "in_" .. name) .. ";"
	end

	lines[#lines + 1] = "}"
	return table.concat(lines, "\n")
end

local function build_fragment_adapter_declaration(adapter)
	if adapter.kind == "function" then
		return string.format(
			"%s %s() {\n\treturn %s;\n}",
			adapter.return_type,
			adapter.symbol,
			adapter.expr
		)
	end

	return string.format("#define %s %s", adapter.symbol, adapter.expr)
end

local function normalize_fragment_adapter(adapter)
	if adapter.kind then return adapter end

	local source = assert(adapter[1], "EasyPipeline.New: fragment adapter source is required")
	local target = assert(adapter[2], "EasyPipeline.New: fragment adapter target is required")
	local expr = assert(adapter[3], "EasyPipeline.New: fragment adapter expression is required")
	local normalized = {
		expr = expr,
		pattern = escape_lua_pattern(source),
	}

	if type(target) == "table" then
		normalized.kind = "function"
		normalized.return_type = assert(target[1], "EasyPipeline.New: fragment adapter function return type is required")
		normalized.symbol = assert(target[2], "EasyPipeline.New: fragment adapter function symbol is required")
		normalized.replacement = normalized.symbol .. "()"
	else
		normalized.kind = "define"
		normalized.symbol = target
		normalized.replacement = target
	end

	return normalized
end

local function get_vertex_attribute_location_count(glsl_type)
	if glsl_type == "mat4" then return 4 end

	return 1
end

local function append_vertex_shader_input(shader_input_list, attribute)
	if attribute[2] == "mat4" then
		for row = 0, 3 do
			shader_input_list[#shader_input_list + 1] = {
				string.format("%s_row_%d", attribute[1], row),
				"vec4",
				"r32g32b32a32_sfloat",
			}
		end

		return
	end

	shader_input_list[#shader_input_list + 1] = attribute
end

local function build_fragment_shader(fragment_config)
	local adapters = fragment_config.Adapters
	local shader = fragment_config.Shader or ""

	if not adapters or #adapters == 0 then return shader end

	local declarations = {}

	for _, adapter in ipairs(adapters) do
		adapter = normalize_fragment_adapter(adapter)
		declarations[#declarations + 1] = build_fragment_adapter_declaration(adapter)
		shader = shader:gsub(adapter.pattern, adapter.replacement)
	end

	return table.concat(declarations, "\n") .. "\n" .. shader
end

local STORAGE_IMAGE_FORMATS = {
	r8_unorm = "r8",
	r8g8_unorm = "rg8",
	r8g8b8a8_unorm = "rgba8",
	r8g8b8a8_srgb = "rgba8",
	r8g8b8a8_snorm = "rgba8_snorm",
	r16_unorm = "r16",
	r16g16_unorm = "rg16",
	r16g16b16a16_unorm = "rgba16",
	r16_sfloat = "r16f",
	r16g16_sfloat = "rg16f",
	r16g16b16a16_sfloat = "rgba16f",
	r32_sfloat = "r32f",
	r32g32_sfloat = "rg32f",
	r32g32b32a32_sfloat = "rgba32f",
	a2b10g10r10_unorm_pack32 = "rgb10_a2",
	b10g11r11_ufloat_pack32 = "r11f_g11f_b10f",
}
local SAMPLER_TYPES = {
	sampler2D = "Sampler2D",
	sampler3D = "Sampler3D",
	samplerCube = "SamplerCube",
	sampler2DArray = "Sampler2DArray",
}

local function build_sampler_declaration(set, binding, sampler_type, name)
	return string.format(
		"[vk::binding(%d, %d)] %s %s;\n",
		binding,
		set,
		assert(SAMPLER_TYPES[sampler_type], sampler_type),
		name
	)
end

local function build_storage_image_declaration(set, binding, format, access, image_type, name)
	local prefix, shape = image_type:match("^([iu]?)image(%w+)$")
	local element = ({[""] = "float", u = "uint", i = "int"})[prefix]

	-- atomics need a read write image of single values
	if format == "r32ui" or format == "r32i" then
		access = nil
	else
		element = element .. "4"
	end

	return string.format(
		"[vk::binding(%d, %d)] [vk::image_format(\"%s\")] %sRWTexture%s<%s> %s;\n",
		binding,
		set,
		format,
		access and access .. " " or "",
		shape,
		element,
		name
	)
end

local function get_color_formats(config)
	local formats = {}
	local debug_views = {}
	local color_format = config.ColorFormat

	if type(color_format) == "function" then color_format = color_format() end

	if type(color_format) == "table" then
		for i, format in ipairs(color_format) do
			if type(format) == "table" then
				local actual_format = format[1]

				if type(actual_format) == "function" then
					actual_format = actual_format()
				end

				table.insert(formats, actual_format)
				table.insert(
					debug_views,
					{
						name = format[2][1],
						attachment_index = i,
						swizzle = format[2][2],
						scale = format[2][3],
					}
				)
			else
				if type(format) == "function" then format = format() end

				table.insert(formats, format)
				table.insert(
					debug_views,
					{
						name = format[2][1],
						attachment_index = i,
						swizzle = format[2][2],
						scale = format[2][3],
					}
				)
			end
		end
	end

	return formats, debug_views
end

return {
	typeof = typeof,
	build_ffi_type = build_ffi_type,
	build_glsl_fields = build_glsl_fields,
	slang_type = slang_type,
	build_field_descriptors = build_field_descriptors,
	verify_layout = verify_layout,
	build_ffi_struct = build_ffi_struct,
	flatten_fields = flatten_fields,
	collect_block_writers = collect_block_writers,
	get_field_info = get_field_info,
	get_layout_info = get_layout_info,
	get_scalar_field_size = get_scalar_field_size,
	get_scalar_layout_alignment = get_scalar_layout_alignment,
	normalize_block_source = normalize_block_source,
	get_scalar_block_alignment = get_scalar_block_alignment,
	align_offset = align_offset,
	pad_uniform_buffer_uint64 = pad_uniform_buffer_uint64,
	hoist_inline_block_metadata = hoist_inline_block_metadata,
	clone_constant_block = clone_constant_block,
	normalize_block_type_name = normalize_block_type_name,
	GLSL_TO_LUA_TYPE = GLSL_TO_LUA_TYPE,
	sanitize_color_blend_attachments = sanitize_color_blend_attachments,
	get_nested_property_path = get_nested_property_path,
	has_nested_value = has_nested_value,
	get_constant_stage_config = get_constant_stage_config,
	normalize_fragment_adapter = normalize_fragment_adapter,
	get_color_formats = get_color_formats,
	STORAGE_IMAGE_FORMATS = STORAGE_IMAGE_FORMATS,
	build_storage_image_declaration = build_storage_image_declaration,
	build_sampler_declaration = build_sampler_declaration,
	build_shader_header = build_shader_header,
	PRELUDE = PRELUDE,
	build_device_defines = build_device_defines,
	build_base_descriptor_sets = build_base_descriptor_sets,
	escape_lua_pattern = escape_lua_pattern,
	build_passthrough_vertex_shader = build_passthrough_vertex_shader,
	build_fragment_adapter_declaration = build_fragment_adapter_declaration,
	get_vertex_attribute_location_count = get_vertex_attribute_location_count,
	append_vertex_shader_input = append_vertex_shader_input,
	build_fragment_shader = build_fragment_shader,
}
