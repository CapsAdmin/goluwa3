local T = import("test/environment.lua")
local ffi = require("ffi")
local Buffer = import("goluwa/structs/buffer.lua")
local png = import("goluwa/codecs/png.lua")
local resource = import("goluwa/resource.lua")

local function load_png_file(path)
	local file = assert(io.open(path, "rb"), "Could not open PNG file: " .. path)
	local file_data = file:read("*a")
	file:close()
	local file_buffer_data = ffi.new("uint8_t[?]", #file_data)
	ffi.copy(file_buffer_data, file_data, #file_data)
	return Buffer.New(file_buffer_data, #file_data)
end

T.Test("PNG decode basic functionality", function()
	local file_buffer = load_png_file(
		resource.Download(
			"https://github.com/CapsAdmin/goluwa-assets/raw/refs/heads/master/extras/textures/pac.png"
		):Get()
	)
	local img = png.DecodeBuffer(file_buffer)
	T(img.width)[">"](0)
	T(img.height)[">"](0)
	T(img.depth)["~="](nil)
	T(img.colorType)["~="](nil)
	T(img.buffer:GetSize())[">"](0)
	T(img.buffer:GetSize())["=="](img.width * img.height * 4)
end)

T.Test("PNG decode capsadmin.png average color", function()
	local file_buffer = load_png_file(
		resource.Download(
			"https://github.com/CapsAdmin/goluwa-assets/raw/refs/heads/master/extras/textures/pac.png"
		):Get()
	)
	local img = png.DecodeBuffer(file_buffer)
	img.buffer:SetPosition(0)
	local pixel_count = img.width * img.height
	local non_black_pixels = 0
	local max_r, max_g, max_b = 0, 0, 0

	for i = 1, pixel_count do
		local r = img.buffer:ReadByte()
		local g = img.buffer:ReadByte()
		local b = img.buffer:ReadByte()
		local a = img.buffer:ReadByte()

		if r > 0 or g > 0 or b > 0 then non_black_pixels = non_black_pixels + 1 end

		max_r = math.max(max_r, r)
		max_g = math.max(max_g, g)
		max_b = math.max(max_b, b)
	end

	T(non_black_pixels)[">"](0)
	local max_channel = math.max(max_r, max_g, max_b)
	T(max_channel)[">"](0)
end)

T.Test("PNG decode RGB image has correct alpha channel", function()
	local file_buffer = load_png_file(
		resource.Download(
			"https://github.com/CapsAdmin/goluwa-assets/raw/refs/heads/master/extras/textures/pac.png"
		):Get()
	)
	local img = png.DecodeBuffer(file_buffer)
	T(img.colorType)["=="](6)
	img.buffer:SetPosition(0)
	local pixel_count = img.width * img.height
	local alpha_count = 0

	for i = 1, pixel_count do
		local r = img.buffer:ReadByte()
		local g = img.buffer:ReadByte()
		local b = img.buffer:ReadByte()
		local a = img.buffer:ReadByte()

		if a ~= 255 then alpha_count = alpha_count + 1 end
	end

	T(alpha_count)["=="](26818)
end)

do
	local function decode_string(data)
		local bytes = ffi.new("uint8_t[?]", #data)
		ffi.copy(bytes, data, #data)
		return png.DecodeBuffer(Buffer.New(bytes, #data))
	end

	local function encode_test_image()
		local pixels = ffi.new("uint8_t[?]", 16 * 16 * 4)

		for i = 0, 16 * 16 * 4 - 1 do
			pixels[i] = (i * 37) % 256
		end

		return png.Encode(16, 16, "rgba", pixels)
	end

	T.Test("PNG decode errors on data truncated at any byte", function()
		local data = encode_test_image()
		T(decode_string(data).width)["=="](16)
		local failures = 0

		for len = 8, #data - 1 do
			if not pcall(decode_string, data:sub(1, len)) then failures = failures + 1 end
		end

		T(failures)["=="](#data - 8)
	end)

	T.Test("PNG decode errors when a chunk length runs past the data", function()
		local data = encode_test_image()
		local idat = data:find("IDAT", 1, true)
		local corrupt = data:sub(1, idat - 5) .. "\127\255\255\255" .. data:sub(idat)
		local ok, err = pcall(decode_string, corrupt)
		T(ok)["=="](false)
		T(tostring(err):find("runs past the end", 1, true) ~= nil)["=="](true)
	end)
end
