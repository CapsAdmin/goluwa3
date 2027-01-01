local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local android = import("goluwa/bindings/android.lua")
local Instance = import("goluwa/render/vulkan/internal/instance.lua")
local Device = import("goluwa/render/vulkan/internal/device.lua")
local PhysicalDevice = import("goluwa/render/vulkan/internal/physical_device.lua")
local Buffer = import("goluwa/render/vulkan/internal/buffer.lua")
local CommandPool = import("goluwa/render/vulkan/internal/command_pool.lua")
local PipelineCache = import("goluwa/render/vulkan/internal/pipeline_cache.lua")
local Surface = import("goluwa/render/vulkan/internal/surface.lua")
local GraphicsPipeline = import("goluwa/render/vulkan/graphics_pipeline.lua")
local ComputePipeline = import("goluwa/render/vulkan/compute_pipeline.lua")
local OcclusionQuery = import("goluwa/render/vulkan/internal/occlusion_query.lua")
local process = import("goluwa/bindings/process.lua")

if jit.os == "OSX" then
	local VULKAN_SDK = "/Users/caps/VulkanSDK/1.4.328.1"
	process.setenv("VULKAN_SDK", VULKAN_SDK)
	process.setenv("VK_LAYER_PATH", VULKAN_SDK .. "/macOS/share/vulkan/explicit_layer.d")
end

if jit.os == "Linux" and not os.getenv("__GL_SHADER_DISK_CACHE_SIZE") then
	process.setenv("__GL_SHADER_DISK_CACHE_SIZE", tostring(16 * 1024 * 1024 * 1024))
end

local VulkanInstance = objects.CreateTemplate("render_vulkan_instance")

function VulkanInstance.New(surface_handle, display_handle, pipeline_cache_directory)
	local self = VulkanInstance:CreateObject({})
	local is_headless = not surface_handle and not display_handle
	local extensions = {}
	local required_extensions = {}
	local surface_ext

	if not is_headless then
		surface_ext = android.active and
			"VK_KHR_android_surface" or
			jit.os == "OSX" and
			"VK_EXT_metal_surface" or
			jit.os == "Windows" and
			"VK_KHR_win32_surface" or
			"VK_KHR_wayland_surface"
		table.insert(extensions, "VK_KHR_surface")
		table.insert(extensions, surface_ext)
		table.insert(extensions, "VK_EXT_swapchain_colorspace")
		required_extensions["VK_KHR_surface"] = true
		required_extensions[surface_ext] = true
	end

	if jit.os == "OSX" then
		table.insert(extensions, "VK_KHR_portability_enumeration")
	end

	do
		local available_instance_extensions = vulkan.GetAvailableExtensions()
		local filtered_extensions = {}

		for _, ext in ipairs(extensions) do
			if table.has_value(available_instance_extensions, ext) then
				table.insert(filtered_extensions, ext)
			elseif required_extensions[ext] then
				error("Required Vulkan instance extension not supported: " .. ext)
			else
				logn("Instance extension " .. ext .. " not supported by loader")
			end
		end

		extensions = filtered_extensions
	end

	local validation_layers = nil

	if os.getenv("GOLUWA_VALIDATE") == "1" then
		if os.getenv("VK_INSTANCE_LAYERS") then
			logn("Using VK_INSTANCE_LAYERS from environment: " .. os.getenv("VK_INSTANCE_LAYERS"))
		else
			for _, layer in ipairs(vulkan.GetAvailableLayers()) do
				if layer == "VK_LAYER_KHRONOS_validation" then
					validation_layers = {"VK_LAYER_KHRONOS_validation"}

					break
				end
			end
		end
	end

	self.instance = Instance.New(extensions, validation_layers)

	if not is_headless then
		self.surface = Surface.New(self.instance, surface_handle, display_handle)
	else
		self.surface = nil
	end

	local physical_devices = self.instance:GetPhysicalDevices()
	self.physical_device = nil
	local best_score = -1

	for i, device in ipairs(physical_devices) do
		local props = device:GetProperties()
		local device_name = ffi.string(props.deviceName)
		local supports_requirements = is_headless or device:SupportsSurface(self.surface)

		if supports_requirements then
			local score = 0

			if props.deviceType == 2 then
				score = 1000
			elseif props.deviceType == 1 then
				score = 100
			else
				score = 10
			end

			if score > best_score then
				self.physical_device = device
				best_score = score
			end
		end
	end

	if not self.physical_device then
		local error_msg = is_headless and
			"No physical device found!" or
			"No physical device supports the surface!"
		error(error_msg)
	end

	local props = self.physical_device:GetProperties()
	local device_name = ffi.string(props.deviceName)
	self.graphics_queue_family = self.physical_device:FindGraphicsQueueFamily(self.surface)
	local available_extensions = self.physical_device:GetAvailableDeviceExtensions()
	local requested_device_extensions = {
		"VK_EXT_conditional_rendering",
		"VK_EXT_scalar_block_layout",
		"VK_EXT_extended_dynamic_state",
		"VK_EXT_extended_dynamic_state3",
		"VK_KHR_deferred_host_operations",
		"VK_KHR_acceleration_structure",
		"VK_KHR_ray_tracing_pipeline",
		"VK_KHR_ray_query",
		"VK_EXT_device_fault",
		"VK_NVX_binary_import",
		"VK_NVX_image_view_handle",
		"VK_KHR_push_descriptor",
		"VK_KHR_compute_shader_derivatives",
		"VK_KHR_fragment_shader_barycentric",
	}

	if os.getenv("GOLUWA_CHECKPOINTS") then
		table.insert(requested_device_extensions, "VK_NV_device_diagnostic_checkpoints")
	end

	if not is_headless then
		table.insert(requested_device_extensions, "VK_KHR_swapchain")
		table.insert(requested_device_extensions, "VK_EXT_hdr_metadata")
	end

	local device_extensions = {}

	for _, ext in ipairs(requested_device_extensions) do
		if table.has_value(available_extensions, ext) then
			table.insert(device_extensions, ext)
		else
			logn("Extension " .. ext .. " not supported by physical device " .. device_name)
		end
	end

	if os.getenv("GOLUWA_ASYNC_COMPUTE") ~= "0" then
		self.compute_queue_family = self.physical_device:FindComputeQueueFamily()
	end

	self.device = Device.New(
		self.physical_device,
		device_extensions,
		self.graphics_queue_family,
		self.compute_queue_family
	)
	self.device.pipeline_cache = PipelineCache.New(self.device, pipeline_cache_directory)
	self.command_pool = CommandPool.New(self.device, self.graphics_queue_family)
	self.queue = self.device:GetQueue(self.graphics_queue_family)

	if
		self.physical_device:GetQueueFamilyProperties()[self.graphics_queue_family + 1].queueCount >= 2
	then
		self.present_queue = self.device:GetQueue(self.graphics_queue_family, 1)
	end

	if self.compute_queue_family then
		self.compute_command_pool = CommandPool.New(self.device, self.compute_queue_family)
		self.compute_command_pool.compute_only = true
		self.compute_queue = self.device:GetQueue(self.compute_queue_family)
	end

	return self
end

-- the device of the game on another thread, see Device:Share. There is only compute
function VulkanInstance.Adopt(shared, pipeline_cache_directory)
	local self = VulkanInstance:CreateObject({})
	self.device = Device.Adopt(shared)
	self.physical_device = self.device.physical_device
	self.graphics_queue_family = shared.family
	self.device.pipeline_cache = PipelineCache.New(self.device, pipeline_cache_directory)
	self.command_pool = CommandPool.New(self.device, shared.family)
	self.command_pool.compute_only = true
	self.queue = self.device.queue
	return self
end

function VulkanInstance:CreateBuffer(config)
	local byte_size = config.byte_size
	assert(
		byte_size and byte_size > 0,
		"buffer byte_size must be specified and greater than 0"
	)
	local data = config.data

	if data then
		if type(data) == "table" then
			data = ffi.new((config.data_type or "float") .. "[" .. (#data) .. "]", data)
			byte_size = byte_size or ffi.sizeof(data)
		else
			byte_size = byte_size or ffi.sizeof(data)
		end
	end

	local buffer = Buffer.New{
		device = self.device,
		size = byte_size,
		usage = config.buffer_usage,
		properties = config.memory_property,
		label = config.name or config.label,
	}

	if config.name or config.label then
		buffer:SetDebugName(config.name or config.label)
	end

	if config.object_tags then
		for key, value in pairs(config.object_tags) do
			buffer:SetObjectTag(key, value)
		end
	end

	if data then buffer:CopyData(data, byte_size) end

	return buffer
end

function VulkanInstance:CreateWindowRenderTarget(config)
	local ImageRenderTarget = import("goluwa/render/vulkan/image_rendertarget.lua")
	return ImageRenderTarget.New(self, config)
end

function VulkanInstance:CreateGraphicsPipeline(config)
	return GraphicsPipeline.New(self, config)
end

function VulkanInstance:CreateComputePipeline(config)
	return ComputePipeline.New(self, config)
end

function VulkanInstance:CreateOcclusionQuery()
	return OcclusionQuery.New{device = self.device, instance = self.instance}
end

function VulkanInstance:OnRemove()
	if self.device and self.device:IsValid() then self.device:WaitIdle() end

	if self.command_pool then self.command_pool:Remove() end

	if self.compute_command_pool then self.compute_command_pool:Remove() end

	if self.device then self.device.pipeline_cache:Remove() end

	if self.device then self.device:Remove() end

	if self.surface then self.surface:Remove() end

	if self.instance then self.instance:Remove() end
end

return VulkanInstance:Register()
