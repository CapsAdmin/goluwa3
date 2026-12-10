local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local runoff = import("goluwa/render3d/weather/runoff.lua")
local snow_volume = import("goluwa/render3d/weather/snow_volume.lua")
local snow_press = import("goluwa/render3d/weather/snow_press.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Material = import("goluwa/render3d/material/material.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local event = import("goluwa/event.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local View = import("goluwa/render3d/core/view.lua")
local STEP = 1 / 30

local function box(position, size, material)
	return shapes.Box{
		Position = position,
		Size = size,
		Material = material or
			Material.FromConfig{Color = Color(0.6, 0.6, 0.6, 1), Roughness = 0.8, Metallic = 0},
		RigidBody = {MotionType = "static"},
	}
end

local function step(draw, count)
	for _ = 1, count do
		system.SetElapsedTime(system.GetElapsedTime() + STEP)
		event.CallUpdate(STEP)
		draw()
	end
end

local function albedo(x, y)
	local r, g, b = gbuffer_layout.GetTexture("albedo"):GetPixel(x, y)
	return r + g + b
end

local function center()
	local size = render3d.GetRenderSize()
	return math.floor(size.x / 2), math.floor(size.y / 2)
end

-- the player's view sets the camera every update, so the tests hold theirs above it
local function hold_view(position, rotation)
	return View.New{
		Priority = 100,
		Position = position,
		Rotation = rotation,
		FOV = math.rad(60),
		NearZ = 0.1,
		FarZ = 200,
	}:Activate()
end

local function look_down(height)
	return hold_view(Vec3(0, height, 0), Quat():SetAngles(Deg3(-90, 0, 0)))
end

local full_pipeline = false

-- the runoff, the snow volume and the grime's surface cache are passes of the full pipeline
local function use_full_pipeline()
	if full_pipeline then return end

	render3d.Initialize()
	full_pipeline = true
end

-- the runoff and the snow volume need the weather's sun and runoff map
local function with_weather(cb)
	use_full_pipeline()
	weather.Initialize()
	local enabled = atmosphere.IsEnabled()
	atmosphere.SetEnabled(true)
	local ok, err = pcall(cb)
	weather.SetRain(0)
	weather.SetSnow(0)
	weather.SetWetness(0)
	weather.SetSnowDepth(0)
	atmosphere.SetEnabled(enabled)
	weather.Shutdown()

	if not ok then error(err, 0) end
end

T.Test3D("weather rain runs the runoff and darkens the ground it wets", function(draw)
	local ground = box(Vec3(0, -0.5, 0), Vec3(40, 1, 40))
	local view = look_down(6)

	with_weather(function()
		step(draw, 4)
		local x, y = center()
		local dry = albedo(x, y)
		weather.SetRain(8)
		weather.SetWetness(1)
		step(draw, 60)
		T(runoff.IsActive())["=="](true)
		T(albedo(x, y))["<"](dry * 0.95)
	end)

	view:Remove()
	ground:Remove()
end)

T.Test3D("weather snow piles on top of a box as a volume", function(draw)
	local ground = box(Vec3(0, -0.5, 0), Vec3(40, 1, 40))
	local block = box(Vec3(0, 0.5, -6), Vec3(3, 1, 3))
	-- level with a point a little above the box's top, looking over it at the sky
	local view = hold_view(Vec3(0, 1.12, 0), Quat():Identity())
	local volume = pvars.Get("r_snow_volume")

	with_weather(function()
		step(draw, 4)
		local x, y = center()
		T(albedo(x, y))["=="](0)
		pvars.SetSession("r_snow_volume", true)
		weather.SetSnow(2)
		weather.SetSnowDepth(0.3)
		snow_press.Stamp(2, 0, -2, 0.15, 0.08, 0)
		step(draw, 450)
		T(snow_volume.IsActive())["=="](true)
		T(albedo(x, y))[">"](1)
	end)

	pvars.SetSession("r_snow_volume", volume)
	view:Remove()
	block:Remove()
	ground:Remove()
end)

T.Test3D("weather grime debug view shows what the surface cache holds instead of the surface", function(draw)
	local material = Material.FromConfig{
		Color = Color(0.2, 0.2, 0.9, 1),
		Roughness = 0.8,
		Metallic = 0,
		Grime = 1,
	}
	local ground = box(Vec3(0, -0.5, 0), Vec3(20, 1, 20), material)
	local view = look_down(4)
	local debug = pvars.Get("grime_cache_debug")
	use_full_pipeline()
	local ok, err = pcall(function()
		step(draw, 4)
		local x, y = center()
		local r, g, b = gbuffer_layout.GetTexture("albedo"):GetPixel(x, y)
		pvars.SetSession("grime_cache_debug", true)
		step(draw, 4)
		local dr, dg, db = gbuffer_layout.GetTexture("albedo"):GetPixel(x, y)
		T(math.abs(dr - r) + math.abs(dg - g) + math.abs(db - b))[">"](0.05)
	end)
	pvars.SetSession("grime_cache_debug", debug)
	view:Remove()
	ground:Remove()

	if not ok then error(err, 0) end
end)
