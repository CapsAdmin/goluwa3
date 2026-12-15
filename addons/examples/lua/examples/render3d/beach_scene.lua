local Terrain = import("goluwa/terrain/terrain.lua")
local event = import("goluwa/event.lua")
local ShaderSource = import("goluwa/terrain/shader_source.lua")
local noise = import("goluwa/terrain/noise.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local water = import("goluwa/render3d/water/water.lua")
local water_field = import("goluwa/render3d/water/field.lua")
local nearshore_world = import("goluwa/render3d/water/nearshore_world.lua")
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
// value noise in -1..1
float beach_noise(float2 p, uint seed) {
	int2 i = int2(floor(p));
	float2 f = p - floor(p);
	f = f * f * (3.0 - 2.0 * f);
	float v[4];

	for (int k = 0; k < 4; k++) {
		int2 at = i + int2(k & 1, k >> 1);
		uint n = uint(at.x) * 1597334677u ^ uint(at.y) * 3812015801u ^ seed * 2654435761u;
		n = (n ^ (n >> 16u)) * 2246822519u;
		v[k] = float((n ^ (n >> 13u)) >> 8u) / 16777215.0 * 2.0 - 1.0;
	}

	return lerp(lerp(v[0], v[1], f.x), lerp(v[2], v[3], f.x), f.y);
}

float beach_window(float z, float from, float to, float fade) {
	float t = clamp(min(z - from, to - z) / fade, 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

// what waves do to a beach: a sandbar broken by rip channels, scalloped cusps at the waterline, banks and hummocks
float beach_shape(float2 p, float step) {
	float x = p.x;
	float z = p.y;
	float bar_at = -23.0 + 6.0 * beach_noise(float2(x / 34.0, 0.5), 1u) + 2.0 * beach_noise(float2(x / 11.0, 0.5), 2u);
	float off = (z - bar_at) / 5.0;
	float bar = exp(-off * off) * 0.5 * clamp(0.75 + beach_noise(float2(x / 19.0, 0.5), 3u), 0.0, 1.0);
	float along = x / 19.0 + 1.1 * beach_noise(float2(x / 29.0, 0.5), 4u) + 0.4 * beach_noise(float2(x / 9.0, 0.5), 8u);
	float cusps = sin(6.2831853 * along) * 0.2 * clamp(0.45 + beach_noise(float2(x / 27.0, 0.5), 9u), 0.0, 1.0) * beach_window(z + 3.0 * beach_noise(float2(x / 13.0, 0.5), 10u), -9.0, 17.0, 7.0);
	float banks = beach_noise(float2(x / 21.0 + 0.3 * beach_noise(float2(x / 7.0, z / 7.0), 11u), z / 15.0), 12u) * 0.22 * beach_window(z, -62.0, 2.0, 14.0);
	float hummocks = beach_noise(float2(x / 8.0, z / 6.0), 5u) * 0.09 * beach_window(z, -48.0, 30.0, 10.0);
	float lumps = beach_noise(float2(x / 2.6, z / 2.2), 6u) * 0.035 * beach_window(z, -48.0, 30.0, 10.0) * (1.0 - smoothstep(1.0, 2.0, step));
	return bar + cusps + banks + hummocks + lumps;
}

float terrain_height(float2 p) {
	float step = terrain_bake_step();
	// gentle where the waves run up, falling away further out, so that a big sea gets in close before it breaks
	float out_to_sea = max(-p.y - 12.0, 0.0);
	float base = p.y * 0.045 - 0.075 * out_to_sea * out_to_sea / (out_to_sea + 8.0);
	float roll = pn_fbm_lod(p * 0.013, 3, 54.0, step) * 0.5;
	float ripple = pn_fbm_lod(p * 0.55 + float2(4.1, 2.7), 2, 11.0, step) * 0.025;
	return base + roll + ripple + beach_shape(p, step);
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
		MinHeight = -20,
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

-- the shallow water simulation of the surf, on a 192 m patch of the coast nearest the camera. NEARSHORE=0 leaves the
-- older surf model
if os.getenv("NEARSHORE") ~= "0" then
	nearshore_world.Start{
		-- cells of 0.25 m. The cost of the simulation goes with their number squared
		size = 768,
		-- sampled a metre apart like the near terrain mesh, so the water meets the sand that is drawn
		request_bed = function(min_x, min_z, extent, callback)
			scene.terrain:RequestHeightField(
				min_x,
				min_z,
				extent,
				extent + 1,
				function(field)
					callback(function(x, z)
						return field:GetHeight(x, z)
					end)
				end
			)
		end,
	}
else
	nearshore_world.Stop()
end

weather.SetTimeScale(0)
weather.SetSunDirection(Vec3(0.3, 0.65, -0.7):GetNormalized())
render3d.SetOceanEnabled(true)
render3d.SetOceanLevel(0)
-- the sea follows the weather's wind, so changing that changes the surf. It starts blowing hard and straight ashore (+z)
water.SetOcean{
	WindFromClimate = true,
	WindSpeed = 16,
	WindDirection = 90,
	SwellWavelength = 140,
	SwellDirection = 90,
	SwellHeight = 1.28,
}
weather.SetWind(Vec3(0, 0, tonumber(os.getenv("WIND")) or 16))

-- and so does the swell, which comes the same way the wind blows
event.AddListener("Update", "beach_swell", function()
	local ocean = water.GetOcean()
	local height = 0.08 * ocean.WindSpeed

	if
		math.abs(ocean.SwellHeight - height) > 0.01 or
		ocean.SwellDirection ~= ocean.WindDirection
	then
		water.SetOceanGradually{SwellHeight = height, SwellDirection = ocean.WindDirection}
	end
end)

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
