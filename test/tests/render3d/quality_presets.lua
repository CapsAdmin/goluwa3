-- the graphics device is made for the preset, so it is set before anything makes one
import("goluwa/render/quality.lua").preset:SetSession("medium")
local T = import("test/environment.lua")
local event = import("goluwa/event.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local quality = import("goluwa/render/quality.lua")
local pvars = import("goluwa/cli/pvars.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local test_scene = import("goluwa/render3d/tools/test_scene.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")

local function box(pos, size)
	test_scene.Box{pos = pos, size = size, material = test_scene.Matte(0.5)}
end

-- a closed room of 8 x 4 x 8 m with a plate under its lamp, on a cliff by the sea
local function build()
	test_scene.Reset{sun = {elevation = 50, azimuth = 0}}
	box(Vec3(0, -10, 0), Vec3(60, 20, 60))
	box(Vec3(0, 4.25, 0), Vec3(9, 0.5, 9))
	box(Vec3(-4.25, 2, 0), Vec3(0.5, 4, 9))
	box(Vec3(4.25, 2, 0), Vec3(0.5, 4, 9))
	box(Vec3(0, 2, -4.25), Vec3(9, 4, 0.5))
	box(Vec3(0, 2, 4.25), Vec3(9, 4, 0.5))
	box(Vec3(0, 1.5, 0), Vec3(1, 0.1, 1))
	local lamp = Entity.New{Name = "lamp", Parent = test_scene.GetRoot()}
	lamp:AddComponent("transform"):SetPosition(Vec3(0, 3, 0))
	local light = lamp:AddComponent("light_point")
	light:SetColor(Color(1, 1, 1, 1))
	light:SetLumen(200000)
	light:SetRange(12)
	light:SetSourceRadius(0.05)
	render3d.SetOceanLevel(-10)
	render3d.SetOceanEnabled(true)
	return light
end

-- straight down from a place, the light that leaves what is there
local function look(draw, pos, pitch, frames)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(30))
	camera:SetPosition(pos)
	camera:SetAngles{x = math.rad(pitch or -89), y = 0, z = 0}

	for _ = 1, frames or 20 do
		event.CallUpdate(1 / 60)
		draw()
	end

	local scene = post_source.GetRawSceneSourceTexture():Download()
	local pre_exposure = post_source.GetExposureTexture(true):Download():GetPixelFloat(0, 0) / post_source.PRE_EXPOSURE_HEADROOM
	local r, g, b = scene:GetPixelFloat(math.floor(scene.width / 2), math.floor(scene.height / 2))
	return (r * 0.2126 + g * 0.7152 + b * 0.0722) / pre_exposure
end

T.Test3D("Graphics render3d the medium and low presets draw without ray tracing", function(draw)
	T(quality.GetPresetName())["=="]("medium")
	T(render.GetDevice().ray_query_supported)["=="](false)
	render3d.Initialize()
	local light = build()
	local outside = look(draw, Vec3(12, 3, 0), nil, 90)
	local lit = look(draw, Vec3(2.5, 2, 0), nil, 90)
	local shadow = look(draw, Vec3(0, 1, 0))
	light:SetLumen(0)
	local dark = look(draw, Vec3(2.5, 2, 0))
	-- a room is not as bright as the plain around it, and a shadow only has the share of the lamp that stands in for what bounces
	T(dark / outside)["<"](0.03)
	T((shadow - dark) / (lit - dark))["<"](0.1)
	T(look(draw, Vec3(45, 4, 0), -60) / outside)[">"](0.001)
	-- the rest of low applies without a restart
	pvars.SetSession("r_quality", "low")
	T(quality.IsRestartNeeded())["=="](true)
	T(look(draw, Vec3(12, 3, 0)) / outside)["~"](1, 0.3)
	T(look(draw, Vec3(2.5, 2, 0)) / outside)["<"](0.03)
	test_scene.Reset()
end)
