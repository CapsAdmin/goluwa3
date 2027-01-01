local T = import("test/environment.lua")
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Texture = import("goluwa/render/texture.lua")
local View = import("goluwa/render3d/core/view.lua")
local frame_generation = import("goluwa/render3d/aa/frame_generation.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local event = import("goluwa/event.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")

local function target(width, height, pixels)
	return Texture.New{
		width = width,
		height = height,
		format = "r8g8b8a8_unorm",
		buffer = pixels,
		sampler = {min_filter = "nearest", mag_filter = "nearest"},
	}
end

T.Test3D("frame generation makes a frame between two of a still scene that looks like them", function(draw)
	render3d.Initialize()
	local ground = shapes.Box{
		Position = Vec3(0, -0.5, 0),
		Size = Vec3(40, 1, 40),
		Material = Material.FromConfig{Color = Color(0.6, 0.6, 0.6, 1), Roughness = 0.8, Metallic = 0},
		RigidBody = {MotionType = "static"},
	}
	local block = shapes.Box{
		Position = Vec3(0, 0.5, -4),
		Size = Vec3(1, 1, 1),
		Material = Material.FromConfig{Color = Color(0.8, 0.2, 0.1, 1), Roughness = 0.5, Metallic = 0},
		RigidBody = {MotionType = "static"},
	}
	local view = View.New{
		Priority = 100,
		Position = Vec3(0, 1.5, 0),
		Rotation = Quat():SetAngles(Deg3(-15, 0, 0)),
		FOV = math.rad(60),
		NearZ = 0.1,
		FarZ = 200,
	}:Activate()
	local size = render3d.GetRenderSize()
	local ui = target(size.x, size.y, ffi.new("uint8_t[?]", size.x * size.y * 4))
	local generated = target(size.x, size.y)
	local real = target(size.x, size.y)
	local presented = {}

	for i = 1, 6 do
		event.CallUpdate(1 / 30)
		draw()

		render.ExecuteCommand(function(cmd)
			frame_generation.CaptureCamera()
			presented[i] = frame_generation.Compose(cmd, ui, generated, real)
		end)
	end

	T(presented[1])["=="](false)
	T(presented[6])["=="](true)
	local x, y = math.floor(size.x / 2), math.floor(size.y * 0.6)
	local r, g, b = real:GetPixel(x, y)
	local gr, gg, gb = generated:GetPixel(x, y)
	T(r + g + b)[">"](0)
	-- each channel can be rounded to the step next to it, which is a lot of a dark pixel
	T(math.abs(gr - r) + math.abs(gg - g) + math.abs(gb - b))["<="](3 + 0.05 * (r + g + b))
	view:Remove()
	block:Remove()
	ground:Remove()

	for _, texture in ipairs{ui, generated, real} do
		texture:Remove()
	end
end)
