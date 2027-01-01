local ffi = require("ffi")
local lz4 = import("goluwa/codecs/lz4.lua")
local bc = import("goluwa/codecs/bc.lua")
local vtex_c = {}
vtex_c.file_extensions = {"vtex_c"}
vtex_c.returns_blob = true
local u8_t = ffi.typeof("const uint8_t *")
local u16_t = ffi.typeof("const uint16_t *")
local u32_t = ffi.typeof("const uint32_t *")
local f32_t = ffi.typeof("const float *")
local FORMAT = {
	[1] = {vulkan = "bc1_rgba_unorm_block", block = 8},
	[2] = {vulkan = "bc3_unorm_block", block = 16},
	[3] = {vulkan = "r8_unorm", pixel = 1},
	[4] = {vulkan = "r8g8b8a8_unorm", pixel = 4},
	[8] = {vulkan = "r16_sfloat", pixel = 2},
	[9] = {vulkan = "r16g16_sfloat", pixel = 4},
	[10] = {vulkan = "r16g16b16a16_sfloat", pixel = 8},
	[11] = {vulkan = "r32_sfloat", pixel = 4},
	[14] = {vulkan = "r32g32b32a32_sfloat", pixel = 16},
	[19] = {vulkan = "bc6h_ufloat_block", block = 16},
	[20] = {vulkan = "bc7_unorm_block", block = 16},
	[21] = {vulkan = "bc5_unorm_block", block = 16},
	[27] = {vulkan = "bc4_unorm_block", block = 8},
	[28] = {vulkan = "b8g8r8a8_unorm", pixel = 4},
	[32] = {vulkan = "r8_unorm", pixel = 1},
	[33] = {vulkan = "r8_unorm", pixel = 1},
}
local FLAG_CUBE = 0x10
local FLAG_VOLUME = 0x20
local EXTRA_COMPRESSED_MIP_SIZE = 4
-- of the files, in bytes: most have less than that before their mips
local HEAD_SIZE = 4096

local function mip_size(info, width, height, depth)
	if info.block then
		return math.max(1, math.floor((width + 3) / 4)) * math.max(1, math.floor((height + 3) / 4)) * depth * info.block
	end

	return width * height * depth * info.pixel
end

vtex_c.thread_job = [[
	local input = ...
	local Buffer = import("goluwa/structs/buffer.lua")
	local vtex_c = import("lua/codecs/vtex_c.lua")
	local meta, data = vtex_c.DecodeBuffer(Buffer.New(input, #input))
	return meta, data
]]

-- where the DATA block ends, after which the mips are, and where it starts
local function find_data_block(src)
	local header = ffi.cast(u32_t, src)
	local block_offset, block_count = header[2], header[3]

	for i = 0, block_count - 1 do
		local p = 8 + block_offset + i * 12

		if ffi.string(src + p, 4) == "DATA" then
			local start = p + 4 + ffi.cast(u32_t, src + p + 4)[0]
			return start + ffi.cast(u32_t, src + p + 8)[0], start
		end
	end
end

-- the meta and mips of the whole texture, with the size each mip has in the file when it is compressed
local function read_info(src)
	local data_end, data_start = find_data_block(src)

	if not data_end then return nil, "vtex_c has no DATA block" end

	local d = src + data_start
	local version = ffi.cast(u16_t, d)[0]

	if version ~= 1 then return nil, "unknown vtex version " .. version end

	local flags = ffi.cast(u16_t, d + 2)[0]
	local refl = ffi.cast(f32_t, d + 4)
	local width, height = ffi.cast(u16_t, d + 20)[0], ffi.cast(u16_t, d + 22)[0]
	local depth = ffi.cast(u16_t, d + 24)[0]
	local format = d[26]
	local mip_count = d[27]
	local info = FORMAT[format]

	if not info then return nil, "unsupported vtex format " .. format end

	local extra_offset, extra_count = ffi.cast(u32_t, d + 32)[0], ffi.cast(u32_t, d + 36)[0]
	local compressed_sizes, compression

	for i = 0, extra_count - 1 do
		local entry_pos = 32 + extra_offset + i * 12
		local etype = ffi.cast(u32_t, d + entry_pos)[0]
		local eoff = ffi.cast(u32_t, d + entry_pos + 4)[0]
		local data = d + entry_pos + 4 + eoff

		if etype == EXTRA_COMPRESSED_MIP_SIZE then
			compression = ffi.cast(u32_t, data)[0]
			local sizes_offset = ffi.cast(u32_t, data + 4)[0]
			local count = ffi.cast(u32_t, data + 8)[0]
			local sizes = ffi.cast(u32_t, data + 4 + sizes_offset)
			compressed_sizes = {}

			for m = 0, count - 1 do
				compressed_sizes[m] = sizes[m]
			end
		end
	end

	if compression == 2 then
		return nil, "zstd compressed vtex mips are not supported"
	end

	local faces = bit.band(flags, FLAG_CUBE) ~= 0 and 6 or 1
	local is_volume = bit.band(flags, FLAG_VOLUME) ~= 0
	local mip_info, stored_sizes = {}, {}
	local data_size = 0

	for m = 0, mip_count - 1 do
		local w, h = math.max(1, bit.rshift(width, m)), math.max(1, bit.rshift(height, m))
		local dp = is_volume and math.max(1, bit.rshift(depth, m)) or depth
		local size = mip_size(info, w, h, dp * faces)
		mip_info[m + 1] = {width = w, height = h, depth = dp, size = size, offset = data_size}
		data_size = data_size + size

		if compression == 1 and compressed_sizes[m] and compressed_sizes[m] < size then
			stored_sizes[m + 1] = compressed_sizes[m]
		end
	end

	return {
		width = width,
		height = height,
		depth = depth,
		array_size = faces,
		is_cubemap = faces == 6,
		vulkan_format = info.vulkan,
		mip_count = mip_count,
		frames = 1,
		is_compressed = info.block ~= nil,
		block_size = info.block,
		bytes_per_pixel = info.pixel,
		mip_info = mip_info,
		data_size = data_size,
		frame_stride = data_size,
		reflectivity = {refl[0], refl[1], refl[2]},
		vtex_format = format,
	},
	stored_sizes,
	data_end
end

-- src has the file from its start, at least up to the end of the mips from first_mip on: the smallest is the first in the file
local function decode_mips(src, total, meta, stored_sizes, read_pos, first_mip)
	local mip_info = meta.mip_info
	local base = mip_info[first_mip + 1].offset
	local out = ffi.new("uint8_t[?]", meta.data_size - base)

	for i = #mip_info, first_mip + 1, -1 do
		local mip = mip_info[i]
		local stored = stored_sizes[i] or mip.size

		if read_pos + stored > total then
			return nil,
			"vtex_c mip " .. i - 1 .. " is out of bounds (format " .. meta.vtex_format .. ", " .. meta.width .. "x" .. meta.height .. ")"
		end

		if stored_sizes[i] then
			ffi.copy(
				out + (mip.offset - base),
				lz4.DecodeBlock(src, read_pos, read_pos + stored, mip.size),
				mip.size
			)
		else
			ffi.copy(out + (mip.offset - base), src + read_pos, mip.size)
		end

		read_pos = read_pos + stored
	end

	return meta, out
end

-- sRGB encoded, from the smallest mip right after the header, so a prefix of the file is enough; nil when not decoded
function vtex_c.GetMeanColor(bytes)
	local src = ffi.cast(u8_t, bytes)
	local meta, stored_sizes, data_end = read_info(src)

	if not meta then return nil end

	local mip = meta.mip_info[meta.mip_count]
	local data
	meta, data = decode_mips(src, #bytes, meta, stored_sizes, data_end, meta.mip_count - 1)

	if not meta then return nil end

	local pixels = mip.width * mip.height
	local rgba

	if meta.is_compressed then
		local format = meta.vulkan_format:match("^(bc%d)")
		local ok, decoded = pcall(bc.Decode, format, data, mip.width, mip.height)

		if not ok then return nil end

		rgba = decoded
	elseif meta.vulkan_format == "r8g8b8a8_unorm" then
		rgba = data
	else
		return nil
	end

	local r, g, b = 0, 0, 0

	for i = 0, pixels - 1 do
		r = r + rgba[i * 4]
		g = g + rgba[i * 4 + 1]
		b = b + rgba[i * 4 + 2]
	end

	return r / pixels / 255, g / pixels / 255, b / pixels / 255
end

vtex_c.mips_job = [[return import("lua/codecs/vtex_c.lua").ReadMips(...)]]

-- the mips that are at most max_size large, as far as there are any. Nil for what is not a block compressed 2D texture
function vtex_c.ReadMips(file, offset, size, max_size)
	file:seek("set", offset)
	local str = file:read(math.min(size, HEAD_SIZE))
	local data_end = find_data_block(ffi.cast(u8_t, str))

	if not data_end then return nil end

	if data_end > #str then str = str .. file:read(data_end - #str) end

	local meta, stored_sizes = read_info(ffi.cast(u8_t, str))

	if not meta or not meta.is_compressed or meta.array_size ~= 1 or meta.depth ~= 1 then
		return nil
	end

	local mip_info = meta.mip_info
	local first = 1

	while
		first < #mip_info and
		math.max(mip_info[first].width, mip_info[first].height) > max_size
	do
		first = first + 1
	end

	local needed = data_end

	for i = first, #mip_info do
		needed = needed + (stored_sizes[i] or mip_info[i].size)
	end

	if needed > size then return nil end

	if needed > #str then str = str .. file:read(needed - #str) end

	meta.first_mip = first - 1
	local data
	-- not a tail call, which would leave nothing that holds the string
	meta, data = decode_mips(ffi.cast(u8_t, str), #str, meta, stored_sizes, data_end, first - 1)
	return meta, data
end

function vtex_c.DecodeBuffer(buffer)
	local src = buffer:GetBuffer()
	local meta, stored_sizes, data_end = read_info(src)

	if not meta then return nil, stored_sizes end

	local data
	meta, data = decode_mips(src, buffer:GetSize(), meta, stored_sizes, data_end, 0)
	return meta, data
end

return vtex_c
