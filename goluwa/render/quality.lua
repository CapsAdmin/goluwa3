local pvars = import("goluwa/cli/pvars.lua")
local android = import("goluwa/bindings/android.lua")
local quality = {}
-- a preset is the defaults it gives to other settings, whatever was changed by hand stays as it is. High is what
-- everything defaults to
quality.PRESETS = {
	low = {
		r_ray_tracing = false,
		r_visibility_buffer = false,
		r_rich_materials = false,
		r_cluster_lod_error = 12,
		r_cluster_stream_pool_megabytes = 384,
		r_max_texture_size = 1024,
		r_android_height = 720,
		-- upscaled over time, which looks better than more pixels without that for the same cost
		r_upscale_height = 360,
		r_upscale_output_height = 720,
		r_look_effects = "none",
		r_shadow_scale = 0.25,
		screen_space_shadows = false,
		light_occlusion = false,
		r_pass_ambient_occlusion = false,
		r_pass_volumetric_fog = false,
		r_pass_clouds = false,
		r_pass_aurora = false,
		r_pass_subsurface = false,
		r_pass_mirage = false,
		r_pass_mirage_shimmer = false,
		r_strands = false,
		r_tessellation = false,
		r_scatter_distance = 0.5,
		r_scatter_billboard_distance = 0.3,
		lod_scale = 0.5,
		rain_runoff = false,
		r_precipitation_max_particles = 131072,
		r_water_caustics = false,
		r_water_shafts = false,
		r_water_shaft_caustics = false,
		r_water_ripples = false,
		r_water_lights = false,
		r_water_reflection_trace = false,
		r_water_shore_foam = false,
		r_water_refraction = false,
		r_water_sun_shadows = false,
		r_water_trace_steps = 48,
	},
	medium = {
		r_ray_tracing = false,
		r_cluster_stream_pool_megabytes = 1536,
		r_max_texture_size = 2048,
		r_android_height = 720,
		r_upscale_height = 540,
		r_upscale_output_height = 810,
		r_look_effects = "cheap",
		r_shadow_scale = 0.5,
		screen_space_shadow_steps = 8,
		light_occlusion_soft = false,
		ambient_occlusion_samples = 16,
		-- with a grid this coarse the volume costs hardly more than fog by distance alone, and has shafts and clouds
		fog_froxel_tile = 24,
		fog_froxel_slices = 32,
		cloud_layer_steps = 50,
		r_pass_mirage = false,
		r_pass_mirage_shimmer = false,
		r_strands = false,
		r_scatter_billboard_distance = 0.5,
		lod_scale = 0.75,
		r_precipitation_max_particles = 524288,
		r_water_shafts = false,
		r_water_shaft_caustics = false,
		r_water_trace_steps = 96,
	},
	high = {},
}
-- read while the device, the gbuffer and the passes are made
quality.STARTUP_SETTINGS = {
	"r_ray_tracing",
	"r_visibility_buffer",
	"r_rich_materials",
	"r_cluster_stream_pool_megabytes",
	"fog_froxel_slices",
}
local DISCRETE_GPU = 2
local INTEGRATED_GPU = 1
local APPLE = 0x106B
-- cards sold as 16 GB have a little less
local HIGH_MEMORY = 15 * 1024 ^ 3
local auto_name = android.active and "low" or nil
local started

local function choose(physical_device)
	-- the tests are written for everything there is, and trace in software where the hardware can't
	if os.getenv("GOLUWA_RAY_QUERY_EMULATE") then return "high" end

	local properties = physical_device:GetProperties()

	if android.active then return "low" end

	if properties.deviceType == INTEGRATED_GPU and properties.vendorID == APPLE then
		return "medium"
	end

	if properties.deviceType ~= DISCRETE_GPU then return "low" end

	if
		physical_device:GetDeviceLocalMemory() >= HIGH_MEMORY and
		table.has_value(physical_device:GetAvailableDeviceExtensions(), "VK_KHR_ray_tracing_pipeline")
	then
		return "high"
	end

	return "medium"
end

local function get_startup_settings()
	local out = {}

	for i, key in ipairs(quality.STARTUP_SETTINGS) do
		out[i] = pvars.Get(key)
	end

	return out
end

pvars.StartGroup("Rendering", "Quality")
quality.preset = pvars.Setup2{
	key = "r_quality",
	default = "auto",
	enums = {"auto", "low", "medium", "high"},
	help = "what the other settings default to, those changed by hand stay as they are. high is everything, for the fastest cards with ray tracing. medium does without ray tracing, for an ordinary graphics card. low is for phones and graphics built into a processor: no lamp shadows, fog, clouds or ambient occlusion, plainer materials and a lower resolution. auto is low on those, high with ray tracing and 16 GB of video memory, and otherwise medium. Ray tracing, the materials and the visibility buffer are decided when the engine starts, so going to or from high takes a restart",
	callback = function(value, init)
		if init then return end

		quality.Apply()

		if quality.IsRestartNeeded() then
			logn(
				"r_quality ",
				value,
				": restart for all of it, ray tracing and materials are still as they were"
			)
		end
	end,
}
quality.ray_tracing = pvars.Setup2{
	key = "r_ray_tracing",
	default = true,
	help = "use ray tracing where the graphics card has it: global illumination, reflections and the shadows of lamps. off it is as if the card had none, which also saves the memory of the traced scene. read when the engine starts",
}
quality.android_height = pvars.Setup2{
	key = "r_android_height",
	default = 0,
	integer = true,
	min = 0,
	help = "the height in pixels of what is rendered on android, which the phone scales up to its screen. 0 is the screen's own. read when the app starts",
}
pvars.EndGroup()

-- low, medium or high. nil for auto before there is a graphics card to choose for
function quality.GetPresetName()
	local value = quality.preset:Get()

	if value == "auto" then return auto_name end

	return value
end

function quality.Apply()
	local name = quality.GetPresetName()

	if name then pvars.SetPresetDefaults(quality.PRESETS[name]) end
end

-- before the device is made
function quality.Initialize(physical_device)
	auto_name = choose(physical_device)
	quality.Apply()
	started = get_startup_settings()
end

function quality.IsRestartNeeded()
	if not started then return false end

	for i, value in ipairs(get_startup_settings()) do
		if value ~= started[i] then return true end
	end

	return false
end

for _, preset in pairs(quality.PRESETS) do
	for key in pairs(preset) do
		pvars.MarkPresetKey(key)
	end
end

quality.Apply()
return quality
