local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local PhysicalDevice = objects.CreateTemplate("vulkan_physical_device")
local VkSurfaceFormatKHRArray = ffi.typeof("$[?]", vulkan.vk.VkSurfaceFormatKHR)
local VkQueueFamilyPropertiesArray = ffi.typeof("$[?]", vulkan.vk.VkQueueFamilyProperties)
local VkExtensionPropertiesArray = ffi.typeof("$[?]", vulkan.vk.VkExtensionProperties)
local VkPhysicalDeviceBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDevice)
local VkPhysicalDevicePropertiesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceProperties)
local VkPhysicalDeviceFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceFeatures)
local VkPhysicalDeviceVulkan11FeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceVulkan11Features)
local VkPhysicalDeviceVulkan12FeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceVulkan12Features)
local VkPhysicalDeviceRobustness2FeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceRobustness2FeaturesEXT)
local VkPhysicalDeviceExtendedDynamicState3FeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceExtendedDynamicState3FeaturesEXT)
local VkPhysicalDeviceExtendedDynamicState2FeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceExtendedDynamicState2FeaturesEXT)
local VkPhysicalDeviceExtendedDynamicStateFeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceExtendedDynamicStateFeaturesEXT)
local VkPhysicalDeviceDynamicRenderingFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceDynamicRenderingFeatures)
local VkPhysicalDeviceAccelerationStructureFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceAccelerationStructureFeaturesKHR)
local VkPhysicalDeviceRayTracingPipelineFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceRayTracingPipelineFeaturesKHR)
local VkPhysicalDeviceOpacityMicromapFeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceOpacityMicromapFeaturesEXT)
local VkPhysicalDeviceClusterAccelerationStructureFeaturesNVBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceClusterAccelerationStructureFeaturesNV)
local VkPhysicalDevicePipelineBinaryFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDevicePipelineBinaryFeaturesKHR)
local VkPhysicalDeviceClusterAccelerationStructurePropertiesNVBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceClusterAccelerationStructurePropertiesNV)
local VkRayTracingInvocationReorderFeatures = {
	ext = vulkan.vk.VkPhysicalDeviceRayTracingInvocationReorderFeaturesEXT,
	nv = vulkan.vk.VkPhysicalDeviceRayTracingInvocationReorderFeaturesNV,
}
local VkRayTracingInvocationReorderFeaturesBoxes = {
	ext = ffi.typeof("$[1]", VkRayTracingInvocationReorderFeatures.ext),
	nv = ffi.typeof("$[1]", VkRayTracingInvocationReorderFeatures.nv),
}
local VkPhysicalDeviceAccelerationStructurePropertiesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceAccelerationStructurePropertiesKHR)
local VkPhysicalDeviceRayTracingPipelinePropertiesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceRayTracingPipelinePropertiesKHR)

function PhysicalDevice.New(ptr)
	assert(type(ptr) == "cdata", "ptr must be a cdata VkPhysicalDevice")
	local ptr_boxed = VkPhysicalDeviceBox()
	ptr_boxed[0] = ptr
	return PhysicalDevice:CreateObject({ptr = ptr_boxed})
end

-- without a surface any of them will do
function PhysicalDevice.SelectBest(physical_devices, surface)
	local best, best_score = nil, -1

	for _, device in ipairs(physical_devices) do
		if not surface or device:SupportsSurface(surface) then
			local score = 10
			local type = device:GetProperties().deviceType

			if type == 2 then score = 1000 elseif type == 1 then score = 100 end

			if score > best_score then best, best_score = device, score end
		end
	end

	return best
end

function PhysicalDevice:SupportsSurface(surface)
	local queue_families = self:GetQueueFamilyProperties()

	for i, queueFamily in ipairs(queue_families) do
		local presentSupport = ffi.new("uint32_t[1]")
		local result = vulkan.lib.vkGetPhysicalDeviceSurfaceSupportKHR(self.ptr[0], i - 1, surface.ptr[0], presentSupport)

		if result == 0 and presentSupport[0] ~= 0 then return true end
	end

	return false
end

function PhysicalDevice:GetMemoryProperties()
	if not self.memory_properties then
		self.memory_properties = vulkan.vk.VkPhysicalDeviceMemoryProperties()
		vulkan.lib.vkGetPhysicalDeviceMemoryProperties(self.ptr[0], self.memory_properties)
	end

	return self.memory_properties
end

function PhysicalDevice:FindMemoryType(typeFilter, properties)
	local memProperties = self:GetMemoryProperties()
	local e = vulkan.vk.e.VkMemoryPropertyFlagBits(properties)

	for i = 0, memProperties.memoryTypeCount - 1 do
		if
			bit.band(typeFilter, bit.lshift(1, i)) ~= 0 and
			bit.band(memProperties.memoryTypes[i].propertyFlags, e) == e
		then
			return i
		end
	end

	error("failed to find suitable memory type!")
end

-- bytes of the largest heap of the gpu's own memory
function PhysicalDevice:GetDeviceLocalMemory()
	local properties = self:GetMemoryProperties()
	local device_local = vulkan.vk.e.VkMemoryHeapFlagBits({"device_local"})
	local size = 0

	for i = 0, properties.memoryHeapCount - 1 do
		local heap = properties.memoryHeaps[i]

		if bit.band(tonumber(heap.flags), device_local) ~= 0 then
			size = math.max(size, tonumber(heap.size))
		end
	end

	return size
end

function PhysicalDevice:FindFastHostMemoryType(typeFilter, min_heap_size)
	local memProperties = self:GetMemoryProperties()
	local e = vulkan.vk.e.VkMemoryPropertyFlagBits({"device_local", "host_visible", "host_coherent"})

	for i = 0, memProperties.memoryTypeCount - 1 do
		local memory_type = memProperties.memoryTypes[i]

		if
			bit.band(typeFilter, bit.lshift(1, i)) ~= 0 and
			bit.band(memory_type.propertyFlags, e) == e and
			tonumber(memProperties.memoryHeaps[memory_type.heapIndex].size) >= min_heap_size
		then
			return i
		end
	end
end

function PhysicalDevice:FindGraphicsQueueFamily(surface)
	if not surface then
		local graphicsQueueFamily = nil

		for i, queueFamily in ipairs(self:GetQueueFamilyProperties()) do
			local queueFlags = queueFamily.queueFlags
			local graphicsBit = vulkan.vk.VkQueueFlagBits.VK_QUEUE_GRAPHICS_BIT

			if bit.band(queueFlags, graphicsBit) ~= 0 then
				graphicsQueueFamily = i - 1

				break
			end
		end

		if not graphicsQueueFamily then error("no graphics queue family found") end

		return graphicsQueueFamily
	end

	local graphicsQueueFamily = nil

	for i, queueFamily in ipairs(self:GetQueueFamilyProperties()) do
		local queueFlags = queueFamily.queueFlags
		local graphicsBit = vulkan.vk.VkQueueFlagBits.VK_QUEUE_GRAPHICS_BIT

		if bit.band(queueFlags, graphicsBit) ~= 0 then
			if not graphicsQueueFamily then graphicsQueueFamily = i - 1 end
		end

		local presentSupport = ffi.new("uint32_t[1]")
		vulkan.lib.vkGetPhysicalDeviceSurfaceSupportKHR(self.ptr[0], i - 1, surface.ptr[0], presentSupport)

		if bit.band(queueFlags, graphicsBit) ~= 0 and presentSupport[0] ~= 0 then
			graphicsQueueFamily = i - 1

			break
		end
	end

	if not graphicsQueueFamily then error("no graphics queue family found") end

	return graphicsQueueFamily
end

function PhysicalDevice:FindComputeQueueFamily()
	for i, queueFamily in ipairs(self:GetQueueFamilyProperties()) do
		local queueFlags = queueFamily.queueFlags

		if
			bit.band(queueFlags, vulkan.vk.VkQueueFlagBits.VK_QUEUE_COMPUTE_BIT) ~= 0 and
			bit.band(queueFlags, vulkan.vk.VkQueueFlagBits.VK_QUEUE_GRAPHICS_BIT) == 0 and
			queueFamily.timestampValidBits > 0
		then
			return i - 1
		end
	end
end

function PhysicalDevice:GetSurfaceFormats(surface)
	local formatCount = ffi.new("uint32_t[1]", 0)
	local result_code = vulkan.lib.vkGetPhysicalDeviceSurfaceFormatsKHR(self.ptr[0], surface.ptr[0], formatCount, nil)
	local count = formatCount[0]

	if count == 0 then
		print("WARNING: No surface formats returned!")
		return {}
	end

	local formats = VkSurfaceFormatKHRArray(count)
	result_code = vulkan.lib.vkGetPhysicalDeviceSurfaceFormatsKHR(self.ptr[0], surface.ptr[0], formatCount, formats)
	local result = {}

	for i = 0, count - 1 do
		result[i + 1] = {
			format = vulkan.vk.str.VkFormat(formats[i].format),
			color_space = vulkan.vk.str.VkColorSpaceKHR(formats[i].colorSpace),
		}
	end

	return result
end

function PhysicalDevice:GetQueueFamilyProperties()
	local count = ffi.new("uint32_t[1]", 0)
	vulkan.lib.vkGetPhysicalDeviceQueueFamilyProperties(self.ptr[0], count, nil)
	local queue_family_count = count[0]
	local queue_families = VkQueueFamilyPropertiesArray(queue_family_count)
	vulkan.lib.vkGetPhysicalDeviceQueueFamilyProperties(self.ptr[0], count, queue_families)
	local result = {}

	for i = 0, queue_family_count - 1 do
		result[i + 1] = queue_families[i]
	end

	return result
end

function PhysicalDevice:GetSurfaceCapabilities(surface)
	local surfaceCapabilities = vulkan.vk.VkSurfaceCapabilitiesKHR()
	vulkan.assert(
		vulkan.lib.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(self.ptr[0], surface.ptr[0], surfaceCapabilities),
		"failed to get surface capabilities"
	)
	return surfaceCapabilities
end

function PhysicalDevice:GetPresentModes(surface)
	local presentModeCount = ffi.new("uint32_t[1]", 0)
	vulkan.lib.vkGetPhysicalDeviceSurfacePresentModesKHR(self.ptr[0], surface.ptr[0], presentModeCount, nil)
	local count = presentModeCount[0]
	local presentModes = ffi.new("int[?]", count)
	vulkan.lib.vkGetPhysicalDeviceSurfacePresentModesKHR(self.ptr[0], surface.ptr[0], presentModeCount, presentModes)
	local result = {}

	for i = 0, count - 1 do
		result[i + 1] = presentModes[i]
	end

	return result
end

function PhysicalDevice:GetAvailableDeviceExtensions()
	local extensionCount = ffi.new("uint32_t[1]", 0)
	vulkan.lib.vkEnumerateDeviceExtensionProperties(self.ptr[0], nil, extensionCount, nil)
	local count = extensionCount[0]
	local availableExtensions = VkExtensionPropertiesArray(count)
	vulkan.lib.vkEnumerateDeviceExtensionProperties(self.ptr[0], nil, extensionCount, availableExtensions)
	local out = {}

	for i = 0, count - 1 do
		table.insert(out, ffi.string(availableExtensions[i].extensionName))
	end

	return out
end

function PhysicalDevice:GetProperties()
	local properties = VkPhysicalDevicePropertiesBox()
	vulkan.lib.vkGetPhysicalDeviceProperties(self.ptr[0], properties)
	return vulkan.vk.VkPhysicalDeviceProperties(properties[0])
end

function PhysicalDevice:GetFormatProperties(format)
	local format_enum = vulkan.vk.e.VkFormat(format)
	local props = vulkan.vk.VkFormatProperties()
	vulkan.lib.vkGetPhysicalDeviceFormatProperties(self.ptr[0], format_enum, props)
	return props
end

function PhysicalDevice:GetFeatures()
	local features = VkPhysicalDeviceFeaturesBox()
	vulkan.lib.vkGetPhysicalDeviceFeatures(self.ptr[0], features)
	return vulkan.vk.VkPhysicalDeviceFeatures(features[0])
end

function PhysicalDevice:GetVulkan11Features()
	local vulkan11Features = VkPhysicalDeviceVulkan11FeaturesBox(
		vulkan.vk.s.PhysicalDeviceVulkan11Features{
			sType = "physical_device_vulkan_1_1_features",
			pNext = nil,
			storageBuffer16BitAccess = 0,
			uniformAndStorageBuffer16BitAccess = 0,
			storagePushConstant16 = 0,
			storageInputOutput16 = 0,
			multiview = 0,
			multiviewGeometryShader = 0,
			multiviewTessellationShader = 0,
			variablePointersStorageBuffer = 0,
			variablePointers = 0,
			protectedMemory = 0,
			samplerYcbcrConversion = 0,
			shaderDrawParameters = 0,
		}
	)
	local queryDeviceFeatures = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = vulkan11Features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], queryDeviceFeatures)
	return vulkan.vk.VkPhysicalDeviceVulkan11Features(vulkan11Features[0])
end

function PhysicalDevice:GetVulkan12Features()
	local vulkan12Features = VkPhysicalDeviceVulkan12FeaturesBox(
		vulkan.vk.s.PhysicalDeviceVulkan12Features{
			sType = "physical_device_vulkan_1_2_features",
			pNext = nil,
			samplerMirrorClampToEdge = 0,
			drawIndirectCount = 0,
			storageBuffer8BitAccess = 0,
			uniformAndStorageBuffer8BitAccess = 0,
			storagePushConstant8 = 0,
			shaderBufferInt64Atomics = 0,
			shaderSharedInt64Atomics = 0,
			shaderFloat16 = 0,
			shaderInt8 = 0,
			descriptorIndexing = 0,
			shaderInputAttachmentArrayDynamicIndexing = 0,
			shaderUniformTexelBufferArrayDynamicIndexing = 0,
			shaderStorageTexelBufferArrayDynamicIndexing = 0,
			shaderUniformBufferArrayNonUniformIndexing = 0,
			shaderSampledImageArrayNonUniformIndexing = 0,
			shaderStorageBufferArrayNonUniformIndexing = 0,
			shaderStorageImageArrayNonUniformIndexing = 0,
			shaderInputAttachmentArrayNonUniformIndexing = 0,
			shaderUniformTexelBufferArrayNonUniformIndexing = 0,
			shaderStorageTexelBufferArrayNonUniformIndexing = 0,
			descriptorBindingUniformBufferUpdateAfterBind = 0,
			descriptorBindingSampledImageUpdateAfterBind = 0,
			descriptorBindingStorageImageUpdateAfterBind = 0,
			descriptorBindingStorageBufferUpdateAfterBind = 0,
			descriptorBindingUniformTexelBufferUpdateAfterBind = 0,
			descriptorBindingStorageTexelBufferUpdateAfterBind = 0,
			descriptorBindingUpdateUnusedWhilePending = 0,
			descriptorBindingPartiallyBound = 0,
			descriptorBindingVariableDescriptorCount = 0,
			runtimeDescriptorArray = 0,
			samplerFilterMinmax = 0,
			scalarBlockLayout = 0,
			imagelessFramebuffer = 0,
			uniformBufferStandardLayout = 0,
			shaderSubgroupExtendedTypes = 0,
			separateDepthStencilLayouts = 0,
			hostQueryReset = 0,
			timelineSemaphore = 0,
			bufferDeviceAddress = 0,
			bufferDeviceAddressCaptureReplay = 0,
			bufferDeviceAddressMultiDevice = 0,
			vulkanMemoryModel = 0,
			vulkanMemoryModelDeviceScope = 0,
			vulkanMemoryModelAvailabilityVisibilityChains = 0,
			shaderOutputViewportIndex = 0,
			shaderOutputLayer = 0,
			subgroupBroadcastDynamicId = 0,
		}
	)
	local queryDeviceFeatures = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = vulkan12Features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], queryDeviceFeatures)
	return vulkan.vk.VkPhysicalDeviceVulkan12Features(vulkan12Features[0])
end

function PhysicalDevice:GetAccelerationStructureFeatures()
	local features = VkPhysicalDeviceAccelerationStructureFeaturesBox(
		vulkan.vk.s.PhysicalDeviceAccelerationStructureFeaturesKHR{
			sType = "physical_device_acceleration_structure_features_khr",
			pNext = nil,
			accelerationStructure = 0,
			accelerationStructureCaptureReplay = 0,
			accelerationStructureIndirectBuild = 0,
			accelerationStructureHostCommands = 0,
			descriptorBindingAccelerationStructureUpdateAfterBind = 0,
		}
	)
	local query = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], query)
	return vulkan.vk.VkPhysicalDeviceAccelerationStructureFeaturesKHR(features[0])
end

function PhysicalDevice:GetRayTracingPipelineFeatures()
	local features = VkPhysicalDeviceRayTracingPipelineFeaturesBox(
		vulkan.vk.s.PhysicalDeviceRayTracingPipelineFeaturesKHR{
			sType = "physical_device_ray_tracing_pipeline_features_khr",
			pNext = nil,
			rayTracingPipeline = 0,
			rayTracingPipelineShaderGroupHandleCaptureReplay = 0,
			rayTracingPipelineShaderGroupHandleCaptureReplayMixed = 0,
			rayTracingPipelineTraceRaysIndirect = 0,
			rayTraversalPrimitiveCulling = 0,
		}
	)
	local query = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], query)
	return vulkan.vk.VkPhysicalDeviceRayTracingPipelineFeaturesKHR(features[0])
end

function PhysicalDevice:GetRayTracingInvocationReorderFeatures(vendor)
	local features = VkRayTracingInvocationReorderFeaturesBoxes[vendor]()
	features[0].sType = vulkan.vk.VkStructureType["VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_TRACING_INVOCATION_REORDER_FEATURES_" .. vendor:upper()]
	features[0].pNext = nil
	local query = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], query)
	return VkRayTracingInvocationReorderFeatures[vendor](features[0])
end

function PhysicalDevice:GetOpacityMicromapFeatures()
	local features = VkPhysicalDeviceOpacityMicromapFeaturesEXTBox()
	features[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_OPACITY_MICROMAP_FEATURES_EXT
	features[0].pNext = nil
	local query = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], query)
	return vulkan.vk.VkPhysicalDeviceOpacityMicromapFeaturesEXT(features[0])
end

function PhysicalDevice:GetPipelineBinaryFeatures()
	local features = VkPhysicalDevicePipelineBinaryFeaturesBox()
	features[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_BINARY_FEATURES_KHR
	local query = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], query)
	return vulkan.vk.VkPhysicalDevicePipelineBinaryFeaturesKHR(features[0])
end

function PhysicalDevice:GetClusterAccelerationStructureFeatures()
	local features = VkPhysicalDeviceClusterAccelerationStructureFeaturesNVBox()
	features[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_CLUSTER_ACCELERATION_STRUCTURE_FEATURES_NV
	local query = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], query)
	return vulkan.vk.VkPhysicalDeviceClusterAccelerationStructureFeaturesNV(features[0])
end

function PhysicalDevice:GetClusterAccelerationStructureProperties()
	local properties = VkPhysicalDeviceClusterAccelerationStructurePropertiesNVBox()
	properties[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_CLUSTER_ACCELERATION_STRUCTURE_PROPERTIES_NV
	local query = vulkan.vk.s.PhysicalDeviceProperties2{
		sType = "physical_device_properties_2",
		pNext = properties,
	}
	vulkan.lib.vkGetPhysicalDeviceProperties2(self.ptr[0], query)
	return vulkan.vk.VkPhysicalDeviceClusterAccelerationStructurePropertiesNV(properties[0])
end

function PhysicalDevice:GetAccelerationStructureProperties()
	local properties = VkPhysicalDeviceAccelerationStructurePropertiesBox(
		vulkan.vk.s.PhysicalDeviceAccelerationStructurePropertiesKHR{
			sType = "physical_device_acceleration_structure_properties_khr",
			pNext = nil,
			maxGeometryCount = 0,
			maxInstanceCount = 0,
			maxPrimitiveCount = 0,
			maxPerStageDescriptorAccelerationStructures = 0,
			maxPerStageDescriptorUpdateAfterBindAccelerationStructures = 0,
			maxDescriptorSetAccelerationStructures = 0,
			maxDescriptorSetUpdateAfterBindAccelerationStructures = 0,
			minAccelerationStructureScratchOffsetAlignment = 0,
		}
	)
	local query = ffi.new(vulkan.vk.VkPhysicalDeviceProperties2)
	query.sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2
	query.pNext = properties
	vulkan.lib.vkGetPhysicalDeviceProperties2(self.ptr[0], query)
	return vulkan.vk.VkPhysicalDeviceAccelerationStructurePropertiesKHR(properties[0])
end

function PhysicalDevice:GetRayTracingPipelineProperties()
	local properties = VkPhysicalDeviceRayTracingPipelinePropertiesBox(
		vulkan.vk.s.PhysicalDeviceRayTracingPipelinePropertiesKHR{
			sType = "physical_device_ray_tracing_pipeline_properties_khr",
			pNext = nil,
			shaderGroupHandleSize = 0,
			maxRayRecursionDepth = 0,
			maxShaderGroupStride = 0,
			shaderGroupBaseAlignment = 0,
			shaderGroupHandleCaptureReplaySize = 0,
			maxRayDispatchInvocationCount = 0,
			shaderGroupHandleAlignment = 0,
			maxRayHitAttributeSize = 0,
		}
	)
	vulkan.lib.vkGetPhysicalDeviceProperties2(
		self.ptr[0],
		vulkan.vk.s.PhysicalDeviceProperties2{
			sType = "physical_device_properties_2",
			pNext = properties,
			properties = vulkan.vk.VkPhysicalDeviceProperties(),
		}
	)
	return vulkan.vk.VkPhysicalDeviceRayTracingPipelinePropertiesKHR(properties[0])
end

function PhysicalDevice:GetRobustness2Features()
	local robustness2Features = VkPhysicalDeviceRobustness2FeaturesEXTBox(
		vulkan.vk.s.PhysicalDeviceRobustness2FeaturesKHR{
			sType = "physical_device_robustness_2_features_ext",
			pNext = nil,
			robustBufferAccess2 = 0,
			robustImageAccess2 = 0,
			nullDescriptor = 0,
		}
	)
	local queryDeviceFeatures = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = robustness2Features,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], queryDeviceFeatures)
	return vulkan.vk.VkPhysicalDeviceRobustness2FeaturesEXT(robustness2Features[0])
end

function PhysicalDevice:GetExtendedDynamicStateFeatures()
	if self.extended_dynamic_state_features then
		return self.extended_dynamic_state_features
	end

	local queryFeaturesV3 = VkPhysicalDeviceExtendedDynamicState3FeaturesEXTBox(
		vulkan.vk.s.PhysicalDeviceExtendedDynamicState3FeaturesEXT{
			sType = "physical_device_extended_dynamic_state_3_features_ext",
			pNext = nil,
			extendedDynamicState3TessellationDomainOrigin = 0,
			extendedDynamicState3DepthClampEnable = 0,
			extendedDynamicState3PolygonMode = 0,
			extendedDynamicState3RasterizationSamples = 0,
			extendedDynamicState3SampleMask = 0,
			extendedDynamicState3AlphaToCoverageEnable = 0,
			extendedDynamicState3AlphaToOneEnable = 0,
			extendedDynamicState3LogicOpEnable = 0,
			extendedDynamicState3ColorBlendEnable = 0,
			extendedDynamicState3ColorBlendEquation = 0,
			extendedDynamicState3ColorWriteMask = 0,
			extendedDynamicState3RasterizationStream = 0,
			extendedDynamicState3ConservativeRasterizationMode = 0,
			extendedDynamicState3ExtraPrimitiveOverestimationSize = 0,
			extendedDynamicState3DepthClipEnable = 0,
			extendedDynamicState3SampleLocationsEnable = 0,
			extendedDynamicState3ColorBlendAdvanced = 0,
			extendedDynamicState3ProvokingVertexMode = 0,
			extendedDynamicState3LineRasterizationMode = 0,
			extendedDynamicState3LineStippleEnable = 0,
			extendedDynamicState3DepthClipNegativeOneToOne = 0,
			extendedDynamicState3ViewportWScalingEnable = 0,
			extendedDynamicState3ViewportSwizzle = 0,
			extendedDynamicState3CoverageToColorEnable = 0,
			extendedDynamicState3CoverageToColorLocation = 0,
			extendedDynamicState3CoverageModulationMode = 0,
			extendedDynamicState3CoverageModulationTableEnable = 0,
			extendedDynamicState3CoverageModulationTable = 0,
			extendedDynamicState3CoverageReductionMode = 0,
			extendedDynamicState3RepresentativeFragmentTestEnable = 0,
			extendedDynamicState3ShadingRateImageEnable = 0,
		}
	)
	local queryFeaturesV2 = VkPhysicalDeviceExtendedDynamicState2FeaturesEXTBox(
		vulkan.vk.s.PhysicalDeviceExtendedDynamicState2FeaturesEXT{
			sType = "physical_device_extended_dynamic_state_2_features_ext",
			pNext = nil,
			extendedDynamicState2 = 0,
			extendedDynamicState2LogicOp = 0,
			extendedDynamicState2PatchControlPoints = 0,
		}
	)
	local queryFeaturesV1 = VkPhysicalDeviceExtendedDynamicStateFeaturesEXTBox(
		vulkan.vk.s.PhysicalDeviceExtendedDynamicStateFeaturesEXT{
			sType = "physical_device_extended_dynamic_state_features_ext",
			pNext = nil,
			extendedDynamicState = 0,
		}
	)
	local available_extensions = self:GetAvailableDeviceExtensions()
	local chain = nil

	for _, query in ipairs{
		{"VK_EXT_extended_dynamic_state3", queryFeaturesV3},
		{"VK_EXT_extended_dynamic_state2", queryFeaturesV2},
		{"VK_EXT_extended_dynamic_state", queryFeaturesV1},
	} do
		if table.has_value(available_extensions, query[1]) then
			query[2][0].pNext = chain
			chain = query[2]
		end
	end

	local queryDeviceFeatures = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = chain,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], queryDeviceFeatures)
	self.extended_dynamic_state_features = {
		extendedDynamicState = queryFeaturesV1[0].extendedDynamicState == 1,
		extendedDynamicState2 = queryFeaturesV2[0].extendedDynamicState2 == 1,
		extendedDynamicState2LogicOp = queryFeaturesV2[0].extendedDynamicState2LogicOp == 1,
		extendedDynamicState2PatchControlPoints = queryFeaturesV2[0].extendedDynamicState2PatchControlPoints == 1,
		extendedDynamicState3TessellationDomainOrigin = queryFeaturesV3[0].extendedDynamicState3TessellationDomainOrigin == 1,
		extendedDynamicState3DepthClampEnable = queryFeaturesV3[0].extendedDynamicState3DepthClampEnable == 1,
		extendedDynamicState3PolygonMode = queryFeaturesV3[0].extendedDynamicState3PolygonMode == 1,
		extendedDynamicState3RasterizationSamples = queryFeaturesV3[0].extendedDynamicState3RasterizationSamples == 1,
		extendedDynamicState3SampleMask = queryFeaturesV3[0].extendedDynamicState3SampleMask == 1,
		extendedDynamicState3AlphaToCoverageEnable = queryFeaturesV3[0].extendedDynamicState3AlphaToCoverageEnable == 1,
		extendedDynamicState3AlphaToOneEnable = queryFeaturesV3[0].extendedDynamicState3AlphaToOneEnable == 1,
		extendedDynamicState3LogicOpEnable = queryFeaturesV3[0].extendedDynamicState3LogicOpEnable == 1,
		extendedDynamicState3ColorBlendEnable = queryFeaturesV3[0].extendedDynamicState3ColorBlendEnable == 1,
		extendedDynamicState3ColorBlendEquation = queryFeaturesV3[0].extendedDynamicState3ColorBlendEquation == 1,
		extendedDynamicState3ColorWriteMask = queryFeaturesV3[0].extendedDynamicState3ColorWriteMask == 1,
		extendedDynamicState3RasterizationStream = queryFeaturesV3[0].extendedDynamicState3RasterizationStream == 1,
		extendedDynamicState3ConservativeRasterizationMode = queryFeaturesV3[0].extendedDynamicState3ConservativeRasterizationMode == 1,
		extendedDynamicState3ExtraPrimitiveOverestimationSize = queryFeaturesV3[0].extendedDynamicState3ExtraPrimitiveOverestimationSize == 1,
		extendedDynamicState3DepthClipEnable = queryFeaturesV3[0].extendedDynamicState3DepthClipEnable == 1,
		extendedDynamicState3SampleLocationsEnable = queryFeaturesV3[0].extendedDynamicState3SampleLocationsEnable == 1,
		extendedDynamicState3ColorBlendAdvanced = queryFeaturesV3[0].extendedDynamicState3ColorBlendAdvanced == 1,
		extendedDynamicState3ProvokingVertexMode = queryFeaturesV3[0].extendedDynamicState3ProvokingVertexMode == 1,
		extendedDynamicState3LineRasterizationMode = queryFeaturesV3[0].extendedDynamicState3LineRasterizationMode == 1,
		extendedDynamicState3LineStippleEnable = queryFeaturesV3[0].extendedDynamicState3LineStippleEnable == 1,
		extendedDynamicState3DepthClipNegativeOneToOne = queryFeaturesV3[0].extendedDynamicState3DepthClipNegativeOneToOne == 1,
		extendedDynamicState3ViewportWScalingEnable = queryFeaturesV3[0].extendedDynamicState3ViewportWScalingEnable == 1,
		extendedDynamicState3ViewportSwizzle = queryFeaturesV3[0].extendedDynamicState3ViewportSwizzle == 1,
		extendedDynamicState3CoverageToColorEnable = queryFeaturesV3[0].extendedDynamicState3CoverageToColorEnable == 1,
		extendedDynamicState3CoverageToColorLocation = queryFeaturesV3[0].extendedDynamicState3CoverageToColorLocation == 1,
		extendedDynamicState3CoverageModulationMode = queryFeaturesV3[0].extendedDynamicState3CoverageModulationMode == 1,
		extendedDynamicState3CoverageModulationTableEnable = queryFeaturesV3[0].extendedDynamicState3CoverageModulationTableEnable == 1,
		extendedDynamicState3CoverageModulationTable = queryFeaturesV3[0].extendedDynamicState3CoverageModulationTable == 1,
		extendedDynamicState3CoverageReductionMode = queryFeaturesV3[0].extendedDynamicState3CoverageReductionMode == 1,
		extendedDynamicState3RepresentativeFragmentTestEnable = queryFeaturesV3[0].extendedDynamicState3RepresentativeFragmentTestEnable == 1,
		extendedDynamicState3ShadingRateImageEnable = queryFeaturesV3[0].extendedDynamicState3ShadingRateImageEnable == 1,
	}
	return self.extended_dynamic_state_features
end

function PhysicalDevice:GetDynamicRenderingFeatures()
	local queryDynamicRenderingFeatures = VkPhysicalDeviceDynamicRenderingFeaturesBox(
		vulkan.vk.s.PhysicalDeviceDynamicRenderingFeatures{
			sType = "physical_device_dynamic_rendering_features",
			pNext = nil,
			dynamicRendering = 0,
		}
	)
	local queryDeviceFeatures = vulkan.vk.s.PhysicalDeviceFeatures2{
		sType = "physical_device_features_2",
		pNext = queryDynamicRenderingFeatures,
		features = vulkan.vk.VkPhysicalDeviceFeatures(),
	}
	vulkan.lib.vkGetPhysicalDeviceFeatures2(self.ptr[0], queryDeviceFeatures)
	return queryDynamicRenderingFeatures[0].dynamicRendering == 1
end

function PhysicalDevice:GetMaxSampleCount()
	local props = self:GetProperties()
	local counts = bit.band(
		tonumber(props.limits.framebufferColorSampleCounts),
		tonumber(props.limits.framebufferDepthSampleCounts)
	)

	if bit.band(counts, 64) ~= 0 then return "64" end

	if bit.band(counts, 32) ~= 0 then return "32" end

	if bit.band(counts, 16) ~= 0 then return "16" end

	if bit.band(counts, 8) ~= 0 then return "8" end

	if bit.band(counts, 4) ~= 0 then return "4" end

	if bit.band(counts, 2) ~= 0 then return "2" end

	return "1"
end

return PhysicalDevice:Register()
