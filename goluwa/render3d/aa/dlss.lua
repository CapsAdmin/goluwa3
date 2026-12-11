local ffi = require("ffi")
local pvars = import("goluwa/cli/pvars.lua")
local render = import("goluwa/render/render.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local vfs = import("goluwa/vfs.lua")
local fs = import("goluwa/filesystem/fs.lua")
local bin_download = import("goluwa/bin_download.lua")
local ngx = import("goluwa/bindings/ngx.lua")
local event = import("goluwa/event.lua")
ffi.cdef("int setenv(const char *name, const char *value, int overwrite);")
local dlss = {}
local state = {features = {}}
pvars.StartGroup("Post", "DLSS", {store = false})
dlss.library_directory = pvars.Setup2{
	key = "r_dlss_library_directory",
	default = "storage/bin/ngx",
	help = "the directory with the DLSS feature libraries (libnvidia-ngx-dlss.so and libnvidia-ngx-dlssd.so from the DLSS SDK), relative to the working directory, read at startup",
}
dlss.download = pvars.Setup2{
	key = "r_dlss_download",
	default = true,
	store = true,
	help = "download the DLSS feature libraries from NVIDIA's DLSS SDK repository on github into r_dlss_library_directory when they are missing, the first time DLSS is needed on an NVIDIA gpu",
}
dlss.logging = pvars.Setup2{
	key = "r_dlss_logging",
	default = false,
	help = "write NGX's own log to storage/logs/ngx, read at startup",
}
dlss.show_input = pvars.Setup2{
	key = "r_dlss_show_input",
	default = false,
	help = "show the scene DLSS is given (internal resolution, before upscaling and denoising) instead of its output; DLSS still runs so toggling keeps its history",
}
dlss.preset = pvars.Setup2{
	key = "r_dlss_preset",
	default = "k",
	enums = {"k", "j", "l", "m", "default"},
	help = "the super resolution model: k is the DLSS 4 transformer (best quality), j is k with less ghosting and more flicker, l and m are the second generation transformers NVIDIA picks for ultra performance and performance, default lets the library choose",
	callback = function()
		dlss.Release(ngx.Feature.SuperSampling)
	end,
}
dlss.rr_preset = pvars.Setup2{
	key = "r_dlss_rr_preset",
	default = "e",
	enums = {"e", "d", "default"},
	help = "the ray reconstruction model: e is the latest DLSS 4 transformer, d the first transformer, default lets the library choose",
	callback = function()
		dlss.Release(ngx.Feature.RayReconstruction)
	end,
}
pvars.EndGroup()
local NVIDIA_VENDOR_ID = 0x10DE
local REQUIRED_DEVICE_EXTENSIONS = {"VK_NVX_binary_import", "VK_NVX_image_view_handle", "VK_KHR_push_descriptor"}
local PROJECT_ID = "7d3f4c1e-9b2a-4e58-a6c0-5b8d1f0e2a47"
local SDK_RELEASE = "https://raw.githubusercontent.com/NVIDIA/DLSS/v310.9.16/lib/Linux_x86_64/rel/"
local SDK_LIBRARIES = {
	{
		file = "libnvidia-ngx-dlss.so.310.9.16",
		sha256 = "30982c937afed85c96b8d313323de9a650a2eec6de1bb0f714b21750f4ce98f6",
	},
	{
		file = "libnvidia-ngx-dlssd.so.310.9.16",
		sha256 = "a5d59de18841f15779039dda567a15dd723ba737915f489271fdb5f109fbfb96",
	},
}
local ROUGHNESS_PACKED = 1
local DENOISE_UNIFIED = 1
local resources = {}

local function get_resource(name)
	local resource = resources[name]

	if not resource then
		resource = ngx.NewResource()
		resources[name] = resource
	end

	return resource
end

local function fill_resource(name, texture, aspect, read_write)
	local resource = get_resource(name)
	local image = texture:GetImage()
	resource.ImageView = texture:GetView().ptr[0]
	resource.Image = image.ptr[0]
	resource.aspect_mask = aspect
	resource.Format = vulkan.vk.e.VkFormat(image.format)
	resource.Width = image.width
	resource.Height = image.height
	resource.ReadWrite = read_write
	return resource
end

local function ensure_libraries(directory)
	for _, asset in ipairs(SDK_LIBRARIES) do
		if not fs.is_file(directory .. asset.file) then
			if not dlss.download:Get() then
				return nil,
				asset.file .. " is not in " .. directory .. " and r_dlss_download is off, get it from " .. SDK_RELEASE .. asset.file
			end

			fs.create_directory_recursive(directory)
			logf("[dlss] downloading %s from NVIDIA's DLSS SDK\n", asset.file)
			local path, err = bin_download.Download(SDK_RELEASE, asset, directory)

			if not path then return nil, err end
		end
	end

	return true
end

local function initialize()
	local device = render.GetDevice()

	if render.GetPhysicalDevice():GetProperties().vendorID ~= NVIDIA_VENDOR_ID then
		return nil, "DLSS needs an NVIDIA gpu"
	end

	for _, extension in ipairs(REQUIRED_DEVICE_EXTENSIONS) do
		if not table.has_value(device.enabled_extensions, extension) then
			return nil,
			"DLSS needs the device extension " .. extension .. ", which this gpu or driver does not enable"
		end
	end

	if bin_download.platform ~= "linux-x64" then
		return nil, "DLSS is only bound on linux-x64"
	end

	local ok, err = ngx.Load()

	if not ok then return nil, err end

	local directory = vfs.GetStorageDirectory("root") .. dlss.library_directory:Get() .. "/"
	local ok, err = ensure_libraries(directory)

	if not ok then return nil, err end

	local log_directory = vfs.GetStorageDirectory("root") .. "storage/logs/ngx"
	fs.create_directory_recursive(log_directory)

	if dlss.logging:Get() then
		ffi.C.setenv("__NGX_LOG_LEVEL", "2", 1)
		ffi.C.setenv("__NGX_ENABLE_OVERRIDE_LOG_PATH", "1", 1)
		ffi.C.setenv("__NGX_LOG_PATH_OVERRIDE", log_directory, 1)
	end

	local ok, err = ngx.Initialize{
		project_id = PROJECT_ID,
		engine_version = "1.0",
		data_directory = log_directory,
		feature_directory = directory,
		instance = render.GetVulkanInstance().ptr[0],
		physical_device = render.GetPhysicalDevice().ptr[0],
		device = device.ptr[0],
		get_instance_proc_addr = ffi.cast("void *", vulkan.lib.vkGetInstanceProcAddr),
		get_device_proc_addr = ffi.cast("void *", vulkan.lib.vkGetDeviceProcAddr),
		logging_level = dlss.logging:Get() and 2 or 0,
	}

	if not ok then return nil, err end

	state.device = device
	state.available = {
		[ngx.Feature.SuperSampling] = ngx.IsFeatureAvailable(ngx.Feature.SuperSampling),
		[ngx.Feature.RayReconstruction] = ngx.IsFeatureAvailable(ngx.Feature.RayReconstruction),
	}
	return true
end

function dlss.Initialize()
	if state.initialized then return state.ready, state.error end

	state.initialized = true
	state.ready, state.error = initialize()

	if not state.ready then
		logf("[dlss] unavailable: %s\n", state.error)
	elseif not state.available[ngx.Feature.RayReconstruction] then
		logf(
			"[dlss] NGX does not offer ray reconstruction, set r_dlss_logging 1 and look in storage/logs/ngx\n"
		)
	end

	return state.ready, state.error
end

function dlss.IsAvailable(feature)
	return dlss.Initialize() and state.available[feature] or false
end

local function create_feature(cmd, feature, inputs)
	local params = ngx.AllocateParameters()
	local flags = ngx.FeatureFlags.IsHDR + ngx.FeatureFlags.MVLowRes + ngx.FeatureFlags.DepthInverted + ngx.FeatureFlags.AutoExposure
	local ratio = inputs.output_height / inputs.render_height
	local quality = ratio <= 1 and
		ngx.PerfQuality.DLAA or
		ratio <= 1.5 and
		ngx.PerfQuality.MaxQuality or
		ratio <= 1.72 and
		ngx.PerfQuality.Balanced or
		ratio <= 2 and
		ngx.PerfQuality.MaxPerf or
		ngx.PerfQuality.UltraPerformance
	ngx.SetUI(params, "CreationNodeMask", 1)
	ngx.SetUI(params, "VisibilityNodeMask", 1)
	ngx.SetUI(params, "Width", inputs.render_width)
	ngx.SetUI(params, "Height", inputs.render_height)
	ngx.SetUI(params, "OutWidth", inputs.output_width)
	ngx.SetUI(params, "OutHeight", inputs.output_height)
	ngx.SetI(params, "PerfQualityValue", quality)
	ngx.SetI(params, "DLSS.Feature.Create.Flags", flags)
	ngx.SetI(params, "DLSS.Enable.Output.Subrects", 0)

	for _, quality in ipairs(ngx.PresetQualities) do
		ngx.SetUI(
			params,
			"DLSS.Hint.Render.Preset." .. quality,
			ngx.SuperSamplingPreset[dlss.preset:Get()]
		)
	end

	if feature == ngx.Feature.RayReconstruction then
		for _, quality in ipairs(ngx.PresetQualities) do
			ngx.SetUI(
				params,
				"RayReconstruction.Hint.Render.Preset." .. quality,
				ngx.RayReconstructionPreset[dlss.rr_preset:Get()]
			)
		end

		ngx.SetI(params, "DLSS.Denoise.Mode", DENOISE_UNIFIED)
		ngx.SetUI(params, "DLSS.Roughness.Mode", ROUGHNESS_PACKED)
		ngx.SetUI(params, "DLSS.Use.HW.Depth", 1)
	end

	return {
		handle = ngx.CreateFeature(state.device.ptr[0], cmd.ptr[0], feature, params),
		params = params,
		render_width = inputs.render_width,
		render_height = inputs.render_height,
		output_width = inputs.output_width,
		output_height = inputs.output_height,
	}
end

function dlss.Release(feature)
	local existing = state.features[feature]

	if existing then
		state.device:WaitIdle()
		ngx.ReleaseFeature(existing.handle, existing.params)
		state.features[feature] = nil
	end
end

event.AddListener("RenderShutdown", "dlss", function()
	if not state.ready then return end

	for feature in pairs(state.features) do
		dlss.Release(feature)
	end

	ngx.Shutdown(state.device.ptr[0])
	state.ready = false
	state.initialized = false
end)

function dlss.Evaluate(cmd, feature, inputs)
	if not dlss.IsAvailable(feature) then
		error(
			"DLSS feature " .. feature .. " is not available: " .. (
					state.error or
					"NGX does not offer it, set r_dlss_logging 1 and look in storage/logs/ngx"
				)
		)
	end

	local existing = state.features[feature]

	if
		existing and
		(
			existing.render_width ~= inputs.render_width or
			existing.render_height ~= inputs.render_height or
			existing.output_width ~= inputs.output_width or
			existing.output_height ~= inputs.output_height
		)
	then
		dlss.Release(feature)
		existing = nil
	end

	if not existing then
		existing = create_feature(cmd, feature, inputs)
		state.features[feature] = existing
	end

	local params = existing.params
	ngx.SetVoidPointer(params, "Color", fill_resource("color", inputs.color, ngx.ASPECT_COLOR, false))
	ngx.SetVoidPointer(params, "Output", fill_resource("output", inputs.output, ngx.ASPECT_COLOR, true))
	ngx.SetVoidPointer(params, "Depth", fill_resource("depth", inputs.depth, ngx.ASPECT_DEPTH, false))
	ngx.SetVoidPointer(
		params,
		"MotionVectors",
		fill_resource("motion", inputs.motion, ngx.ASPECT_COLOR, false)
	)
	ngx.SetF(params, "Jitter.Offset.X", inputs.jitter_x)
	ngx.SetF(params, "Jitter.Offset.Y", inputs.jitter_y)
	ngx.SetI(params, "Reset", inputs.reset and 1 or 0)
	ngx.SetF(params, "MV.Scale.X", inputs.motion_scale_x)
	ngx.SetF(params, "MV.Scale.Y", inputs.motion_scale_y)
	ngx.SetUI(params, "DLSS.Render.Subrect.Dimensions.Width", inputs.render_width)
	ngx.SetUI(params, "DLSS.Render.Subrect.Dimensions.Height", inputs.render_height)
	ngx.SetF(params, "DLSS.Pre.Exposure", 1)
	ngx.SetF(params, "DLSS.Exposure.Scale", 1)

	if feature == ngx.Feature.RayReconstruction then
		ngx.SetVoidPointer(
			params,
			"DLSS.Input.DiffuseAlbedo",
			fill_resource("diffuse_albedo", inputs.diffuse_albedo, ngx.ASPECT_COLOR, false)
		)
		ngx.SetVoidPointer(
			params,
			"DLSS.Input.SpecularAlbedo",
			fill_resource("specular_albedo", inputs.specular_albedo, ngx.ASPECT_COLOR, false)
		)
		ngx.SetVoidPointer(
			params,
			"GBuffer.Normals",
			fill_resource("normals", inputs.normals, ngx.ASPECT_COLOR, false)
		)
		ngx.SetVoidPointer(
			params,
			"GBuffer.SpecularMvec",
			fill_resource("specular_motion", inputs.specular_motion, ngx.ASPECT_COLOR, false)
		)
		ngx.SetVoidPointer(
			params,
			"DLSSD.SpecularHitDistance",
			fill_resource("specular_hit_distance", inputs.specular_hit_distance, ngx.ASPECT_COLOR, false)
		)
		ngx.SetVoidPointer(
			params,
			"DLSSD.ColorBeforeTransparency",
			fill_resource(
				"color_before_transparency",
				inputs.color_before_transparency,
				ngx.ASPECT_COLOR,
				false
			)
		)
		ngx.SetVoidPointer(
			params,
			"DLSSD.ColorAfterTransparency",
			fill_resource("color_after_transparency", inputs.color, ngx.ASPECT_COLOR, false)
		)
		ngx.SetVoidPointer(
			params,
			"GBuffer.Emissive",
			fill_resource("emissive", inputs.emissive, ngx.ASPECT_COLOR, false)
		)
		ngx.SetVoidPointer(
			params,
			"DLSSD.DiffuseHitDistance",
			fill_resource("diffuse_hit_distance", inputs.diffuse_hit_distance, ngx.ASPECT_COLOR, false)
		)
	end

	ngx.EvaluateFeature(cmd.ptr[0], existing.handle, params)
end

return dlss
