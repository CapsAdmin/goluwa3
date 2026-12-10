local ffi = require("ffi")
local bit_band = require("bit").band
local bit_rshift = require("bit").rshift
local Buffer = import("goluwa/structs/buffer.lua")
local deflate = import("goluwa/codecs/deflate.lua")
local math_ceil = math.ceil
local math_floor = math.floor
local math_abs = math.abs
local table_concat = table.concat
local png = {}
png.file_extensions = {"png"}
png.magic_headers = {"\137PNG\r\n\26\n"}

local function getDataIHDR(buffer, length)
	return {
		width = buffer:ReadU32BE(),
		height = buffer:ReadU32BE(),
		bitDepth = buffer:ReadByte(),
		colorType = buffer:ReadByte(),
		compression = buffer:ReadByte(),
		filter = buffer:ReadByte(),
		interlace = buffer:ReadByte(),
	}
end

local function getDataIDAT(buffer, length, oldData)
	local data = oldData or {parts = {}, total_length = 0}
	data.total_length = data.total_length + length
	data.parts[#data.parts + 1] = buffer:ReadBytes(length)
	return data
end

local function getDataPLTE(buffer, length)
	local numColors = math.floor(length / 3)
	local colors = ffi.new("uint8_t[?]", numColors * 3)

	for i = 0, numColors - 1 do
		colors[i * 3 + 0] = buffer:ReadByte()
		colors[i * 3 + 1] = buffer:ReadByte()
		colors[i * 3 + 2] = buffer:ReadByte()
	end

	return {numColors = numColors, colors = colors}
end

local function getDataTRNS(buffer, length, ihdr)
	if not ihdr then
		buffer:ReadBytes(length)
		return nil
	end

	if ihdr.colorType == 3 then
		local data = {palette_alpha = {}}

		for i = 1, length do
			data.palette_alpha[i] = buffer:ReadByte()
		end

		return data
	elseif ihdr.colorType == 0 then
		if length ~= 2 then
			error("png: grayscale tRNS chunk must be 2 bytes, got " .. length)
		end

		return {gray = buffer:ReadU16BE()}
	elseif ihdr.colorType == 2 then
		if length ~= 6 then
			error("png: rgb tRNS chunk must be 6 bytes, got " .. length)
		end

		return {
			r = buffer:ReadU16BE(),
			g = buffer:ReadU16BE(),
			b = buffer:ReadU16BE(),
		}
	end

	buffer:ReadBytes(length)
	return nil
end

local function extractChunkData(buffer)
	local chunkData = {}
	local length
	local type
	local crc
	local size = buffer:GetSize()

	while type ~= "IEND" do
		if buffer:GetPosition() + 8 > size then
			error("png: data ends at byte " .. size .. " before an IEND chunk")
		end

		length = buffer:ReadU32BE()
		type = buffer:ReadBytes(4)
		local data_start = buffer:GetPosition()

		if data_start + length + 4 > size then
			error(
				"png: " .. type .. " chunk of " .. length .. " bytes at byte " .. data_start .. " runs past the end of the data (" .. size .. " bytes)"
			)
		end

		if type == "IHDR" and length ~= 13 then
			error("png: IHDR chunk must be 13 bytes, got " .. length)
		end

		if (type == "IHDR") then
			chunkData[type] = getDataIHDR(buffer, length)
		elseif (type == "IDAT") then
			chunkData[type] = getDataIDAT(buffer, length, chunkData[type])
		elseif (type == "PLTE") then
			chunkData[type] = getDataPLTE(buffer, length)
		elseif (type == "tRNS") then
			chunkData[type] = getDataTRNS(buffer, length, chunkData.IHDR)
		else
			buffer:ReadBytes(length)
		end

		if buffer:GetPosition() ~= data_start + length then
			error(
				"png: " .. type .. " chunk declared " .. length .. " bytes but its contents used " .. (
						buffer:GetPosition() - data_start
					)
			)
		end

		crc = buffer:ReadBytes(4)
	end

	local idat = chunkData.IDAT

	if idat and idat.parts then
		idat.data = #idat.parts == 1 and idat.parts[1] or table_concat(idat.parts)
		idat.parts = nil
		idat.total_length = nil
	end

	return chunkData
end

local FILTER_NONE = 0
local FILTER_SUB = 1
local FILTER_UP = 2
local FILTER_AVERAGE = 3
local FILTER_PAETH = 4
local COLOR_TYPE_GRAYSCALE = 0
local COLOR_TYPE_RGB = 2
local COLOR_TYPE_INDEXED = 3
local COLOR_TYPE_GRAYSCALE_ALPHA = 4
local COLOR_TYPE_PALETTE_ALPHA = 5
local COLOR_TYPE_RGBA = 6

local function get_packed_sample(row, x, bitDepth)
	local bitOffset = x * bitDepth
	local byteIndex = math_floor(bitOffset / 8)
	local bitIndex = bitOffset % 8
	local shift = 8 - bitDepth - bitIndex
	local mask = 2 ^ bitDepth - 1
	return bit_band(bit_rshift(row[byteIndex], shift), mask)
end

local function getPixels(buffer, data)
	local colorType = data.IHDR.colorType
	local width = data.IHDR.width
	local height = data.IHDR.height
	local bitDepth = data.IHDR.bitDepth
	local src = buffer.Buffer
	local src_pos = buffer.Position
	local is16bit = (bitDepth == 16)
	local bytesPerPixel = is16bit and 8 or 4
	local samplesPerPixel = (
			colorType == COLOR_TYPE_RGB and
			3
		)
		or
		(
			colorType == COLOR_TYPE_RGBA and
			4
		)
		or
		(
			colorType == COLOR_TYPE_GRAYSCALE and
			1
		)
		or
		(
			colorType == COLOR_TYPE_GRAYSCALE_ALPHA and
			2
		)
		or
		1
	local bitsPerInputPixel = samplesPerPixel * bitDepth
	local bytesPerInputPixel = math.max(1, math_ceil(bitsPerInputPixel / 8))
	local outputSize = width * height * bytesPerPixel
	local outputData = is16bit and
		ffi.new("uint16_t[?]", width * height * 4) or
		ffi.new("uint8_t[?]", outputSize)
	local out = outputData
	local rowBytes = math_ceil(width * bitsPerInputPixel / 8)

	if buffer:GetSize() - src_pos < height * (rowBytes + 1) then
		error(
			"png: image data inflates to " .. (
					buffer:GetSize() - src_pos
				) .. " bytes, " .. width .. "x" .. height .. " needs " .. height * (
					rowBytes + 1
				)
		)
	end

	local prevRow = ffi.new("uint8_t[?]", rowBytes)
	local currRow = ffi.new("uint8_t[?]", rowBytes)
	local maxAlpha = is16bit and 65535 or 255
	local packedSamples = bitDepth < 8
	local packedScale = packedSamples and math.floor(255 / (2 ^ bitDepth - 1)) or 1
	local transparency = data.tRNS
	local transparency_gray = transparency and transparency.gray
	local has_gray_transparency = transparency_gray ~= nil
	local transparency_r = transparency and transparency.r
	local transparency_g = transparency and transparency.g
	local transparency_b = transparency and transparency.b
	local has_rgb_transparency = transparency_r ~= nil
	local palette = data.PLTE and data.PLTE.colors
	local palette_count = data.PLTE and data.PLTE.numColors or 0
	local palette_alpha = transparency and transparency.palette_alpha

	for y = 1, height do
		local filterType = src[src_pos]
		src_pos = src_pos + 1

		if filterType == FILTER_NONE then
			for i = 0, rowBytes - 1 do
				currRow[i] = src[src_pos + i]
			end
		elseif filterType == FILTER_SUB then
			for i = 0, rowBytes - 1 do
				local left = i >= bytesPerInputPixel and currRow[i - bytesPerInputPixel] or 0
				currRow[i] = bit_band(src[src_pos + i] + left, 0xFF)
			end
		elseif filterType == FILTER_UP then
			for i = 0, rowBytes - 1 do
				currRow[i] = bit_band(src[src_pos + i] + prevRow[i], 0xFF)
			end
		elseif filterType == FILTER_AVERAGE then
			for i = 0, rowBytes - 1 do
				local left = i >= bytesPerInputPixel and currRow[i - bytesPerInputPixel] or 0
				local up = prevRow[i]
				currRow[i] = bit_band(src[src_pos + i] + bit_rshift(left + up, 1), 0xFF)
			end
		elseif filterType == FILTER_PAETH then
			for i = 0, rowBytes - 1 do
				local left = i >= bytesPerInputPixel and currRow[i - bytesPerInputPixel] or 0
				local up = prevRow[i]
				local upLeft = i >= bytesPerInputPixel and prevRow[i - bytesPerInputPixel] or 0
				local p = left + up - upLeft
				local varA = math_abs(p - left)
				local varB = math_abs(p - up)
				local varC = math_abs(p - upLeft)
				local predicted = (varA <= varB and varA <= varC) and left or (varB <= varC and up or upLeft)
				currRow[i] = bit_band(src[src_pos + i] + predicted, 0xFF)
			end
		else
			error("Unsupported filter type: " .. tostring(filterType))
		end

		src_pos = src_pos + rowBytes
		local outIdx = (height - y) * width * 4

		if is16bit then
			if colorType == COLOR_TYPE_RGB then
				local inIdx = 0

				for _ = 1, width do
					local R = currRow[inIdx] * 256 + currRow[inIdx + 1]
					local G = currRow[inIdx + 2] * 256 + currRow[inIdx + 3]
					local B = currRow[inIdx + 4] * 256 + currRow[inIdx + 5]
					out[outIdx + 0] = R
					out[outIdx + 1] = G
					out[outIdx + 2] = B
					out[outIdx + 3] = has_rgb_transparency and
						R == transparency_r and
						G == transparency_g and
						B == transparency_b and
						0 or
						maxAlpha
					inIdx = inIdx + 6
					outIdx = outIdx + 4
				end
			elseif colorType == COLOR_TYPE_RGBA then
				local inIdx = 0

				for _ = 1, width do
					out[outIdx + 0] = currRow[inIdx] * 256 + currRow[inIdx + 1]
					out[outIdx + 1] = currRow[inIdx + 2] * 256 + currRow[inIdx + 3]
					out[outIdx + 2] = currRow[inIdx + 4] * 256 + currRow[inIdx + 5]
					out[outIdx + 3] = currRow[inIdx + 6] * 256 + currRow[inIdx + 7]
					inIdx = inIdx + 8
					outIdx = outIdx + 4
				end
			elseif colorType == COLOR_TYPE_GRAYSCALE then
				local inIdx = 0

				for _ = 1, width do
					local grey = currRow[inIdx] * 256 + currRow[inIdx + 1]
					out[outIdx + 0] = grey
					out[outIdx + 1] = grey
					out[outIdx + 2] = grey
					out[outIdx + 3] = has_gray_transparency and transparency_gray == grey and 0 or maxAlpha
					inIdx = inIdx + 2
					outIdx = outIdx + 4
				end
			elseif colorType == COLOR_TYPE_GRAYSCALE_ALPHA then
				local inIdx = 0

				for _ = 1, width do
					local grey = currRow[inIdx] * 256 + currRow[inIdx + 1]
					out[outIdx + 0] = grey
					out[outIdx + 1] = grey
					out[outIdx + 2] = grey
					out[outIdx + 3] = currRow[inIdx + 2] * 256 + currRow[inIdx + 3]
					inIdx = inIdx + 4
					outIdx = outIdx + 4
				end
			end
		else
			if packedSamples and colorType == COLOR_TYPE_GRAYSCALE then
				for x = 0, width - 1 do
					local sample = get_packed_sample(currRow, x, bitDepth)
					local grey = sample * packedScale
					out[outIdx + 0] = grey
					out[outIdx + 1] = grey
					out[outIdx + 2] = grey
					out[outIdx + 3] = has_gray_transparency and transparency_gray == sample and 0 or 255
					outIdx = outIdx + 4
				end
			elseif packedSamples and colorType == COLOR_TYPE_INDEXED then
				for x = 0, width - 1 do
					local index = get_packed_sample(currRow, x, bitDepth)

					if palette and index < palette_count then
						local p = index * 3
						out[outIdx + 0] = palette[p]
						out[outIdx + 1] = palette[p + 1]
						out[outIdx + 2] = palette[p + 2]
						out[outIdx + 3] = palette_alpha and palette_alpha[index + 1] or 255
					else
						out[outIdx + 0] = 255
						out[outIdx + 1] = 0
						out[outIdx + 2] = 255
						out[outIdx + 3] = 255
					end

					outIdx = outIdx + 4
				end
			elseif colorType == COLOR_TYPE_RGB then
				local inIdx = 0

				for _ = 1, width do
					local R = currRow[inIdx]
					local G = currRow[inIdx + 1]
					local B = currRow[inIdx + 2]
					out[outIdx + 0] = R
					out[outIdx + 1] = G
					out[outIdx + 2] = B
					out[outIdx + 3] = has_rgb_transparency and
						R == transparency_r and
						G == transparency_g and
						B == transparency_b and
						0 or
						255
					inIdx = inIdx + 3
					outIdx = outIdx + 4
				end
			elseif colorType == COLOR_TYPE_RGBA then
				local inIdx = 0

				for _ = 1, width do
					out[outIdx + 0] = currRow[inIdx]
					out[outIdx + 1] = currRow[inIdx + 1]
					out[outIdx + 2] = currRow[inIdx + 2]
					out[outIdx + 3] = currRow[inIdx + 3]
					inIdx = inIdx + 4
					outIdx = outIdx + 4
				end
			elseif colorType == COLOR_TYPE_GRAYSCALE then
				local inIdx = 0

				for _ = 1, width do
					local grey = currRow[inIdx]
					out[outIdx + 0] = grey
					out[outIdx + 1] = grey
					out[outIdx + 2] = grey
					out[outIdx + 3] = has_gray_transparency and transparency_gray == grey and 0 or 255
					inIdx = inIdx + 1
					outIdx = outIdx + 4
				end
			elseif colorType == COLOR_TYPE_GRAYSCALE_ALPHA then
				local inIdx = 0

				for _ = 1, width do
					local grey = currRow[inIdx]
					out[outIdx + 0] = grey
					out[outIdx + 1] = grey
					out[outIdx + 2] = grey
					out[outIdx + 3] = currRow[inIdx + 1]
					inIdx = inIdx + 2
					outIdx = outIdx + 4
				end
			elseif colorType == COLOR_TYPE_INDEXED then
				local inIdx = 0

				for _ = 1, width do
					local index = currRow[inIdx]

					if palette and index < palette_count then
						local p = index * 3
						out[outIdx + 0] = palette[p]
						out[outIdx + 1] = palette[p + 1]
						out[outIdx + 2] = palette[p + 2]
						out[outIdx + 3] = palette_alpha and palette_alpha[index + 1] or 255
					else
						out[outIdx + 0] = 255
						out[outIdx + 1] = 0
						out[outIdx + 2] = 255
						out[outIdx + 3] = 255
					end

					inIdx = inIdx + 1
					outIdx = outIdx + 4
				end
			else
				for _ = 1, width do
					out[outIdx + 0] = 255
					out[outIdx + 1] = 0
					out[outIdx + 2] = 255
					out[outIdx + 3] = 255
					outIdx = outIdx + 4
				end
			end
		end

		prevRow, currRow = currRow, prevRow
	end

	buffer.Position = src_pos
	return outputData, outputSize
end

local function png_to_vulkan_format(colorType, bitDepth)
	if bitDepth == 8 then
		return "r8g8b8a8_unorm"
	elseif bitDepth == 16 then
		return "r16g16b16a16_unorm"
	else
		return "r8g8b8a8_unorm"
	end
end

function png.DecodeBuffer(inputBuffer)
	if inputBuffer:ReadBytes(8) ~= "\137\080\078\071\013\010\026\010" then
		error("Not a png")
	end

	local data = extractChunkData(inputBuffer)
	local colorType = data.IHDR.colorType
	local bitDepth = data.IHDR.bitDepth
	local vulkan_format = png_to_vulkan_format(colorType, bitDepth)
	local pixelData, pixelSize = getPixels(deflate.inflate_zlib{
		input = data.IDAT.data,
		disable_crc = true,
	}, data)
	local decodedBuffer = Buffer.New(pixelData, pixelSize)
	return {
		width = data.IHDR.width,
		height = data.IHDR.height,
		depth = bitDepth,
		colorType = colorType,
		vulkan_format = vulkan_format,
		data = decodedBuffer.Buffer,
		buffer = decodedBuffer,
	}
end

do
	local bit = require("bit")
	local band, bxor, rshift, bnot = bit.band, bit.bxor, bit.rshift, bit.bnot
	local string_char = string.char
	local uint8_array = ffi.typeof("uint8_t[?]")
	local const_bytes = ffi.typeof("const uint8_t*")
	local crc_table = ffi.new("uint32_t[256]")

	for i = 0, 255 do
		local c = i

		for _ = 0, 7 do
			if band(c, 1) == 1 then
				c = bxor(rshift(c, 1), 0xEDB88320)
			else
				c = rshift(c, 1)
			end
		end

		crc_table[i] = c
	end

	local function crc32(ptr, length, crc)
		for i = 0, length - 1 do
			crc = bxor(rshift(crc, 8), crc_table[band(bxor(crc, ptr[i]), 0xFF)])
		end

		return crc
	end

	local function u32be(value)
		return string_char(
			band(rshift(value, 24), 255),
			band(rshift(value, 16), 255),
			band(rshift(value, 8), 255),
			band(value, 255)
		)
	end

	local function chunk(kind, data)
		local crc = crc32(ffi.cast(const_bytes, kind), 4, 0xFFFFFFFF)
		crc = bnot(crc32(ffi.cast(const_bytes, data), #data, crc))
		return u32be(#data) .. kind .. data .. u32be(crc)
	end

	local MIN_MATCH = 10
	local math_log = math.log
	local histogram = ffi.new("uint32_t[1280]")
	local color_types = {gray = 0, rgb = 2, rgba = 6}
	local color_channels = {gray = 1, rgb = 3, rgba = 4}

	function png.Encode(width, height, color_mode, pixels)
		local channels = color_channels[color_mode] or
			error("invalid color mode: " .. tostring(color_mode))
		local source = ffi.cast(const_bytes, pixels)
		local row_bytes = width * channels
		local stride = row_bytes + 1
		local filtered = uint8_array(stride * height)
		local prior = uint8_array(row_bytes + channels)
		local current = uint8_array(row_bytes + channels)
		local stop = row_bytes + channels - 1

		for y = 0, height - 1 do
			ffi.copy(current + channels, source + y * row_bytes, row_bytes)

			for i = channels, stop do
				local x = current[i]
				local a = current[i - channels]
				local b = prior[i]
				local c = prior[i - channels]
				histogram[x] = histogram[x] + 1
				local r = band(x - a, 255)
				histogram[256 + r] = histogram[256 + r] + 1
				r = band(x - b, 255)
				histogram[512 + r] = histogram[512 + r] + 1
				r = band(x - rshift(a + b, 1), 255)
				histogram[768 + r] = histogram[768 + r] + 1
				local pa = math_abs(b - c)
				local pb = math_abs(a - c)
				local pc = math_abs(a + b - c - c)

				if pa <= pb and pa <= pc then
					r = band(x - a, 255)
				elseif pb <= pc then
					r = band(x - b, 255)
				else
					r = band(x - c, 255)
				end

				histogram[1024 + r] = histogram[1024 + r] + 1
			end

			local filter, best = 0, -1

			for f = 0, 4 do
				local score = 0

				for v = f * 256, f * 256 + 255 do
					local count = histogram[v]

					if count > 0 then score = score + count * math_log(count) end
				end

				if score > best then filter, best = f, score end
			end

			ffi.fill(histogram, 1280 * 4, 0)
			local o = y * stride + 1 - channels
			filtered[o + channels - 1] = filter

			if filter == 0 then
				ffi.copy(filtered + o + channels, current + channels, row_bytes)
			elseif filter == 1 then
				for i = channels, stop do
					filtered[o + i] = current[i] - current[i - channels]
				end
			elseif filter == 2 then
				for i = channels, stop do
					filtered[o + i] = current[i] - prior[i]
				end
			elseif filter == 3 then
				for i = channels, stop do
					filtered[o + i] = current[i] - rshift(current[i - channels] + prior[i], 1)
				end
			else
				for i = channels, stop do
					local a = current[i - channels]
					local b = prior[i]
					local c = prior[i - channels]
					local pa = math_abs(b - c)
					local pb = math_abs(a - c)
					local pc = math_abs(a + b - c - c)

					if pa <= pb and pa <= pc then
						filtered[o + i] = current[i] - a
					elseif pb <= pc then
						filtered[o + i] = current[i] - b
					else
						filtered[o + i] = current[i] - c
					end
				end
			end

			prior, current = current, prior
		end

		return "\137PNG\r\n\26\n" .. chunk(
				"IHDR",
				u32be(width) .. u32be(height) .. string_char(8, color_types[color_mode], 0, 0, 0)
			) .. chunk("IDAT", deflate.Encode(filtered, stride * height, MIN_MATCH)) .. chunk("IEND", "")
	end
end

return png
