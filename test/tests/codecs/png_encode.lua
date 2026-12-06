local T = import("test/environment.lua")
local ffi = require("ffi")
local Buffer = import("goluwa/structs/buffer.lua")
local png = import("goluwa/codecs/png.lua")
local resource = import("goluwa/resource.lua")
local channel_count = {gray = 1, rgb = 3, rgba = 4}

local function decode(data)
	local bytes = ffi.new("uint8_t[?]", #data)
	ffi.copy(bytes, data, #data)
	return png.DecodeBuffer(Buffer.New(bytes, #data))
end

local function check_round_trip(width, height, mode, pixels)
	local data = png.Encode(width, height, mode, pixels)
	local image = decode(data)
	T(image.width)["=="](width)
	T(image.height)["=="](height)
	local channels = channel_count[mode]
	local mismatches = 0

	for y = 0, height - 1 do
		for x = 0, width - 1 do
			local source = (y * width + x) * channels
			local decoded = ((height - 1 - y) * width + x) * 4

			for c = 0, 3 do
				local expected = 255

				if channels == 1 and c < 3 then
					expected = pixels[source]
				elseif c < channels then
					expected = pixels[source + c]
				end

				if image.data[decoded + c] ~= expected then mismatches = mismatches + 1 end
			end
		end
	end

	T(mismatches)["=="](0)
	return #data
end

local function fill(width, height, mode, func)
	local channels = channel_count[mode]
	local pixels = ffi.new("uint8_t[?]", width * height * channels)

	for y = 0, height - 1 do
		for x = 0, width - 1 do
			for c = 0, channels - 1 do
				pixels[(y * width + x) * channels + c] = func(x, y, c)
			end
		end
	end

	return pixels
end

local function noise()
	return math.random(0, 255)
end

local function gradient(x, y, c)
	return (x * (c + 1) + y * 2) % 256
end

local function flat(x, y, c)
	return 40 + c * 50
end

T.Test("png encode round trips noise, gradients and flat colour in every mode and odd size", function()
	math.randomseed(11)

	for _, mode in ipairs{"gray", "rgb", "rgba"} do
		for _, size in ipairs{{1, 1}, {3, 7}, {13, 2}, {255, 33}} do
			for _, func in ipairs{noise, gradient, flat} do
				check_round_trip(size[1], size[2], mode, fill(size[1], size[2], mode, func))
			end
		end
	end
end)

T.Test("png encode compresses smooth and flat images well below their raw size", function()
	local raw = 640 * 360 * 3
	T(check_round_trip(640, 360, "rgb", fill(640, 360, "rgb", gradient)))["<"](raw / 50)
	T(check_round_trip(640, 360, "rgb", fill(640, 360, "rgb", flat)))["<"](raw / 200)
end)

T.Test("png encode round trips a real image", function()
	local file = assert(
		io.open(
			resource.Download(
				"https://github.com/CapsAdmin/goluwa-assets/raw/refs/heads/master/extras/textures/pac.png"
			):Get(),
			"rb"
		)
	)
	local image = decode(file:read("*a"))
	file:close()
	local size = check_round_trip(image.width, image.height, "rgba", image.data)
	T(size)["<"](image.width * image.height * 4)
end)
