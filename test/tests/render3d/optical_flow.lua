local T = import("test/environment.lua")
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local optical_flow = import("goluwa/render3d/aa/optical_flow.lua")
local SIZE = 256
local SHIFT = 3

local function pattern(shift)
	local pixels = ffi.new("uint8_t[?]", SIZE * SIZE * 4)

	for y = 0, SIZE - 1 do
		for x = 0, SIZE - 1 do
			local cx, cy = math.floor(((x - shift) % SIZE) / 2), math.floor(y / 2)
			local h = math.sin(cx * 12.9898 + cy * 78.233) * 43758.5453
			local v = math.floor((h - math.floor(h)) * 255)
			local i = (y * SIZE + x) * 4
			pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3] = v, v, v, 255
		end
	end

	return Texture.New{
		width = SIZE,
		height = SIZE,
		format = "r8g8b8a8_unorm",
		buffer = pixels,
		sampler = {min_filter = "nearest", mag_filter = "nearest"},
	}
end

T.Test3D("optical flow points each block back to where a sideways moving pattern came from", function()
	local frames = {}

	for i = 0, 8 do
		frames[i] = pattern(i * SHIFT)

		render.ExecuteCommand(function(cmd)
			optical_flow.Dispatch(cmd, frames[i], i == 0)
		end)
	end

	local data = optical_flow.GetFlow():Download()
	local flow = ffi.cast("int32_t*", data.pixels)
	local width, height = optical_flow.GetFlowSize()
	local matching = 0
	local blocks = 0

	for y = 2, height - 3 do
		for x = 2, width - 3 do
			local i = (y * data.width + x) * 2
			blocks = blocks + 1

			if flow[i] == -SHIFT and flow[i + 1] == 0 then matching = matching + 1 end
		end
	end

	T(matching / blocks)[">"](0.9)

	for _, frame in pairs(frames) do
		frame:Remove()
	end
end)
