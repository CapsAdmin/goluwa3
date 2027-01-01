local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local pipeline_statistics = import("goluwa/render/vulkan/internal/pipeline_statistics.lua")
local system = import("goluwa/system.lua")
local RENDER_NOOP = _G.RENDER_NOOP or false
local Device = objects.CreateTemplate("vulkan_device")
Device.GetQueue = import("goluwa/render/vulkan/internal/queue.lua").New
local PhysicalDevice = import("goluwa/render/vulkan/internal/physical_device.lua")
-- how many threads can use the gpu besides the game
local THREAD_QUEUES = 4
local ConstCharArray = ffi.typeof("$[?]", ffi.typeof("const char*"))
local VkDescriptorBufferInfoArray = ffi.typeof("$[?]", vulkan.vk.VkDescriptorBufferInfo)
local VkDescriptorImageInfoArray = ffi.typeof("$[?]", vulkan.vk.VkDescriptorImageInfo)
local VkWriteDescriptorSetArray = ffi.typeof("$[?]", vulkan.vk.VkWriteDescriptorSet)
local image_layouts = {}

local function get_image_layout(name)
	local layout = image_layouts[name]

	if not layout then
		layout = vulkan.vk.e.VkImageLayout(name)
		image_layouts[name] = layout
	end

	return layout
end

local VkWriteAccelerationStructureKHR = ffi.typeof([[struct {
	uint32_t sType;
	void* pNext;
	uint32_t accelerationStructureCount;
	void* pAccelerationStructures;
}]])
local VkPhysicalDevicePipelineExecutablePropertiesFeaturesKHRBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDevicePipelineExecutablePropertiesFeaturesKHR)
local VkPhysicalDeviceMaintenance4FeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceMaintenance4Features)
local VkPhysicalDeviceSynchronization2FeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceSynchronization2Features)
local VkPhysicalDeviceVulkan11FeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceVulkan11Features)
local VkPhysicalDeviceShaderDemoteToHelperInvocationFeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceShaderDemoteToHelperInvocationFeaturesEXT)
local VkPhysicalDeviceExtendedDynamicStateFeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceExtendedDynamicStateFeaturesEXT)
local VkPhysicalDeviceExtendedDynamicState2FeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceExtendedDynamicState2FeaturesEXT)
local VkPhysicalDeviceExtendedDynamicState3FeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceExtendedDynamicState3FeaturesEXT)
local VkPhysicalDeviceDynamicRenderingFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceDynamicRenderingFeatures)
local VkPhysicalDeviceConditionalRenderingFeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceConditionalRenderingFeaturesEXT)
local VkPhysicalDeviceFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceFeatures)
local VkPhysicalDeviceVulkan12FeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceVulkan12Features)
local VkPhysicalDeviceFaultFeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceFaultFeaturesEXT)
local VkPhysicalDeviceRobustness2FeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceRobustness2FeaturesEXT)
local VkPhysicalDeviceAccelerationStructureFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceAccelerationStructureFeaturesKHR)
local VkPhysicalDeviceRayTracingPipelineFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceRayTracingPipelineFeaturesKHR)
local VkPhysicalDeviceRayQueryFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceRayQueryFeaturesKHR)
local VkPhysicalDevicePipelineBinaryFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDevicePipelineBinaryFeaturesKHR)
local VkPhysicalDeviceMaintenance5FeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceMaintenance5Features)
local VkPhysicalDeviceOpacityMicromapFeaturesEXTBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceOpacityMicromapFeaturesEXT)
local VkPhysicalDeviceClusterAccelerationStructureFeaturesNVBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceClusterAccelerationStructureFeaturesNV)
local VkRayTracingInvocationReorderFeaturesBoxes = {
	ext = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceRayTracingInvocationReorderFeaturesEXT),
	nv = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceRayTracingInvocationReorderFeaturesNV),
}
local RAY_REORDER_EXTENSIONS = {
	ext = "VK_EXT_ray_tracing_invocation_reorder",
	nv = "VK_NV_ray_tracing_invocation_reorder",
}
local VkDeviceQueueCreateInfoArray = ffi.typeof("$[?]", vulkan.vk.VkDeviceQueueCreateInfo)
local UInt32Array = ffi.typeof("uint32_t[?]")
local VkPhysicalDeviceFragmentShaderBarycentricFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceFragmentShaderBarycentricFeaturesKHR)
local VkPhysicalDeviceComputeShaderDerivativesFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceComputeShaderDerivativesFeaturesKHR)
local VkPhysicalDeviceShaderDemoteToHelperInvocationFeaturesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceShaderDemoteToHelperInvocationFeatures)
local VkDeviceBox = ffi.typeof("$[1]", vulkan.vk.VkDevice)

function Device.New(physical_device, extensions, graphicsQueueFamily, computeQueueFamily)
	local available_extensions = physical_device:GetAvailableDeviceExtensions()
	local finalExtensions = {}

	for _, ext in ipairs(extensions) do
		if table.has_value(available_extensions, ext) then
			table.insert(finalExtensions, ext)
		end
	end

	if table.has_value(available_extensions, "VK_KHR_portability_subset") then
		table.insert(finalExtensions, "VK_KHR_portability_subset")

		if not table.has_value(finalExtensions, "VK_KHR_get_physical_device_properties2") then
			if table.has_value(available_extensions, "VK_KHR_get_physical_device_properties2") then
				table.insert(finalExtensions, "VK_KHR_get_physical_device_properties2")
			end
		end
	end

	if table.has_value(available_extensions, "VK_KHR_dynamic_rendering") then
		table.insert(finalExtensions, "VK_KHR_dynamic_rendering")
	end

	if table.has_value(available_extensions, "VK_EXT_extended_dynamic_state3") then
		table.insert(finalExtensions, "VK_EXT_extended_dynamic_state3")
	end

	if table.has_value(available_extensions, "VK_EXT_scalar_block_layout") then
		table.insert(finalExtensions, "VK_EXT_scalar_block_layout")
	end

	if table.has_value(available_extensions, "VK_EXT_conditional_rendering") then
		table.insert(finalExtensions, "VK_EXT_conditional_rendering")
	end

	local pNextChain = nil
	local maintenance4Features = VkPhysicalDeviceMaintenance4FeaturesBox(
		vulkan.vk.s.PhysicalDeviceMaintenance4Features{
			sType = "physical_device_maintenance_4_features",
			pNext = nil,
			maintenance4 = 1,
		}
	)
	pNextChain = maintenance4Features
	local synchronization2Features = VkPhysicalDeviceSynchronization2FeaturesBox(
		vulkan.vk.s.PhysicalDeviceSynchronization2Features{
			sType = "physical_device_synchronization_2_features",
			pNext = pNextChain,
			synchronization2 = 1,
		}
	)
	pNextChain = synchronization2Features
	local availableVulkan11Features = physical_device:GetVulkan11Features()
	local vulkan11Features = VkPhysicalDeviceVulkan11FeaturesBox(
		vulkan.vk.s.PhysicalDeviceVulkan11Features{
			sType = "physical_device_vulkan_1_1_features",
			pNext = pNextChain,
			storageBuffer16BitAccess = availableVulkan11Features.storageBuffer16BitAccess,
			uniformAndStorageBuffer16BitAccess = availableVulkan11Features.uniformAndStorageBuffer16BitAccess,
			storagePushConstant16 = 0,
			storageInputOutput16 = 0,
			multiview = 0,
			multiviewGeometryShader = 0,
			multiviewTessellationShader = 0,
			variablePointersStorageBuffer = 0,
			variablePointers = 0,
			protectedMemory = 0,
			samplerYcbcrConversion = 0,
			shaderDrawParameters = availableVulkan11Features.shaderDrawParameters,
		}
	)
	pNextChain = vulkan11Features
	local demoteFeatures = VkPhysicalDeviceShaderDemoteToHelperInvocationFeaturesEXTBox(
		vulkan.vk.s.PhysicalDeviceShaderDemoteToHelperInvocationFeatures{
			sType = "physical_device_shader_demote_to_helper_invocation_features",
			pNext = pNextChain,
			shaderDemoteToHelperInvocation = 1,
		}
	)
	pNextChain = demoteFeatures
	local hasDynamicRenderingFeatures = physical_device:GetDynamicRenderingFeatures()
	local dynamicStateFeatures = physical_device:GetExtendedDynamicStateFeatures()
	local has_extended_dynamic_state = table.has_value(available_extensions, "VK_EXT_extended_dynamic_state") and
		dynamicStateFeatures.extendedDynamicState
	local has_extended_dynamic_state2 = table.has_value(available_extensions, "VK_EXT_extended_dynamic_state2") and
		dynamicStateFeatures.extendedDynamicState2
	local has_extended_dynamic_state3 = table.has_value(available_extensions, "VK_EXT_extended_dynamic_state3")
	local has_polygon_mode_dynamic_state = has_extended_dynamic_state3 and
		dynamicStateFeatures.extendedDynamicState3PolygonMode
	local has_depth_clamp_dynamic_state = has_extended_dynamic_state3 and
		dynamicStateFeatures.extendedDynamicState3DepthClampEnable
	local has_logic_op_dynamic_state = has_extended_dynamic_state2 and
		dynamicStateFeatures.extendedDynamicState2LogicOp
	local has_color_write_mask_dynamic_state = has_extended_dynamic_state3 and
		dynamicStateFeatures.extendedDynamicState3ColorWriteMask
	local has_logic_op_enable_dynamic_state = has_extended_dynamic_state3 and
		dynamicStateFeatures.extendedDynamicState3LogicOpEnable
	local has_color_blend_enable_dynamic_state = has_extended_dynamic_state3 and
		dynamicStateFeatures.extendedDynamicState3ColorBlendEnable
	local has_color_blend_equation_dynamic_state = has_extended_dynamic_state3 and
		dynamicStateFeatures.extendedDynamicState3ColorBlendEquation

	if RENDERDOC then
		has_logic_op_dynamic_state = false
		has_logic_op_enable_dynamic_state = false
	end

	if has_extended_dynamic_state then
		local extendedDynamicStateFeatures = VkPhysicalDeviceExtendedDynamicStateFeaturesEXTBox(
			vulkan.vk.s.PhysicalDeviceExtendedDynamicStateFeaturesEXT{
				sType = "physical_device_extended_dynamic_state_features_ext",
				pNext = pNextChain,
				extendedDynamicState = 1,
			}
		)
		pNextChain = extendedDynamicStateFeatures
	end

	if has_extended_dynamic_state2 then
		local extendedDynamicState2Features = VkPhysicalDeviceExtendedDynamicState2FeaturesEXTBox(
			vulkan.vk.s.PhysicalDeviceExtendedDynamicState2FeaturesEXT{
				sType = "physical_device_extended_dynamic_state_2_features_ext",
				pNext = pNextChain,
				extendedDynamicState2 = 1,
				extendedDynamicState2LogicOp = has_logic_op_dynamic_state and 1 or 0,
				extendedDynamicState2PatchControlPoints = 0,
			}
		)
		pNextChain = extendedDynamicState2Features
	end

	if has_extended_dynamic_state3 then
		local extendedDynamicState3Features = VkPhysicalDeviceExtendedDynamicState3FeaturesEXTBox(
			vulkan.vk.s.PhysicalDeviceExtendedDynamicState3FeaturesEXT{
				sType = "physical_device_extended_dynamic_state_3_features_ext",
				pNext = pNextChain,
				extendedDynamicState3TessellationDomainOrigin = 0,
				extendedDynamicState3DepthClampEnable = has_depth_clamp_dynamic_state and 1 or 0,
				extendedDynamicState3PolygonMode = has_polygon_mode_dynamic_state and 1 or 0,
				extendedDynamicState3RasterizationSamples = 0,
				extendedDynamicState3SampleMask = 0,
				extendedDynamicState3AlphaToCoverageEnable = 0,
				extendedDynamicState3AlphaToOneEnable = 0,
				extendedDynamicState3LogicOpEnable = has_logic_op_enable_dynamic_state and 1 or 0,
				extendedDynamicState3ColorBlendEnable = has_color_blend_enable_dynamic_state and 1 or 0,
				extendedDynamicState3ColorBlendEquation = has_color_blend_equation_dynamic_state and 1 or 0,
				extendedDynamicState3ColorWriteMask = has_color_write_mask_dynamic_state and 1 or 0,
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
		pNextChain = extendedDynamicState3Features
	end

	if hasDynamicRenderingFeatures then
		local dynamicRenderingFeatures = VkPhysicalDeviceDynamicRenderingFeaturesBox(
			vulkan.vk.s.PhysicalDeviceDynamicRenderingFeatures{
				sType = "physical_device_dynamic_rendering_features",
				pNext = pNextChain,
				dynamicRendering = 1,
			}
		)
		pNextChain = dynamicRenderingFeatures
	end

	local fragment_barycentric_supported = table.has_value(finalExtensions, "VK_KHR_fragment_shader_barycentric")
	local compute_derivatives_supported = table.has_value(finalExtensions, "VK_KHR_compute_shader_derivatives")

	if fragment_barycentric_supported then
		local barycentricFeatures = VkPhysicalDeviceFragmentShaderBarycentricFeaturesBox(
			vulkan.vk.s.PhysicalDeviceFragmentShaderBarycentricFeaturesKHR{
				sType = "physical_device_fragment_shader_barycentric_features_khr",
				pNext = pNextChain,
				fragmentShaderBarycentric = 1,
			}
		)
		pNextChain = barycentricFeatures
	end

	if compute_derivatives_supported then
		local computeDerivativesFeatures = VkPhysicalDeviceComputeShaderDerivativesFeaturesBox(
			vulkan.vk.s.PhysicalDeviceComputeShaderDerivativesFeaturesKHR{
				sType = "physical_device_compute_shader_derivatives_features_khr",
				pNext = pNextChain,
				computeDerivativeGroupQuads = 1,
				computeDerivativeGroupLinear = 1,
			}
		)
		pNextChain = computeDerivativesFeatures
	end

	if table.has_value(available_extensions, "VK_EXT_conditional_rendering") then
		local conditionalRenderingFeatures = VkPhysicalDeviceConditionalRenderingFeaturesEXTBox(
			vulkan.vk.s.PhysicalDeviceConditionalRenderingFeaturesEXT{
				sType = "physical_device_conditional_rendering_features_ext",
				pNext = pNextChain,
				conditionalRendering = 1,
				inheritedConditionalRendering = 0,
			}
		)
		pNextChain = conditionalRenderingFeatures
	end

	local physical_features = physical_device:GetFeatures()
	local enabled_features = VkPhysicalDeviceFeaturesBox()

	if physical_features.samplerAnisotropy == 1 then
		enabled_features[0].samplerAnisotropy = 1
	end

	if physical_features.dualSrcBlend == 1 then
		enabled_features[0].dualSrcBlend = 1
	end

	if physical_features.sampleRateShading == 1 then
		enabled_features[0].sampleRateShading = 1
	end

	if physical_features.shaderInt64 == 1 then
		enabled_features[0].shaderInt64 = 1
	end

	if physical_features.tessellationShader == 1 then
		enabled_features[0].tessellationShader = 1
	end

	if physical_features.fillModeNonSolid == 1 then
		enabled_features[0].fillModeNonSolid = 1
	end

	if physical_features.depthClamp == 1 then
		enabled_features[0].depthClamp = 1
	end

	if physical_features.multiDrawIndirect == 1 then
		enabled_features[0].multiDrawIndirect = 1
	end

	if physical_features.drawIndirectFirstInstance == 1 then
		enabled_features[0].drawIndirectFirstInstance = 1
	end

	if physical_features.depthBiasClamp == 1 then
		enabled_features[0].depthBiasClamp = 1
	end

	if physical_features.fragmentStoresAndAtomics == 1 then
		enabled_features[0].fragmentStoresAndAtomics = 1
	end

	if physical_features.independentBlend == 1 then
		enabled_features[0].independentBlend = 1
	end

	if physical_features.pipelineStatisticsQuery == 1 then
		enabled_features[0].pipelineStatisticsQuery = 1
	end

	local availableVulkan12Features = physical_device:GetVulkan12Features()
	local vulkan12Features = VkPhysicalDeviceVulkan12FeaturesBox(
		vulkan.vk.s.PhysicalDeviceVulkan12Features{
			sType = "physical_device_vulkan_1_2_features",
			pNext = pNextChain,
			scalarBlockLayout = 1,
			descriptorIndexing = 1,
			shaderSampledImageArrayNonUniformIndexing = 1,
			descriptorBindingPartiallyBound = 1,
			runtimeDescriptorArray = 1,
			descriptorBindingSampledImageUpdateAfterBind = 1,
			bufferDeviceAddress = 1,
			samplerMirrorClampToEdge = 0,
			drawIndirectCount = availableVulkan12Features.drawIndirectCount,
			storageBuffer8BitAccess = 0,
			uniformAndStorageBuffer8BitAccess = 0,
			storagePushConstant8 = 0,
			shaderBufferInt64Atomics = availableVulkan12Features.shaderBufferInt64Atomics,
			shaderSharedInt64Atomics = 0,
			shaderFloat16 = 0,
			shaderInt8 = 0,
			shaderInputAttachmentArrayDynamicIndexing = 0,
			shaderUniformTexelBufferArrayDynamicIndexing = 0,
			shaderStorageTexelBufferArrayDynamicIndexing = 0,
			shaderUniformBufferArrayNonUniformIndexing = 0,
			shaderStorageBufferArrayNonUniformIndexing = availableVulkan12Features.shaderStorageBufferArrayNonUniformIndexing,
			shaderStorageImageArrayNonUniformIndexing = 0,
			shaderInputAttachmentArrayNonUniformIndexing = 0,
			shaderUniformTexelBufferArrayNonUniformIndexing = 0,
			shaderStorageTexelBufferArrayNonUniformIndexing = 0,
			descriptorBindingUniformBufferUpdateAfterBind = 0,
			descriptorBindingStorageImageUpdateAfterBind = 0,
			descriptorBindingStorageBufferUpdateAfterBind = availableVulkan12Features.descriptorBindingStorageBufferUpdateAfterBind,
			descriptorBindingUniformTexelBufferUpdateAfterBind = 0,
			descriptorBindingStorageTexelBufferUpdateAfterBind = 0,
			descriptorBindingUpdateUnusedWhilePending = availableVulkan12Features.descriptorBindingUpdateUnusedWhilePending,
			descriptorBindingVariableDescriptorCount = 0,
			samplerFilterMinmax = 0,
			imagelessFramebuffer = 0,
			uniformBufferStandardLayout = 0,
			shaderSubgroupExtendedTypes = 0,
			separateDepthStencilLayouts = 0,
			hostQueryReset = 0,
			timelineSemaphore = 0,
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
	pNextChain = vulkan12Features
	local has_null_descriptor = false
	local robust_buffers = false

	if table.has_value(available_extensions, "VK_EXT_robustness2") then
		table.insert(finalExtensions, "VK_EXT_robustness2")
		local robustness2Features = physical_device:GetRobustness2Features()
		local validating = os.getenv("GOLUWA_VALIDATE") == "1"
		robust_buffers = validating and
			robustness2Features.robustBufferAccess2 == 1 and
			physical_features.robustBufferAccess == 1
		has_null_descriptor = robustness2Features.nullDescriptor == 1

		if robust_buffers then enabled_features[0].robustBufferAccess = 1 end

		if has_null_descriptor or robust_buffers then
			local enabledRobustness2Features = VkPhysicalDeviceRobustness2FeaturesEXTBox(
				vulkan.vk.s.PhysicalDeviceRobustness2FeaturesKHR{
					sType = "physical_device_robustness_2_features_ext",
					pNext = pNextChain,
					nullDescriptor = has_null_descriptor and 1 or 0,
					robustBufferAccess2 = robust_buffers and 1 or 0,
					robustImageAccess2 = 0,
				}
			)
			pNextChain = enabledRobustness2Features
		end

		if robust_buffers then
			logn(
				"[vulkan] robustBufferAccess2 on with validation (out of bounds buffer accesses read zero instead of faulting)"
			)
		end
	end

	if table.has_value(finalExtensions, "VK_EXT_device_fault") then
		pNextChain = VkPhysicalDeviceFaultFeaturesEXTBox(
			vulkan.vk.s.PhysicalDeviceFaultFeaturesEXT{
				sType = "physical_device_fault_features_ext",
				pNext = pNextChain,
				deviceFault = 1,
				deviceFaultVendorBinary = 0,
			}
		)
	end

	local pipeline_statistics_gpu = pipeline_statistics.GPUS[ffi.string(physical_device:GetProperties().deviceName)]
	local capture_pipeline_statistics = (
			pipeline_statistics.ENABLED or
			pipeline_statistics_gpu ~= nil
		)
		and
		table.has_value(available_extensions, "VK_KHR_pipeline_executable_properties")

	if capture_pipeline_statistics then
		table.insert(finalExtensions, "VK_KHR_pipeline_executable_properties")
		pNextChain = VkPhysicalDevicePipelineExecutablePropertiesFeaturesKHRBox(
			vulkan.vk.s.PhysicalDevicePipelineExecutablePropertiesFeaturesKHR{
				sType = "physical_device_pipeline_executable_properties_features_khr",
				pNext = pNextChain,
				pipelineExecutableInfo = 1,
			}
		)
	end

	-- compiled pipelines are stored by these, see pipeline_cache_job.lua
	local pipeline_binaries_supported = os.getenv("GOLUWA_NO_PIPELINE_BINARIES") ~= "1" and
		table.has_value(available_extensions, "VK_KHR_pipeline_binary") and
		table.has_value(available_extensions, "VK_KHR_maintenance5") and
		physical_device:GetPipelineBinaryFeatures().pipelineBinaries == 1

	local maintenance5_features = VkPhysicalDeviceMaintenance5FeaturesBox()
	local binary_features = VkPhysicalDevicePipelineBinaryFeaturesBox()

	if pipeline_binaries_supported then
		table.insert(finalExtensions, "VK_KHR_maintenance5")
		table.insert(finalExtensions, "VK_KHR_pipeline_binary")
		maintenance5_features[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MAINTENANCE_5_FEATURES
		maintenance5_features[0].pNext = pNextChain
		maintenance5_features[0].maintenance5 = 1
		binary_features[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PIPELINE_BINARY_FEATURES_KHR
		binary_features[0].pNext = maintenance5_features
		binary_features[0].pipelineBinaries = 1
		pNextChain = binary_features
	end

	local queueFamilies = {graphicsQueueFamily, computeQueueFamily}
	local queueCreateInfo = VkDeviceQueueCreateInfoArray(#queueFamilies)
	local family_properties = physical_device:GetQueueFamilyProperties()
	local queue_counts = {
		[graphicsQueueFamily] = math.min(2, family_properties[graphicsQueueFamily + 1].queueCount),
	}

	if computeQueueFamily then queue_counts[computeQueueFamily] = 1 end

	-- those that other threads can have, see Device:Share. They matter less than what is seen
	local thread_family, thread_queues = computeQueueFamily or graphicsQueueFamily, {}
	local queuePriority = ffi.new("float[?]", 2 + THREAD_QUEUES, 0.1)
	queuePriority[0], queuePriority[1] = 1, thread_family == graphicsQueueFamily and 1 or 0.1

	for _ = 1, THREAD_QUEUES do
		local index = queue_counts[thread_family]

		if index < family_properties[thread_family + 1].queueCount then
			table.insert(thread_queues, 1, index)
			queue_counts[thread_family] = index + 1
		end
	end

	local graphicsPriority = ffi.new("float[?]", 2 + THREAD_QUEUES, 1)

	for i, family in ipairs(queueFamilies) do
		queueCreateInfo[i - 1] = vulkan.vk.s.DeviceQueueCreateInfo{
			queueFamilyIndex = family,
			queueCount = queue_counts[family],
			pQueuePriorities = family == thread_family and queuePriority or graphicsPriority,
			flags = 0,
		}
	end

	if
		table.has_value(available_extensions, "VK_KHR_shader_demote_to_helper_invocation")
	then
		table.insert(finalExtensions, "VK_KHR_shader_demote_to_helper_invocation")
		local demoteFeatures = VkPhysicalDeviceShaderDemoteToHelperInvocationFeaturesBox(
			vulkan.vk.s.PhysicalDeviceShaderDemoteToHelperInvocationFeatures{
				sType = "physical_device_shader_demote_to_helper_invocation_features",
				pNext = pNextChain,
				shaderDemoteToHelperInvocation = 1,
			}
		)
		pNextChain = demoteFeatures
	end

	local no_ray_tracing = os.getenv("GOLUWA_NO_RAY_TRACING") == "1"
	local emulate_ray_query = os.getenv("GOLUWA_RAY_QUERY_EMULATE")
	local has_ray_tracing = not no_ray_tracing and
		emulate_ray_query ~= "1" and
		table.has_value(available_extensions, "VK_KHR_ray_tracing_pipeline")
	local ray_tracing_supported = false
	local ray_query_supported = false
	local ray_reorder
	local ray_reorder_features
	local opacity_micromap_supported = false
	local opacity_micromap_features
	local cluster_acceleration_structure_supported = false
	local cluster_acceleration_structure_features

	if has_ray_tracing then
		local rt_features = physical_device:GetRayTracingPipelineFeatures()
		local as_features = physical_device:GetAccelerationStructureFeatures()

		if rt_features.rayTracingPipeline == 1 and as_features.accelerationStructure == 1 then
			ray_tracing_supported = true
			table.insert(finalExtensions, "VK_KHR_ray_tracing_pipeline")
			local ray_tracing_pipeline_features = VkPhysicalDeviceRayTracingPipelineFeaturesBox(
				vulkan.vk.s.PhysicalDeviceRayTracingPipelineFeaturesKHR{
					sType = "physical_device_ray_tracing_pipeline_features_khr",
					pNext = pNextChain,
					rayTracingPipeline = 1,
					rayTracingPipelineShaderGroupHandleCaptureReplay = 0,
					rayTracingPipelineShaderGroupHandleCaptureReplayMixed = 0,
					rayTracingPipelineTraceRaysIndirect = 0,
					rayTraversalPrimitiveCulling = 0,
				}
			)
			pNextChain = ray_tracing_pipeline_features
			local acceleration_structure_features = VkPhysicalDeviceAccelerationStructureFeaturesBox(
				vulkan.vk.s.PhysicalDeviceAccelerationStructureFeaturesKHR{
					sType = "physical_device_acceleration_structure_features_khr",
					pNext = pNextChain,
					accelerationStructure = 1,
					accelerationStructureCaptureReplay = 0,
					accelerationStructureIndirectBuild = 0,
					accelerationStructureHostCommands = 0,
					descriptorBindingAccelerationStructureUpdateAfterBind = 0,
				}
			)
			pNextChain = acceleration_structure_features

			if table.has_value(finalExtensions, "VK_KHR_ray_query") then
				ray_query_supported = true
				local ray_query_features = VkPhysicalDeviceRayQueryFeaturesBox(
					vulkan.vk.s.PhysicalDeviceRayQueryFeaturesKHR{
						sType = "physical_device_ray_query_features_khr",
						pNext = pNextChain,
						rayQuery = 1,
					}
				)
				pNextChain = ray_query_features
			end

			if
				table.has_value(available_extensions, "VK_EXT_opacity_micromap") and
				physical_device:GetOpacityMicromapFeatures().micromap == 1
			then
				opacity_micromap_supported = true
				table.insert(finalExtensions, "VK_EXT_opacity_micromap")
				opacity_micromap_features = VkPhysicalDeviceOpacityMicromapFeaturesEXTBox()
				opacity_micromap_features[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_OPACITY_MICROMAP_FEATURES_EXT
				opacity_micromap_features[0].pNext = pNextChain
				opacity_micromap_features[0].micromap = 1
				pNextChain = opacity_micromap_features
			end

			if
				ray_query_supported and
				os.getenv("GOLUWA_NO_CLUSTER_AS") ~= "1" and
				table.has_value(available_extensions, "VK_NV_cluster_acceleration_structure") and
				physical_device:GetClusterAccelerationStructureFeatures().clusterAccelerationStructure == 1
			then
				cluster_acceleration_structure_supported = true
				table.insert(finalExtensions, "VK_NV_cluster_acceleration_structure")
				cluster_acceleration_structure_features = VkPhysicalDeviceClusterAccelerationStructureFeaturesNVBox()
				cluster_acceleration_structure_features[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_CLUSTER_ACCELERATION_STRUCTURE_FEATURES_NV
				cluster_acceleration_structure_features[0].pNext = pNextChain
				cluster_acceleration_structure_features[0].clusterAccelerationStructure = 1
				pNextChain = cluster_acceleration_structure_features
			end

			-- nvidia 615's EXT path hangs the gpu (Xid 109) in radiance_candidates on the same SPIR-V the NV path runs fine
			for _, vendor in ipairs({"nv", "ext"}) do
				if
					not ray_reorder and
					table.has_value(available_extensions, RAY_REORDER_EXTENSIONS[vendor]) and
					physical_device:GetRayTracingInvocationReorderFeatures(vendor).rayTracingInvocationReorder == 1
				then
					ray_reorder = vendor
					table.insert(finalExtensions, RAY_REORDER_EXTENSIONS[vendor])
					local reorder_features = VkRayTracingInvocationReorderFeaturesBoxes[vendor]()
					reorder_features[0].sType = vulkan.vk.VkStructureType["VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_RAY_TRACING_INVOCATION_REORDER_FEATURES_" .. vendor:upper()]
					reorder_features[0].pNext = pNextChain
					reorder_features[0].rayTracingInvocationReorder = 1
					pNextChain = reorder_features
					ray_reorder_features = reorder_features
				end
			end
		end
	end

	local ray_query_emulated = not ray_tracing_supported and
		not no_ray_tracing and
		(
			emulate_ray_query == "1" or
			emulate_ray_query == "auto"
		)

	if ray_query_emulated then ray_query_supported = true end

	local deviceExtensions = ConstCharArray(#finalExtensions)

	for i, ext in ipairs(finalExtensions) do
		deviceExtensions[i - 1] = ext
	end

	local deviceCreateInfo = vulkan.vk.s.DeviceCreateInfo{
		pNext = pNextChain,
		queueCreateInfoCount = #queueFamilies,
		pQueueCreateInfos = queueCreateInfo,
		enabledExtensionCount = #finalExtensions,
		ppEnabledExtensionNames = deviceExtensions,
		flags = 0,
		enabledLayerCount = 0,
		ppEnabledLayerNames = nil,
		pEnabledFeatures = enabled_features,
	}
	local ptr = VkDeviceBox()
	vulkan.assert(
		vulkan.lib.vkCreateDevice(physical_device.ptr[0], deviceCreateInfo, nil, ptr),
		"failed to create device"
	)
	local device = Device:CreateObject{
		ptr = ptr,
		enabled_extensions = finalExtensions,
		independent_blend = physical_features.independentBlend == 1,
		supports_depth_bias_clamp = enabled_features[0].depthBiasClamp == 1,
		fill_mode_non_solid_enabled = physical_features.fillModeNonSolid == 1,
		has_extended_dynamic_state = has_extended_dynamic_state,
		has_extended_dynamic_state2 = has_extended_dynamic_state2,
		has_extended_dynamic_state3 = has_extended_dynamic_state3,
		has_depth_clamp_dynamic_state = has_depth_clamp_dynamic_state,
		has_polygon_mode_dynamic_state = has_polygon_mode_dynamic_state,
		has_logic_op_dynamic_state = has_logic_op_dynamic_state,
		has_color_write_mask_dynamic_state = has_color_write_mask_dynamic_state,
		has_logic_op_enable_dynamic_state = has_logic_op_enable_dynamic_state,
		has_color_blend_enable_dynamic_state = has_color_blend_enable_dynamic_state,
		has_color_blend_equation_dynamic_state = has_color_blend_equation_dynamic_state,
		nullDescriptorEnabled = has_null_descriptor,
		robust_buffers = robust_buffers,
		last_submission_serial = 0,
		completed_submission_serial = 0,
		deferred_releases = {},
		frame_releases = {},
		recording_frame = false,
		physical_device = physical_device,
		extensions = finalExtensions,
		ray_tracing_supported = ray_tracing_supported,
		ray_query_supported = ray_query_supported,
		ray_query_emulated = ray_query_emulated,
		acceleration_structure_supported = ray_tracing_supported or ray_query_emulated,
		ray_reorder = ray_reorder,
		opacity_micromap_supported = opacity_micromap_supported,
		cluster_acceleration_structure_supported = cluster_acceleration_structure_supported,
		buffer_int64_atomics_supported = availableVulkan12Features.shaderBufferInt64Atomics == 1,
		visibility_buffer_supported = fragment_barycentric_supported and
			compute_derivatives_supported and
			availableVulkan12Features.shaderBufferInt64Atomics == 1,
		pipeline_binaries_supported = pipeline_binaries_supported,
		capture_pipeline_statistics = capture_pipeline_statistics,
		pipeline_statistics_gpu = pipeline_statistics_gpu,
		queue_family_count = #queueFamilies,
		queue_family_indices = UInt32Array(#queueFamilies, queueFamilies),
		thread_family = thread_family,
		thread_queues = thread_queues,
	}
	device.vkSetDebugUtilsObjectNameEXT = device:TryGetExtension("vkSetDebugUtilsObjectNameEXT")
	device.vkSetDebugUtilsObjectTagEXT = device:TryGetExtension("vkSetDebugUtilsObjectTagEXT")

	if has_extended_dynamic_state then
		vulkan.ext.vkCmdSetPrimitiveTopologyEXT = device:TryGetExtension("vkCmdSetPrimitiveTopologyEXT")
		vulkan.ext.vkCmdSetCullModeEXT = device:TryGetExtension("vkCmdSetCullModeEXT")
		vulkan.ext.vkCmdSetFrontFaceEXT = device:TryGetExtension("vkCmdSetFrontFaceEXT")
		vulkan.ext.vkCmdSetDepthTestEnableEXT = device:TryGetExtension("vkCmdSetDepthTestEnableEXT")
		vulkan.ext.vkCmdSetDepthWriteEnableEXT = device:TryGetExtension("vkCmdSetDepthWriteEnableEXT")
		vulkan.ext.vkCmdSetDepthCompareOpEXT = device:TryGetExtension("vkCmdSetDepthCompareOpEXT")
		vulkan.ext.vkCmdSetStencilTestEnableEXT = device:TryGetExtension("vkCmdSetStencilTestEnableEXT")
		vulkan.ext.vkCmdSetStencilOpEXT = device:TryGetExtension("vkCmdSetStencilOpEXT")
	end

	if has_extended_dynamic_state2 then
		vulkan.ext.vkCmdSetDepthBiasEnableEXT = device:TryGetExtension("vkCmdSetDepthBiasEnableEXT")
		vulkan.ext.vkCmdSetPrimitiveRestartEnableEXT = device:TryGetExtension("vkCmdSetPrimitiveRestartEnableEXT")
		vulkan.ext.vkCmdSetRasterizerDiscardEnableEXT = device:TryGetExtension("vkCmdSetRasterizerDiscardEnableEXT")

		if has_logic_op_dynamic_state then
			vulkan.ext.vkCmdSetLogicOpEXT = device:TryGetExtension("vkCmdSetLogicOpEXT")
		end
	end

	if has_extended_dynamic_state3 then
		if has_color_blend_enable_dynamic_state then
			vulkan.ext.vkCmdSetColorBlendEnableEXT = device:TryGetExtension("vkCmdSetColorBlendEnableEXT")
		end

		if has_color_blend_equation_dynamic_state then
			vulkan.ext.vkCmdSetColorBlendEquationEXT = device:TryGetExtension("vkCmdSetColorBlendEquationEXT")
		end

		if has_depth_clamp_dynamic_state then
			vulkan.ext.vkCmdSetDepthClampEnableEXT = device:TryGetExtension("vkCmdSetDepthClampEnableEXT")
		end

		if has_logic_op_enable_dynamic_state then
			vulkan.ext.vkCmdSetLogicOpEnableEXT = device:TryGetExtension("vkCmdSetLogicOpEnableEXT")
		end

		if has_color_write_mask_dynamic_state then
			vulkan.ext.vkCmdSetColorWriteMaskEXT = device:TryGetExtension("vkCmdSetColorWriteMaskEXT")
		end

		if has_polygon_mode_dynamic_state then
			vulkan.ext.vkCmdSetPolygonModeEXT = device:TryGetExtension("vkCmdSetPolygonModeEXT")
		end
	end

	if table.has_value(finalExtensions, "VK_EXT_conditional_rendering") then
		vulkan.ext.vkCmdBeginConditionalRenderingEXT = device:TryGetExtension("vkCmdBeginConditionalRenderingEXT")
		vulkan.ext.vkCmdEndConditionalRenderingEXT = device:TryGetExtension("vkCmdEndConditionalRenderingEXT")
	end

	return device
end

-- what another thread has to know about a device for compute
local SHARED = {
	"pipeline_binaries_supported",
	"supports_depth_bias_clamp",
	"nullDescriptorEnabled",
	"independent_blend",
	"ray_tracing_supported",
	"ray_query_supported",
	"ray_query_emulated",
	"ray_reorder",
	"opacity_micromap_supported",
	"cluster_acceleration_structure_supported",
	"buffer_int64_atomics_supported",
	"enabled_extensions",
}

-- what Device.Adopt makes this device of on another thread, with a queue that nothing else uses until Unshare, or nil if there is none left. The
-- device has to stay until then
function Device:Share()
	local queue = table.remove(self.thread_queues)

	if not queue then return end

	local fields = {}

	for _, name in ipairs(SHARED) do
		fields[name] = self[name]
	end

	return {
		device = tonumber(ffi.cast("uintptr_t", self.ptr[0])),
		physical_device = tonumber(ffi.cast("uintptr_t", self.physical_device.ptr[0])),
		family = self.thread_family,
		queue = queue,
		fields = fields,
	}
end

function Device:Unshare(shared)
	table.insert(self.thread_queues, shared.queue)
end

function Device.Adopt(shared)
	local ptr = VkDeviceBox()
	ptr[0] = ffi.cast(vulkan.vk.VkDevice, shared.device)
	local device = Device:CreateObject{
		ptr = ptr,
		is_adopted = true,
		physical_device = PhysicalDevice.New(ffi.cast(vulkan.vk.VkPhysicalDevice, shared.physical_device)),
		last_submission_serial = 0,
		completed_submission_serial = 0,
		deferred_releases = {},
		frame_releases = {},
		recording_frame = false,
		queue_family_count = 1,
		queue_family_indices = UInt32Array(1, shared.family),
		thread_queues = {},
	}

	for name, value in pairs(shared.fields) do
		device[name] = value
	end

	device.extensions = device.enabled_extensions
	device.queue = device:GetQueue(shared.family, shared.queue)
	return device
end

function Device:AllocateSubmissionSerial()
	self.last_submission_serial = (self.last_submission_serial or 0) + 1
	return self.last_submission_serial
end

function Device:GetCompletedSubmissionSerial()
	return self.completed_submission_serial or 0
end

function Device:DeferRelease(callback, serial)
	if not callback then return end

	-- the frame being recorded may already use what is released, and it is submitted only at its end
	if not serial and self.recording_frame then
		table.insert(self.frame_releases, callback)
		return
	end

	serial = serial or self.last_submission_serial or 0

	if serial <= (self.completed_submission_serial or 0) then
		callback()
		return
	end

	self.deferred_releases = self.deferred_releases or {}
	table.insert(self.deferred_releases, {serial = serial, callback = callback})
end

-- the driver reads shader modules and layouts until a pipeline create returns, so while one compiles on a worker they are released after it
function Device:DeferPipelineRelease(callback)
	local cache = self.pipeline_cache

	if cache and cache:IsValid() and cache:HasJobsInFlight() then
		table.insert(cache.held_releases, callback)
		return
	end

	self:DeferRelease(callback)
end

-- a collection that lets go of hundreds of resources at once queues them all here, and vkFreeMemory is slow,
-- so a flush that is not forced stops after a budget and leaves the rest for the next one
local FLUSH_BUDGET = 0.002

function Device:FlushDeferredReleases(force)
	local deferred = self.deferred_releases

	if not deferred or not deferred[1] then return end

	local completed = force and math.huge or (self.completed_submission_serial or 0)
	local pending = {}
	local ready = {}

	for i = 1, #deferred do
		local entry = deferred[i]

		if entry.serial <= completed then
			ready[#ready + 1] = entry
		else
			pending[#pending + 1] = entry
		end
	end

	local deadline = not force and system.GetTime() + FLUSH_BUDGET
	local done = #ready

	for i = 1, #ready do
		ready[i].callback()

		if deadline and system.GetTime() > deadline then
			done = i

			break
		end
	end

	for i = done + 1, #ready do
		pending[#pending + 1] = ready[i]
	end

	self.deferred_releases = pending
end

function Device:BeginRecordingFrame()
	self.recording_frame = true
end

function Device:EndRecordingFrame()
	self.recording_frame = false
	local releases = self.frame_releases

	if not releases[1] then return end

	local serial = self.last_submission_serial

	for i = 1, #releases do
		table.insert(self.deferred_releases, {serial = serial, callback = releases[i]})
		releases[i] = nil
	end
end

function Device:MarkSubmissionCompleted(serial)
	if not serial then return end

	if serial > (self.completed_submission_serial or 0) then
		self.completed_submission_serial = serial
		self:FlushDeferredReleases()
	end
end

function Device:OnRemove()
	if self.is_adopted then
		vulkan.lib.vkQueueWaitIdle(self.queue.ptr[0])
	elseif not RENDER_NOOP then
		vulkan.lib.vkDeviceWaitIdle(self.ptr[0])
	end

	self.completed_submission_serial = math.huge
	self:FlushDeferredReleases(true)

	if not self.is_adopted then vulkan.lib.vkDestroyDevice(self.ptr[0], nil) end
end

function Device:TryGetExtension(name)
	local func_ptr = vulkan.lib.vkGetDeviceProcAddr(self.ptr[0], name)

	if func_ptr == nil then return nil end

	return ffi.cast(vulkan.vk["PFN_" .. name], func_ptr)
end

function Device:GetExtension(name)
	local func_ptr = self:TryGetExtension(name)

	if func_ptr == nil then
		error("device extension function not found: " .. name, 2)
	end

	return func_ptr
end

function Device:WaitIdle()
	if RENDER_NOOP then return end

	-- the others are not ours
	if self.is_adopted then
		vulkan.lib.vkQueueWaitIdle(self.queue.ptr[0])
		self:FlushDeferredReleases(true)
		return
	end

	-- vkDeviceWaitIdle needs every queue externally synchronized, including the one the frame pacer's present thread owns
	if self.present_thread then self.present_thread:Pause() end

	vulkan.lib.vkDeviceWaitIdle(self.ptr[0])

	if self.present_thread then self.present_thread:Resume() end

	self:FlushDeferredReleases(true)
end

function Device:SetObjectName(handle, object_type, name)
	if not self.vkSetDebugUtilsObjectNameEXT or not handle or not name or name == "" then
		return false
	end

	local info = vulkan.vk.s.DebugUtilsObjectNameInfoEXT{
		sType = "debug_utils_object_name_info_ext",
		objectType = object_type,
		objectHandle = ffi.cast("uint64_t", handle),
		pObjectName = name,
	}
	vulkan.assert(
		self.vkSetDebugUtilsObjectNameEXT(self.ptr[0], info),
		"failed to set vulkan debug object name"
	)
	return true
end

local function intern_object_tag_name(self, tag_name)
	if type(tag_name) == "number" then return tag_name end

	if type(tag_name) ~= "string" or tag_name == "" then return nil end

	self.object_tag_name_ids = self.object_tag_name_ids or {}
	self.next_object_tag_name_id = self.next_object_tag_name_id or 1
	local resolved = self.object_tag_name_ids[tag_name]

	if resolved then return resolved end

	resolved = self.next_object_tag_name_id
	self.object_tag_name_ids[tag_name] = resolved
	self.next_object_tag_name_id = resolved + 1
	return resolved
end

function Device:SetObjectTag(handle, object_type, tag_name, tag_data, tag_size)
	if not self.vkSetDebugUtilsObjectTagEXT or not handle or tag_data == nil then
		return false
	end

	local resolved_tag_name = intern_object_tag_name(self, tag_name)

	if not resolved_tag_name then return false end

	local tag_ptr = tag_data
	local tag_storage = nil

	if type(tag_data) == "string" then
		tag_size = #tag_data

		if tag_size == 0 then return false end

		tag_storage = ffi.new("uint8_t[?]", tag_size)
		ffi.copy(tag_storage, tag_data, tag_size)
		tag_ptr = tag_storage
	elseif tag_size == nil and type(tag_data) == "cdata" then
		tag_size = ffi.sizeof(tag_data)
	end

	if not tag_size or tag_size <= 0 then return false end

	local info = vulkan.vk.s.DebugUtilsObjectTagInfoEXT{
		sType = "debug_utils_object_tag_info_ext",
		objectType = object_type,
		objectHandle = ffi.cast("uint64_t", handle),
		tagName = resolved_tag_name,
		tagSize = tag_size,
		pTag = ffi.cast("const void*", tag_ptr),
	}
	vulkan.assert(
		self.vkSetDebugUtilsObjectTagEXT(self.ptr[0], info),
		"failed to set vulkan debug object tag"
	)
	return true
end

function Device:SetObjectStringTag(handle, object_type, tag_name, value)
	if not value or value == "" then return false end

	return self:SetObjectTag(handle, object_type, tag_name, value, #value)
end

local descriptor_buffer_info = VkDescriptorBufferInfoArray(1)
local descriptor_image_info = VkDescriptorImageInfoArray(1)
local descriptor_write = VkWriteDescriptorSetArray(1)

function Device:UpdateDescriptorSet(type, descriptorSet, binding_index, ...)
	if type == "acceleration_structure_khr" and self.ray_query_emulated then
		local buffer = (...).buffer
		return self:UpdateDescriptorSet("storage_buffer", descriptorSet, binding_index, buffer, buffer.size)
	end

	local descriptor_info = nil
	local pBufferInfo = nil
	local pImageInfo = nil

	if
		type == "uniform_buffer" or
		type == "uniform_buffer_dynamic" or
		type == "storage_buffer" or
		type == "storage_buffer_dynamic"
	then
		local buffer, range = ...

		if not range then
			logn("DEBUG: BUFFER UPDATE WITH NIL RANGE for " .. tostring(buffer))
		end

		local info = descriptor_buffer_info
		info[0].buffer = buffer.ptr[0]
		info[0].offset = 0
		info[0].range = range or buffer.size
		descriptor_info = info
		pBufferInfo = info
	elseif
		type == "storage_image" or
		type == "sampled_image" or
		type == "combined_image_sampler"
	then
		local info = descriptor_image_info

		if type == "storage_image" then
			local imageView = assert(...)
			local view_handle = (imageView:IsValid() and imageView.ptr) and imageView.ptr[0] or nil
			info[0].sampler = nil
			info[0].imageView = view_handle
			info[0].imageLayout = vulkan.vk.e.VkImageLayout("general")
		elseif type == "sampled_image" then
			local imageView, fallback_view, image_layout = ...
			local view_handle = (imageView and imageView:IsValid() and imageView.ptr) and imageView.ptr[0] or nil

			if view_handle == nil and not self.nullDescriptorEnabled and fallback_view then
				view_handle = fallback_view.ptr and fallback_view.ptr[0]
			end

			info[0].sampler = nil
			info[0].imageView = view_handle
			info[0].imageLayout = vulkan.vk.e.VkImageLayout(image_layout or "shader_read_only_optimal")
		else
			local imageView, sampler, fallback_view, fallback_sampler, image_layout = ...
			local view_handle = (imageView:IsValid() and imageView.ptr) and imageView.ptr[0] or nil
			local sampler_handle = (sampler:IsValid() and sampler.ptr) and sampler.ptr[0] or nil

			if
				(
					view_handle == nil or
					sampler_handle == nil
				)
				and
				not self.nullDescriptorEnabled and
				fallback_view
			then
				view_handle = view_handle or (fallback_view.ptr and fallback_view.ptr[0])
				sampler_handle = sampler_handle or
					(
						fallback_sampler and
						fallback_sampler.ptr and
						fallback_sampler.ptr[0]
					)
			end

			info[0].sampler = sampler_handle
			info[0].imageView = view_handle
			info[0].imageLayout = vulkan.vk.e.VkImageLayout(image_layout or "shader_read_only_optimal")
		end

		descriptor_info = info
		pImageInfo = info
	elseif type == "sampler" then
		local info = descriptor_image_info
		local sampler, fallback_sampler = ...
		local sampler_handle = (sampler and sampler:IsValid() and sampler.ptr) and sampler.ptr[0] or nil

		if sampler_handle == nil and not self.nullDescriptorEnabled and fallback_sampler then
			sampler_handle = fallback_sampler.ptr and fallback_sampler.ptr[0]
		end

		info[0].sampler = sampler_handle
		info[0].imageView = nil
		info[0].imageLayout = vulkan.vk.e.VkImageLayout("undefined")
		descriptor_info = info
		pImageInfo = info
	elseif type == "acceleration_structure_khr" then
		local acceleration_structure = ...

		if not self.acceleration_structure_handles then
			self.acceleration_structure_handles = ffi.new("uint64_t[1]")
			self.acceleration_structure_info_array = VkWriteAccelerationStructureKHR()
			self.acceleration_structure_info_array.sType = 1000150007
			self.acceleration_structure_info_array.pNext = nil
			self.acceleration_structure_info_array.accelerationStructureCount = 1
			self.acceleration_structure_info_array.pAccelerationStructures = self.acceleration_structure_handles
		end

		local handle = acceleration_structure and
			acceleration_structure.ptr and
			acceleration_structure.ptr[0]
		self.acceleration_structure_handles[0] = handle and ffi.cast("uint64_t", handle) or 0
		descriptor_info = self.acceleration_structure_info_array
	else
		error("unsupported descriptor type: " .. tostring(type))
	end

	local descriptorWrites = descriptor_write
	descriptorWrites[0].sType = vulkan.vk.e.VkStructureType("write_descriptor_set")
	descriptorWrites[0].dstSet = descriptorSet.ptr[0]
	descriptorWrites[0].dstBinding = binding_index
	descriptorWrites[0].dstArrayElement = 0
	descriptorWrites[0].descriptorType = vulkan.vk.e.VkDescriptorType(type)
	descriptorWrites[0].descriptorCount = 1
	descriptorWrites[0].pBufferInfo = pBufferInfo
	descriptorWrites[0].pImageInfo = pImageInfo

	if type == "acceleration_structure_khr" then
		descriptorWrites[0].pNext = self.acceleration_structure_info_array
	else
		descriptorWrites[0].pNext = nil
	end

	vulkan.lib.vkUpdateDescriptorSets(self.ptr[0], 1, descriptorWrites, 0, nil)
end

function Device:GetDescriptorType(type)
	if type == "acceleration_structure_khr" and self.ray_query_emulated then
		return "storage_buffer"
	end

	return type
end

function Device:UpdateDescriptorSetBufferArray(descriptorSet, binding_index, buffer_infos, count)
	local infoArray = VkDescriptorBufferInfoArray(count)

	for i = 1, count do
		local info = buffer_infos[i]
		infoArray[i - 1].buffer = info.buffer.ptr[0]
		infoArray[i - 1].offset = info.offset
		infoArray[i - 1].range = info.range
	end

	local descriptorWrites = VkWriteDescriptorSetArray(1)
	descriptorWrites[0].sType = vulkan.vk.e.VkStructureType("write_descriptor_set")
	descriptorWrites[0].pNext = nil
	descriptorWrites[0].dstSet = descriptorSet.ptr[0]
	descriptorWrites[0].dstBinding = binding_index
	descriptorWrites[0].dstArrayElement = 0
	descriptorWrites[0].descriptorType = vulkan.vk.e.VkDescriptorType("storage_buffer")
	descriptorWrites[0].descriptorCount = count
	descriptorWrites[0].pBufferInfo = infoArray
	descriptorWrites[0].pImageInfo = nil
	vulkan.lib.vkUpdateDescriptorSets(self.ptr[0], 1, descriptorWrites, 0, nil)
end

function Device:UpdateDescriptorSetArray(
	descriptorSet,
	binding_index,
	texture_array,
	fallback_view,
	fallback_sampler,
	override_count,
	first_index
)
	first_index = first_index or 0
	local count = override_count or #texture_array

	if count == 0 then return end

	local imageInfoArray = VkDescriptorImageInfoArray(count)
	local fallback_view_handle = fallback_view and fallback_view.ptr and fallback_view.ptr[0]
	local fallback_sampler_handle = fallback_sampler and fallback_sampler.ptr and fallback_sampler.ptr[0]

	for i = 1, count do
		local tex = texture_array[first_index + i]
		local view_handle = nil
		local sampler_handle = nil

		if type(tex) == "table" and tex.view and type(tex.view.ptr) == "cdata" then
			if tex.view:IsValid() and tex.view.ptr[0] ~= nil then
				local view_ptr = tex.view.ptr
				local sampler_ptr = tex.sampler and tex.sampler.ptr

				if view_ptr ~= nil and view_ptr[0] ~= nil then
					view_handle = view_ptr[0]
				end

				if type(sampler_ptr) == "cdata" and sampler_ptr ~= nil and sampler_ptr[0] ~= nil then
					if not tex.sampler or tex.sampler:IsValid() then
						sampler_handle = sampler_ptr[0]
					end
				end
			end
		end

		if (view_handle == nil or sampler_handle == nil) and not self.nullDescriptorEnabled then
			view_handle = view_handle or fallback_view_handle
			sampler_handle = sampler_handle or fallback_sampler_handle
		end

		imageInfoArray[i - 1].sampler = sampler_handle
		imageInfoArray[i - 1].imageView = view_handle
		imageInfoArray[i - 1].imageLayout = get_image_layout(type(tex) == "table" and tex.layout or "shader_read_only_optimal")
	end

	local descriptorWrites = VkWriteDescriptorSetArray(1)
	descriptorWrites[0].sType = vulkan.vk.e.VkStructureType("write_descriptor_set")
	descriptorWrites[0].dstSet = descriptorSet.ptr[0]
	descriptorWrites[0].dstBinding = binding_index
	descriptorWrites[0].dstArrayElement = first_index
	descriptorWrites[0].descriptorType = vulkan.vk.e.VkDescriptorType("combined_image_sampler")
	descriptorWrites[0].descriptorCount = count
	descriptorWrites[0].pImageInfo = imageInfoArray
	vulkan.lib.vkUpdateDescriptorSets(self.ptr[0], 1, descriptorWrites, 0, nil)
end

function Device:UpdateSampledImageDescriptorSetArray(
	descriptorSet,
	binding_index,
	view_array,
	fallback_view,
	override_count,
	first_index
)
	first_index = first_index or 0
	local count = override_count or #view_array

	if count == 0 then return end

	local imageInfoArray = VkDescriptorImageInfoArray(count)
	local fallback_view_handle = fallback_view and fallback_view.ptr and fallback_view.ptr[0]

	for i = 1, count do
		local entry = view_array[first_index + i]
		local view_handle = nil

		if type(entry) == "table" and entry.view and type(entry.view.ptr) == "cdata" then
			if entry.view:IsValid() and entry.view.ptr[0] ~= nil then
				local view_ptr = entry.view.ptr

				if view_ptr ~= nil and view_ptr[0] ~= nil then
					view_handle = view_ptr[0]
				end
			end
		end

		if view_handle == nil and not self.nullDescriptorEnabled then
			view_handle = fallback_view_handle
		end

		imageInfoArray[i - 1].sampler = nil
		imageInfoArray[i - 1].imageView = view_handle
		imageInfoArray[i - 1].imageLayout = vulkan.vk.e.VkImageLayout("shader_read_only_optimal")
	end

	local descriptorWrites = VkWriteDescriptorSetArray(1)
	descriptorWrites[0].sType = vulkan.vk.e.VkStructureType("write_descriptor_set")
	descriptorWrites[0].dstSet = descriptorSet.ptr[0]
	descriptorWrites[0].dstBinding = binding_index
	descriptorWrites[0].dstArrayElement = first_index
	descriptorWrites[0].descriptorType = vulkan.vk.e.VkDescriptorType("sampled_image")
	descriptorWrites[0].descriptorCount = count
	descriptorWrites[0].pImageInfo = imageInfoArray
	vulkan.lib.vkUpdateDescriptorSets(self.ptr[0], 1, descriptorWrites, 0, nil)
end

function Device:UpdateSamplerDescriptorSetArray(
	descriptorSet,
	binding_index,
	sampler_array,
	fallback_sampler,
	override_count,
	first_index
)
	first_index = first_index or 0
	local count = override_count or #sampler_array

	if count == 0 then return end

	local imageInfoArray = VkDescriptorImageInfoArray(count)
	local fallback_sampler_handle = fallback_sampler and fallback_sampler.ptr and fallback_sampler.ptr[0]

	for i = 1, count do
		local entry = sampler_array[first_index + i]
		local sampler_handle = nil

		if type(entry) == "table" and entry.sampler and type(entry.sampler.ptr) == "cdata" then
			if entry.sampler:IsValid() and entry.sampler.ptr[0] ~= nil then
				sampler_handle = entry.sampler.ptr[0]
			end
		end

		if sampler_handle == nil and not self.nullDescriptorEnabled then
			sampler_handle = fallback_sampler_handle
		end

		imageInfoArray[i - 1].sampler = sampler_handle
		imageInfoArray[i - 1].imageView = nil
		imageInfoArray[i - 1].imageLayout = vulkan.vk.e.VkImageLayout("undefined")
	end

	local descriptorWrites = VkWriteDescriptorSetArray(1)
	descriptorWrites[0].sType = vulkan.vk.e.VkStructureType("write_descriptor_set")
	descriptorWrites[0].dstSet = descriptorSet.ptr[0]
	descriptorWrites[0].dstBinding = binding_index
	descriptorWrites[0].dstArrayElement = first_index
	descriptorWrites[0].descriptorType = vulkan.vk.e.VkDescriptorType("sampler")
	descriptorWrites[0].descriptorCount = count
	descriptorWrites[0].pImageInfo = imageInfoArray
	vulkan.lib.vkUpdateDescriptorSets(self.ptr[0], 1, descriptorWrites, 0, nil)
end

function Device:GetImageMemoryRequirements(image)
	local memRequirements = vulkan.vk.VkMemoryRequirements()
	vulkan.lib.vkGetImageMemoryRequirements(self.ptr[0], image.ptr[0], memRequirements)
	return memRequirements
end

function Device:GetBufferMemoryRequirements(buffer)
	local memRequirements = vulkan.vk.VkMemoryRequirements()
	vulkan.lib.vkGetBufferMemoryRequirements(self.ptr[0], buffer.ptr[0], memRequirements)
	return memRequirements
end

return Device:Register()
