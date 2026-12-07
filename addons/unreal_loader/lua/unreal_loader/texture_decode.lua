local ffi = require("ffi")
local Buffer = import("goluwa/structs/buffer.lua")
local png = import("goluwa/codecs/png.lua")
local package = import("lua/unreal_loader/package.lua")
local texture_decode = {}
texture_decode.thread_job = [[
	local input = ...
	return import("lua/unreal_loader/texture_decode.lua").Decode(input)
]]
local uint8_array_t = ffi.typeof("uint8_t[?]")
local uint16_ptr_t = ffi.typeof("const uint16_t *")
local uint8_ptr_t = ffi.typeof("const uint8_t *")
local CHANNELS = {r = 0, g = 1, b = 2, a = 3}

function texture_decode.Encode(info, payload)
	return string.format(
			"%s %d %d %d %s %s %s\n",
			info.format,
			info.width,
			info.height,
			info.png and 1 or 0,
			info.container or "none",
			info.swizzle,
			info.kind
		) .. payload
end

local function half_to_float(h)
	local sign = bit.band(h, 0x8000) ~= 0 and -1 or 1
	local exponent = bit.band(bit.rshift(h, 10), 0x1F)
	local mantissa = bit.band(h, 0x3FF)

	if exponent == 0 then return sign * mantissa * 2 ^ -24 end

	if exponent == 31 then return 0 end

	return sign * (1 + mantissa / 1024) * 2 ^ (exponent - 15)
end

local function to_byte(v)
	if v <= 0 then return 0 end

	if v >= 1 then return 255 end

	return math.floor(v * 255 + 0.5)
end

local function linear_to_srgb_byte(v)
	if v <= 0.0031308 then return to_byte(v * 12.92) end

	return to_byte(1.055 * v ^ (1 / 2.4) - 0.055)
end

local function decode_rgba8(info, bytes)
	local width, height = info.width, info.height
	local count = width * height
	local out = uint8_array_t(count * 4)

	if info.png then
		local decoded = png.DecodeBuffer(Buffer.New(bytes, #bytes))
		assert(
			decoded.width == width and decoded.height == height,
			"png size does not match the texture source"
		)
		local row = width * 4

		if decoded.depth == 16 then
			local src = ffi.cast(uint16_ptr_t, decoded.data)

			for y = 0, height - 1 do
				local s = (height - 1 - y) * row
				local d = y * row

				for i = 0, row - 1 do
					out[d + i] = bit.rshift(src[s + i], 8)
				end
			end
		else
			local src = ffi.cast(uint8_ptr_t, decoded.data)

			for y = 0, height - 1 do
				ffi.copy(out + y * row, src + (height - 1 - y) * row, row)
			end
		end

		-- unreal writes bgra sources into the png as is, so its red is the texture's blue
		if info.format == "TSF_BGRA8" then
			for i = 0, count - 1 do
				local o = i * 4
				out[o], out[o + 2] = out[o + 2], out[o]
			end
		end

		return out
	end

	local src = ffi.cast(uint8_ptr_t, bytes)
	local format = info.format

	if format == "TSF_BGRA8" then
		for i = 0, count - 1 do
			local o = i * 4
			out[o], out[o + 1], out[o + 2], out[o + 3] = src[o + 2], src[o + 1], src[o], src[o + 3]
		end
	elseif format == "TSF_RGBA8" then
		ffi.copy(out, src, count * 4)
	elseif format == "TSF_G8" then
		for i = 0, count - 1 do
			local v = src[i]
			out[i * 4], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = v, v, v, 255
		end
	elseif format == "TSF_G16" then
		local src16 = ffi.cast(uint16_ptr_t, src)

		for i = 0, count - 1 do
			local v = bit.rshift(src16[i], 8)
			out[i * 4], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3] = v, v, v, 255
		end
	elseif format == "TSF_RGBA16" then
		local src16 = ffi.cast(uint16_ptr_t, src)

		for i = 0, count * 4 - 1 do
			out[i] = bit.rshift(src16[i], 8)
		end
	elseif format == "TSF_RGBA16F" then
		local src16 = ffi.cast(uint16_ptr_t, src)

		for i = 0, count - 1 do
			local o = i * 4

			for c = 0, 2 do
				out[o + c] = linear_to_srgb_byte(half_to_float(src16[o + c]))
			end

			out[o + 3] = to_byte(half_to_float(src16[o + 3]))
		end
	elseif format == "TSF_BGRE8" or format == "TSF_RGBE8" then
		local r, b = format == "TSF_BGRE8" and 2 or 0, format == "TSF_BGRE8" and 0 or 2

		for i = 0, count - 1 do
			local o = i * 4
			local scale = src[o + 3] == 0 and 0 or 2 ^ (src[o + 3] - 136)
			out[o] = linear_to_srgb_byte(src[o + r] * scale)
			out[o + 1] = linear_to_srgb_byte(src[o + 1] * scale)
			out[o + 2] = linear_to_srgb_byte(src[o + b] * scale)
			out[o + 3] = 255
		end
	else
		error("unsupported texture source format " .. format)
	end

	return out
end

function texture_decode.Decode(input)
	local newline = input:find("\n", 1, true)
	local format, width, height, is_png, container, swizzle, kind = input:sub(1, newline - 1):match("^(%S+) (%d+) (%d+) (%d) (%S+) (%S+) (%S+)$")
	local info = {
		format = format,
		width = tonumber(width),
		height = tonumber(height),
		png = is_png == "1",
	}
	local bytes = input:sub(newline + 1)

	if container == "zlib" then
		bytes = package.DecompressChunked(bytes)
	elseif container == "buffer" then
		bytes = package.DecompressBuffer(bytes)
	end

	local pixels = decode_rgba8(info, bytes)
	local count = info.width * info.height

	if swizzle ~= "rgba" then
		local map = {}

		for i = 1, 4 do
			local c = swizzle:sub(i, i)
			map[i] = CHANNELS[c] or (c == "1" and 4 or 5)
		end

		local texel = uint8_array_t(6)
		texel[4], texel[5] = 255, 0
		local m1, m2, m3, m4 = map[1], map[2], map[3], map[4]

		for i = 0, count - 1 do
			local o = i * 4
			texel[0], texel[1], texel[2], texel[3] = pixels[o], pixels[o + 1], pixels[o + 2], pixels[o + 3]
			pixels[o], pixels[o + 1], pixels[o + 2], pixels[o + 3] = texel[m1], texel[m2], texel[m3], texel[m4]
		end
	end

	return {width = info.width, height = info.height}, ffi.string(pixels, count * 4)
end

return texture_decode
