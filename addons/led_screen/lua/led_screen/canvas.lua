local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local Texture = import("goluwa/render/texture.lua")
local Canvas = {}
Canvas.__index = Canvas

function Canvas.New(width, height)
	local self = setmetatable({}, Canvas)
	self.width = width
	self.height = height
	self.pixels = ffi.new("uint8_t[?]", width * height * 4)
	self.texture = Texture.New{
		width = width,
		height = height,
		format = "r8g8b8a8_unorm",
		image = {usage = {"sampled", "transfer_dst", "transfer_src"}},
		sampler = {
			min_filter = "nearest",
			mag_filter = "nearest",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	self.texture.gamma_encoded = true
	self.staging = {}
	return self
end

function Canvas:Clear(r, g, b, a)
	local p = self.pixels
	r, g, b, a = (r or 0) * 255, (g or 0) * 255, (b or 0) * 255, (a or 0) * 255

	for i = 0, self.width * self.height - 1 do
		p[i * 4], p[i * 4 + 1], p[i * 4 + 2], p[i * 4 + 3] = r, g, b, a
	end
end

function Canvas:Set(x, y, r, g, b, a)
	if x < 0 or y < 0 or x >= self.width or y >= self.height then return end

	local i = (y * self.width + x) * 4
	local p = self.pixels
	p[i], p[i + 1], p[i + 2], p[i + 3] = math.clamp(r, 0, 1) * 255,
	math.clamp(g, 0, 1) * 255,
	math.clamp(b, 0, 1) * 255,
	math.clamp(a or 1, 0, 1) * 255
end

function Canvas:Add(x, y, r, g, b)
	if x < 0 or y < 0 or x >= self.width or y >= self.height then return end

	local i = (y * self.width + x) * 4
	local p = self.pixels
	p[i] = math.min(p[i] + r * 255, 255)
	p[i + 1] = math.min(p[i + 1] + g * 255, 255)
	p[i + 2] = math.min(p[i + 2] + b * 255, 255)
	p[i + 3] = 255
end

function Canvas:Upload(cmd)
	local frame = render.GetCurrentFrame()
	self.staging[frame] = self.staging[frame] or
		Texture.CreateStagingBuffer(self.width * self.height * 4, "led canvas staging")
	self.texture:RecordUpload(cmd, self.pixels, false, self.staging[frame])
end

function Canvas:Draw()
	render2d.PushMargin(0)
	render2d.SetTexture(self.texture)
	render2d.SetColor(1, 1, 1, 1)
	render2d.SetColorUV(0, 1, 1, 0)
	render2d.DrawRect(0, 0, self.width, self.height)
	render2d.SetColorUV(0, 0, 1, 1)
	render2d.SetTexture(nil)
	render2d.PopMargin()
end

function Canvas:Remove()
	self.texture:Remove()

	for _, buffer in pairs(self.staging) do
		buffer:Remove()
	end
end

return Canvas
