local ffi = require("ffi")
local Texture = import("goluwa/render/texture.lua")
local bc = import("goluwa/codecs/bc.lua")
local game = import("lua/ut2004_loader/game.lua")
local ut_texture = {}
-- the share of half transparent texels above which alpha is a soft layer (clouds, haze) rather than cut out shapes
ut_texture.SOFT_ALPHA = 0.2
ut_texture.BRIGHT_LUMINANCE = 0.5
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

do
	local ALPHA_FORMATS = {
		[F.P8] = true,
		[F.DXT1] = true,
		[F.DXT3] = true,
		[F.DXT5] = true,
		[F.RGBA8] = true,
	}
	local STATS_SIZE = 512
	local stats_cache = {}
	local DECODED_FORMATS = {
		[F.P8] = true,
		[F.DXT1] = true,
		[F.DXT3] = true,
		[F.DXT5] = true,
		[F.RGBA8] = true,
		[F.L8] = true,
		[F.G16] = true,
	}

	local function srgb_to_linear(c)
		c = c / 255
		return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
	end

	-- from a small mip: luminance is the mean linear luminance, covered_luminance that of the texels an alpha
	-- tested or blended material draws (alpha over a half), coverage the mean
	-- alpha and soft the share of texels that are neither clear nor opaque (gradients and haze, not cut out shapes)
	function ut_texture.GetStats(pkg, export)
		local key = pkg.path .. ":" .. export.index

		if stats_cache[key] then return stats_cache[key] end

		local props = pkg:ReadExport(export)
		local format = props.Format or F.P8
		local stats = {
			has_alpha = false,
			coverage = 1,
			soft = 0,
			luminance = 0.5,
			covered_luminance = 0.5,
			color = {0.5, 0.5, 0.5},
			covered_color = {0.5, 0.5, 0.5},
			bright = 0,
		}

		if DECODED_FORMATS[format] then
			local mips = ut_texture.ReadMips(pkg, export)
			local mip = mips[1]

			for _, candidate in ipairs(mips) do
				if candidate.size > 0 and candidate.width >= 4 and candidate.height >= 4 then
					mip = candidate
				end

				if mip.width <= STATS_SIZE and mip.size > 0 then break end
			end

			local rgba = BLOCK_FORMATS[format] and
				bc.Decode(BLOCK_FORMATS[format][1]:match("^(bc%d)"), pkg.reader.ptr + mip.offset, mip.width, mip.height) or
				expand_mip(
					pkg,
					format,
					mip,
					format == F.P8 and ut_texture.ReadPalette(game.ResolveObject(pkg, props.Palette)),
					props.bMasked == true
				)
			local count = mip.width * mip.height
			local sum, soft, weight, bright = 0, 0, 0, 0
			local all_r, all_g, all_b, r, g, b = 0, 0, 0, 0, 0, 0
			local alpha_channel = ALPHA_FORMATS[format] and (format ~= F.P8 or props.bMasked)

			for i = 0, count - 1 do
				local a = alpha_channel and rgba[i * 4 + 3] or 255
				sum = sum + a

				if a > 25 and a < 230 then soft = soft + 1 end

				local o = i * 4
				local tr, tg, tb = srgb_to_linear(rgba[o]), srgb_to_linear(rgba[o + 1]), srgb_to_linear(rgba[o + 2])
				all_r, all_g, all_b = all_r + tr, all_g + tg, all_b + tb

				if a > 127 then
					r, g, b = r + tr, g + tg, b + tb
					weight = weight + 1

					if 0.2126 * tr + 0.7152 * tg + 0.0722 * tb > ut_texture.BRIGHT_LUMINANCE then
						bright = bright + 1
					end
				end
			end

			stats.bright = bright / count
			stats.coverage = sum / (count * 255)
			stats.soft = soft / count
			stats.has_alpha = stats.coverage < 0.999
			stats.color = {all_r / count, all_g / count, all_b / count}
			stats.covered_color = weight > 0 and {r / weight, g / weight, b / weight} or {0, 0, 0}
			stats.luminance = 0.2126 * stats.color[1] + 0.7152 * stats.color[2] + 0.0722 * stats.color[3]
			stats.covered_luminance = 0.2126 * stats.covered_color[1] + 0.7152 * stats.covered_color[2] + 0.0722 * stats.covered_color[3]
		end

		stats_cache[key] = stats
		return stats
	end
end

-- a texture whose alpha cuts out shapes (foliage, silhouettes, grates) rather than fading
function ut_texture.IsCutout(pkg, export)
	local stats = ut_texture.GetStats(pkg, export)
	return stats.has_alpha and stats.soft < ut_texture.SOFT_ALPHA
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
