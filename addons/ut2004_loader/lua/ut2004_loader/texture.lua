local ffi = require("ffi")
local Texture = import("goluwa/render/texture.lua")
local game = import("lua/ut2004_loader/game.lua")
local ut_texture = {}
ut_texture.FORMATS = {
	P8 = 0,
	RGBA7 = 1,
	RGB16 = 2,
	DXT1 = 3,
	RGB8 = 4,
	RGBA8 = 5,
	NODATA = 6,
	DXT3 = 7,
	DXT5 = 8,
	L8 = 9,
	G16 = 10,
	RRRGGGBBB = 11,
}
local F = ut_texture.FORMATS
local BLOCK_FORMATS = {
	[F.DXT1] = {"bc1_rgba_unorm_block", 8},
	[F.DXT3] = {"bc2_unorm_block", 16},
	[F.DXT5] = {"bc3_unorm_block", 16},
}
local uint8_array_t = ffi.typeof("uint8_t[?]")
local SAMPLER = {
	min_filter = "linear",
	mag_filter = "linear",
	mipmap_mode = "linear",
	wrap_s = "repeat",
	wrap_t = "repeat",
	anisotropy = 16,
}

function ut_texture.ReadMips(pkg, export)
	local r = pkg:SeekData(export)
	local mips = {}

	for i = 1, r:Compact() do
		r:I32()
		local size = r:Compact()
		local offset = r.pos
		r:Skip(size)
		mips[i] = {offset = offset, size = size, width = r:I32(), height = r:I32()}
		r:Skip(2)
	end

	return mips
end

function ut_texture.ReadPalette(pkg, export)
	local r = pkg:SeekData(export)
	local count = math.min(r:Compact(), 256)
	local colors = uint8_array_t(256 * 4)
	local src = r:Pointer()
	r:Skip(count * 4)
	ffi.copy(colors, src, count * 4)
	return colors
end

-- every mip as rgba8, from the formats that are not block compressed
local function expand_mip(pkg, format, mip, palette, masked)
	local count = mip.width * mip.height
	local out = uint8_array_t(count * 4)
	local src = pkg.reader.ptr + mip.offset

	if format == F.P8 then
		for i = 0, count - 1 do
			local index = src[i]
			local c = index * 4
			out[i * 4], out[i * 4 + 1], out[i * 4 + 2] = palette[c], palette[c + 1], palette[c + 2]
			out[i * 4 + 3] = masked and index == 0 and 0 or 255
		end
	elseif format == F.RGBA8 then
		for i = 0, count - 1 do
			out[i * 4], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = src[i * 4 + 2], src[i * 4 + 1], src[i * 4], src[i * 4 + 3]
		end
	elseif format == F.L8 then
		for i = 0, count - 1 do
			local l = src[i]
			out[i * 4], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = l, l, l, 255
		end
	elseif format == F.G16 then
		for i = 0, count - 1 do
			local l = src[i * 2 + 1]
			out[i * 4], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = l, l, l, 255
		end
	else
		error("unsupported texture format " .. format)
	end

	return out, count * 4
end

-- the decoded image Texture.New takes, mips largest first in one block of memory
function ut_texture.Decode(pkg, export)
	local props = pkg:ReadExport(export)
	local format = props.Format or F.P8
	local mips = ut_texture.ReadMips(pkg, export)
	local block = BLOCK_FORMATS[format]
	local first = 1

	while mips[first + 1] and mips[first].size == 0 do
		first = first + 1
	end

	local kept = {}

	for i = first, #mips do
		kept[#kept + 1] = mips[i]
	end

	local palette = format == F.P8 and
		props.Palette and
		ut_texture.ReadPalette(game.ResolveObject(pkg, props.Palette))
	local masked = props.bMasked == true
	local chunks = {}
	local total = 0

	for i, mip in ipairs(kept) do
		local ptr, size

		if block then
			ptr, size = pkg.reader.ptr + mip.offset, mip.size
		else
			ptr, size = expand_mip(pkg, format, mip, palette, masked)
		end

		chunks[i] = {ptr = ptr, size = size, offset = total}
		total = total + size
	end

	local data = uint8_array_t(total)
	local mip_info = {}

	for i, chunk in ipairs(chunks) do
		ffi.copy(data + chunk.offset, chunk.ptr, chunk.size)
		mip_info[i] = {
			width = kept[i].width,
			height = kept[i].height,
			depth = 1,
			size = chunk.size,
			offset = chunk.offset,
		}
	end

	return {
		width = kept[1].width,
		height = kept[1].height,
		depth = 1,
		array_size = 1,
		format = block and block[1] or "r8g8b8a8_unorm",
		vulkan_format = block and block[1] or "r8g8b8a8_unorm",
		is_compressed = block ~= nil,
		block_size = block and block[2] or nil,
		bytes_per_pixel = block and nil or 4,
		mip_count = #kept,
		mip_info = mip_info,
		data = data,
		data_size = total,
	}
end

local cache = {}

function ut_texture.Load(pkg, export, srgb)
	local key = pkg.path .. ":" .. export.index .. (srgb and ":srgb" or "")

	if cache[key] then return cache[key] end

	local decoded = ut_texture.Decode(pkg, export)
	local texture = Texture.New{
		decoded = decoded,
		srgb = srgb,
		sampler = SAMPLER,
		cache_key = "ut2004:" .. key,
	}
	cache[key] = texture
	return texture
end

function ut_texture.ClearCache()
	cache = {}
end

return ut_texture
