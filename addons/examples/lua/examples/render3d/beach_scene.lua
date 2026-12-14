local Terrain = import("goluwa/terrain/terrain.lua")
local ShaderSource = import("goluwa/terrain/shader_source.lua")
local noise = import("goluwa/terrain/noise.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local water = import("goluwa/render3d/water/water.lua")
local water_field = import("goluwa/render3d/water/field.lua")
local planet = import("goluwa/planet.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local terrain_textures = import("lua/autorun/render_3d/terrain_textures.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- Coordinate convention: p.y = world z.  +z = inland, -z = out to sea.
-- Ocean level = 0.  Shore sits near z = 0.
--
-- Run interactively:
--   luajit glw --3d lua addons/examples/lua/examples/render3d/beach_scene.lua
-- Import from a shot script:
--   local scene = import("addons/examples/lua/examples/render3d/beach_scene.lua")
local HEADER = noise.WORLD
local HEIGHT_GLSL = [[
float terrain_height(float2 p) {
	float step = terrain_bake_step();
	float base = p.y * 0.045;
	float roll = pn_fbm_lod(p * 0.013, 3, 54.0, step) * 0.5;
	float ripple = pn_fbm_lod(p * 0.55 + float2(4.1, 2.7), 2, 11.0, step) * 0.025;
	return base + roll + ripple;
}
]]
local SPLAT_GLSL = [[
float4 terrain_splat(float2 p, float h, float3 n) {
	return float4(1.0, 0.0, 0.0, 0.0);
}
]]

local function layer(name, scale, opts)
	local textures = terrain_textures[name]
	return table.merge(
		{name = name, albedo = textures.albedo, normal = textures.normal, scale = scale},
		opts or {}
	)
end

if _G.beach_scene then _G.beach_scene.terrain:Stop() end

local scene = {}
_G.beach_scene = scene
scene.terrain = Terrain.New{
	Name = "beach_terrain",
	Source = ShaderSource.New{
		Header = HEADER,
		HeightGLSL = HEIGHT_GLSL,
		SplatGLSL = SPLAT_GLSL,
		MinHeight = -4,
		MaxHeight = 8,
		Layers = {layer("sand", 4, {anti_tiling = 1, far_scale = 32, far_distance = 120})},
	},
	Levels = 7,
	BaseChunkSize = 64,
	Samples = 65,
	DetailSize = 256,
	SplatSize = 128,
	ColorSize = 64,
	ShadowLevels = 5,
	BuildsPerFrame = 3,
	Physics = {chunk_size = 32, samples = 33, radius = 2},
}:Start()

-- the water needs the sea floor for surf, swash and shallow damping
scene.terrain:RequestHeightField(
	-1024,
	-1024,
	2048,
	1025,
	function(field)
		water_field.SetHeightSource(function(x, z)
			return field:GetHeight(x, z) - planet.GetDrop(x, z)
		end)
	end
)

weather.SetTimeScale(0)
weather.SetSunDirection(Vec3(0.3, 0.65, -0.7):GetNormalized())
render3d.SetOceanEnabled(true)
render3d.SetOceanLevel(0)
water.SetOcean{
	WindSpeed = 11,
	WindDirection = 90, -- +z = toward shore; angle is atan2(kz,kx)
	SwellHeight = 0.9,
	SwellWavelength = 140,
	SwellDirection = 90,
}
scene.views = {
	{name = "aerial", pos = Vec3(0, 32, 20), target = Vec3(0, 0, -40)},
	{name = "ground", pos = Vec3(-15, 1.4, 12), target = Vec3(10, 0.2, -20)},
	{name = "overhead", pos = Vec3(0, 14, -10), target = Vec3(0, 0, -30)},
	{name = "along", pos = Vec3(-40, 1.2, 0), target = Vec3(20, 0.3, -10)},
	{
		name = "wide",
		pos = Vec3(8.826541, 12.097156, 7.299432),
		target = Vec3(-2, 5, 16),
	},
	{
		name = "shore",
		pos = Vec3(14.604072, 14.891147, -3.343017),
		target = Vec3(14.0, 1.0, 4.0),
	},
}
return scene
