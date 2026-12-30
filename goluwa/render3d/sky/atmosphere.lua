local ffi = require("ffi")
local atmosphere = {}
local Vec3 = import("goluwa/structs/vec3.lua")
local system = import("goluwa/system.lua")
local Texture = import("goluwa/render/texture.lua")
local render = import("goluwa/render/render.lua")
local pvars = import("goluwa/cli/pvars.lua")
local scattering = import("goluwa/render3d/sky/atmosphere_scattering.lua")
local media = import("goluwa/render3d/media/media.lua")
local water = import("goluwa/render3d/water/water.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local math3d = import("goluwa/render3d/core/math3d.lua")
local rain_phase = import("goluwa/render3d/weather/rain_phase.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
atmosphere.stars_texture = nil
atmosphere.environment_map_path = nil
atmosphere.environment_map_texture = nil
atmosphere.environment_map_intensity = 1000
atmosphere.environment_map_version = 0
atmosphere.skybox_path = nil
atmosphere.skybox_texture = nil
atmosphere.skybox_intensity = 30000
atmosphere.skybox_blend = 1
atmosphere.skybox_match = 1
atmosphere.skybox_tint = 0
atmosphere.skybox_match_lod = 8
atmosphere.skybox_yaw = 0
atmosphere.skybox_feel = 0
atmosphere.skybox_feel_angle = math.rad(25)
atmosphere.transmittance_texture = nil
atmosphere.scattering_texture = nil
atmosphere.scattering_source_texture = nil
atmosphere.scattering_ambient_texture = nil
atmosphere.sky_view_textures = atmosphere.sky_view_textures or {}
atmosphere.sky_view_texture_order = atmosphere.sky_view_texture_order or {}
local PI = math.pi
local PLANET_RADIUS = 6371.0
local ATMOSPHERE_RADIUS = 6471.0
local CAMERA_METERS_TO_KM = 0.001
local SEA_LEVEL_HEIGHT = 1.75 * CAMERA_METERS_TO_KM
atmosphere.SEA_LEVEL_HEIGHT = SEA_LEVEL_HEIGHT
atmosphere.PLANET_RADIUS = PLANET_RADIUS
local DEFAULT_OCEAN_LEVEL = 0
local CAMERA_TEST_MULTIPLIER = 1
atmosphere.METERS_TO_UNITS = CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER
atmosphere.GROUND_FOG_TOP_SOFTNESS = 0.3

do
	local tint = media.GetTint("fog")
	local albedo = media.GetAlbedo("fog")
	atmosphere.GROUND_FOG_TINT_GLSL = string.format("float3(%.5f, %.5f, %.5f)", tint.x, tint.y, tint.z)
	atmosphere.GROUND_FOG_ALBEDO_GLSL = string.format("float3(%.5f, %.5f, %.5f)", albedo.x, albedo.y, albedo.z)
end

local SKY_VIEW_LUT_WIDTH = 1024
local SKY_VIEW_LUT_HEIGHT = 512
local SKY_VIEW_STEPS = 128
local SKY_VIEW_TEXTURE_CACHE_LIMIT = 16
local SKY_VIEW_POSITION_QUANTIZATION = 5
local SKY_VIEW_HEIGHT_QUANTIZATION = 0.1
local SKY_VIEW_ELEVATION_QUANTIZATION = math.rad(0.005)
local SKY_VIEW_ILLUMINANCE_QUANTIZATION = 1000
local RAYLEIGH_SCALE_HEIGHT = 8.0
local OZONE_CENTER_HEIGHT = 25.0
local OZONE_WIDTH = 15.0
atmosphere.DEFAULT_AEROSOL = {angstrom = 1.3, albedo = 0.95, g = 0.7, scale_height = 1.2}
local aerosol_shape = {
	atmosphere.DEFAULT_AEROSOL.angstrom,
	atmosphere.DEFAULT_AEROSOL.albedo,
	atmosphere.DEFAULT_AEROSOL.g,
	atmosphere.DEFAULT_AEROSOL.scale_height,
}
local VISIBILITY_OPTICAL_DEPTH = -math.log(0.02)
local AEROSOL_SPECTRUM = Vec3(0, 1, 0)
local AEROSOL_ALBEDO, AEROSOL_G, AEROSOL_HEIGHT = 0, 0, 0
local MIE_BETA_EXT = Vec3(0, 0, 0)
local MIE_BETA = Vec3(0, 0, 0)
local aerosol_extinction = 0
atmosphere.DEFAULT_SUN_ILLUMINANCE = 132600
local DEFAULT_SUN_ILLUMINANCE = atmosphere.DEFAULT_SUN_ILLUMINANCE
atmosphere.SUN_ANGULAR_RADIUS = 0.00465
atmosphere.DROPLET_PEAK_RADIUS = 0.02
atmosphere.DROPLET_SPREAD_GLSL = [[
	static const float DROPLET_PEAK_RADIUS = ]] .. atmosphere.DROPLET_PEAK_RADIUS .. [[;

	void get_view_droplet_spread(float droplet_depth, out float sharp_share, out float radius) {
		sharp_share = exp(-droplet_depth);
		radius = DROPLET_PEAK_RADIUS * sqrt(max(droplet_depth, 1.0) / 3.0);
	}
]]
atmosphere.SUN_COLOR = Vec3(1.1093, 0.9763, 0.9133)
atmosphere.CLOUD_RADIANCE_SCALE = 1 / 16
local DEBUG_DISABLE_GROUND_FOG = false
local GROUND_FOG_SCALE_HEIGHT = 0.28
local GROUND_FOG_THICKNESS = 1.1
atmosphere.DEFAULT_GROUND_FOG_SCALE_HEIGHT = GROUND_FOG_SCALE_HEIGHT
atmosphere.ground_fog_scale_height = atmosphere.ground_fog_scale_height or GROUND_FOG_SCALE_HEIGHT
atmosphere.ground_fog_start_height = atmosphere.ground_fog_start_height or 0
atmosphere.GROUND_FOG_THICKNESS = GROUND_FOG_THICKNESS

local function get_ground_fog_start_altitude()
	return SEA_LEVEL_HEIGHT + atmosphere.ground_fog_start_height * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER
end

local function get_ground_fog_top_altitude()
	if atmosphere.ground_fog_end_height then
		return SEA_LEVEL_HEIGHT + atmosphere.ground_fog_end_height * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER
	end

	return get_ground_fog_start_altitude() + GROUND_FOG_THICKNESS
end

atmosphere.GetGroundFogStartAltitude = get_ground_fog_start_altitude
atmosphere.GetGroundFogTopAltitude = get_ground_fog_top_altitude
atmosphere.sun_illuminance = atmosphere.sun_illuminance or DEFAULT_SUN_ILLUMINANCE
pvars.StartGroup("Environment", "Fog", {store = false, prefix = "fog_"})
local fog_ray_strength = pvars.Setup2{
	key = "fog_ray_strength",
	default = 1,
	min = 0,
	help = "scales the sunlight the fog scatters toward the viewer, so light shafts get stronger without more fog",
}
pvars.EndGroup()
atmosphere.precipitation_extinction = 0
atmosphere.rain_map = nil
atmosphere.rain_rate = 0
atmosphere.ground_map = nil
-- the wind of a day called still: light air (Beaufort 1), 1 m/s at 10 m like all of the mean wind (wind_field.lua), so
-- about 0.7 m/s at head height. Air is hardly ever quite calm, and in this much wind its gusts alone ruffle water in
-- patches that drift over glassy water
atmosphere.DEFAULT_WIND = Vec3(1, 0, 0.35):GetNormalized() * 1
atmosphere.wind = atmosphere.DEFAULT_WIND:Copy()
atmosphere.wind_version = 0
atmosphere.temperature = 15
atmosphere.cloud_sky_texture = nil
atmosphere.cloud_transmittance = 1
atmosphere.sky = nil
atmosphere.enabled = true
local SPECTRUM = {
	wavelengths = {},
	rayleigh = {},
	ozone = {},
	aerosol = {},
	weights = {{}, {}, {}},
}

do
	local function lobe(l, mu, s1, s2)
		local t = (l - mu) / (l < mu and s1 or s2)
		return math.exp(-0.5 * t * t)
	end

	local sums = {0, 0, 0}

	for l = 380, 780, 10 do
		local i = #SPECTRUM.wavelengths + 1
		local um = l / 1000
		SPECTRUM.wavelengths[i] = l
		SPECTRUM.rayleigh[i] = 0.008569 * um ^ -4 * (
				1 + 0.0113 * um ^ -2 + 0.00013 * um ^ -4
			) / RAYLEIGH_SCALE_HEIGHT
		SPECTRUM.ozone[i] = 5.1e-21 * math.exp(-0.5 * ((l - 603) / 58) ^ 2) * 8.06e18 / OZONE_WIDTH
		SPECTRUM.aerosol[i] = 1
		local x = 1.056 * lobe(l, 599.8, 37.9, 31.0) + 0.362 * lobe(l, 442.0, 16.0, 26.7) - 0.065 * lobe(l, 501.1, 20.4, 26.2)
		local y = 0.821 * lobe(l, 568.8, 46.9, 40.5) + 0.286 * lobe(l, 530.9, 16.3, 31.1)
		local z = 1.217 * lobe(l, 437.0, 11.8, 36.0) + 0.681 * lobe(l, 459.0, 26.0, 13.8)
		local sun = 1 / ((l * 1e-9) ^ 5 * (math.exp(1.4388e-2 / (l * 1e-9 * 5778)) - 1))
		local rgb = {
			3.2404542 * x - 1.5371385 * y - 0.4985314 * z,
			-0.9692660 * x + 1.8760108 * y + 0.0415560 * z,
			0.0556434 * x - 0.2040259 * y + 1.0572252 * z,
		}

		for c = 1, 3 do
			SPECTRUM.weights[c][i] = sun * rgb[c]
			sums[c] = sums[c] + sun * rgb[c]
		end
	end

	for c = 1, 3 do
		for i = 1, #SPECTRUM.wavelengths do
			SPECTRUM.weights[c][i] = SPECTRUM.weights[c][i] / sums[c]
		end
	end
end

local RAYLEIGH_BAND, OZONE_BAND, AEROSOL_BAND_WAVELENGTH = {}, {}, {}
local RAYLEIGH_550 = SPECTRUM.rayleigh[(550 - SPECTRUM.wavelengths[1]) / 10 + 1]

do
	local angstrom = atmosphere.DEFAULT_AEROSOL.angstrom

	for c = 1, 3 do
		local rayleigh, ozone, aerosol = 0, 0, 0

		for i, l in ipairs(SPECTRUM.wavelengths) do
			local w = SPECTRUM.weights[c][i]
			rayleigh = rayleigh + w * SPECTRUM.rayleigh[i]
			ozone = ozone + w * SPECTRUM.ozone[i]
			aerosol = aerosol + w * (l / 550) ^ -angstrom
		end

		RAYLEIGH_BAND[c] = rayleigh
		OZONE_BAND[c] = math.max(ozone, 0)
		AEROSOL_BAND_WAVELENGTH[c] = 550 * aerosol ^ (-1 / angstrom)
	end
end

local function normalize_components(x, y, z)
	local length = math.sqrt(x * x + y * y + z * z)

	if length <= 0 then return 0, 1, 0 end

	return x / length, y / length, z / length
end

local function get_shader_camera_position(cam_pos)
	cam_pos = cam_pos or Vec3(0, 0, 0)
	return {
		x = cam_pos.x * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER,
		y = PLANET_RADIUS + SEA_LEVEL_HEIGHT + cam_pos.y * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER,
		z = cam_pos.z * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER,
	}
end

local function rayleighDensity(height)
	return math.exp(-math.max(height, 0) / RAYLEIGH_SCALE_HEIGHT)
end

local function mieDensity(height)
	local boundary_aerosols = math.exp(-math.max(height, 0) / aerosol_shape[4])
	local upper_haze = 0.07 * math.exp(-math.max(height, 0) / 8.0)
	return boundary_aerosols + upper_haze
end

local function ozoneDensity(height)
	return math.max(0, 1.0 - math.abs(height - OZONE_CENTER_HEIGHT) / OZONE_WIDTH)
end

local function get_normalized_sun_direction(sun_dir)
	sun_dir = sun_dir or Vec3(0, 1, 0)
	local x, y, z = normalize_components(sun_dir.x, sun_dir.y, sun_dir.z)
	return {x = x, y = y, z = z}
end

local function quantize(value, step)
	return math.floor(value / step + 0.5) * step
end

local function get_sky_view_texture_key(cam_pos, sun_dir)
	local camera = get_shader_camera_position(cam_pos)
	local sun = get_normalized_sun_direction(sun_dir)
	local sun_illuminance = atmosphere.sun_illuminance or DEFAULT_SUN_ILLUMINANCE
	local length = math.sqrt(camera.x * camera.x + camera.y * camera.y + camera.z * camera.z)
	local elevation = math.asin(
		math.max(
			-1,
			math.min(1, (sun.x * camera.x + sun.y * camera.y + sun.z * camera.z) / length)
		)
	)
	local x = quantize(camera.x, SKY_VIEW_POSITION_QUANTIZATION)
	local y = quantize(camera.y, SKY_VIEW_HEIGHT_QUANTIZATION)
	local z = quantize(camera.z, SKY_VIEW_POSITION_QUANTIZATION)
	elevation = quantize(elevation, SKY_VIEW_ELEVATION_QUANTIZATION)
	return string.format(
		"%.1f:%.1f:%.1f|%.6f|%.3f",
		x,
		y,
		z,
		elevation,
		quantize(sun_illuminance, SKY_VIEW_ILLUMINANCE_QUANTIZATION)
	),
	x,
	y,
	z,
	elevation
end

-- rain does not fall evenly: sheets of heavier rain drift with the wind and surge with its gust fronts, and inside them
-- streaks of it fall with the drops, bent by the wind's swirls. rain_motion is the density over its mean (mean 1); the
-- haze and the drops follow it, light paths through the rain (toward the sun, a column's depth) keep the mean
-- amount is each layer's share of the log density's spread, RAIN_SPREAD that spread: the density is exp of it (mean 1),
-- so it varies around the mean without ever stopping
atmosphere.RAIN_SHEET = {scale = 40, height = 120, amount = 0.4}
atmosphere.RAIN_SWIRL = {scale = 8, height = 25, amount = 0.9}
atmosphere.RAIN_SPREAD = 0.35
atmosphere.RAIN_FALL_SPEED = 6.5
-- the spray of droplets the rain throws up from the surfaces it hits: its extinction per mm/h of the local rain rate
-- right over the surface and the height it falls off over
atmosphere.RAIN_SPRAY = {extinction_per_rate = 0.005, height = 0.3}
-- how far the wind's largest swirls bend the rain, in eddy sizes
atmosphere.RAIN_SWIRL_BEND = 0.3

-- after atmosphere.GetRainGLSL and wind_field.GetGLSL, a function named after prefix reading the mean wind, the wind
-- time and the camera (as an atmosphere point) from the given glsl expressions
function atmosphere.GetRainMotionGLSL(prefix, wind, time, camera_point)
	local f = function(n)
		return string.format("%.9g", n):find("[%.e]") and
			string.format("%.9g", n) or
			string.format("%.1f", n)
	end
	local eddy = wind_field.OCTAVES[1].scale
	return [[
	float ]] .. prefix .. [[rain_motion(float3 point) {
		float3 wind = ]] .. wind .. [[;
		float time = ]] .. time .. [[;
		float speed = length(wind.xz);
		float3 p = float3(point.x, length(point) - RAIN_PLANET_RADIUS, point.z) / ]] .. f(CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER) .. [[;
		float3 q = p - float3(wind.x, -]] .. f(atmosphere.RAIN_FALL_SPEED) .. [[, wind.z) * time;

		if (speed > 0.0) {
			// the gust fronts carry the rain on by the integral of their speed over the mean
			float u = time - dot(p.xz, wind.xz) / (speed * max(speed, 2.0));
			float surge = -0.5 / 0.71 * cos(u * 0.71) - 0.3 / 1.63 * cos(u * 1.63 + 1.7) - 0.2 / 2.87 * cos(u * 2.87 + 4.1);
			q.xz -= wind.xz / speed * (]] .. f(wind_field.GUST) .. [[ * speed * surge);
		}

		// the media are sampled in cells about a fifth of their distance deep: detail finer than that would alias into noise
		float footprint = distance(point, ]] .. camera_point .. [[) / ]] .. f(CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER) .. [[ * 0.2;
		float3 eddy = wind_field_noise(float3(q.x / ]] .. f(eddy) .. [[ + 5.1, q.z / ]] .. f(eddy) .. [[, time * speed / ]] .. f(eddy) .. [[ * ]] .. f(wind_field.EVOLUTION) .. [[));
		q.xz += float2(eddy.z, -eddy.y) * ]] .. f(atmosphere.RAIN_SWIRL_BEND * eddy * wind_field.TURBULENCE / wind_field.GRADIENT_RMS) .. [[;
		float sheet = wind_field_noise(float3(q.x / ]] .. f(atmosphere.RAIN_SHEET.scale) .. [[, q.y / ]] .. f(atmosphere.RAIN_SHEET.height) .. [[, q.z / ]] .. f(atmosphere.RAIN_SHEET.scale) .. [[)).x;
		float swirl = wind_field_noise(float3(q.x / ]] .. f(atmosphere.RAIN_SWIRL.scale) .. [[ + 7.7, q.y / ]] .. f(atmosphere.RAIN_SWIRL.height) .. [[, q.z / ]] .. f(atmosphere.RAIN_SWIRL.scale) .. [[)).x;
		float sheet_amount = ]] .. f(atmosphere.RAIN_SHEET.amount) .. [[ * (1.0 - smoothstep(0.5, 1.5, footprint / ]] .. f(atmosphere.RAIN_SHEET.scale) .. [[));
		float swirl_amount = ]] .. f(atmosphere.RAIN_SWIRL.amount) .. [[ * (1.0 - smoothstep(0.5, 1.5, footprint / ]] .. f(atmosphere.RAIN_SWIRL.scale) .. [[));
		float spread = ]] .. f(
			atmosphere.RAIN_SPREAD / math.sqrt(atmosphere.RAIN_SHEET.amount ^ 2 + atmosphere.RAIN_SWIRL.amount ^ 2)
		) .. [[ * length(float2(sheet_amount, swirl_amount));
		float n = ((sheet - 0.5) * sheet_amount + (swirl - 0.5) * swirl_amount) / (]] .. f(wind_field.VALUE_RMS) .. [[ * max(length(float2(sheet_amount, swirl_amount)), 1e-4));
		return exp(spread * n - 0.5 * spread * spread);
	}
	]]
end

-- where it rains, in the atmosphere's km coordinates (see atmosphere.SetRainMap), as functions named after prefix that
-- read the rain from the given glsl expressions
function atmosphere.GetRainGLSL(prefix, extinction, top, map_index, map_rect)
	return (
		[[
		#ifndef ATMOSPHERE_RAIN_CONSTANTS
		#define ATMOSPHERE_RAIN_CONSTANTS
		static const float RAIN_PLANET_RADIUS = ]] .. string.format("%.1f", PLANET_RADIUS) .. [[;
		static const float RAIN_TOP_SOFTNESS = 0.15;
		static const int RAIN_SUN_STEPS = 8;
		static const float RAIN_SUN_REACH = 30.0;
		#endif

		// x the share of the rain rate that falls through a point's column, y the altitude the rain falls from there (the
		// cloud base above it); without a rain map it rains everywhere at the full rate
		float2 PREFIXrain_column(float3 point) {
			if (MAP_INDEX < 0) return float2(1.0, TOP);

			float4 rect = MAP_RECT;
			float2 uv = (point.xz - rect.xy) * rect.z;
			float2 edge = abs(uv - 0.5) * 2.0;
			float2 column = TEXTURE(MAP_INDEX).SampleLevel(uv, 0.0).rg;
			return lerp(column, float2(rect.w, TOP), smoothstep(0.85, 1.0, max(edge.x, edge.y)));
		}

		// the extinction of rain goes with the rain rate to the power 0.67, as the full rate's extinction does
		float PREFIXrain_extinction(float3 point) {
			if (EXTINCTION <= 0.0) return 0.0;

			float2 column = PREFIXrain_column(point);
			float altitude = length(point) - RAIN_PLANET_RADIUS;
			return EXTINCTION * pow(max(column.x, 0.0), 0.67) * (1.0 - smoothstep(column.y - RAIN_TOP_SOFTNESS, column.y, altitude));
		}

		// the optical depth of rain from a point toward a light, up to where the rain starts; with a rain map the path
		// crosses the columns it passes, so the side of a shower facing the sun is lit and its far side shadowed
		float PREFIXrain_sun_depth(float3 point, float3 light_dir) {
			if (EXTINCTION <= 0.0) return 0.0;

			float altitude = length(point) - RAIN_PLANET_RADIUS;
			float light_up = max(dot(point, light_dir) / length(point), 0.05);
			float reach = max(TOP - altitude, 0.0) / light_up;

			if (MAP_INDEX < 0) return EXTINCTION * reach;

			reach = min(reach, RAIN_SUN_REACH);
			float depth = 0.0;

			for (int i = 0; i < RAIN_SUN_STEPS; i++) {
				float s0 = reach * float(i * i) / float(RAIN_SUN_STEPS * RAIN_SUN_STEPS);
				float s1 = reach * float((i + 1) * (i + 1)) / float(RAIN_SUN_STEPS * RAIN_SUN_STEPS);
				depth += PREFIXrain_extinction(point + light_dir * (0.5 * (s0 + s1))) * (s1 - s0);
			}

			return depth;
		}
	]]
	):gsub("PREFIX", prefix):gsub("EXTINCTION", "(" .. extinction .. ")"):gsub("MAP_INDEX", "(" .. map_index .. ")"):gsub("MAP_RECT", map_rect):gsub("([^_])TOP([^_])", "%1(" .. top .. ")%2"),
	nil
end

local atmosphere_shared_glsl = glsl_common.GetConstantsGLSL() .. glsl_common.GetRaySphereGLSL() .. glsl_common.GetPhaseGLSL() .. medium_common.GetGLSL() .. [[
	static const float PLANET_RADIUS = 6371.0;
	static const float ATMOSPHERE_RADIUS = 6471.0;
	static const float RAYLEIGH_SCALE_HEIGHT = 8.0;
	static const float GROUND_FOG_ENABLED = ]] .. (
		DEBUG_DISABLE_GROUND_FOG and
		"0.0" or
		"1.0"
	) .. [[;
	static const float GROUND_FOG_TOP_SOFTNESS = ]] .. atmosphere.GROUND_FOG_TOP_SOFTNESS .. [[;
	static const float GROUND_FOG_MIE_G = ]] .. string.format("%.4f", media.presets.fog.PhaseG) .. [[;
	static const float3 GROUND_FOG_TINT = ]] .. atmosphere.GROUND_FOG_TINT_GLSL .. [[;
	static const float3 GROUND_FOG_ALBEDO = ]] .. atmosphere.GROUND_FOG_ALBEDO_GLSL .. [[;
	static const float GROUND_FOG_IRRADIANCE_THICKNESS = 1.685;
	static const int GROUND_FOG_OCTAVES = 3;
	static const float GROUND_FOG_OCTAVE_SCATTER = 0.95;
	static const float GROUND_FOG_OCTAVE_EXTINCTION = 0.544;
	static const float GROUND_FOG_OCTAVE_PHASE = 0.669;
	static const float GROUND_FOG_OCTAVE_THICKNESS = 0.929;
	#define AEROSOL_SPECTRUM float3(pow(]] .. string.format("%.2f", AEROSOL_BAND_WAVELENGTH[1]) .. [[ / 550.0, -ATMOSPHERE_AEROSOL_SHAPE.x), pow(]] .. string.format("%.2f", AEROSOL_BAND_WAVELENGTH[2]) .. [[ / 550.0, -ATMOSPHERE_AEROSOL_SHAPE.x), pow(]] .. string.format("%.2f", AEROSOL_BAND_WAVELENGTH[3]) .. [[ / 550.0, -ATMOSPHERE_AEROSOL_SHAPE.x))
	#define AEROSOL_ALBEDO (ATMOSPHERE_AEROSOL_SHAPE.y)
	#define MIE_BETA_EXT (ATMOSPHERE_AEROSOL_EXTINCTION * AEROSOL_SPECTRUM)
	#define MIE_BETA (MIE_BETA_EXT * AEROSOL_ALBEDO)
	#define MIE_G (ATMOSPHERE_AEROSOL_SHAPE.z)
	#define MIE_SCALE_HEIGHT (ATMOSPHERE_AEROSOL_SHAPE.w)
	static const float OZONE_CENTER_HEIGHT = 25.0;
	static const float OZONE_WIDTH = 15.0;
	static const float3 RAYLEIGH_BETA = float3(]] .. string.format("%.7g, %.7g, %.7g", RAYLEIGH_BAND[1], RAYLEIGH_BAND[2], RAYLEIGH_BAND[3]) .. [[);
	static const float3 OZONE_BETA_ABS = float3(]] .. string.format("%.7g, %.7g, %.7g", OZONE_BAND[1], OZONE_BAND[2], OZONE_BAND[3]) .. [[);
	static const float3 GROUND_ALBEDO = float3(0.30, 0.27, 0.22);
	static const float3 SUN_COLOR = float3(]] .. string.format(
		"%.4f, %.4f, %.4f",
		atmosphere.SUN_COLOR.x,
		atmosphere.SUN_COLOR.y,
		atmosphere.SUN_COLOR.z
	) .. [[);

	#ifndef ATMOSPHERE_SUN_ILLUMINANCE
	#define ATMOSPHERE_SUN_ILLUMINANCE ]] .. string.format("%.1f", DEFAULT_SUN_ILLUMINANCE) .. [[

	#endif
	#ifndef ATMOSPHERE_FOG_COLOR
	#define ATMOSPHERE_FOG_COLOR float4(0.0)
	#endif
	#ifndef ATMOSPHERE_ENABLED
	#define ATMOSPHERE_ENABLED 1
	#endif
	#ifndef ATMOSPHERE_TRANSMITTANCE_TEXTURE_INDEX
	#define ATMOSPHERE_TRANSMITTANCE_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_SCATTERING_TEXTURE_INDEX
	#define ATMOSPHERE_SCATTERING_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_SCATTERING_SOURCE_TEXTURE_INDEX
	#define ATMOSPHERE_SCATTERING_SOURCE_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_SCATTERING_AMBIENT_TEXTURE_INDEX
	#define ATMOSPHERE_SCATTERING_AMBIENT_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_SKY_VIEW_TEXTURE_INDEX
	#define ATMOSPHERE_SKY_VIEW_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_STARS_TEXTURE_INDEX
	#define ATMOSPHERE_STARS_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_ENVIRONMENT_TEXTURE_INDEX
	#define ATMOSPHERE_ENVIRONMENT_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_ENVIRONMENT_INTENSITY
	#define ATMOSPHERE_ENVIRONMENT_INTENSITY 1.0
	#endif
	#ifndef ATMOSPHERE_SKY_SUN_DIRECTION
	#define ATMOSPHERE_SKY_SUN_DIRECTION float3(0.0, 1.0, 0.0)
	#endif
	#ifndef ATMOSPHERE_SKYBOX_TEXTURE_INDEX
	#define ATMOSPHERE_SKYBOX_TEXTURE_INDEX -1
	#define ATMOSPHERE_SKYBOX_INTENSITY 1.0
	#define ATMOSPHERE_SKYBOX_BLEND 0.0
	#define ATMOSPHERE_SKYBOX_MATCH 0.0
	#define ATMOSPHERE_SKYBOX_TINT 0.0
	#define ATMOSPHERE_SKYBOX_MATCH_LOD 0.0
	#define ATMOSPHERE_SKYBOX_YAW float2(1.0, 0.0)
	#define ATMOSPHERE_SKYBOX_FEEL 0.0
	#define ATMOSPHERE_SKYBOX_FEEL_LOD 0.0
	#endif
	#ifndef ATMOSPHERE_SUN_DISC_ILLUMINANCE
	#define ATMOSPHERE_SUN_DISC_ILLUMINANCE ATMOSPHERE_SUN_ILLUMINANCE
	#endif
	#ifndef ATMOSPHERE_MOON_DIRECTION
	#define ATMOSPHERE_MOON_DIRECTION float3(0.0, -1.0, 0.0)
	#endif
	#ifndef ATMOSPHERE_MOON_SKY_SCALE
	#define ATMOSPHERE_MOON_SKY_SCALE 0.0
	#endif
	#ifndef ATMOSPHERE_MOON_SKY_VIEW_TEXTURE_INDEX
	#define ATMOSPHERE_MOON_SKY_VIEW_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_MOON_ANGULAR_RADIUS
	#define ATMOSPHERE_MOON_ANGULAR_RADIUS 0.0
	#endif
	#ifndef ATMOSPHERE_CELESTIAL_X
	#define ATMOSPHERE_CELESTIAL_X float3(1.0, 0.0, 0.0)
	#endif
	#ifndef ATMOSPHERE_CELESTIAL_Y
	#define ATMOSPHERE_CELESTIAL_Y float3(0.0, 1.0, 0.0)
	#endif
	#ifndef ATMOSPHERE_CELESTIAL_Z
	#define ATMOSPHERE_CELESTIAL_Z float3(0.0, 0.0, 1.0)
	#endif
	#ifndef ATMOSPHERE_CLOUD_SKY_TEXTURE_INDEX
	#define ATMOSPHERE_CLOUD_SKY_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_CLOUD_TRANSMITTANCE
	#define ATMOSPHERE_CLOUD_TRANSMITTANCE 1.0
	#endif
	#ifndef ATMOSPHERE_CLOUD_SHADOW
	#define ATMOSPHERE_CLOUD_SHADOW(point) 1.0
	#endif
	#ifndef ATMOSPHERE_SCATTER_JITTER
	#define ATMOSPHERE_SCATTER_JITTER 0.5
	#endif
	#ifndef ATMOSPHERE_GROUND_FOG_EXTINCTION
	#define ATMOSPHERE_GROUND_FOG_EXTINCTION 0.0
	#endif
	#ifndef GROUND_FOG_SCALE_HEIGHT
	#define GROUND_FOG_SCALE_HEIGHT ]] .. GROUND_FOG_SCALE_HEIGHT .. [[

	#endif
	#ifndef GROUND_FOG_START_HEIGHT
	#define GROUND_FOG_START_HEIGHT ]] .. SEA_LEVEL_HEIGHT .. [[

	#endif
	#ifndef GROUND_FOG_TOP_HEIGHT
	#define GROUND_FOG_TOP_HEIGHT ]] .. (
		SEA_LEVEL_HEIGHT + GROUND_FOG_THICKNESS
	) .. [[

	#endif
	#ifndef ATMOSPHERE_PRECIPITATION_EXTINCTION
	#define ATMOSPHERE_PRECIPITATION_EXTINCTION 0.0
	#endif
	#ifndef ATMOSPHERE_PRECIPITATION_TOP_HEIGHT
	#define ATMOSPHERE_PRECIPITATION_TOP_HEIGHT GROUND_FOG_TOP_HEIGHT
	#endif
	#ifndef ATMOSPHERE_RAIN_MAP_TEXTURE_INDEX
	#define ATMOSPHERE_RAIN_MAP_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_RAIN_MAP_RECT
	#define ATMOSPHERE_RAIN_MAP_RECT float4(0.0, 0.0, 0.0, 1.0)
	#endif
	#ifndef ATMOSPHERE_RAIN_PHASE_TEXTURE_INDEX
	#define ATMOSPHERE_RAIN_PHASE_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_WIND
	#define ATMOSPHERE_WIND float3(0.0)
	#endif
	#ifndef ATMOSPHERE_AURORA_TEXTURE_INDEX
	#define ATMOSPHERE_AURORA_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_STAR_SCALE
	#define ATMOSPHERE_STAR_SCALE 1.0
	#endif
	#ifndef ATMOSPHERE_WIND_TIME
	#define ATMOSPHERE_WIND_TIME 0.0
	#endif
	#ifndef ATMOSPHERE_CAMERA_POINT
	#define ATMOSPHERE_CAMERA_POINT float3(0.0, PLANET_RADIUS, 0.0)
	#endif
	#ifndef ATMOSPHERE_RAIN_RATE
	#define ATMOSPHERE_RAIN_RATE 0.0
	#endif
	// where the spray is looked up for a point of the medium: a pass whose medium points can lie behind a surface gives
	// the point in front of it, since the spray is a dense layer on top of roofs that must not show under them
	#ifndef ATMOSPHERE_SPRAY_POINT
	#define ATMOSPHERE_SPRAY_POINT(point) (point)
	#endif
	#ifndef ATMOSPHERE_GROUND_MAP_TEXTURE_INDEX
	#define ATMOSPHERE_GROUND_MAP_TEXTURE_INDEX -1
	#endif
	#ifndef ATMOSPHERE_GROUND_MAP_MATRIX
	#define ATMOSPHERE_GROUND_MAP_MATRIX float4x4(float4(1.0, 0.0, 0.0, 0.0), float4(0.0, 1.0, 0.0, 0.0), float4(0.0, 0.0, 1.0, 0.0), float4(0.0, 0.0, 0.0, 1.0))
	#endif
	#ifndef ATMOSPHERE_FOG_RAY_STRENGTH
	#define ATMOSPHERE_FOG_RAY_STRENGTH ]] .. string.format("%.6f\n", fog_ray_strength:Get()) .. [[
	#endif

	float rayleigh_density(float3 point) {
		float altitude = length(point) - PLANET_RADIUS;
		return exp(-max(altitude, 0.0) / RAYLEIGH_SCALE_HEIGHT);
	}

	float mie_density(float3 point) {
		float altitude = length(point) - PLANET_RADIUS;
		float boundary_aerosols = exp(-max(altitude, 0.0) / MIE_SCALE_HEIGHT);
		float upper_haze = 0.07 * exp(-max(altitude, 0.0) / 8.0);
		return boundary_aerosols + upper_haze;
	}

	float ozone_density(float3 point) {
		float altitude = length(point) - PLANET_RADIUS;
		return max(0.0, 1.0 - abs(altitude - OZONE_CENTER_HEIGHT) / OZONE_WIDTH);
	}

	static const float GROUND_FOG_NOISE_CELL = 0.09;
	static const float GROUND_FOG_NOISE_HEIGHT = 0.7;
	static const float GROUND_FOG_NOISE_DENSITY = 0.6;

	float ground_fog_hash(int3 cell) {
		uint3 v = uint3(cell) * 1664525u + 1013904223u;
		v.x += v.y * v.z;
		v.y += v.z * v.x;
		v.z += v.x * v.y;
		v ^= v >> 16u;
		v.x += v.y * v.z;
		v.y += v.z * v.x;
		v.z += v.x * v.y;
		return float(v.x ^ v.y ^ v.z) * (1.0 / 4294967296.0);
	}

	float ground_fog_value_noise(float3 p) {
		float3 base = floor(p);
		float3 f = p - base;
		f = f * f * (3.0 - 2.0 * f);
		int3 c = int3(base);
		return lerp(
			lerp(
				lerp(ground_fog_hash(c), ground_fog_hash(c + int3(1, 0, 0)), f.x),
				lerp(ground_fog_hash(c + int3(0, 1, 0)), ground_fog_hash(c + int3(1, 1, 0)), f.x),
				f.y
			),
			lerp(
				lerp(ground_fog_hash(c + int3(0, 0, 1)), ground_fog_hash(c + int3(1, 0, 1)), f.x),
				lerp(ground_fog_hash(c + int3(0, 1, 1)), ground_fog_hash(c + int3(1, 1, 1)), f.x),
				f.y
			),
			f.z
		);
	}

	]] .. wind_field.GetGLSL() .. atmosphere.GetRainGLSL(
		"",
		"GROUND_FOG_ENABLED < 0.5 ? 0.0 : ATMOSPHERE_PRECIPITATION_EXTINCTION",
		"ATMOSPHERE_PRECIPITATION_TOP_HEIGHT",
		"ATMOSPHERE_RAIN_MAP_TEXTURE_INDEX",
		"ATMOSPHERE_RAIN_MAP_RECT"
	) .. atmosphere.GetRainMotionGLSL("", "ATMOSPHERE_WIND", "ATMOSPHERE_WIND_TIME", "ATMOSPHERE_CAMERA_POINT") .. [[

	float ground_fog_mist_extinction(float3 point) {
		if (GROUND_FOG_ENABLED < 0.5 || ATMOSPHERE_GROUND_FOG_EXTINCTION <= 0.0) return 0.0;

		float altitude = max(length(point) - PLANET_RADIUS, 0.0);
		float3 noise_point = float3(point.x, altitude, point.z) / GROUND_FOG_NOISE_CELL;
		float noise = (ground_fog_value_noise(noise_point) * 0.65 + ground_fog_value_noise(noise_point * 2.7 + 17.0) * 0.35 - 0.5) * 2.0;
		altitude = max(altitude - noise * GROUND_FOG_NOISE_HEIGHT * GROUND_FOG_SCALE_HEIGHT, 0.0);
		float height_falloff = exp(-max(altitude - GROUND_FOG_START_HEIGHT, 0.0) / GROUND_FOG_SCALE_HEIGHT);
		float top_fade = 1.0 - smoothstep(
			max(GROUND_FOG_TOP_HEIGHT - GROUND_FOG_TOP_SOFTNESS, GROUND_FOG_START_HEIGHT),
			GROUND_FOG_TOP_HEIGHT,
			altitude
		);
		return ATMOSPHERE_GROUND_FOG_EXTINCTION * (1.0 + noise * GROUND_FOG_NOISE_DENSITY) * height_falloff * top_fade;
	}

	// the spray over the surfaces the rain hits, with rate the local rain rate in mm/h: its height over the ground straight
	// below (the ground map), nothing under a roof (the point is below the top surface), nothing past the map's square.
	// four taps half a metre apart soften its edges, or a roof's edge cuts the dense layer off sharper than the froxels
	// resolve and steps show
	float rain_spray_extinction(float3 point, float rate) {
		if (ATMOSPHERE_GROUND_MAP_TEXTURE_INDEX < 0 || rate <= 0.0) return 0.0;

		float3 world = (float3(point.x, length(point) - PLANET_RADIUS, point.z) - float3(0.0, ]] .. string.format("%.9g", SEA_LEVEL_HEIGHT) .. [[, 0.0)) / ]] .. string.format("%.9g", CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER) .. [[;
		float4x4 m = ATMOSPHERE_GROUND_MAP_MATRIX;
		float4 light_space = mul(float4(world, 1.0), m);
		float3 coords = light_space.xyz / light_space.w;
		coords.xy = coords.xy * 0.5 + 0.5;
		float2 edge = abs(coords.xy - 0.5) * 2.0;

		if (max(edge.x, edge.y) >= 1.0) return 0.0;

		// the map's uv moves by m[0].xy / 2 per metre along x and m[2].xy / 2 along z
		static const float2 TAPS[4] = float2[4](float2(0.25, 0.25), float2(-0.25, 0.25), float2(0.25, -0.25), float2(-0.25, -0.25));
		float sum = 0.0;

		for (int i = 0; i < 4; i++) {
			float2 uv = coords.xy + float2(m[0].x, m[0].y) * 0.5 * TAPS[i].x + float2(m[2].x, m[2].y) * 0.5 * TAPS[i].y;
			int2 size = texture_size(TEXTURE(ATMOSPHERE_GROUND_MAP_TEXTURE_INDEX), 0);
			float stored = fetch_texel(TEXTURE(ATMOSPHERE_GROUND_MAP_TEXTURE_INDEX), clamp(int2(uv * float2(size)), int2(0), size - 1), 0).r;
			// the depth's change per meter straight up carries its sign, whichever way the map's depth runs
			float height = (coords.z - stored) / m[1].z;

			if (stored > 0.0 && stored < 1.0 && height >= 0.0) sum += exp(-height / ]] .. string.format("%.9g", atmosphere.RAIN_SPRAY.height) .. [[);
		}

		return ]] .. string.format(
		"%.9g",
		atmosphere.RAIN_SPRAY.extinction_per_rate / (
				CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER
			)
	) .. [[ * rate * sum * 0.25 * (1.0 - smoothstep(0.8, 1.0, max(edge.x, edge.y)));
	}

	float rain_moving_extinction(float3 point) {
		float rain = rain_extinction(point);

		if (rain <= 0.0) return 0.0;

		float motion = rain_motion(point);
		return rain * motion + rain_spray_extinction(ATMOSPHERE_SPRAY_POINT(point), ATMOSPHERE_RAIN_RATE * rain_column(point).x * motion);
	}

	float ground_fog_extinction(float3 point) {
		return ground_fog_mist_extinction(point) + rain_moving_extinction(point);
	}

	// for paths toward a light: the rain's motion averages out along them
	float ground_fog_mean_extinction(float3 point) {
		return ground_fog_mist_extinction(point) + rain_extinction(point);
	}

	float3 get_rain_phase(float mu) {
		if (ATMOSPHERE_RAIN_PHASE_TEXTURE_INDEX < 0) return float3(phase_henyey_greenstein(mu, GROUND_FOG_MIE_G));

		return TEXTURE(ATMOSPHERE_RAIN_PHASE_TEXTURE_INDEX).SampleLevel(float2(acos(clamp(mu, -1.0, 1.0)) / PI, 0.5), 0.0).rgb;
	}


	float mie_phase(float mu) {
		float gg = MIE_G * MIE_G;
		float num = 3.0 * (1.0 - gg) * (1.0 + mu * mu);
		float den = (8.0 * PI) * (2.0 + gg) * pow(max(1.0 + gg - 2.0 * MIE_G * mu, 1e-4), 1.5);
		return num / den;
	}

	float get_lut_radius(float v) {
		return PLANET_RADIUS + (ATMOSPHERE_RADIUS - PLANET_RADIUS) * v * v;
	}

	float get_transmittance_lut_mu(float radius, float u) {
		float horizon_distance = sqrt(ATMOSPHERE_RADIUS * ATMOSPHERE_RADIUS - PLANET_RADIUS * PLANET_RADIUS);
		float rho = sqrt(max(radius * radius - PLANET_RADIUS * PLANET_RADIUS, 0.0));
		float d_min = ATMOSPHERE_RADIUS - radius;
		float d = d_min + u * (rho + horizon_distance - d_min);
		if (d < 1e-5) return 1.0;
		return clamp((horizon_distance * horizon_distance - rho * rho - d * d) / (2.0 * radius * d), -1.0, 1.0);
	}

	float2 get_transmittance_lut_uv(float radius, float mu) {
		float horizon_distance = sqrt(ATMOSPHERE_RADIUS * ATMOSPHERE_RADIUS - PLANET_RADIUS * PLANET_RADIUS);
		float rho = sqrt(max(radius * radius - PLANET_RADIUS * PLANET_RADIUS, 0.0));
		float d_min = ATMOSPHERE_RADIUS - radius;
		float d = -radius * mu + sqrt(max(radius * radius * (mu * mu - 1.0) + ATMOSPHERE_RADIUS * ATMOSPHERE_RADIUS, 0.0));
		float u = clamp((d - d_min) / max(rho + horizon_distance - d_min, 1e-5), 0.0, 1.0);
		float v = sqrt(clamp((radius - PLANET_RADIUS) / max(ATMOSPHERE_RADIUS - PLANET_RADIUS, 1e-5), 0.0, 1.0));
		return float2(u, v);
	}

	float3 sample_transmittance_lut(float3 sample_point, float3 light_dir) {
		if (ATMOSPHERE_TRANSMITTANCE_TEXTURE_INDEX == -1) return float3(1.0);
		float radius = max(length(sample_point), PLANET_RADIUS);
		float mu = dot(sample_point, light_dir) / max(length(sample_point), 1e-5);
		if (mu < -sqrt(max(1.0 - PLANET_RADIUS * PLANET_RADIUS / (radius * radius), 0.0))) return float3(0.0);
		return sample_texture(TEXTURE(ATMOSPHERE_TRANSMITTANCE_TEXTURE_INDEX), get_transmittance_lut_uv(radius, mu)).rgb;
	}

	]] .. scattering.LOOKUP_GLSL .. [[

	float3 compute_view_tau(float rayleigh_od, float mie_od, float ozone_od) {
		return RAYLEIGH_BETA * rayleigh_od + MIE_BETA_EXT * mie_od + OZONE_BETA_ABS * ozone_od;
	}

	float get_march_distance(float s, float segment) {
		#ifdef ATMOSPHERE_LOG_MARCH
		float base = clamp(segment / 0.02, 2.0, 1e6);
		return segment * (exp2(log2(base) * s) - 1.0) / (base - 1.0);
		#else
		return segment * s * s;
		#endif
	}

	float3 integrate_scattering(float3 ray_origin, float3 ray_dir, float t_near, float t_far, float3 sun_dir, int steps, float2 single_scatter_visibility, float multi_scatter_visibility, out float3 view_transmittance) {
		float segment = t_far - t_near;
		float rayleigh_od = 0.0;
		float mie_od = 0.0;
		float ozone_od = 0.0;
		float3 total = float3(0.0);
		float mu = dot(ray_dir, sun_dir);
		float3 phase_r = RAYLEIGH_BETA * (phase_rayleigh(mu) * single_scatter_visibility.x);
		float3 phase_m = MIE_BETA * (mie_phase(mu) * single_scatter_visibility.y);

		for (int i = 0; i < steps; i++) {
			float s0 = float(i) / float(steps);
			float s1 = float(i + 1) / float(steps);
			float t0 = t_near + get_march_distance(s0, segment);
			float step_size = get_march_distance(s1, segment) - get_march_distance(s0, segment);
			float t = t0 + ATMOSPHERE_SCATTER_JITTER * step_size;
			float3 sample_point = ray_origin + ray_dir * t;
			float density_r = rayleigh_density(sample_point);
			float density_m = mie_density(sample_point);
			float density_o = ozone_density(sample_point);
			rayleigh_od += density_r * step_size;
			mie_od += density_m * step_size;
			ozone_od += density_o * step_size;
			float3 view_t = exp(-compute_view_tau(rayleigh_od, mie_od, ozone_od));
			float3 sun_t = sample_transmittance_lut(sample_point, sun_dir) * ATMOSPHERE_CLOUD_SHADOW(sample_point);
			float3 single = (phase_r * density_r + phase_m * density_m) * sun_t;
			total += single * view_t * step_size;
		}

		view_transmittance = exp(-compute_view_tau(rayleigh_od, mie_od, ozone_od));
		float3 multi = float3(0.0);

		if (ATMOSPHERE_SCATTERING_TEXTURE_INDEX != -1) {
			float3 start_point = ray_origin + ray_dir * t_near;
			float r_start = length(start_point);
			float3 up_start = start_point / r_start;
			multi = sc_lookup(ATMOSPHERE_SCATTERING_TEXTURE_INDEX, r_start, dot(up_start, ray_dir), dot(up_start, sun_dir), mu);
			float3 end_point = ray_origin + ray_dir * t_far;
			float r_end = length(end_point);
			float3 up_end = end_point / r_end;
			multi -= view_transmittance * sc_lookup(ATMOSPHERE_SCATTERING_TEXTURE_INDEX, r_end, dot(up_end, ray_dir), dot(up_end, sun_dir), mu);
		}

		return (total + max(multi, float3(0.0)) * multi_scatter_visibility) * ATMOSPHERE_SUN_ILLUMINANCE * SUN_COLOR;
	}

	bool get_atmosphere_segment(float3 ray_origin, float3 ray_dir, out float t_near, out float t_far, out bool hits_ground) {
		float2 atmosphere_hit = ray_sphere_intersect(ray_origin, ray_dir, ATMOSPHERE_RADIUS);
		hits_ground = false;

		if (atmosphere_hit.y <= 0.0) return false;

		t_near = max(atmosphere_hit.x, 0.0);
		t_far = atmosphere_hit.y;
		float2 ground_hit = ray_sphere_intersect(ray_origin, ray_dir, PLANET_RADIUS);

		if (ground_hit.x > t_near) {
			t_far = min(t_far, ground_hit.x);
			hits_ground = true;
		}

		return t_far - t_near > 1e-5;
	}

	float3 get_sky_view_forward(float3 up, float3 sun_dir) {
		float3 projected_sun = sun_dir - up * dot(sun_dir, up);
		float projected_length = length(projected_sun);

		if (projected_length < 1e-4) {
			float3 fallback_axis = abs(up.y) < 0.999 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
			projected_sun = normalize(cross(cross(up, fallback_axis), up));
		} else {
			projected_sun /= projected_length;
		}

		return projected_sun;
	}

	float3 get_sky_lookup_dir(float3 dir, float3 ray_origin, float3 sun_dir) {
		float3 up = normalize(ray_origin);
		float horizon_elevation = -acos(clamp(PLANET_RADIUS / length(ray_origin), 0.0, 1.0)) + 0.0005;

		if (asin(clamp(dot(dir, up), -1.0, 1.0)) >= horizon_elevation) return dir;

		float3 horizontal = dir - up * dot(dir, up);
		horizontal = length(horizontal) > 1e-4 ? normalize(horizontal) : get_sky_view_forward(up, sun_dir);
		return normalize(horizontal * cos(horizon_elevation) + up * sin(horizon_elevation));
	}

	float3 get_atmosphere_camera_origin(float3 cam_pos) {
		float3 world_camera_offset = cam_pos * ]] .. string.format("%.17g", CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER) .. [[;
		return float3(
			world_camera_offset.x,
			PLANET_RADIUS + ]] .. string.format("%.17g", SEA_LEVEL_HEIGHT) .. [[ + world_camera_offset.y,
			world_camera_offset.z
		);
	}

]] .. glsl_common.GetSunHorizonVisibilityGLSL() .. [[
]]

local function glsl_array(name, values)
	local parts = {}

	for i, v in ipairs(values) do
		parts[i] = string.format("%.9g", v)
	end

	return string.format(
		"static const float %s[%d] = float[%d](%s);\n",
		name,
		#values,
		#values,
		table.concat(parts, ", ")
	)
end

local function build_atmosphere_shader_prelude(extra, prefix)
	return (prefix or "") .. atmosphere_shared_glsl .. "\n" .. extra
end

local transmittance_glsl = build_atmosphere_shader_prelude(
	[[
	static const int TRANSMITTANCE_STEPS = 64;
	static const int SPECTRAL_COUNT = ]] .. #SPECTRUM.wavelengths .. [[;
	static const int SPECTRAL_FIRST_WAVELENGTH = ]] .. SPECTRUM.wavelengths[1] .. [[;
	static const int SPECTRAL_STEP = ]] .. (
			SPECTRUM.wavelengths[2] - SPECTRUM.wavelengths[1]
		) .. [[;

	]] .. glsl_array("SPECTRAL_RAYLEIGH", SPECTRUM.rayleigh) .. glsl_array("SPECTRAL_OZONE", SPECTRUM.ozone) .. glsl_array("SPECTRAL_WEIGHT_R", SPECTRUM.weights[1]) .. glsl_array("SPECTRAL_WEIGHT_G", SPECTRUM.weights[2]) .. glsl_array("SPECTRAL_WEIGHT_B", SPECTRUM.weights[3]) .. [[

	float2 ray_sphere_intersect_normalized(float3 ray_origin, float3 ray_dir, float sphere_radius) {
		float3 oc = ray_origin / sphere_radius;
		float b = dot(oc, ray_dir);
		float c = dot(oc, oc) - 1.0;
		float discriminant = b * b - c;

		if (discriminant < -1e-6) {
			return float2(-1.0, -1.0);
		}

		float sqrt_d = sqrt(max(discriminant, 0.0));
		return float2((-b - sqrt_d) * sphere_radius, (-b + sqrt_d) * sphere_radius);
	}

	float4 shade(float2 uv, float3 _cube_dir) {
		float radius = get_lut_radius(uv.y);
		float mu = get_transmittance_lut_mu(radius, uv.x);
		float3 ray_origin = float3(0.0, radius, 0.0);
		float sin_theta = sqrt(max(1.0 - mu * mu, 0.0));
		float3 ray_dir = normalize(float3(sin_theta, mu, 0.0));
		float2 atmosphere_hit = ray_sphere_intersect_normalized(ray_origin, ray_dir, ATMOSPHERE_RADIUS);
		float ray_length = atmosphere_hit.y;

		if (ray_length <= 0.0) return float4(1.0);

		float rayleigh_od = 0.0;
		float mie_od = 0.0;
		float ozone_od = 0.0;

		float closest = clamp(-dot(ray_origin, ray_dir), 0.0, ray_length);

		for (int half_index = 0; half_index < 2; half_index++) {
			float half_length = half_index == 0 ? closest : ray_length - closest;
			float direction = half_index == 0 ? -1.0 : 1.0;

			for (int i = 0; i < TRANSMITTANCE_STEPS; i++) {
				float u0 = float(i) / float(TRANSMITTANCE_STEPS);
				float u1 = float(i + 1) / float(TRANSMITTANCE_STEPS);
				float u = 0.5 * (u0 + u1);
				float step_size = half_length * (u1 * u1 * u1 - u0 * u0 * u0);
				float3 sample_point = ray_origin + ray_dir * (closest + direction * half_length * u * u * u);
				rayleigh_od += rayleigh_density(sample_point) * step_size;
				mie_od += mie_density(sample_point) * step_size;
				ozone_od += ozone_density(sample_point) * step_size;
			}
		}

		float3 transmitted = float3(0.0);

		for (int i = 0; i < SPECTRAL_COUNT; i++) {
			float t = exp(-(SPECTRAL_RAYLEIGH[i] * rayleigh_od + ATMOSPHERE_AEROSOL_EXTINCTION * pow((float(SPECTRAL_FIRST_WAVELENGTH) + float(SPECTRAL_STEP) * float(i)) / 550.0, -ATMOSPHERE_AEROSOL_SHAPE.x) * mie_od + SPECTRAL_OZONE[i] * ozone_od));
			transmitted += float3(SPECTRAL_WEIGHT_R[i], SPECTRAL_WEIGHT_G[i], SPECTRAL_WEIGHT_B[i]) * t;
		}

		return float4(max(transmitted, float3(0.0)), 1.0);
	}
]],
	"#define ATMOSPHERE_AEROSOL_EXTINCTION aerosol.extinction\n#define ATMOSPHERE_AEROSOL_SHAPE aerosol.shape\n"
)
local AerosolConstants = ffi.typeof([[struct {
	float shape[4];
	float extinction;
}]])
local AEROSOL_DECLARATIONS = [[
	struct AerosolConstants {
		float4 shape;
		float extinction;
	};
[vk::push_constant] ConstantBuffer<AerosolConstants, Std430DataLayout> aerosol;
]]

local function get_aerosol_push_constants()
	return {
		size = ffi.sizeof(AerosolConstants),
		data = AerosolConstants({aerosol_shape, aerosol_extinction}),
	}
end

local SkyViewConstants = ffi.typeof([[struct {
	float camera_position[3];
	float sun_illuminance;
	float sun_direction[3];
	float aerosol_extinction;
	float aerosol_shape[4];
	int transmittance_index;
	int scattering_index;
}]])
local SKY_VIEW_DECLARATIONS = [[
	struct SkyViewConstants {
		float3 camera_position;
		float sun_illuminance;
		float3 sun_direction;
		float aerosol_extinction;
		float4 aerosol_shape;
		int transmittance_index;
		int scattering_index;
	};
[vk::push_constant] ConstantBuffer<SkyViewConstants, Std430DataLayout> sky_view;
]]
local sky_view_glsl = build_atmosphere_shader_prelude(
	[[
	static const int SKY_VIEW_STEPS = ]] .. SKY_VIEW_STEPS .. [[;

	float3 get_sky_view_ray_dir(float2 uv, float3 up) {
		float3 forward = get_sky_view_forward(up, sky_view.sun_direction);
		float3 right = normalize(cross(forward, up));
		float azimuth = (uv.x * 2.0 - 1.0) * PI;
		float elevation = (uv.y * uv.y - 0.5) * PI;
		float cos_elevation = cos(elevation);
		float3 horizontal = cos(azimuth) * forward + sin(azimuth) * right;
		return normalize(horizontal * cos_elevation + up * sin(elevation));
	}

	float4 shade(float2 uv, float3 _cube_dir) {
		float3 ray_origin = sky_view.camera_position;
		float3 up = normalize(ray_origin);
		float3 ray_dir = get_sky_lookup_dir(get_sky_view_ray_dir(uv, up), ray_origin, sky_view.sun_direction);
		float t_near;
		float t_far;
		bool hits_ground;

		if (!get_atmosphere_segment(ray_origin, ray_dir, t_near, t_far, hits_ground)) return float4(0.0, 0.0, 0.0, 1.0);

		float3 view_transmittance;
		float3 scattered_light = integrate_scattering(ray_origin, ray_dir, t_near, t_far, sky_view.sun_direction, SKY_VIEW_STEPS, float2(1.0), 1.0, view_transmittance);
		return float4(scattered_light, dot(view_transmittance, float3(1.0 / 3.0)));
	}
]],
	"#define ATMOSPHERE_LOG_MARCH 1\n#define ATMOSPHERE_SUN_ILLUMINANCE sky_view.sun_illuminance\n" .. "#define ATMOSPHERE_TRANSMITTANCE_TEXTURE_INDEX sky_view.transmittance_index\n" .. "#define ATMOSPHERE_SCATTERING_TEXTURE_INDEX sky_view.scattering_index\n" .. "#define ATMOSPHERE_AEROSOL_EXTINCTION sky_view.aerosol_extinction\n" .. "#define ATMOSPHERE_AEROSOL_SHAPE sky_view.aerosol_shape\n"
)
local atmosphere_glsl = build_atmosphere_shader_prelude(
	[[
	static const int PRIMARY_STEPS = 32;
	static const int AERIAL_PERSPECTIVE_STEPS = 32;
	static const float CAMERA_METERS_TO_KM = ]] .. CAMERA_METERS_TO_KM .. [[;
	static const float CAMERA_TEST_MULTIPLIER = ]] .. CAMERA_TEST_MULTIPLIER .. [[;
	static const float SEA_LEVEL_HEIGHT = ]] .. SEA_LEVEL_HEIGHT .. [[;
	static const float SUN_ANGULAR_RADIUS = ]] .. atmosphere.SUN_ANGULAR_RADIUS .. [[;
	]] .. atmosphere.DROPLET_SPREAD_GLSL .. [[
	static const float CLOUD_RADIANCE_SCALE = ]] .. string.format("%.8f", atmosphere.CLOUD_RADIANCE_SCALE) .. [[;

	float4 get_atmosphere_from_origin(float3 ray_origin, float3 dir, float3 sun_dir) {
		float t_near;
		float t_far;
		bool hits_ground;

		if (!get_atmosphere_segment(ray_origin, dir, t_near, t_far, hits_ground)) return float4(0.0, 0.0, 0.0, 1.0);

		float3 view_transmittance;
		float3 scattered_light = integrate_scattering(ray_origin, dir, t_near, t_far, sun_dir, PRIMARY_STEPS, float2(1.0), 1.0, view_transmittance);
		return float4(scattered_light, dot(view_transmittance, float3(1.0 / 3.0)));
	}

	float4 get_atmosphere(float3 dir, float3 sun_dir, float3 cam_pos) {
		return get_atmosphere_from_origin(get_atmosphere_camera_origin(cam_pos), normalize(dir), sun_dir);
	}

	float2 get_sky_view_lut_uv(float3 dir, float3 sun_dir, float3 ray_origin) {
		float3 up = normalize(ray_origin);
		float3 forward = get_sky_view_forward(up, sun_dir);
		float3 right = normalize(cross(forward, up));
		float elevation = asin(clamp(dot(dir, up), -1.0, 1.0));
		float encoded_v = clamp(elevation / PI + 0.5, 0.0, 1.0);
		float3 horizontal = dir - up * dot(dir, up);
		float horizontal_length = length(horizontal);

		if (horizontal_length > 1e-4) {
			horizontal /= horizontal_length;
		} else {
			horizontal = forward;
		}

		float azimuth = atan2(dot(horizontal, right), dot(horizontal, forward));
		float u = azimuth / (2.0 * PI) + 0.5;
		float v = sqrt(encoded_v);
		return float2(u, clamp(v, 0.0, 1.0));
	}

	float2 get_cloud_sky_uv(float3 dir) {
		float u = atan2(dir.z, dir.x) / (2.0 * PI) + 0.5;
		float e = asin(clamp(dir.y, -1.0, 1.0)) / (0.5 * PI);
		return float2(u, 0.5 + 0.5 * sign(e) * sqrt(abs(e)));
	}

	float3 apply_sky_clouds(float3 sky, float3 dir, float3 tint) {
		if (ATMOSPHERE_CLOUD_SKY_TEXTURE_INDEX == -1) return sky;

		float4 clouds = TEXTURE(ATMOSPHERE_CLOUD_SKY_TEXTURE_INDEX).SampleLevel(get_cloud_sky_uv(dir), 0.0);
		return sky * clouds.a + clouds.rgb * tint / CLOUD_RADIANCE_SCALE;
	}

	float3 get_skybox_cube_dir(float3 dir) {
		float2 yaw = ATMOSPHERE_SKYBOX_YAW;
		float3 d = float3(dir.x * yaw.x - dir.z * yaw.y, dir.y, dir.x * yaw.y + dir.z * yaw.x);
		return float3(-d.z, -d.x, d.y);
	}

	float3 blend_skybox(float3 air, float3 dir) {
		float3 cube_dir = get_skybox_cube_dir(dir);
		float3 sky = CUBEMAP(ATMOSPHERE_SKYBOX_TEXTURE_INDEX).SampleLevel(cube_dir, 0.0).rgb;
		float3 sky_low = CUBEMAP(ATMOSPHERE_SKYBOX_TEXTURE_INDEX).SampleLevel(cube_dir, ATMOSPHERE_SKYBOX_MATCH_LOD).rgb;
		float3 luma = float3(0.2126, 0.7152, 0.0722);
		float3 relit = sky * dot(air, luma) / max(dot(sky_low, luma), 1e-6);
		float3 tinted = air * sky / max(sky_low, float3(1e-6));
		float3 matched = lerp(relit, tinted, ATMOSPHERE_SKYBOX_TINT);
		return lerp(air, lerp(sky * ATMOSPHERE_SKYBOX_INTENSITY, matched, ATMOSPHERE_SKYBOX_MATCH), ATMOSPHERE_SKYBOX_BLEND);
	}

	float4 sample_sky_view_lut_from_origin(float3 dir, float3 ray_origin) {
		if (ATMOSPHERE_SKY_VIEW_TEXTURE_INDEX == -1) {
			return get_atmosphere_from_origin(ray_origin, dir, ATMOSPHERE_SKY_SUN_DIRECTION);
		}

		float4 sky = sample_texture(TEXTURE(ATMOSPHERE_SKY_VIEW_TEXTURE_INDEX), get_sky_view_lut_uv(dir, ATMOSPHERE_SKY_SUN_DIRECTION, ray_origin));

		if (ATMOSPHERE_MOON_SKY_VIEW_TEXTURE_INDEX != -1) {
			sky.rgb += sample_texture(TEXTURE(ATMOSPHERE_MOON_SKY_VIEW_TEXTURE_INDEX), get_sky_view_lut_uv(dir, ATMOSPHERE_MOON_DIRECTION, ray_origin)).rgb * ATMOSPHERE_MOON_SKY_SCALE;
		}

		return sky;
	}

	float4 sample_sky_view_lut(float3 dir, float3 cam_pos) {
		return sample_sky_view_lut_from_origin(normalize(dir), get_atmosphere_camera_origin(cam_pos));
	}

	// the skybox's colour without its texture: a heavily blurred skybox over the air in the same direction, scaled to
	// keep the air's luminance; directions below the horizon take the horizon's
	float3 get_skybox_feel(float3 dir, float3 cam_pos) {
		if (ATMOSPHERE_SKYBOX_TEXTURE_INDEX == -1 || ATMOSPHERE_SKYBOX_FEEL <= 0.0) return float3(1.0);

		float3 d = normalize(float3(dir.x, max(dir.y, 0.05), dir.z));
		float3 sky = CUBEMAP(ATMOSPHERE_SKYBOX_TEXTURE_INDEX).SampleLevel(get_skybox_cube_dir(d), ATMOSPHERE_SKYBOX_FEEL_LOD).rgb;
		float3 air = max(sample_sky_view_lut(d, cam_pos).rgb, float3(1e-9));
		float3 luma = float3(0.2126, 0.7152, 0.0722);
		float3 feel = pow(max(sky, float3(1e-9)) / air, float3(ATMOSPHERE_SKYBOX_FEEL));
		return feel * dot(air, luma) / max(dot(air * feel, luma), 1e-9);
	}

	float3 get_sky_irradiance_sample(float3 dir, float3 ray_origin, bool with_clouds) {
		float3 sky = sample_sky_view_lut_from_origin(dir, ray_origin).rgb;
		return with_clouds ? apply_sky_clouds(sky, dir, float3(1.0)) : sky;
	}

	float3 get_sky_irradiance_ex(float3 ray_origin, bool with_clouds) {
		float3 up = normalize(ray_origin);
		float3 forward = get_sky_view_forward(up, ATMOSPHERE_SKY_SUN_DIRECTION);
		float3 right = normalize(cross(forward, up));
		const float cos_elevation = 0.8660254;
		const float sin_elevation = 0.5;
		float3 radiance = get_sky_irradiance_sample(up, ray_origin, with_clouds) * 0.25;
		radiance += get_sky_irradiance_sample(normalize(forward * cos_elevation + up * sin_elevation), ray_origin, with_clouds) * 0.1875;
		radiance += get_sky_irradiance_sample(normalize(-forward * cos_elevation + up * sin_elevation), ray_origin, with_clouds) * 0.1875;
		radiance += get_sky_irradiance_sample(normalize(right * cos_elevation + up * sin_elevation), ray_origin, with_clouds) * 0.1875;
		radiance += get_sky_irradiance_sample(normalize(-right * cos_elevation + up * sin_elevation), ray_origin, with_clouds) * 0.1875;
		return radiance * PI;
	}

	float3 get_sky_irradiance(float3 ray_origin) {
		return get_sky_irradiance_ex(ray_origin, true);
	}

	float3 get_sky_irradiance_clear(float3 ray_origin) {
		return get_sky_irradiance_ex(ray_origin, false);
	}

	void get_sky_hemisphere_integrals(float3 point, bool with_clouds, out float3 mean_radiance, out float3 irradiance) {
		mean_radiance = float3(0.0);
		irradiance = float3(0.0);

		if (ATMOSPHERE_SCATTERING_AMBIENT_TEXTURE_INDEX == -1) return;

		float r = length(point);
		float3 up = point / r;
		sc_ambient(ATMOSPHERE_SCATTERING_AMBIENT_TEXTURE_INDEX, r, dot(up, ATMOSPHERE_SKY_SUN_DIRECTION), mean_radiance, irradiance);
		mean_radiance *= ATMOSPHERE_SUN_DISC_ILLUMINANCE * SUN_COLOR;
		irradiance *= ATMOSPHERE_SUN_DISC_ILLUMINANCE * SUN_COLOR;
		float3 moon_mean_radiance;
		float3 moon_irradiance;
		sc_ambient(ATMOSPHERE_SCATTERING_AMBIENT_TEXTURE_INDEX, r, dot(up, ATMOSPHERE_MOON_DIRECTION), moon_mean_radiance, moon_irradiance);
		mean_radiance += moon_mean_radiance * ATMOSPHERE_SUN_DISC_ILLUMINANCE * ATMOSPHERE_MOON_SKY_SCALE * SUN_COLOR;
		irradiance += moon_irradiance * ATMOSPHERE_SUN_DISC_ILLUMINANCE * ATMOSPHERE_MOON_SKY_SCALE * SUN_COLOR;

		if (!with_clouds || ATMOSPHERE_CLOUD_SKY_TEXTURE_INDEX == -1) return;

		float3 forward = get_sky_view_forward(up, ATMOSPHERE_SKY_SUN_DIRECTION);
		float3 right = normalize(cross(forward, up));
		const int zenith_steps = 4;
		const int azimuth_steps = 8;
		float d_theta = 1.5707963 / float(zenith_steps);
		float d_phi = 6.2831853 / float(azimuth_steps);
		float weight = 0.0;
		float weight_cos = 0.0;
		float alpha = 0.0;
		float alpha_cos = 0.0;
		float3 light = float3(0.0);
		float3 light_cos = float3(0.0);

		for (int i = 0; i < zenith_steps; i++) {
			float theta = (float(i) + 0.5) * d_theta;
			float solid_angle = sin(theta) * d_theta * d_phi;

			for (int j = 0; j < azimuth_steps; j++) {
				float phi = (float(j) + 0.5) * d_phi;
				float3 dir = up * cos(theta) + (forward * cos(phi) + right * sin(phi)) * sin(theta);
				float4 clouds = TEXTURE(ATMOSPHERE_CLOUD_SKY_TEXTURE_INDEX).SampleLevel(get_cloud_sky_uv(dir), 0.0);
				clouds.rgb /= CLOUD_RADIANCE_SCALE;
				weight += solid_angle;
				weight_cos += solid_angle * cos(theta);
				alpha += clouds.a * solid_angle;
				alpha_cos += clouds.a * solid_angle * cos(theta);
				light += clouds.rgb * solid_angle;
				light_cos += clouds.rgb * solid_angle * cos(theta);
			}
		}

		mean_radiance = mean_radiance * (alpha / weight) + light / 6.2831853;
		irradiance = irradiance * (alpha_cos / weight_cos) + light_cos;
	}

	float3 get_sun_and_moon_ground_irradiance(float3 ray_origin) {
		float3 up = normalize(ray_origin);
		float3 sun = ATMOSPHERE_SUN_DISC_ILLUMINANCE * sample_transmittance_lut(ray_origin, ATMOSPHERE_SKY_SUN_DIRECTION) * max(dot(up, ATMOSPHERE_SKY_SUN_DIRECTION), 0.0);
		float3 moon = ATMOSPHERE_SUN_DISC_ILLUMINANCE * ATMOSPHERE_MOON_SKY_SCALE * sample_transmittance_lut(ray_origin, ATMOSPHERE_MOON_DIRECTION) * max(dot(up, ATMOSPHERE_MOON_DIRECTION), 0.0);
		return (sun + moon) * SUN_COLOR;
	}

	float3 get_ground_radiance(float3 ray_origin) {
		float3 mean_radiance;
		float3 sky_irradiance;
		get_sky_hemisphere_integrals(ray_origin, true, mean_radiance, sky_irradiance);
		return GROUND_ALBEDO / PI * (get_sun_and_moon_ground_irradiance(ray_origin) + sky_irradiance);
	}

	bool get_ground_fog_segment_with_ground_clip(
		float3 ray_origin,
		float3 ray_dir,
		float max_distance,
		bool clip_to_ground,
		out float fog_near,
		out float fog_length
	) {
		if (GROUND_FOG_ENABLED < 0.5) return false;

		float fog_outer_radius = PLANET_RADIUS + max(GROUND_FOG_TOP_HEIGHT, ATMOSPHERE_PRECIPITATION_EXTINCTION > 0.0 ? ATMOSPHERE_PRECIPITATION_TOP_HEIGHT : 0.0);
		float2 fog_hit = ray_sphere_intersect(ray_origin, ray_dir, fog_outer_radius);

		if (fog_hit.y <= 0.0) return false;

		float2 ground_hit = ray_sphere_intersect(ray_origin, ray_dir, PLANET_RADIUS);
		float origin_radius = length(ray_origin);
		float fog_far = fog_hit.y;

		fog_near = origin_radius <= fog_outer_radius ? 0.0 : max(fog_hit.x, 0.0);

		if (clip_to_ground && ground_hit.x > fog_near) {
			fog_far = min(fog_far, ground_hit.x);
		}

		if (max_distance > 0.0) {
			fog_far = min(fog_far, max_distance);
		}

		fog_length = fog_far - fog_near;
		return fog_length > 1e-5;
	}

	bool get_ground_fog_segment(
		float3 ray_origin,
		float3 ray_dir,
		float max_distance,
		out float fog_near,
		out float fog_length
	) {
		return get_ground_fog_segment_with_ground_clip(
			ray_origin,
			ray_dir,
			max_distance,
			true,
			fog_near,
			fog_length
		);
	}

	float3 ground_fog_sun_transmittance(float altitude, float sun_up, float fog_extinction, float precipitation_extinction) {
		if (GROUND_FOG_ENABLED < 0.5) return float3(1.0);

		return exponential_layer_transmittance(altitude, sun_up, fog_extinction, precipitation_extinction, GROUND_FOG_SCALE_HEIGHT, GROUND_FOG_START_HEIGHT, GROUND_FOG_TOP_HEIGHT, GROUND_FOG_TINT);
	}

	// the sun light's color already holds the transmittance at the world origin, this turns it into the transmittance at a world position, so far points on the planet see their own sun elevation
	float3 get_sun_transmittance_from_origin(float3 world_pos, float3 sun_dir) {
		float3 reference = sample_transmittance_lut(get_atmosphere_camera_origin(float3(0.0)), sun_dir);
		return sample_transmittance_lut(get_atmosphere_camera_origin(world_pos), sun_dir) / max(reference, float3(1e-6));
	}

	// the environment probe holds the sky light where it was captured; this turns it into the sky light at a world position, so far points on the planet get their own sun elevation and the night side its darkness
	float3 get_sky_light_from(float3 world_pos, float3 captured_pos) {
		if (ATMOSPHERE_ENABLED == 0 || ATMOSPHERE_SCATTERING_AMBIENT_TEXTURE_INDEX == -1) return float3(1.0);

		float3 mean_radiance;
		float3 at_point;
		float3 at_capture;
		get_sky_hemisphere_integrals(get_atmosphere_camera_origin(world_pos), false, mean_radiance, at_point);
		get_sky_hemisphere_integrals(get_atmosphere_camera_origin(captured_pos), false, mean_radiance, at_capture);
		// below the horizon both integrals reach zero, and their ratio would remove all indirect light, the local lights' too
		return select((at_capture > float3(1e-6)), at_point / max(at_capture, float3(1e-9)), float3(1.0));
	}

	float3 get_ground_fog_sun_transmittance(float3 point, float3 sun_dir, float rain_depth) {
		return ground_fog_sun_transmittance(length(point) - PLANET_RADIUS, dot(normalize(point), sun_dir), ATMOSPHERE_GROUND_FOG_EXTINCTION, 0.0) * exp(-rain_depth);
	}

	float3 get_ground_fog_sun_transmittance(float3 point, float3 sun_dir) {
		return get_ground_fog_sun_transmittance(point, sun_dir, rain_sun_depth(point, sun_dir));
	}

	void get_sun_spread(float droplet_depth, out float disc_share, out float cone_radius) {
		disc_share = exp(-droplet_depth);
		cone_radius = sqrt(SUN_ANGULAR_RADIUS * SUN_ANGULAR_RADIUS + DROPLET_PEAK_RADIUS * DROPLET_PEAK_RADIUS * max(droplet_depth, 1.0));
	}

	float get_ground_fog_layer_optical_depth(float3 point) {
		float thickness = GROUND_FOG_TOP_HEIGHT - GROUND_FOG_START_HEIGHT;
		float2 rain = rain_column(point);
		return ATMOSPHERE_GROUND_FOG_EXTINCTION * GROUND_FOG_SCALE_HEIGHT * (1.0 - exp(-thickness / GROUND_FOG_SCALE_HEIGHT)) + ATMOSPHERE_PRECIPITATION_EXTINCTION * pow(max(rain.x, 0.0), 0.67) * max(rain.y - GROUND_FOG_START_HEIGHT, 0.0);
	}

	float3 get_ground_fog_sky_ambient(float3 ray_origin) {
		float3 mean_radiance;
		float3 sky_irradiance;
		get_sky_hemisphere_integrals(ray_origin, true, mean_radiance, sky_irradiance);
		float3 up = normalize(ray_origin);
		float3 sun_irradiance = get_sun_and_moon_ground_irradiance(ray_origin);
		float3 sky_light = 0.5 * (mean_radiance + GROUND_ALBEDO / PI * (sky_irradiance + sun_irradiance));
		float depth = get_ground_fog_layer_optical_depth(ray_origin);
		float thickness = 1.0 - exp(-depth);
		// the share of the open sky's and sun's light a layer hands down as diffuse light falls with its depth as a slab's diffuse transmission does (Eddington: 1 / (4/3 + 3/4 (1 - g) depth)), fitted to the path tracer over a plane from 25 to 400 m of visibility. a constant share is three to six times too bright at 25 m
		float fraction = min(0.92 / (1.68 + 0.75 * (1.0 - GROUND_FOG_MIE_G) * depth), 0.39);
		return sky_light * (1.0 - thickness) + (sky_irradiance + sun_irradiance) * (fraction * pow(thickness, GROUND_FOG_IRRADIANCE_THICKNESS) / PI);
	}

	// light that flows down through the fog rather than arriving evenly: a ray looking up takes the forward side of the fog's phase and one looking down its backward side. the first order of the phase, 3 g times the flow (the net flux over the fluence, 1/2 where all of it comes from the half above), along the ray; flow is 0 where as much comes back up from the ground and 1 over a black one
	float get_ground_fog_sky_lean(float3 point, float3 ray_dir, float flow) {
		return min(1.5 * GROUND_FOG_MIE_G, 0.95) * flow * dot(ray_dir, normalize(point));
	}

	float3 get_ground_fog_lit_scatter(float3 point, float3 lit) {
		if (ATMOSPHERE_FOG_COLOR.w > 0.5) lit *= ATMOSPHERE_FOG_COLOR.rgb;

		return lit * (ground_fog_mist_extinction(point) * GROUND_FOG_TINT * GROUND_FOG_ALBEDO + rain_moving_extinction(point));
	}

	// the light of a sun or moon that the ground fog and the rain at a point scatter toward -ray_dir: the fog by its
	// octaves, the rain's single scattering by the drops' phase (the rainbows) and its higher orders by the fog's octaves
	float3 get_ground_fog_sun_scatter(float3 point, float3 ray_dir, float3 sun_dir, float illuminance, float rain_depth) {
		float altitude = length(point) - PLANET_RADIUS;
		float sun_up = dot(normalize(point), sun_dir);
		float mu = dot(ray_dir, sun_dir);
		float thickness = pow(1.0 - exp(-get_ground_fog_layer_optical_depth(point)), GROUND_FOG_OCTAVE_THICKNESS);
		float3 first = ground_fog_sun_transmittance(altitude, sun_up, ATMOSPHERE_GROUND_FOG_EXTINCTION, 0.0) * exp(-rain_depth);
		float3 higher = float3(0.0);
		float a = GROUND_FOG_OCTAVE_SCATTER;
		float b = GROUND_FOG_OCTAVE_EXTINCTION;
		float c = GROUND_FOG_OCTAVE_PHASE;

		for (int n = 1; n < GROUND_FOG_OCTAVES; n++) {
			higher += a * thickness * ground_fog_sun_transmittance(altitude, sun_up, ATMOSPHERE_GROUND_FOG_EXTINCTION * b, 0.0) * exp(-rain_depth * b) * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G * c);
			a *= GROUND_FOG_OCTAVE_SCATTER;
			b *= GROUND_FOG_OCTAVE_EXTINCTION;
			c *= GROUND_FOG_OCTAVE_PHASE;
		}

		float3 light = illuminance * SUN_COLOR * sample_transmittance_lut(point, sun_dir) * ATMOSPHERE_FOG_RAY_STRENGTH;

		if (ATMOSPHERE_FOG_COLOR.w > 0.5) light *= ATMOSPHERE_FOG_COLOR.rgb;

		float rain = rain_moving_extinction(point);
		return light * (ground_fog_mist_extinction(point) * GROUND_FOG_TINT * GROUND_FOG_ALBEDO * (first * phase_henyey_greenstein(mu, GROUND_FOG_MIE_G) + higher) + (rain > 0.0 ? rain * (first * get_rain_phase(mu) + higher) : float3(0.0)));
	}

	float3 get_ground_fog_in_scatter(float3 point, float3 ray_dir, float3 sun_dir, float sun_visibility, float3 ambient) {
		return get_ground_fog_lit_scatter(point, ambient) + get_ground_fog_sun_scatter(point, ray_dir, sun_dir, ATMOSPHERE_SUN_ILLUMINANCE, rain_sun_depth(point, sun_dir)) * clamp(sun_visibility, 0.0, 1.0);
	}

	struct GroundFogSegment {
		float3 scattered;
		float3 transmittance;
	};

	GroundFogSegment integrate_ground_fog_segment(
		float3 ray_origin,
		float3 ray_dir,
		float fog_near,
		float fog_length,
		float3 sun_dir,
		float sun_visibility,
		float3 gi_irradiance,
		float sky_visibility
	) {
		if (ATMOSPHERE_ENABLED == 0) return GroundFogSegment(float3(0.0), float3(1.0));

		float step_size = fog_length / float(AERIAL_PERSPECTIVE_STEPS);
		float3 ambient = lerp(gi_irradiance / PI, get_ground_fog_sky_ambient(ray_origin) * (1.0 + get_ground_fog_sky_lean(ray_origin, ray_dir, 1.0)), clamp(sky_visibility, 0.0, 1.0));
		float3 transmittance = float3(1.0);
		float3 scattered = float3(0.0);

		for (int i = 0; i < AERIAL_PERSPECTIVE_STEPS; i++) {
			float3 sample_point = ray_origin + ray_dir * (fog_near + (float(i) + 0.5) * step_size);
			float3 extinction = ground_fog_extinction(sample_point) * GROUND_FOG_TINT;
			float3 step_transmittance = exp(-extinction * step_size);
			float3 in_scatter = get_ground_fog_in_scatter(sample_point, ray_dir, sun_dir, sun_visibility, ambient);
			float3 weight = select((extinction > float3(1e-9)), (1.0 - step_transmittance) / max(extinction, float3(1e-9)), float3(step_size));
			scattered += transmittance * in_scatter * weight;
			transmittance *= step_transmittance;
		}

		return GroundFogSegment(scattered, transmittance);
	}

	float3 apply_ground_fog_segment(
		float3 scene_color,
		float3 ray_origin,
		float3 ray_dir,
		float fog_near,
		float fog_length,
		float3 sun_dir,
		float sun_visibility,
		float3 gi_irradiance,
		float sky_visibility
	) {
		GroundFogSegment fog = integrate_ground_fog_segment(ray_origin, ray_dir, fog_near, fog_length, sun_dir, sun_visibility, gi_irradiance, sky_visibility);
		return scene_color * fog.transmittance + fog.scattered;
	}

	float3 apply_ground_fog_ray(float3 scene_color, float3 ray_dir, float3 sun_dir, float3 cam_pos, float max_distance, float sun_visibility, float3 gi_irradiance, float sky_visibility) {
		if (ATMOSPHERE_ENABLED == 0) return scene_color;

		float3 ray_origin = get_atmosphere_camera_origin(cam_pos);
		float fog_near;
		float fog_length;

		if (!get_ground_fog_segment(ray_origin, normalize(ray_dir), max_distance, fog_near, fog_length)) {
			return scene_color;
		}

		return apply_ground_fog_segment(scene_color, ray_origin, normalize(ray_dir), fog_near, fog_length, sun_dir, sun_visibility, gi_irradiance, sky_visibility);
	}

	float3 get_sun_disc(float3 dir, float3 cam_pos, float pixel_angle) {
		float3 sun_dir = ATMOSPHERE_SKY_SUN_DIRECTION;
		float d = length(normalize(dir) - sun_dir);

		if (d > SUN_ANGULAR_RADIUS + 0.5 * pixel_angle) return float3(0.0);

		float3 ray_origin = get_atmosphere_camera_origin(cam_pos);

		if (ray_sphere_intersect(ray_origin, dir, PLANET_RADIUS).x > 0.0) return float3(0.0);

		float edge = clamp((SUN_ANGULAR_RADIUS - d) / pixel_angle + 0.5, 0.0, 1.0);
		float r = min(d / SUN_ANGULAR_RADIUS, 1.0);
		float mu = sqrt(1.0 - r * r);
		const float3 LIMB_DARKENING = float3(0.50, 0.62, 0.72);
		float3 limb = (1.0 - LIMB_DARKENING * (1.0 - mu)) / (1.0 - LIMB_DARKENING / 3.0);
		float solid_angle = PI * (SUN_ANGULAR_RADIUS * SUN_ANGULAR_RADIUS + pixel_angle * pixel_angle / 12.0);
		return ATMOSPHERE_SUN_DISC_ILLUMINANCE / solid_angle * SUN_COLOR * limb * edge * sample_transmittance_lut(ray_origin, sun_dir);
	}
]]
)

function atmosphere.SetStarsTexture(texture)
	atmosphere.stars_texture = texture
end

function atmosphere.GetStarsTexture()
	return atmosphere.stars_texture
end

do
	local AURORA = {
		-- cd/m2 of a bright fold. A strong real one is around 0.05, dusk needs far more to show it
		Luminance = 0.05,
		LowColor = Vec3(0.15, 1, 0.45),
		HighColor = Vec3(0.45, 0.2, 1),
		-- kilometers above the ground
		LowAltitude = 95,
		HighAltitude = 260,
		-- kilometers between folds
		Scale = 130,
		-- how much of the sky has folds, 0 to 1
		Coverage = 0.6,
		Speed = 1,
		-- radians the folds are turned by around up
		Angle = 0,
	}

	-- curtains of light behind the clouds, nil for none
	function atmosphere.SetAurora(config)
		if config then
			for key in pairs(config) do
				if AURORA[key] == nil then
					error("unknown aurora setting " .. tostring(key), 2)
				end
			end

			config = table.merge_many(AURORA, config)
		end

		atmosphere.aurora = config
	end

	function atmosphere.GetAurora()
		return atmosphere.aurora
	end

	atmosphere.star_scale = atmosphere.star_scale or 1

	-- makes the stars and the milky way brighter than they are, to see them before the night is dark enough
	function atmosphere.SetStarScale(scale)
		atmosphere.star_scale = scale
	end

	function atmosphere.GetStarScale()
		return atmosphere.star_scale
	end
end

function atmosphere.SetOceanLevel(level)
	atmosphere.ocean_level = level
end

function atmosphere.GetOceanLevel()
	if atmosphere.ocean_level == nil then
		atmosphere.ocean_level = DEFAULT_OCEAN_LEVEL
	end

	return atmosphere.ocean_level
end

local function destroy_transmittance_texture()
	if atmosphere.transmittance_texture then
		atmosphere.transmittance_texture:Remove()
	end

	atmosphere.transmittance_texture = nil
end

local function create_lut_texture(width, height, cmd)
	return Texture.New{
		width = width,
		height = height,
		format = "r16g16b16a16_sfloat",
		mip_map_levels = 1,
		cmd = cmd,
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
end

local function create_transmittance_texture()
	local tex = create_lut_texture(256, 64)
	tex:Shade(
		transmittance_glsl,
		{
			custom_declarations = AEROSOL_DECLARATIONS,
			push_constants = get_aerosol_push_constants(),
		}
	)
	return tex
end

local function destroy_sky_view_texture(key)
	local tex = atmosphere.sky_view_textures[key]

	if tex then tex:Remove() end

	atmosphere.sky_view_textures[key] = nil
end

local function touch_sky_view_texture_key(key)
	for i = 1, #atmosphere.sky_view_texture_order do
		if atmosphere.sky_view_texture_order[i] == key then
			table.remove(atmosphere.sky_view_texture_order, i)

			break
		end
	end

	table.insert(atmosphere.sky_view_texture_order, key)
end

local function destroy_scattering_texture()
	if atmosphere.scattering_texture then
		atmosphere.scattering_texture:Remove()
		atmosphere.scattering_source_texture:Remove()
		atmosphere.scattering_ambient_texture:Remove()
		atmosphere.scattering_texture = nil
		atmosphere.scattering_source_texture = nil
		atmosphere.scattering_ambient_texture = nil
	end
end

local function destroy_all_sky_view_textures()
	for key in pairs(atmosphere.sky_view_textures) do
		destroy_sky_view_texture(key)
	end

	atmosphere.sky_view_texture_order = {}
end

do
	local function get_eye_falloff()
		return math.exp(
			-math.max(SEA_LEVEL_HEIGHT - get_ground_fog_start_altitude(), 0) / atmosphere.ground_fog_scale_height
		)
	end

	atmosphere.DEFAULT_AEROSOL_VISIBILITY = 90000
	atmosphere.DEFAULT_GROUND_FOG_VISIBILITY = 200000
	atmosphere.aerosol_visibility = atmosphere.aerosol_visibility or atmosphere.DEFAULT_AEROSOL_VISIBILITY
	atmosphere.ground_fog_visibility = atmosphere.ground_fog_visibility or atmosphere.DEFAULT_GROUND_FOG_VISIBILITY
	atmosphere.precipitation_extinction = atmosphere.precipitation_extinction or 0

	function atmosphere.SetFogColor(radiance)
		atmosphere.fog_color = radiance
	end

	local function get_aerosol_extinction_550()
		return math.max(
			VISIBILITY_OPTICAL_DEPTH / (atmosphere.aerosol_visibility / 1000) - RAYLEIGH_550,
			0
		)
	end

	local function get_ground_fog_extinction()
		if atmosphere.ground_fog_visibility == math.huge then return 0 end

		return VISIBILITY_OPTICAL_DEPTH / (atmosphere.ground_fog_visibility / 1000)
	end

	function atmosphere.SetAerosolVisibility(meters)
		atmosphere.aerosol_visibility = meters
		atmosphere.UpdateAerosol()
	end

	function atmosphere.SetAerosol(params)
		aerosol_shape[1] = params.angstrom
		aerosol_shape[2] = params.albedo
		aerosol_shape[3] = params.g
		aerosol_shape[4] = params.scale_height
		atmosphere.UpdateAerosol()
	end

	function atmosphere.GetAerosol()
		return {
			angstrom = aerosol_shape[1],
			albedo = aerosol_shape[2],
			g = aerosol_shape[3],
			scale_height = aerosol_shape[4],
		}
	end

	function atmosphere.UpdateAerosol()
		local ext = get_aerosol_extinction_550()
		local spectrum = Vec3(
			(AEROSOL_BAND_WAVELENGTH[1] / 550) ^ -aerosol_shape[1],
			(AEROSOL_BAND_WAVELENGTH[2] / 550) ^ -aerosol_shape[1],
			(AEROSOL_BAND_WAVELENGTH[3] / 550) ^ -aerosol_shape[1]
		)

		if
			ext == aerosol_extinction and
			spectrum.x == AEROSOL_SPECTRUM.x and
			aerosol_shape[2] == AEROSOL_ALBEDO and
			aerosol_shape[3] == AEROSOL_G and
			aerosol_shape[4] == AEROSOL_HEIGHT
		then
			return
		end

		aerosol_extinction = ext
		AEROSOL_SPECTRUM = spectrum
		AEROSOL_ALBEDO, AEROSOL_G, AEROSOL_HEIGHT = aerosol_shape[2], aerosol_shape[3], aerosol_shape[4]
		MIE_BETA_EXT = AEROSOL_SPECTRUM * ext
		MIE_BETA = MIE_BETA_EXT * AEROSOL_ALBEDO

		for i, wavelength in ipairs(SPECTRUM.wavelengths) do
			SPECTRUM.aerosol[i] = (wavelength / 550) ^ -aerosol_shape[1]
		end

		destroy_transmittance_texture()
		destroy_scattering_texture()
		destroy_all_sky_view_textures()
	end

	function atmosphere.GetAerosolVisibility()
		return atmosphere.aerosol_visibility
	end

	function atmosphere.SetGroundFogVisibility(meters)
		atmosphere.ground_fog_visibility = meters
	end

	function atmosphere.GetGroundFogVisibility()
		return atmosphere.ground_fog_visibility
	end

	function atmosphere.SetGroundFogStartHeight(meters)
		atmosphere.ground_fog_start_height = meters or 0
	end

	function atmosphere.GetGroundFogStartHeight()
		return atmosphere.ground_fog_start_height
	end

	function atmosphere.SetGroundFogEndHeight(meters)
		atmosphere.ground_fog_end_height = meters
	end

	function atmosphere.GetGroundFogEndHeight()
		return atmosphere.ground_fog_end_height or
			atmosphere.ground_fog_start_height + GROUND_FOG_THICKNESS / CAMERA_METERS_TO_KM
	end

	function atmosphere.SetGroundFogScaleHeight(meters)
		atmosphere.ground_fog_scale_height = meters and
			meters * CAMERA_METERS_TO_KM or
			atmosphere.DEFAULT_GROUND_FOG_SCALE_HEIGHT
	end

	function atmosphere.GetGroundFogScaleHeight()
		return atmosphere.ground_fog_scale_height / CAMERA_METERS_TO_KM
	end

	function atmosphere.SetPrecipitationExtinction(extinction_per_km)
		atmosphere.precipitation_extinction = extinction_per_km
	end

	-- where it rains: a texture over the world square of size meters from min_x, min_z whose r is the share of the rain
	-- rate falling through each column and g the altitude (km, as the shaders' points) the rain falls from, mean the
	-- share outside it and top_m the highest the rain starts. nil rains everywhere up to the ground fog's top
	function atmosphere.SetRainMap(texture, min_x, min_z, size, mean, top_m)
		if not texture then
			atmosphere.rain_map = nil
			return
		end

		local map = atmosphere.rain_map or {}
		map.texture = texture
		map.min_x = min_x * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER
		map.min_z = min_z * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER
		map.inv_size = 1 / (size * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER)
		map.mean = mean
		map.top = SEA_LEVEL_HEIGHT + top_m * CAMERA_METERS_TO_KM * CAMERA_TEST_MULTIPLIER
		atmosphere.rain_map = map
	end

	function atmosphere.GetRainMap()
		return atmosphere.rain_map
	end

	function atmosphere.SetRainRate(mm_per_hour)
		atmosphere.rain_rate = mm_per_hour
	end

	-- a depth map of the surfaces seen from straight above around the camera (the runoff height map), for the height of a
	-- point over the ground below it; a map along the rain's slant would see walls as the ground beside them
	function atmosphere.SetGroundMap(map)
		atmosphere.ground_map = map
	end

	function atmosphere.GetPrecipitationTopAltitude()
		return atmosphere.rain_map and atmosphere.rain_map.top or get_ground_fog_top_altitude()
	end

	function atmosphere.GetVisibility()
		local ground_fog = get_ground_fog_extinction() * get_eye_falloff()
		return VISIBILITY_OPTICAL_DEPTH / (
				RAYLEIGH_550 + get_aerosol_extinction_550() + ground_fog + atmosphere.precipitation_extinction
			) * 1000
	end

	atmosphere.GetGroundFogExtinction = get_ground_fog_extinction
	atmosphere.UpdateAerosol()
end

do
	local REFERENCE_WIND_SPEED = 4
	local held, given

	local function set_wind(velocity)
		if atmosphere.wind_set ~= velocity then
			atmosphere.wind_version = atmosphere.wind_version + 1
			atmosphere.wind_set = velocity:Copy()
		end

		atmosphere.wind = velocity
		water.SetClimateWind(velocity)
	end

	function atmosphere.SetWind(velocity)
		if held then
			given = velocity
			return
		end

		set_wind(velocity)
	end

	-- another wind in place of the one that is set, only here, for as long as an editor wants it. nil for that one again
	function atmosphere.HoldWind(velocity)
		if velocity then
			if held == velocity then return end

			given = held and given or atmosphere.wind
			held = velocity:Copy()
			set_wind(held)
		elseif held then
			local back = given
			held, given = nil, nil
			set_wind(back)
		end
	end

	function atmosphere.GetWindVersion()
		return atmosphere.wind_version
	end

	function atmosphere.GetWind()
		return atmosphere.wind
	end

	function atmosphere.SetTemperature(celsius)
		atmosphere.temperature = celsius
	end

	function atmosphere.GetTemperature()
		return atmosphere.temperature
	end

	function atmosphere.GetWindStrength()
		return atmosphere.wind:GetLength() / REFERENCE_WIND_SPEED
	end
end

do
	local scale = 1
	local time, prev_time = 0, 0
	local detail_time, prev_detail_time = 0, 0
	local last_elapsed, last_frame = 0, -1

	function atmosphere.SetWindTimeScale(value)
		scale = value
	end

	function atmosphere.GetWindTimeScale()
		return scale
	end

	local function advance()
		local frame = system.GetFrameNumber()

		if frame == last_frame then return end

		local elapsed = system.GetElapsedTime()
		local dt = (elapsed - last_elapsed) * scale
		prev_time, prev_detail_time = time, detail_time
		time = time + dt
		detail_time = detail_time + dt * math.sqrt(math.max(atmosphere.wind:GetLength(), 4) / 4)
		last_elapsed, last_frame = elapsed, frame
	end

	function atmosphere.GetWindTime()
		advance()
		return time
	end

	function atmosphere.GetWindDetailTime()
		advance()
		return detail_time
	end

	function atmosphere.GetPreviousWindDetailTime()
		advance()
		return prev_detail_time
	end

	function atmosphere.GetPreviousWindTime()
		advance()
		return prev_time
	end
end

do
	local OVERCAST_TRANSMITTANCE = 0.3
	local CLEAR_SKY_IRRADIANCE_RATIO = 1.15

	function atmosphere.GetOvercastLuminance(sun_dir, moon_dir, moon_illuminance)
		local clear_illuminance = atmosphere.GetSunIlluminance() * atmosphere.GetTransmittance(sun_dir):GetLuminance() * math.max(sun_dir.y, 0)

		if moon_dir then
			clear_illuminance = clear_illuminance + moon_illuminance * atmosphere.GetTransmittance(moon_dir):GetLuminance() * math.max(moon_dir.y, 0)
		end

		return clear_illuminance * CLEAR_SKY_IRRADIANCE_RATIO * OVERCAST_TRANSMITTANCE * 9 / (
				7 * math.pi
			)
	end
end

function atmosphere.SetSky(sky)
	atmosphere.sky = sky
end

function atmosphere.GetSky()
	return atmosphere.sky
end

-- a plain color that is seen in place of the sky by the camera alone, as bright on the screen whatever the exposure is. The sky lights
-- everything as before. nil for the sky
function atmosphere.SetBackground(color)
	atmosphere.background = color
end

function atmosphere.GetBackground()
	return atmosphere.background
end

function atmosphere.SetCloudSky(texture, mean_transmittance)
	atmosphere.cloud_sky_texture = texture
	atmosphere.cloud_transmittance = mean_transmittance
end

function atmosphere.SetEnabled(enabled)
	atmosphere.enabled = enabled
end

function atmosphere.IsEnabled()
	return atmosphere.enabled and atmosphere.environment_map_path == nil
end

do
	local sampler = {
		min_filter = "linear",
		mag_filter = "linear",
		wrap_s = "repeat",
		wrap_t = "clamp_to_edge",
	}

	local function bump_environment_map_version()
		atmosphere.environment_map_version = atmosphere.environment_map_version + 1
	end

	function atmosphere.SetEnvironmentMap(path)
		if path == "" then path = nil end

		atmosphere.environment_map_path = path
		atmosphere.environment_map_texture = path and
			Texture.New{
				path = path,
				sampler = sampler,
				on_ready = bump_environment_map_version,
			} or
			nil
		bump_environment_map_version()
	end
end

function atmosphere.GetEnvironmentMap()
	return atmosphere.environment_map_path
end

function atmosphere.SetEnvironmentMapIntensity(intensity)
	atmosphere.environment_map_intensity = intensity
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.GetEnvironmentMapIntensity()
	return atmosphere.environment_map_intensity
end

do
	local sampler = {
		min_filter = "linear",
		mag_filter = "linear",
		mipmap_mode = "linear",
		wrap_s = "clamp_to_edge",
		wrap_t = "clamp_to_edge",
		wrap_r = "clamp_to_edge",
	}

	local function bump_environment_map_version()
		atmosphere.environment_map_version = atmosphere.environment_map_version + 1
	end

	function atmosphere.SetSkybox(path)
		if path == "" then path = nil end

		atmosphere.skybox_path = path
		atmosphere.skybox_texture = path and
			Texture.New{
				path = path,
				sampler = sampler,
				on_ready = bump_environment_map_version,
			} or
			nil
		bump_environment_map_version()
	end

	-- a cube texture made at runtime instead of loaded from a path
	function atmosphere.SetSkyboxTexture(texture)
		atmosphere.skybox_path = nil
		atmosphere.skybox_texture = texture
		bump_environment_map_version()
	end
end

function atmosphere.GetSkybox()
	return atmosphere.skybox_path
end

function atmosphere.SetSkyboxIntensity(intensity)
	atmosphere.skybox_intensity = intensity
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.GetSkyboxIntensity()
	return atmosphere.skybox_intensity
end

function atmosphere.SetSkyboxBlend(blend)
	atmosphere.skybox_blend = blend
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.GetSkyboxBlend()
	return atmosphere.skybox_blend
end

function atmosphere.SetSkyboxMatch(match)
	atmosphere.skybox_match = match
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.GetSkyboxMatch()
	return atmosphere.skybox_match
end

function atmosphere.SetSkyboxTint(tint)
	atmosphere.skybox_tint = tint
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.GetSkyboxTint()
	return atmosphere.skybox_tint
end

function atmosphere.SetSkyboxMatchLod(lod)
	atmosphere.skybox_match_lod = lod
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.GetSkyboxMatchLod()
	return atmosphere.skybox_match_lod
end

function atmosphere.SetSkyboxYaw(yaw)
	atmosphere.skybox_yaw = yaw
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.SetSkyboxFeel(strength)
	atmosphere.skybox_feel = strength
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.GetSkyboxFeel()
	return atmosphere.skybox_feel
end

-- how wide the skybox is blurred before its colour is taken, in radians
function atmosphere.SetSkyboxFeelAngle(angle)
	atmosphere.skybox_feel_angle = angle
	atmosphere.environment_map_version = atmosphere.environment_map_version + 1
end

function atmosphere.GetSkyboxFeelAngle()
	return atmosphere.skybox_feel_angle
end

function atmosphere.GetSkyboxYaw()
	return atmosphere.skybox_yaw
end

function atmosphere.GetEnvironmentMapVersion()
	return atmosphere.environment_map_version
end

function atmosphere.SetSunIlluminance(illuminance)
	illuminance = illuminance or DEFAULT_SUN_ILLUMINANCE

	if atmosphere.sun_illuminance == illuminance then return end

	atmosphere.sun_illuminance = illuminance
	destroy_all_sky_view_textures()
end

function atmosphere.GetGroundFogSunTransmittance(sun_up, height_m)
	local altitude = math.max(SEA_LEVEL_HEIGHT + height_m * CAMERA_METERS_TO_KM, 0)
	local start = get_ground_fog_start_altitude()
	local top = get_ground_fog_top_altitude()

	if altitude >= top then return 1 end

	local scale_height = atmosphere.ground_fog_scale_height
	local below_start = math.max(start - altitude, 0)
	local above_start = math.max(altitude - start, 0)
	local depth = atmosphere.GetGroundFogExtinction() * (
			below_start + scale_height * (
				math.exp(-above_start / scale_height) - math.exp(-(top - start) / scale_height)
			)
		) + atmosphere.precipitation_extinction * (
			top - altitude
		)
	return math.exp(-depth / math.max(sun_up, 0.05))
end

function atmosphere.GetSunIlluminance()
	return atmosphere.sun_illuminance or DEFAULT_SUN_ILLUMINANCE
end

-- a new view is made while a frame is recorded (the camera moved): waiting for it would wait for the whole queue, so it
-- is recorded on its own and submitted ahead of the frame, which runs it first
local function create_sky_view_texture(x, y, z, elevation)
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local tex = create_lut_texture(SKY_VIEW_LUT_WIDTH, SKY_VIEW_LUT_HEIGHT, cmd)
	local length = math.sqrt(x * x + y * y + z * z)
	local ux, uy, uz = x / length, y / length, z / length
	local hx, hy, hz = uy, -ux, 0
	local hl = math.sqrt(hx * hx + hy * hy)
	hx, hy = hx / hl, hy / hl
	local cos_e, sin_e = math.cos(elevation), math.sin(elevation)
	local transmittance = atmosphere.GetTransmittanceTexture()
	local scattering_table = atmosphere.GetScatteringTexture()
	tex:Shade(
		sky_view_glsl,
		{
			cmd = cmd,
			textures = {transmittance, scattering_table},
			custom_declarations = SKY_VIEW_DECLARATIONS,
			push_constants = {
				size = ffi.sizeof(SkyViewConstants),
				get_data = function(pipeline)
					return SkyViewConstants(
						{x, y, z},
						atmosphere.sun_illuminance or DEFAULT_SUN_ILLUMINANCE,
						{hx * cos_e + ux * sin_e, hy * cos_e + uy * sin_e, hz * cos_e + uz * sin_e},
						aerosol_extinction,
						aerosol_shape,
						pipeline:GetTextureIndex(transmittance),
						pipeline:GetTextureIndex(scattering_table)
					)
				end,
			},
		}
	)
	cmd:End()
	render.SubmitDetached(cmd)
	return tex
end

-- shades sky radiance (rgb) and view transmittance (a) into target with the current aerosol, for a camera at sea level;
-- rays_glsl defines vec3 get_sky_ray(vec2 uv, out vec3 sun_dir), the view ray and the sun for each pixel, both with +y up;
-- direction is passed through as sky_view.sun_direction for it to read
function atmosphere.ShadeSkyRadiance(target, rays_glsl, direction)
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local origin = get_shader_camera_position(Vec3(0, 0, 0))
	local transmittance = atmosphere.GetTransmittanceTexture()
	local scattering_table = atmosphere.GetScatteringTexture()
	target:Shade(
		build_atmosphere_shader_prelude(
			rays_glsl .. [[
			float4 shade(float2 uv, float3 _cube_dir) {
				float3 ray_origin = sky_view.camera_position;
				float3 sun_dir;
				float3 ray_dir = get_sky_ray(uv, sun_dir);
				float t_near;
				float t_far;
				bool hits_ground;

				if (!get_atmosphere_segment(ray_origin, ray_dir, t_near, t_far, hits_ground)) return float4(0.0, 0.0, 0.0, 1.0);

				float3 view_transmittance;
				float3 scattered_light = integrate_scattering(ray_origin, ray_dir, t_near, t_far, sun_dir, ]] .. SKY_VIEW_STEPS .. [[, float2(1.0), 1.0, view_transmittance);
				return float4(scattered_light, dot(view_transmittance, float3(1.0 / 3.0)));
			}
		]],
			"#define ATMOSPHERE_LOG_MARCH 1\n#define ATMOSPHERE_SUN_ILLUMINANCE sky_view.sun_illuminance\n" .. "#define ATMOSPHERE_TRANSMITTANCE_TEXTURE_INDEX sky_view.transmittance_index\n" .. "#define ATMOSPHERE_SCATTERING_TEXTURE_INDEX sky_view.scattering_index\n" .. "#define ATMOSPHERE_AEROSOL_EXTINCTION sky_view.aerosol_extinction\n" .. "#define ATMOSPHERE_AEROSOL_SHAPE sky_view.aerosol_shape\n"
		),
		{
			cmd = cmd,
			textures = {transmittance, scattering_table},
			custom_declarations = SKY_VIEW_DECLARATIONS,
			push_constants = {
				size = ffi.sizeof(SkyViewConstants),
				get_data = function(pipeline)
					return SkyViewConstants(
						{origin.x, origin.y, origin.z},
						atmosphere.sun_illuminance or DEFAULT_SUN_ILLUMINANCE,
						{direction.x, direction.y, direction.z},
						aerosol_extinction,
						aerosol_shape,
						pipeline:GetTextureIndex(transmittance),
						pipeline:GetTextureIndex(scattering_table)
					)
				end,
			},
		}
	)
	cmd:End()
	render.SubmitDetached(cmd)
end

function atmosphere.GetTransmittanceTexture()
	if
		not atmosphere.transmittance_texture or
		not atmosphere.transmittance_texture:IsValid()
	then
		destroy_transmittance_texture()
		atmosphere.transmittance_texture = create_transmittance_texture()
	end

	return atmosphere.transmittance_texture
end

function atmosphere.GetScatteringTexture()
	if not atmosphere.scattering_texture or not atmosphere.scattering_texture:IsValid() then
		destroy_scattering_texture()
		atmosphere.scattering_texture, atmosphere.scattering_source_texture, atmosphere.scattering_ambient_texture = scattering.Create(
			build_atmosphere_shader_prelude,
			atmosphere.GetTransmittanceTexture(),
			aerosol_extinction,
			aerosol_shape
		)
	end

	return atmosphere.scattering_texture
end

function atmosphere.GetScatteringSourceTexture()
	atmosphere.GetScatteringTexture()
	return atmosphere.scattering_source_texture
end

function atmosphere.GetScatteringAmbientTexture()
	atmosphere.GetScatteringTexture()
	return atmosphere.scattering_ambient_texture
end

function atmosphere.GetSkyViewTexture(cam_pos, sun_dir)
	local key, x, y, z, elevation = get_sky_view_texture_key(cam_pos, sun_dir)
	local tex = atmosphere.sky_view_textures[key]

	if tex and tex:IsValid() then
		touch_sky_view_texture_key(key)
		return tex
	end

	destroy_sky_view_texture(key)
	tex = create_sky_view_texture(x, y, z, elevation)
	atmosphere.sky_view_textures[key] = tex
	touch_sky_view_texture_key(key)

	while #atmosphere.sky_view_texture_order > SKY_VIEW_TEXTURE_CACHE_LIMIT do
		local oldest = table.remove(atmosphere.sky_view_texture_order, 1)

		if oldest ~= key then destroy_sky_view_texture(oldest) end
	end

	return tex
end

function atmosphere.GetBlockLayout()
	return {
		{"atmosphere_transmittance_texture_index", "int"},
		{"atmosphere_scattering_texture_index", "int"},
		{"atmosphere_scattering_source_texture_index", "int"},
		{"atmosphere_scattering_ambient_texture_index", "int"},
		{"atmosphere_sky_view_texture_index", "int"},
		{"atmosphere_stars_texture_index", "int"},
		{"atmosphere_environment_texture_index", "int"},
		{"atmosphere_environment_intensity", "float"},
		{"atmosphere_skybox_texture_index", "int"},
		{"atmosphere_skybox_intensity", "float"},
		{"atmosphere_skybox_blend", "float"},
		{"atmosphere_skybox_match", "float"},
		{"atmosphere_skybox_tint", "float"},
		{"atmosphere_skybox_match_lod", "float"},
		{"atmosphere_skybox_yaw", "vec2"},
		{"atmosphere_skybox_feel", "float"},
		{"atmosphere_skybox_feel_lod", "float"},
		{"atmosphere_ground_fog_extinction", "float"},
		{"atmosphere_ground_fog_scale_height", "float"},
		{"atmosphere_ground_fog_start_height", "float"},
		{"atmosphere_ground_fog_top_height", "float"},
		{"atmosphere_precipitation_extinction", "float"},
		{"atmosphere_precipitation_top_height", "float"},
		{"atmosphere_rain_map_texture_index", "int"},
		{"atmosphere_rain_phase_texture_index", "int"},
		{"atmosphere_rain_map_rect", "vec4"},
		{"atmosphere_wind", "vec3"},
		{"atmosphere_wind_time", "float"},
		{"atmosphere_camera_point", "vec3"},
		{"atmosphere_rain_rate", "float"},
		{"atmosphere_ground_map_texture_index", "int"},
		{"atmosphere_ground_map_matrix", "mat4"},
		{"atmosphere_aerosol_extinction", "float"},
		{"atmosphere_fog_ray_strength", "float"},
		{"atmosphere_fog_color", "vec4"},
		{"atmosphere_cloud_sky_texture_index", "int"},
		{"atmosphere_cloud_transmittance", "float"},
		{"atmosphere_aerosol_angstrom", "float"},
		{"atmosphere_aerosol_albedo", "float"},
		{"atmosphere_sun_direction", "vec3"},
		{"atmosphere_sun_disc_illuminance", "float"},
		{"atmosphere_moon_direction", "vec3"},
		{"atmosphere_moon_sky_scale", "float"},
		{"atmosphere_moon_sky_view_texture_index", "int"},
		{"atmosphere_moon_angular_radius", "float"},
		{"atmosphere_aerosol_g", "float"},
		{"atmosphere_aerosol_scale_height", "float"},
		{"atmosphere_celestial_x", "vec3"},
		{"atmosphere_celestial_y", "vec3"},
		{"atmosphere_celestial_z", "vec3"},
		{"atmosphere_aurora_texture_index", "int"},
		{"atmosphere_star_scale", "float"},
		{"atmosphere_enabled", "int"},
	}
end

do
	local function write_vec3(field, v)
		field[0] = v.x
		field[1] = v.y
		field[2] = v.z
	end

	function atmosphere.WriteBlock(pipeline, block, cam_pos, sun_dir)
		local sky = atmosphere.sky
		local sky_sun_dir = sky and sky.sun_direction or sun_dir
		local environment_map = atmosphere.environment_map_texture
		block.atmosphere_enabled = atmosphere.IsEnabled() and 1 or 0
		block.atmosphere_environment_texture_index = environment_map and
			environment_map:IsReady() and
			pipeline:GetTextureIndex(environment_map) or
			-1
		block.atmosphere_environment_intensity = atmosphere.environment_map_intensity
		local skybox = atmosphere.skybox_texture
		block.atmosphere_skybox_texture_index = skybox and
			skybox:IsReady() and
			pipeline:GetCubeMapTextureIndex(skybox) or
			-1
		block.atmosphere_skybox_intensity = atmosphere.skybox_intensity
		block.atmosphere_skybox_blend = atmosphere.skybox_blend
		block.atmosphere_skybox_match = atmosphere.skybox_match
		block.atmosphere_skybox_tint = atmosphere.skybox_tint
		block.atmosphere_skybox_match_lod = atmosphere.skybox_match_lod
		block.atmosphere_skybox_yaw[0] = math.cos(atmosphere.skybox_yaw)
		block.atmosphere_skybox_yaw[1] = math.sin(atmosphere.skybox_yaw)
		block.atmosphere_skybox_feel = atmosphere.skybox_feel
		block.atmosphere_skybox_feel_lod = skybox and
			math.max(
				math.log(skybox:GetWidth() * atmosphere.skybox_feel_angle / (math.pi / 2)) / math.log(2),
				0
			) or
			0
		block.atmosphere_transmittance_texture_index = pipeline:GetTextureIndex(atmosphere.GetTransmittanceTexture())
		block.atmosphere_scattering_texture_index = pipeline:GetTextureIndex(atmosphere.GetScatteringTexture())
		block.atmosphere_scattering_source_texture_index = pipeline:GetTextureIndex(atmosphere.GetScatteringSourceTexture())
		block.atmosphere_scattering_ambient_texture_index = pipeline:GetTextureIndex(atmosphere.GetScatteringAmbientTexture())
		block.atmosphere_sky_view_texture_index = pipeline:GetTextureIndex(atmosphere.GetSkyViewTexture(cam_pos, sky_sun_dir))
		block.atmosphere_stars_texture_index = pipeline:GetTextureIndex(atmosphere.GetStarsTexture())
		block.atmosphere_ground_fog_extinction = environment_map and 0 or atmosphere.GetGroundFogExtinction()
		block.atmosphere_ground_fog_scale_height = atmosphere.ground_fog_scale_height
		block.atmosphere_ground_fog_start_height = get_ground_fog_start_altitude()
		block.atmosphere_ground_fog_top_height = get_ground_fog_top_altitude()
		block.atmosphere_precipitation_extinction = environment_map and 0 or atmosphere.precipitation_extinction
		local rain_map = atmosphere.rain_map
		block.atmosphere_precipitation_top_height = atmosphere.GetPrecipitationTopAltitude()
		block.atmosphere_rain_map_texture_index = rain_map and pipeline:GetTextureIndex(rain_map.texture) or -1
		block.atmosphere_rain_phase_texture_index = atmosphere.precipitation_extinction > 0 and
			pipeline:GetTextureIndex(rain_phase.GetTexture(SPECTRUM.wavelengths, SPECTRUM.weights)) or
			-1
		local rect = block.atmosphere_rain_map_rect
		rect[0] = rain_map and rain_map.min_x or 0
		rect[1] = rain_map and rain_map.min_z or 0
		rect[2] = rain_map and rain_map.inv_size or 0
		rect[3] = rain_map and rain_map.mean or 1
		write_vec3(block.atmosphere_wind, atmosphere.wind)
		block.atmosphere_wind_time = atmosphere.GetWindTime()
		block.atmosphere_star_scale = atmosphere.star_scale
		block.atmosphere_aurora_texture_index = atmosphere.aurora and
			atmosphere.aurora_texture and
			pipeline:GetTextureIndex(atmosphere.aurora_texture) or
			-1
		write_vec3(block.atmosphere_camera_point, get_shader_camera_position(cam_pos))
		block.atmosphere_rain_rate = environment_map and 0 or atmosphere.rain_rate
		local ground = atmosphere.ground_map

		if ground and ground:IsEnabled() and ground:IsCascadeSampleable(1) then
			block.atmosphere_ground_map_texture_index = pipeline:GetTextureIndex(ground:GetDepthTexture(1))
			ground:GetLightSpaceMatrix(1):CopyToFloatPointer(block.atmosphere_ground_map_matrix)
		else
			block.atmosphere_ground_map_texture_index = -1
		end

		block.atmosphere_aerosol_extinction = aerosol_extinction
		block.atmosphere_aerosol_angstrom = aerosol_shape[1]
		block.atmosphere_aerosol_albedo = aerosol_shape[2]
		block.atmosphere_aerosol_g = aerosol_shape[3]
		block.atmosphere_aerosol_scale_height = aerosol_shape[4]
		block.atmosphere_fog_ray_strength = fog_ray_strength:Get()
		local fog_color = atmosphere.fog_color
		block.atmosphere_fog_color[0] = fog_color and fog_color.x or 0
		block.atmosphere_fog_color[1] = fog_color and fog_color.y or 0
		block.atmosphere_fog_color[2] = fog_color and fog_color.z or 0
		block.atmosphere_fog_color[3] = fog_color and 1 or 0
		block.atmosphere_cloud_sky_texture_index = atmosphere.cloud_sky_texture and
			pipeline:GetTextureIndex(atmosphere.cloud_sky_texture) or
			-1
		block.atmosphere_cloud_transmittance = atmosphere.cloud_transmittance
		write_vec3(block.atmosphere_sun_direction, sky_sun_dir)
		block.atmosphere_sun_disc_illuminance = atmosphere.GetSunIlluminance()

		if sky then
			write_vec3(block.atmosphere_moon_direction, sky.moon_direction)
			block.atmosphere_moon_sky_scale = sky.moon_illuminance / atmosphere.GetSunIlluminance()
			block.atmosphere_moon_sky_view_texture_index = pipeline:GetTextureIndex(atmosphere.GetSkyViewTexture(cam_pos, sky.moon_direction))
			block.atmosphere_moon_angular_radius = sky.moon_angular_radius
			write_vec3(block.atmosphere_celestial_x, sky.celestial_x)
			write_vec3(block.atmosphere_celestial_y, sky.celestial_y)
			write_vec3(block.atmosphere_celestial_z, sky.celestial_z)
		else
			write_vec3(block.atmosphere_moon_direction, Vec3(0, -1, 0))
			block.atmosphere_moon_sky_scale = 0
			block.atmosphere_moon_sky_view_texture_index = -1
			block.atmosphere_moon_angular_radius = 0
			write_vec3(block.atmosphere_celestial_x, Vec3(1, 0, 0))
			write_vec3(block.atmosphere_celestial_y, Vec3(0, 1, 0))
			write_vec3(block.atmosphere_celestial_z, Vec3(0, 0, 1))
		end
	end

	local sun_down = Vec3(0, -1, 0)
	local axis_x = Vec3(1, 0, 0)
	local axis_y = Vec3(0, 1, 0)
	local axis_z = Vec3(0, 0, 1)

	function atmosphere.WriteDisabledBlock(pipeline, block, environment_map, intensity)
		block.atmosphere_enabled = 0
		block.atmosphere_environment_texture_index = environment_map and
			environment_map:IsReady() and
			pipeline:GetTextureIndex(environment_map) or
			-1
		block.atmosphere_environment_intensity = intensity
		block.atmosphere_skybox_texture_index = -1
		block.atmosphere_skybox_intensity = 0
		block.atmosphere_skybox_blend = 0
		block.atmosphere_skybox_match = 0
		block.atmosphere_skybox_tint = 0
		block.atmosphere_skybox_match_lod = 0
		block.atmosphere_skybox_yaw[0] = 1
		block.atmosphere_skybox_yaw[1] = 0
		block.atmosphere_skybox_feel = 0
		block.atmosphere_skybox_feel_lod = 0
		block.atmosphere_transmittance_texture_index = -1
		block.atmosphere_scattering_texture_index = -1
		block.atmosphere_scattering_source_texture_index = -1
		block.atmosphere_scattering_ambient_texture_index = -1
		block.atmosphere_sky_view_texture_index = -1
		block.atmosphere_stars_texture_index = -1
		block.atmosphere_ground_fog_extinction = 0
		block.atmosphere_ground_fog_scale_height = atmosphere.ground_fog_scale_height
		block.atmosphere_ground_fog_start_height = get_ground_fog_start_altitude()
		block.atmosphere_ground_fog_top_height = get_ground_fog_top_altitude()
		block.atmosphere_precipitation_extinction = 0
		block.atmosphere_precipitation_top_height = get_ground_fog_top_altitude()
		block.atmosphere_rain_map_texture_index = -1
		block.atmosphere_rain_phase_texture_index = -1
		block.atmosphere_rain_map_rect[0] = 0
		block.atmosphere_rain_map_rect[1] = 0
		block.atmosphere_rain_map_rect[2] = 0
		block.atmosphere_rain_map_rect[3] = 1
		block.atmosphere_wind[0], block.atmosphere_wind[1], block.atmosphere_wind[2] = 0, 0, 0
		block.atmosphere_wind_time = 0
		block.atmosphere_aurora_texture_index = -1
		block.atmosphere_star_scale = 0
		block.atmosphere_camera_point[0], block.atmosphere_camera_point[1], block.atmosphere_camera_point[2] = 0, PLANET_RADIUS, 0
		block.atmosphere_rain_rate = 0
		block.atmosphere_ground_map_texture_index = -1
		block.atmosphere_aerosol_extinction = 0
		block.atmosphere_aerosol_angstrom = aerosol_shape[1]
		block.atmosphere_aerosol_albedo = aerosol_shape[2]
		block.atmosphere_aerosol_g = aerosol_shape[3]
		block.atmosphere_aerosol_scale_height = aerosol_shape[4]
		block.atmosphere_fog_ray_strength = 0
		block.atmosphere_fog_color[0] = 0
		block.atmosphere_fog_color[1] = 0
		block.atmosphere_fog_color[2] = 0
		block.atmosphere_fog_color[3] = 0
		block.atmosphere_cloud_sky_texture_index = -1
		block.atmosphere_cloud_transmittance = 1
		write_vec3(block.atmosphere_sun_direction, sun_down)
		block.atmosphere_sun_disc_illuminance = 0
		write_vec3(block.atmosphere_moon_direction, sun_down)
		block.atmosphere_moon_sky_scale = 0
		block.atmosphere_moon_sky_view_texture_index = -1
		block.atmosphere_moon_angular_radius = 0
		write_vec3(block.atmosphere_celestial_x, axis_x)
		write_vec3(block.atmosphere_celestial_y, axis_y)
		write_vec3(block.atmosphere_celestial_z, axis_z)
	end
end

function atmosphere.GetGLSLDefines(uniform_name, sun_illuminance_expr)
	return "#define ATMOSPHERE_SUN_ILLUMINANCE " .. sun_illuminance_expr .. "\n" .. "#define ATMOSPHERE_TRANSMITTANCE_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_transmittance_texture_index\n" .. "#define ATMOSPHERE_SCATTERING_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_scattering_texture_index\n" .. "#define ATMOSPHERE_SCATTERING_SOURCE_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_scattering_source_texture_index\n" .. "#define ATMOSPHERE_SCATTERING_AMBIENT_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_scattering_ambient_texture_index\n" .. "#define ATMOSPHERE_SKY_VIEW_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_sky_view_texture_index\n" .. "#define ATMOSPHERE_STARS_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_stars_texture_index\n" .. "#define ATMOSPHERE_ENVIRONMENT_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_environment_texture_index\n" .. "#define ATMOSPHERE_ENVIRONMENT_INTENSITY " .. uniform_name .. ".atmosphere_environment_intensity\n" .. "#define ATMOSPHERE_SKYBOX_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_skybox_texture_index\n" .. "#define ATMOSPHERE_SKYBOX_INTENSITY " .. uniform_name .. ".atmosphere_skybox_intensity\n" .. "#define ATMOSPHERE_SKYBOX_BLEND " .. uniform_name .. ".atmosphere_skybox_blend\n" .. "#define ATMOSPHERE_SKYBOX_MATCH " .. uniform_name .. ".atmosphere_skybox_match\n" .. "#define ATMOSPHERE_SKYBOX_TINT " .. uniform_name .. ".atmosphere_skybox_tint\n" .. "#define ATMOSPHERE_SKYBOX_MATCH_LOD " .. uniform_name .. ".atmosphere_skybox_match_lod\n" .. "#define ATMOSPHERE_SKYBOX_YAW " .. uniform_name .. ".atmosphere_skybox_yaw\n" .. "#define ATMOSPHERE_SKYBOX_FEEL " .. uniform_name .. ".atmosphere_skybox_feel\n" .. "#define ATMOSPHERE_SKYBOX_FEEL_LOD " .. uniform_name .. ".atmosphere_skybox_feel_lod\n" .. "#define ATMOSPHERE_GROUND_FOG_EXTINCTION " .. uniform_name .. ".atmosphere_ground_fog_extinction\n" .. "#define GROUND_FOG_SCALE_HEIGHT " .. uniform_name .. ".atmosphere_ground_fog_scale_height\n" .. "#define GROUND_FOG_START_HEIGHT " .. uniform_name .. ".atmosphere_ground_fog_start_height\n" .. "#define GROUND_FOG_TOP_HEIGHT " .. uniform_name .. ".atmosphere_ground_fog_top_height\n" .. "#define ATMOSPHERE_PRECIPITATION_EXTINCTION " .. uniform_name .. ".atmosphere_precipitation_extinction\n" .. "#define ATMOSPHERE_PRECIPITATION_TOP_HEIGHT " .. uniform_name .. ".atmosphere_precipitation_top_height\n" .. "#define ATMOSPHERE_RAIN_MAP_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_rain_map_texture_index\n" .. "#define ATMOSPHERE_RAIN_PHASE_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_rain_phase_texture_index\n" .. "#define ATMOSPHERE_RAIN_MAP_RECT " .. uniform_name .. ".atmosphere_rain_map_rect\n" .. "#define ATMOSPHERE_WIND " .. uniform_name .. ".atmosphere_wind\n" .. "#define ATMOSPHERE_WIND_TIME " .. uniform_name .. ".atmosphere_wind_time\n" .. "#define ATMOSPHERE_CAMERA_POINT " .. uniform_name .. ".atmosphere_camera_point\n" .. "#define ATMOSPHERE_RAIN_RATE " .. uniform_name .. ".atmosphere_rain_rate\n" .. "#define ATMOSPHERE_GROUND_MAP_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_ground_map_texture_index\n" .. "#define ATMOSPHERE_GROUND_MAP_MATRIX " .. uniform_name .. ".atmosphere_ground_map_matrix\n" .. "#define ATMOSPHERE_AEROSOL_EXTINCTION " .. uniform_name .. ".atmosphere_aerosol_extinction\n" .. "#define ATMOSPHERE_AEROSOL_SHAPE float4(" .. uniform_name .. ".atmosphere_aerosol_angstrom, " .. uniform_name .. ".atmosphere_aerosol_albedo, " .. uniform_name .. ".atmosphere_aerosol_g, " .. uniform_name .. ".atmosphere_aerosol_scale_height)\n" .. "#define ATMOSPHERE_FOG_RAY_STRENGTH " .. uniform_name .. ".atmosphere_fog_ray_strength\n" .. "#define ATMOSPHERE_FOG_COLOR " .. uniform_name .. ".atmosphere_fog_color\n" .. "#define ATMOSPHERE_CLOUD_SKY_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_cloud_sky_texture_index\n" .. "#define ATMOSPHERE_CLOUD_TRANSMITTANCE " .. uniform_name .. ".atmosphere_cloud_transmittance\n" .. "#define ATMOSPHERE_SKY_SUN_DIRECTION " .. uniform_name .. ".atmosphere_sun_direction\n" .. "#define ATMOSPHERE_SUN_DISC_ILLUMINANCE " .. uniform_name .. ".atmosphere_sun_disc_illuminance\n" .. "#define ATMOSPHERE_MOON_DIRECTION " .. uniform_name .. ".atmosphere_moon_direction\n" .. "#define ATMOSPHERE_MOON_SKY_SCALE " .. uniform_name .. ".atmosphere_moon_sky_scale\n" .. "#define ATMOSPHERE_MOON_SKY_VIEW_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_moon_sky_view_texture_index\n" .. "#define ATMOSPHERE_MOON_ANGULAR_RADIUS " .. uniform_name .. ".atmosphere_moon_angular_radius\n" .. "#define ATMOSPHERE_CELESTIAL_X " .. uniform_name .. ".atmosphere_celestial_x\n" .. "#define ATMOSPHERE_CELESTIAL_Y " .. uniform_name .. ".atmosphere_celestial_y\n" .. "#define ATMOSPHERE_CELESTIAL_Z " .. uniform_name .. ".atmosphere_celestial_z\n" .. "#define ATMOSPHERE_AURORA_TEXTURE_INDEX " .. uniform_name .. ".atmosphere_aurora_texture_index\n" .. "#define ATMOSPHERE_STAR_SCALE " .. uniform_name .. ".atmosphere_star_scale\n" .. "#define ATMOSPHERE_ENABLED " .. uniform_name .. ".atmosphere_enabled\n"
end

local celestial_discs_glsl = [[
	float3 get_celestial_discs(float3 dir, float3 dir_dx, float3 dir_dy, float3 cam_pos) {
		float pixel_angle = max(length(dir_dx), length(dir_dy));

		if (
			length(dir - ATMOSPHERE_SKY_SUN_DIRECTION) > SUN_ANGULAR_RADIUS + pixel_angle &&
			length(dir - ATMOSPHERE_MOON_DIRECTION) > ATMOSPHERE_MOON_ANGULAR_RADIUS + pixel_angle
		) return float3(0.0);

		float3 sum = float3(0.0);

		for (int y = 0; y < 4; y++) {
			for (int x = 0; x < 4; x++) {
				float3 sample_dir = normalize(dir + dir_dx * ((float(x) + 0.5) / 4.0 - 0.5) + dir_dy * ((float(y) + 0.5) / 4.0 - 0.5));
				sum += get_sun_disc(sample_dir, cam_pos, pixel_angle / 4.0) + get_moon_disc(sample_dir, cam_pos, pixel_angle / 4.0);
			}
		}

		return sum / 16.0;
	}
]]

function atmosphere.GetGLSLCode()
	return atmosphere_glsl .. import("goluwa/render3d/sky/atmospheres/night_sky.lua") .. celestial_discs_glsl
end

function atmosphere.GetAerialPerspectiveGLSLCode()
	return atmosphere_glsl
end

function atmosphere.GetGLSLMainCode(dir_var, sun_dir_var, cam_pos_var, options)
	options = options or {}
	local disc_code = ""

	if options.include_sun_disc ~= false then
		disc_code = "atmosphere_color += get_celestial_discs(atmos_dir, " .. options.dir_dx .. ", " .. options.dir_dy .. ", atmos_cam_pos) * sky_object_weight;"
	end

	return [[
		{
			float3 atmos_dir = normalize(]] .. dir_var .. [[);
			float3 atmos_sun_dir = normalize(]] .. sun_dir_var .. [[);
			float3 atmos_cam_pos = ]] .. cam_pos_var .. [[;
			float3 skybox_feel = get_skybox_feel(atmos_dir, atmos_cam_pos);

			if (ATMOSPHERE_ENVIRONMENT_TEXTURE_INDEX != -1) {
				float2 environment_uv = float2(atan2(atmos_dir.z, atmos_dir.x) / (2.0 * PI) + 0.5, 0.5 - asin(clamp(atmos_dir.y, -1.0, 1.0)) / PI);
				sky_color_output = TEXTURE(ATMOSPHERE_ENVIRONMENT_TEXTURE_INDEX).SampleLevel(environment_uv, 0.0).rgb * ATMOSPHERE_ENVIRONMENT_INTENSITY;
			} else if (ATMOSPHERE_ENABLED == 0) {
				sky_color_output = float3(0.0);
			} else {
				float4 atmosphere_sample = sample_sky_view_lut(atmos_dir, atmos_cam_pos);
				bool atmosphere_air = ]] .. (
			options.air or
			"true"
		) .. [[;
				float3 air = atmosphere_sample.rgb * skybox_feel;
				float3 atmosphere_color = atmosphere_air ? air : float3(0.0);
				float sky_object_weight = 1.0;

				if (ATMOSPHERE_SKYBOX_TEXTURE_INDEX != -1) {
					sky_object_weight = 1.0 - ATMOSPHERE_SKYBOX_BLEND * (1.0 - ATMOSPHERE_SKYBOX_MATCH);
					float3 skybox_color = blend_skybox(air, atmos_dir);
					// without air the volumetric fog pass adds it over the sky, so leave only what is behind it
					atmosphere_color = atmosphere_air ? skybox_color : max(skybox_color - air, float3(0.0));
				}

				]] .. disc_code .. [[
				float3 space_color;

				if (ATMOSPHERE_STARS_TEXTURE_INDEX != -1) {
					float u = atan2(atmos_dir.z, atmos_dir.x) / (2.0 * PI) + 0.5;
					float v = asin(clamp(atmos_dir.y, -1.0, 1.0)) / PI + 0.5;
					space_color = sample_texture(TEXTURE(ATMOSPHERE_STARS_TEXTURE_INDEX), float2(u, -v)).rgb;
				} else {
					space_color = get_night_sky(atmos_dir);
				}

				sky_color_output = atmosphere_color + space_color * atmosphere_sample.a * sky_object_weight;
			}

			if (ATMOSPHERE_ENABLED != 0 && (]] .. (
			options.clouds or
			"true"
		) .. [[)) {
				sky_color_output = apply_sky_clouds(sky_color_output, atmos_dir, skybox_feel);
			}
		}
	]]
end

function atmosphere.FoldTransmittance(rayleigh_depth, aerosol_depth, ozone_depth)
	local transmitted = {0, 0, 0}

	for i = 1, #SPECTRUM.wavelengths do
		local t = math.exp(
			-(
				SPECTRUM.rayleigh[i] * rayleigh_depth + MIE_BETA_EXT.y * SPECTRUM.aerosol[i] * aerosol_depth + SPECTRUM.ozone[i] * ozone_depth
			)
		)

		for c = 1, 3 do
			transmitted[c] = transmitted[c] + SPECTRUM.weights[c][i] * t
		end
	end

	return Vec3(
		math.max(transmitted[1], 0),
		math.max(transmitted[2], 0),
		math.max(transmitted[3], 0)
	)
end

function atmosphere.GetTransmittance(sunDir, camPos)
	camPos = camPos or Vec3(0, 0, 0)
	local rayOrigin = Vec3(
		camPos.x * CAMERA_METERS_TO_KM,
		PLANET_RADIUS + SEA_LEVEL_HEIGHT + camPos.y * CAMERA_METERS_TO_KM,
		camPos.z * CAMERA_METERS_TO_KM
	)
	local tmin, tmax = math3d.RaySphereIntersect(rayOrigin, sunDir, ATMOSPHERE_RADIUS)

	if tmax <= 0 then return Vec3(0, 0, 0) end

	tmin = math.max(tmin, 0)
	local groundMin = math3d.RaySphereIntersect(rayOrigin, sunDir, PLANET_RADIUS)

	if groundMin > 0 then return Vec3(0, 0, 0) end

	local numSamples = 64
	local length = tmax - tmin
	local opticalDepthR = 0
	local opticalDepthM = 0
	local opticalDepthO = 0

	for i = 0, numSamples - 1 do
		local u0, u1 = i / numSamples, (i + 1) / numSamples
		local segmentLength = length * (u1 * u1 - u0 * u0)
		local u = (u0 + u1) / 2
		local samplePos = rayOrigin + sunDir * (tmin + length * u * u)
		local height = samplePos:GetLength() - PLANET_RADIUS
		opticalDepthR = opticalDepthR + rayleighDensity(height) * segmentLength
		opticalDepthM = opticalDepthM + mieDensity(height) * segmentLength
		opticalDepthO = opticalDepthO + ozoneDensity(height) * segmentLength
	end

	return atmosphere.FoldTransmittance(opticalDepthR, opticalDepthM, opticalDepthO)
end

if HOTRELOAD then
	destroy_transmittance_texture()
	destroy_scattering_texture()
	destroy_all_sky_view_textures()
end

return atmosphere
