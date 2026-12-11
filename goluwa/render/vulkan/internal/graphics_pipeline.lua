local startup = import("goluwa/startup.lua")
local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local pipeline_names = import("goluwa/render/vulkan/internal/pipeline_names.lua")
local pipeline_statistics = import("goluwa/render/vulkan/internal/pipeline_statistics.lua")
local ShaderModule = import("goluwa/render/vulkan/internal/shader_module.lua")
local GraphicsPipeline = objects.CreateTemplate("vulkan_graphics_pipeline")
local EnumArray = ffi.typeof("uint32_t[?]")
local VkVertexInputBindingDescriptionArray = ffi.typeof("$[?]", vulkan.vk.VkVertexInputBindingDescription)
local VkVertexInputAttributeDescriptionArray = ffi.typeof("$[?]", vulkan.vk.VkVertexInputAttributeDescription)
local VkPipelineColorBlendAttachmentStateArray = ffi.typeof("$[?]", vulkan.vk.VkPipelineColorBlendAttachmentState)
local VkGraphicsPipelineCreateInfoBox = ffi.typeof("$[1]", vulkan.vk.VkGraphicsPipelineCreateInfo)
local VkPipelineBox = ffi.typeof("$[1]", vulkan.vk.VkPipeline)

local function start(self)
	if self.__removed then return end

	self.started = true

	for _, stage in ipairs(self.config.shaderModules) do
		self.err = self.err or stage.module:GetError()
	end

	if self.err then return end

	local device, config, render_passes, pipelineLayout = self.device, self.config, self.render_passes, self.pipeline_layout
	local stageArrayType = ffi.typeof("$ [" .. #config.shaderModules .. "]", vulkan.vk.VkPipelineShaderStageCreateInfo)
	local shaderStagesArray = ffi.new(stageArrayType)
	local isMeshPipeline = false

	for i, stage in ipairs(config.shaderModules) do
		local stage_bits = vulkan.vk.e.VkShaderStageFlagBits(stage.type)

		if
			tonumber(ffi.cast("uint32_t", stage_bits)) == tonumber(vulkan.vk.VkShaderStageFlagBits.VK_SHADER_STAGE_MESH_BIT_EXT) or
			tonumber(ffi.cast("uint32_t", stage_bits)) == tonumber(vulkan.vk.VkShaderStageFlagBits.VK_SHADER_STAGE_TASK_BIT_EXT)
		then
			isMeshPipeline = true
		end

		shaderStagesArray[i - 1] = vulkan.vk.s.PipelineShaderStageCreateInfo{
			stage = stage_bits,
			module = stage.module.ptr[0],
			pName = "main",
			flags = 0,
		}
	end

	local vertexInputInfo = nil
	local bindingArray = nil
	local attributeArray = nil
	local inputAssembly = nil
	local tessellationState = nil

	if not isMeshPipeline then
		local bindingCount = 0
		local attributeCount = 0

		if config.vertexBindings then
			bindingCount = #config.vertexBindings
			bindingArray = VkVertexInputBindingDescriptionArray(bindingCount)

			for i, binding in ipairs(config.vertexBindings) do
				bindingArray[i - 1].binding = binding.binding
				bindingArray[i - 1].stride = binding.stride
				bindingArray[i - 1].inputRate = vulkan.vk.e.VkVertexInputRate(binding.input_rate or "vertex")
			end
		end

		local vertex_attributes = config.vertexAttributes

		for _, stage in ipairs(config.shaderModules) do
			-- slang leaves inputs the shader never reads out of the interface, so feeding them only draws a performance warning
			if stage.type == "vertex" and vertex_attributes then
				local consumed = stage.module:GetInputLocations()
				local used = {}

				for _, attribute in ipairs(vertex_attributes) do
					if consumed[attribute.location] then used[#used + 1] = attribute end
				end

				vertex_attributes = used
			end
		end

		if vertex_attributes then
			attributeCount = #vertex_attributes
			attributeArray = VkVertexInputAttributeDescriptionArray(attributeCount)

			for i, attr in ipairs(vertex_attributes) do
				attributeArray[i - 1].location = attr.location
				attributeArray[i - 1].binding = attr.binding
				attributeArray[i - 1].format = vulkan.vk.e.VkFormat(attr.format)
				attributeArray[i - 1].offset = attr.offset
			end
		end

		vertexInputInfo = vulkan.vk.s.PipelineVertexInputStateCreateInfo{
			vertexBindingDescriptionCount = bindingCount,
			pVertexBindingDescriptions = bindingArray,
			vertexAttributeDescriptionCount = attributeCount,
			pVertexAttributeDescriptions = attributeArray,
			flags = 0,
		}
		config.input_assembly = config.input_assembly or {}
		inputAssembly = vulkan.vk.s.PipelineInputAssemblyStateCreateInfo{
			topology = config.input_assembly.topology or "triangle_list",
			primitiveRestartEnable = config.input_assembly.primitive_restart or 0,
			flags = 0,
		}

		if inputAssembly.topology == vulkan.vk.e.VkPrimitiveTopology("patch_list") then
			config.tessellation = config.tessellation or {}
			tessellationState = vulkan.vk.s.PipelineTessellationStateCreateInfo{
				flags = 0,
				patchControlPoints = config.tessellation.patch_control_points or 3,
			}
		end
	end

	config.viewport = config.viewport or {}
	local viewport_width = tonumber(config.viewport.w or (config.extent and config.extent.width))
	local viewport_height = tonumber(config.viewport.h or (config.extent and config.extent.height))
	local viewport = vulkan.vk.VkViewport{
		x = config.viewport.x or 0.0,
		y = config.viewport.y or 0.0,
		width = viewport_width,
		height = viewport_height,
		minDepth = config.viewport.min_depth or 0.0,
		maxDepth = config.viewport.max_depth or 1.0,
	}
	config.scissor = config.scissor or {}
	local scissor_width = tonumber(config.scissor.w or (config.extent and config.extent.width))
	local scissor_height = tonumber(config.scissor.h or (config.extent and config.extent.height))
	local scissor = vulkan.vk.VkRect2D{
		offset = {x = config.scissor.x or 0, y = config.scissor.y or 0},
		extent = {
			width = scissor_width,
			height = scissor_height,
		},
	}
	local viewportState = vulkan.vk.s.PipelineViewportStateCreateInfo{
		viewportCount = 1,
		pViewports = viewport,
		scissorCount = 1,
		pScissors = scissor,
		flags = 0,
	}
	config.rasterizer = config.rasterizer or {}
	local rasterizer = vulkan.vk.s.PipelineRasterizationStateCreateInfo{
		depthClampEnable = config.rasterizer.depth_clamp or 0,
		rasterizerDiscardEnable = config.rasterizer.discard or 0,
		polygonMode = config.rasterizer.polygon_mode or "fill",
		lineWidth = config.rasterizer.line_width or 1.0,
		cullMode = config.rasterizer.cull_mode or "back",
		frontFace = config.rasterizer.front_face or "clockwise",
		depthBiasEnable = (config.rasterizer.depth_bias and config.rasterizer.depth_bias ~= 0) and 1 or 0,
		flags = 0,
		depthBiasConstantFactor = config.rasterizer.depth_bias_constant_factor or 0,
		depthBiasClamp = config.rasterizer.depth_bias_clamp or 0,
		depthBiasSlopeFactor = config.rasterizer.depth_bias_slope_factor or 0,
	}
	config.multisampling = config.multisampling or {}
	local multisampling = vulkan.vk.s.PipelineMultisampleStateCreateInfo{
		sampleShadingEnable = config.multisampling.sample_shading or 0,
		rasterizationSamples = config.multisampling.rasterization_samples or "1",
		flags = 0,
		minSampleShading = config.multisampling.min_sample_shading or 0,
		pSampleMask = nil,
		alphaToCoverageEnable = 0,
		alphaToOneEnable = 0,
	}
	config.color_blend = config.color_blend or {}
	config.color_blend.attachments = config.color_blend.attachments or {}
	local colorBlendAttachments = {}

	for i, color_blend_attachment in ipairs(config.color_blend.attachments) do
		colorBlendAttachments[i] = vulkan.vk.s.PipelineColorBlendAttachmentState{
			colorWriteMask = vulkan.normalize_color_write_mask(color_blend_attachment.color_write_mask or "rgba"),
			blendEnable = color_blend_attachment.blend or 0,
			srcColorBlendFactor = color_blend_attachment.src_color_blend_factor and
				color_blend_attachment.src_color_blend_factor or
				"one",
			dstColorBlendFactor = color_blend_attachment.dst_color_blend_factor and
				color_blend_attachment.dst_color_blend_factor or
				"zero",
			colorBlendOp = color_blend_attachment.color_blend_op and
				color_blend_attachment.color_blend_op or
				"add",
			srcAlphaBlendFactor = color_blend_attachment.src_alpha_blend_factor and
				color_blend_attachment.src_alpha_blend_factor or
				"one",
			dstAlphaBlendFactor = color_blend_attachment.dst_alpha_blend_factor and
				color_blend_attachment.dst_alpha_blend_factor or
				"zero",
			alphaBlendOp = color_blend_attachment.alpha_blend_op and
				color_blend_attachment.alpha_blend_op or
				"add",
		}
	end

	if not device.independent_blend and colorBlendAttachments[1] then
		for i = 2, #colorBlendAttachments do
			colorBlendAttachments[i] = colorBlendAttachments[1]
		end
	end

	local colorBlendAttachment = VkPipelineColorBlendAttachmentStateArray(#colorBlendAttachments)

	for i = 1, #colorBlendAttachments do
		colorBlendAttachment[i - 1] = colorBlendAttachments[i]
	end

	local blend_constants_data = (config.color_blend and config.color_blend.constants) or {0.0, 0.0, 0.0, 0.0}
	local blend_constants = ffi.new("float[4]", blend_constants_data)
	local colorBlending = vulkan.vk.s.PipelineColorBlendStateCreateInfo{
		logicOpEnable = config.color_blend.logic_op_enabled or 0,
		logicOp = config.color_blend.logic_op or "copy",
		attachmentCount = #colorBlendAttachments,
		pAttachments = colorBlendAttachment,
		blendConstants = blend_constants,
		flags = 0,
	}
	config.depth_stencil = config.depth_stencil or {}

	local function make_stencil_op_state(cfg)
		cfg = cfg or {}
		return vulkan.vk.s.StencilOpState{
			failOp = cfg.fail_op or "keep",
			passOp = cfg.pass_op or "keep",
			depthFailOp = cfg.depth_fail_op or "keep",
			compareOp = cfg.compare_op or "always",
			compareMask = cfg.compare_mask or 0xFF,
			writeMask = cfg.write_mask or 0xFF,
			reference = cfg.reference or 0,
		}
	end

	local depthStencilState = vulkan.vk.s.PipelineDepthStencilStateCreateInfo{
		depthTestEnable = config.depth_stencil.depth_test or 0,
		depthWriteEnable = config.depth_stencil.depth_write or 0,
		depthCompareOp = config.depth_stencil.depth_compare_op or "less",
		depthBoundsTestEnable = config.depth_stencil.depth_bounds_test or 0,
		stencilTestEnable = config.depth_stencil.stencil_test or 0,
		flags = 0,
		front = make_stencil_op_state(config.depth_stencil.front),
		back = make_stencil_op_state(config.depth_stencil.back),
		minDepthBounds = 0,
		maxDepthBounds = 0,
	}
	local dynamicStateInfo = nil
	local dynamicStateArray = nil

	if config.dynamic_states then
		local dynamicStateCount = #config.dynamic_states
		dynamicStateArray = EnumArray(dynamicStateCount)

		for i, state in ipairs(config.dynamic_states) do
			dynamicStateArray[i - 1] = vulkan.vk.e.VkDynamicState(state)
		end

		dynamicStateInfo = vulkan.vk.s.PipelineDynamicStateCreateInfo{
			pNext = nil,
			flags = 0,
			dynamicStateCount = dynamicStateCount,
			pDynamicStates = dynamicStateArray,
		}
	end

	if render_passes[2] or (config.subpass and config.subpass ~= 0) then
		error("multiple render passes not supported yet")
	end

	local colorAttachmentCount = 0
	local pColorAttachmentFormats = nil

	if render_passes[1].format then
		if type(render_passes[1].format) == "table" then
			colorAttachmentCount = #render_passes[1].format
			pColorAttachmentFormats = EnumArray(colorAttachmentCount)

			for i = 1, colorAttachmentCount do
				pColorAttachmentFormats[i - 1] = vulkan.vk.e.VkFormat(render_passes[1].format[i])
			end
		else
			colorAttachmentCount = 1
			pColorAttachmentFormats = EnumArray(1, {vulkan.vk.e.VkFormat(render_passes[1].format)})
		end
	end

	local pipelineRenderingCreateInfo = vulkan.vk.s.PipelineRenderingCreateInfo{
		pNext = nil,
		viewMask = 0,
		colorAttachmentCount = colorAttachmentCount,
		pColorAttachmentFormats = pColorAttachmentFormats,
		depthAttachmentFormat = (
				render_passes[1].depth_format and
				render_passes[1].depth_format ~= false
			)
			and
			render_passes[1].depth_format or
			"undefined",
		stencilAttachmentFormat = (
				render_passes[1].depth_format and
				render_passes[1].depth_format ~= false and
				(
					render_passes[1].depth_format:match("s8") or
					render_passes[1].depth_format:match("stencil")
				)
			)
			and
			render_passes[1].depth_format or
			"undefined",
	}
	local pipelineInfo = vulkan.vk.s.GraphicsPipelineCreateInfo{
		pNext = pipelineRenderingCreateInfo,
		flags = 0,
		stageCount = #config.shaderModules,
		pStages = shaderStagesArray,
		pVertexInputState = vertexInputInfo,
		pInputAssemblyState = inputAssembly,
		pTessellationState = tessellationState,
		pViewportState = viewportState,
		pRasterizationState = rasterizer,
		pMultisampleState = multisampling,
		pDepthStencilState = depthStencilState,
		pColorBlendState = colorBlending,
		pDynamicState = dynamicStateInfo,
		layout = pipelineLayout.ptr[0],
		renderPass = nil,
		subpass = 0,
		basePipelineHandle = nil,
		basePipelineIndex = -1,
	}
	local info_box = VkGraphicsPipelineCreateInfoBox()
	info_box[0] = pipelineInfo
	local shader_stage_modules = {}

	for i, stage in ipairs(config.shaderModules) do
		shader_stage_modules[i] = stage.module
	end

	self.job = device.pipeline_cache:RunCreate(
		vulkan.lib.vkCreateGraphicsPipelines,
		info_box,
		self.ptr,
		"graphics",
		config.name,
		shader_stage_modules
	)
	-- the worker reads these through raw pointers
	self.keep = {
		shaderStagesArray,
		vertexInputInfo,
		bindingArray,
		attributeArray,
		inputAssembly,
		tessellationState,
		viewportState,
		viewport,
		scissor,
		rasterizer,
		multisampling,
		colorBlendAttachment,
		blend_constants,
		colorBlending,
		depthStencilState,
		dynamicStateArray,
		dynamicStateInfo,
		pColorAttachmentFormats,
		pipelineRenderingCreateInfo,
		pipelineInfo,
		info_box,
	}
end

function GraphicsPipeline.New(device, config, render_passes, pipeline_layout)
	local self = GraphicsPipeline:CreateObject{
		device = device,
		ptr = VkPipelineBox(),
		config = config,
		render_passes = render_passes,
		pipeline_layout = pipeline_layout,
		started = false,
	}
	local modules = {}

	for i, stage in ipairs(config.shaderModules) do
		modules[i] = stage.module
	end

	ShaderModule.WhenReady(modules, start, self)
	return self
end

function GraphicsPipeline:IsReady()
	return self.started and not self.err and (not self.job or self.job:IsDone())
end

function GraphicsPipeline:GetError()
	return self.err or self.job and self.job.err
end

function GraphicsPipeline:Wait()
	if not self.started then
		for _, stage in ipairs(self.config.shaderModules) do
			stage.module:Wait()
		end
	end

	if self.err then error(self.err, 0) end

	local job = self.job

	if job then
		self.job = nil
		self.device.pipeline_cache:WaitForJob(job, "graphics", self.config.name)
		pipeline_names.Register("graphics", self.ptr[0], self.config.name)

		if self.device.capture_pipeline_statistics then
			pipeline_statistics.Report(self.device, self.ptr[0], "graphics", self.config.name)
		end

		self.keep = nil
	end
end

function GraphicsPipeline:OnRemove()
	if self.device:IsValid() then
		local device = self.device
		local device_ptr = device.ptr[0]
		local ptr = self.ptr
		local keep = self.keep

		device:DeferPipelineRelease(function()
			vulkan.lib.vkDestroyPipeline(device_ptr, ptr[0], nil)
			ptr[0] = nil
			-- holds the create info alive, a worker may still be reading it
			keep = nil
		end)
	end
end

return GraphicsPipeline:Register()
