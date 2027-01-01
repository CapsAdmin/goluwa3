local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local render = import("goluwa/render/render.lua")
local render_stats = import("goluwa/render/stats.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local CommandBuffer = objects.CreateTemplate("vulkan_command_buffer")
local type = _G.type
local VkBufferArray = ffi.typeof("$[?]", vulkan.vk.VkBuffer)
local VkDescriptorSetArray = ffi.typeof("$[?]", vulkan.vk.VkDescriptorSet)
local VkDeviceSizeArray = ffi.typeof("$[?]", vulkan.vk.VkDeviceSize)
local VkClearAttachmentArray = ffi.typeof("$[?]", vulkan.vk.VkClearAttachment)
local VkClearRectArray = ffi.typeof("$[?]", vulkan.vk.VkClearRect)
local VkRenderingAttachmentInfoArray = ffi.typeof("$[?]", vulkan.vk.VkRenderingAttachmentInfo)
local VkImageMemoryBarrier2Array = ffi.typeof("$[?]", vulkan.vk.VkImageMemoryBarrier2)
local VkBufferMemoryBarrier2Array = ffi.typeof("$[?]", vulkan.vk.VkBufferMemoryBarrier2)
local VkMemoryBarrier2Array = ffi.typeof("$[?]", vulkan.vk.VkMemoryBarrier2)
local VkCommandBufferBox = ffi.typeof("$[1]", vulkan.vk.VkCommandBuffer)
local UInt32Array = ffi.typeof("uint32_t[?]")
local UInt32Array1 = ffi.typeof("uint32_t[1]")
local normalize_color_write_mask = vulkan.normalize_color_write_mask

local function normalize_bool(value)
	return value ~= nil and value ~= false and value ~= 0
end

local function copy_state_value(target, value)
	if type(value) ~= "table" then return value end

	if type(target) ~= "table" then
		target = {}
	else
		for key in pairs(target) do
			if value[key] == nil then target[key] = nil end
		end
	end

	for key, entry in pairs(value) do
		target[key] = copy_state_value(target[key], entry)
	end

	return target
end

local function state_value_equals(a, b)
	local ta = type(a)
	local tb = type(b)

	if ta ~= tb then return false end

	if ta ~= "table" then return a == b end

	for key, value in pairs(a) do
		if not state_value_equals(value, b[key]) then return false end
	end

	for key in pairs(b) do
		if a[key] == nil then return false end
	end

	return true
end

local function create_state_keys(prefix)
	return setmetatable(
		{},
		{
			__index = function(keys, id)
				local key = prefix .. tostring(id)
				keys[id] = key
				return key
			end,
		}
	)
end

local stencil_reference_keys = create_state_keys("stencil_reference:")
local stencil_compare_mask_keys = create_state_keys("stencil_compare_mask:")
local stencil_write_mask_keys = create_state_keys("stencil_write_mask:")
local stencil_op_keys = create_state_keys("stencil_op:")
local color_blend_enable_keys = create_state_keys("color_blend_enable:")
local color_write_mask_keys = create_state_keys("color_write_mask:")
local color_blend_equation_keys = create_state_keys("color_blend_equation:")

local function should_apply_dynamic_state(self, key, value)
	self.dynamic_state_cache = self.dynamic_state_cache or {}
	local cached = self.dynamic_state_cache[key]

	if cached ~= nil and state_value_equals(cached, value) then return false end

	self.dynamic_state_cache[key] = copy_state_value(cached or (self.dynamic_state_spare and self.dynamic_state_spare[key]), value)
	return true
end

local function should_apply_dynamic_state_tuple3(self, key, a, b, c)
	self.dynamic_state_cache = self.dynamic_state_cache or {}
	local cached = self.dynamic_state_cache[key]

	if
		cached and
		cached[1] == a and
		cached[2] == b and
		cached[3] == c and
		cached[4] == nil
	then
		return false
	end

	if not cached then
		cached = {}
		self.dynamic_state_cache[key] = cached
	end

	cached[1] = a
	cached[2] = b
	cached[3] = c
	cached[4] = nil
	return true
end

local function should_apply_dynamic_state_tuple4(self, key, a, b, c, d)
	self.dynamic_state_cache = self.dynamic_state_cache or {}
	local cached = self.dynamic_state_cache[key]

	if
		cached and
		cached[1] == a and
		cached[2] == b and
		cached[3] == c and
		cached[4] == d and
		cached[5] == nil
	then
		return false
	end

	if not cached then
		cached = {}
		self.dynamic_state_cache[key] = cached
	end

	cached[1] = a
	cached[2] = b
	cached[3] = c
	cached[4] = d
	cached[5] = nil
	return true
end

local function should_apply_dynamic_state_tuple6(self, key, a, b, c, d, e, f)
	self.dynamic_state_cache = self.dynamic_state_cache or {}
	local cached = self.dynamic_state_cache[key]

	if
		cached and
		cached[1] == a and
		cached[2] == b and
		cached[3] == c and
		cached[4] == d and
		cached[5] == e and
		cached[6] == f and
		cached[7] == nil
	then
		return false
	end

	if not cached then
		cached = {}
		self.dynamic_state_cache[key] = cached
	end

	cached[1] = a
	cached[2] = b
	cached[3] = c
	cached[4] = d
	cached[5] = e
	cached[6] = f
	cached[7] = nil
	return true
end

local function descriptor_set_binding_matches(binding, pipelineLayout, descriptorSets, dynamicOffsets, firstSet)
	if type(binding) ~= "table" then return false end

	if binding.layout ~= pipelineLayout or binding.first_set ~= (firstSet or 0) then
		return false
	end

	if binding.descriptor_sets_ref ~= descriptorSets then
		local setCount = #descriptorSets

		if (binding.set_count or 0) ~= setCount then return false end

		for i = 1, setCount do
			if binding.sets[i] ~= descriptorSets[i] then return false end
		end
	end

	local dynamicOffsetsType = type(dynamicOffsets)
	local dynamicOffsetCount = binding.dynamic_offset_count or 0

	if dynamicOffsetsType == "table" then
		if dynamicOffsetCount ~= #dynamicOffsets then return false end

		for i = 1, #dynamicOffsets do
			if binding.dynamic_offsets[i] ~= dynamicOffsets[i] then return false end
		end
	elseif dynamicOffsetsType == "number" and dynamicOffsets > 0 then
		return dynamicOffsetCount == 1 and binding.dynamic_offsets[1] == dynamicOffsets
	else
		return dynamicOffsetCount == 0
	end

	return true
end

local function keepalive(self, resource)
	if not resource then return resource end

	local resources = self.keepalive_resources or {}
	self.keepalive_resources = resources
	resources[#resources + 1] = resource
	return resource
end

local function get_cached_ffi_array(self, cache_name, ctor, count)
	local cache = self[cache_name]

	if not cache then
		cache = {}
		self[cache_name] = cache
	end

	local array = cache[count]

	if array then return array end

	array = ctor(count)
	cache[count] = array
	return array
end

local function capture_descriptor_set_binding(binding, pipelineLayout, descriptorSets, dynamicOffsets, firstSet)
	binding = binding or {sets = {}, dynamic_offsets = {}}
	local previousSetCount = binding.set_count or 0
	local previousDynamicOffsetCount = binding.dynamic_offset_count or 0
	local setCount = #descriptorSets
	local dynamicOffsetsType = type(dynamicOffsets)
	local dynamicOffsetCount = 0
	local sets = binding.sets
	local dynamic_offsets = binding.dynamic_offsets
	binding.layout = pipelineLayout
	binding.first_set = firstSet or 0
	binding.set_count = setCount
	binding.descriptor_sets_ref = descriptorSets

	for i = 1, setCount do
		sets[i] = descriptorSets[i]
	end

	for i = setCount + 1, previousSetCount do
		sets[i] = nil
	end

	if dynamicOffsetsType == "table" then
		dynamicOffsetCount = #dynamicOffsets

		for i = 1, dynamicOffsetCount do
			dynamic_offsets[i] = dynamicOffsets[i]
		end
	elseif dynamicOffsetsType == "number" and dynamicOffsets > 0 then
		dynamicOffsetCount = 1
		dynamic_offsets[1] = dynamicOffsets
	end

	binding.dynamic_offset_count = dynamicOffsetCount

	for i = dynamicOffsetCount + 1, previousDynamicOffsetCount do
		dynamic_offsets[i] = nil
	end

	return binding
end

local function get_view_samples(view)
	if view and view.image and view.image.samples then return view.image.samples end

	return "1"
end

function CommandBuffer.New(command_pool)
	local ptr = VkCommandBufferBox()
	vulkan.assert(
		vulkan.lib.vkAllocateCommandBuffers(
			command_pool.device.ptr[0],
			vulkan.vk.s.CommandBufferAllocateInfo{
				commandPool = command_pool.ptr[0],
				level = "primary",
				commandBufferCount = 1,
			},
			ptr
		),
		"failed to allocate command buffer"
	)
	return CommandBuffer:CreateObject{
		ptr = ptr,
		command_pool = command_pool,
		compute_only = command_pool.compute_only,
		emulated_acceleration_structures = command_pool.device.ray_query_emulated,
		is_recording = false,
		recording_serial = 0,
	}
end

function CommandBuffer:OnRemove()
	self.is_recording = false
	self.is_rendering = false

	if self.command_pool:IsValid() and self.command_pool.device:IsValid() then
		local device = self.command_pool.device
		local device_ptr = device.ptr[0]
		local pool_ptr = self.command_pool.ptr[0]
		local cmd_ptr = VkCommandBufferBox()
		cmd_ptr[0] = self.ptr[0]
		self.ptr[0] = nil

		device:DeferRelease(function()
			vulkan.lib.vkFreeCommandBuffers(device_ptr, pool_ptr, 1, cmd_ptr)
		end)
	end
end

-- reusable can be "simultaneous" for one that is submitted again while it still runs
function CommandBuffer:Begin(reusable)
	self.bound_pipelines = {}
	self.bound_descriptor_sets = {}
	self.bound_vertex_buffers = {}
	self.bound_index_buffer = nil
	self.dynamic_state_spare = self.dynamic_state_cache
	self.dynamic_state_cache = {}
	self.keepalive_resources = nil
	self.recording_serial = (self.recording_serial or 0) + 1
	vulkan.assert(
		vulkan.lib.vkBeginCommandBuffer(
			self.ptr[0],
			vulkan.vk.s.CommandBufferBeginInfo{
				flags = not reusable and
					"one_time_submit" or
					reusable == "simultaneous" and
					"simultaneous_use" or
					nil,
			}
		),
		"failed to begin command buffer"
	)
	self.is_recording = true
	self.is_rendering = false
end

function CommandBuffer:Reset()
	self.bound_pipelines = {}
	self.bound_descriptor_sets = {}
	self.bound_vertex_buffers = {}
	self.bound_index_buffer = nil
	self.dynamic_state_cache = {}
	self.keepalive_resources = nil
	self.is_recording = false
	self.is_rendering = false
	vulkan.lib.vkResetCommandBuffer(self.ptr[0], 0)
end

function CommandBuffer:UpdateBuffer(buffer, offset, size, data)
	vulkan.lib.vkCmdUpdateBuffer(self.ptr[0], buffer.ptr[0], offset, size, data)
end

function CommandBuffer:FillBuffer(buffer, offset, size, value)
	vulkan.lib.vkCmdFillBuffer(self.ptr[0], buffer.ptr[0], offset, size, value)
end

function CommandBuffer:End()
	vulkan.assert(vulkan.lib.vkEndCommandBuffer(self.ptr[0]), "failed to end command buffer")
	self.is_recording = false
	self.is_rendering = false
end

local RECT = vulkan.vk.VkRect2D()

function CommandBuffer:BeginRendering(config)
	local colorAttachmentInfo = nil
	local colorAttachmentCount = 0
	local rendering_color_formats = nil
	local rendering_samples = "1"

	if config.color_attachments then
		colorAttachmentCount = #config.color_attachments
		colorAttachmentInfo = VkRenderingAttachmentInfoArray(colorAttachmentCount)
		rendering_color_formats = {}

		for i = 1, colorAttachmentCount do
			local attachment = config.color_attachments[i]
			local imageView = attachment.color_image_view.ptr[0]
			local resolveImageView = nil
			local resolveMode = "none"
			local resolveImageLayout = "undefined"

			if attachment.msaa_image_view then
				imageView = attachment.msaa_image_view.ptr[0]
				resolveImageView = attachment.color_image_view.ptr[0]
				resolveMode = "average"
				resolveImageLayout = "color_attachment_optimal"
			end

			rendering_color_formats[i] = attachment.color_image_view and attachment.color_image_view.format or nil

			if i == 1 then
				rendering_samples = get_view_samples(attachment.msaa_image_view or attachment.color_image_view)
			end

			local clearValue = vulkan.vk.VkClearValue()
			local clear_color = attachment.clear_color or {0, 0, 0, 1}
			clearValue.color.float32[0] = clear_color[1]
			clearValue.color.float32[1] = clear_color[2]
			clearValue.color.float32[2] = clear_color[3]
			clearValue.color.float32[3] = clear_color[4]
			colorAttachmentInfo[i - 1] = vulkan.vk.s.RenderingAttachmentInfo{
				imageView = imageView,
				imageLayout = "color_attachment_optimal",
				resolveMode = resolveMode,
				resolveImageView = resolveImageView,
				resolveImageLayout = resolveImageLayout,
				loadOp = attachment.load_op or "clear",
				storeOp = attachment.store_op or "store",
				clearValue = clearValue,
			}
		end
	elseif config.color_image_view then
		colorAttachmentCount = 1
		local imageView = config.color_image_view.ptr[0]
		local resolveImageView = nil
		local resolveMode = "none"
		local resolveImageLayout = "undefined"
		rendering_color_formats = {config.color_image_view.format}
		rendering_samples = get_view_samples(config.msaa_image_view or config.color_image_view)

		if config.msaa_image_view then
			imageView = config.msaa_image_view.ptr[0]
			resolveImageView = config.color_image_view.ptr[0]
			resolveMode = "average"
			resolveImageLayout = "color_attachment_optimal"
		end

		local clearValue = vulkan.vk.VkClearValue()
		local clear_color = config.clear_color or {0, 0, 0, 1}
		clearValue.color.float32[0] = clear_color[1]
		clearValue.color.float32[1] = clear_color[2]
		clearValue.color.float32[2] = clear_color[3]
		clearValue.color.float32[3] = clear_color[4]
		colorAttachmentInfo = vulkan.vk.s.RenderingAttachmentInfo{
			imageView = imageView,
			imageLayout = "color_attachment_optimal",
			resolveMode = resolveMode,
			resolveImageView = resolveImageView,
			resolveImageLayout = resolveImageLayout,
			loadOp = config.load_op or "clear",
			storeOp = config.store_op or "store",
			clearValue = clearValue,
		}
	end

	local depthAttachmentInfo = nil

	if config.depth_image_view then
		local clearValue = vulkan.vk.VkClearValue()
		clearValue.depthStencil.depth = config.clear_depth or 1.0
		clearValue.depthStencil.stencil = config.clear_stencil or 0
		depthAttachmentInfo = vulkan.vk.s.RenderingAttachmentInfo{
			imageView = config.depth_image_view.ptr[0],
			imageLayout = config.depth_layout or "depth_attachment_optimal",
			resolveMode = "none",
			resolveImageLayout = "undefined",
			loadOp = config.depth_load_op or config.load_op or "clear",
			storeOp = config.depth_store_op or (config.depth_store and "store" or "dont_care"),
			clearValue = clearValue,
		}
	end

	local stencilAttachmentInfo = nil

	if config.stencil_image_view then
		local clearValue = vulkan.vk.VkClearValue()
		clearValue.depthStencil.depth = config.clear_depth or 1.0
		clearValue.depthStencil.stencil = config.clear_stencil or 0
		stencilAttachmentInfo = vulkan.vk.s.RenderingAttachmentInfo{
			imageView = config.stencil_image_view.ptr[0],
			imageLayout = config.stencil_layout or "stencil_attachment_optimal",
			resolveMode = "none",
			resolveImageLayout = "undefined",
			loadOp = config.stencil_load_op or config.load_op or "clear",
			storeOp = config.stencil_store and "store" or "dont_care",
			clearValue = clearValue,
		}

		if config.depth_image_view == config.stencil_image_view then
			depthAttachmentInfo.imageLayout = vulkan.vk.e.VkImageLayout(config.depth_layout or "depth_stencil_attachment_optimal")
			stencilAttachmentInfo.imageLayout = vulkan.vk.e.VkImageLayout(config.stencil_layout or "depth_stencil_attachment_optimal")
		end
	end

	RECT.offset.x = config.x or 0
	RECT.offset.y = config.y or 0
	RECT.extent.width = config.w
	RECT.extent.height = config.h
	self.rendering_state = {
		color_attachment_count = colorAttachmentCount,
		color_formats = rendering_color_formats,
		depth_format = config.depth_image_view and config.depth_image_view.format or nil,
		samples = rendering_samples,
	}
	vulkan.lib.vkCmdBeginRendering(
		self.ptr[0],
		vulkan.vk.s.RenderingInfo{
			renderArea = RECT,
			viewMask = 0,
			layerCount = 1,
			colorAttachmentCount = colorAttachmentCount,
			pColorAttachments = colorAttachmentInfo,
			pDepthAttachment = depthAttachmentInfo,
			pStencilAttachment = stencilAttachmentInfo,
		}
	)
	self.is_rendering = true
end

function CommandBuffer:EndRendering()
	if not self.is_rendering then return end

	vulkan.lib.vkCmdEndRendering(self.ptr[0])
	self.is_rendering = false
	self.rendering_state = nil
end

function CommandBuffer:BindPipeline(pipeline, bind_point)
	self.bound_pipelines = self.bound_pipelines or {}

	if self.bound_pipelines[bind_point] == pipeline then return end

	keepalive(self, pipeline)
	vulkan.lib.vkCmdBindPipeline(self.ptr[0], vulkan.vk.e.VkPipelineBindPoint(bind_point), pipeline.ptr[0])
	self.bound_pipelines[bind_point] = pipeline
end

function CommandBuffer:BindVertexBuffers(firstBinding, buffers, offsets)
	firstBinding = firstBinding or 0
	local bufferCount = #buffers
	self.bound_vertex_buffers = self.bound_vertex_buffers or {}
	local bufferArray = get_cached_ffi_array(self, "cached_vk_buffer_arrays", VkBufferArray, bufferCount)
	local offsetArray = get_cached_ffi_array(self, "cached_vk_device_size_arrays", VkDeviceSizeArray, bufferCount)
	local hasOffsets = offsets ~= nil
	local all_match = true

	for i = 1, bufferCount do
		local binding = firstBinding + i - 1
		local cached = self.bound_vertex_buffers[binding]
		local offset = hasOffsets and offsets[i] or 0

		if not (cached and cached.buffer == buffers[i] and cached.offset == offset) then
			all_match = false

			break
		end
	end

	if all_match then return end

	keepalive(self, buffers)

	for i = 1, bufferCount do
		local buffer = buffers[i]
		local binding = firstBinding + i - 1
		local offset = hasOffsets and offsets[i] or 0
		local cached = self.bound_vertex_buffers[binding]

		if not cached then
			cached = {}
			self.bound_vertex_buffers[binding] = cached
		end

		bufferArray[i - 1] = buffer.ptr[0]
		offsetArray[i - 1] = offset
		cached.buffer = buffer
		cached.offset = offset
	end

	vulkan.lib.vkCmdBindVertexBuffers(self.ptr[0], firstBinding, bufferCount, bufferArray, offsetArray)
end

function CommandBuffer:BindVertexBuffer(buffer, binding, offset)
	binding = binding or 0
	offset = offset or 0
	self.bound_vertex_buffers = self.bound_vertex_buffers or {}
	local cached = self.bound_vertex_buffers[binding]

	if cached and cached.buffer == buffer and cached.offset == offset then return end

	local bufferArray = self.cached_vk_buffer_array1 or VkBufferArray(1)
	local offsetArray = self.cached_vk_device_size_array1 or VkDeviceSizeArray(1)
	self.cached_vk_buffer_array1 = bufferArray
	self.cached_vk_device_size_array1 = offsetArray
	keepalive(self, buffer)
	bufferArray[0] = buffer.ptr[0]
	offsetArray[0] = offset
	vulkan.lib.vkCmdBindVertexBuffers(self.ptr[0], binding, 1, bufferArray, offsetArray)

	if not cached then
		cached = {}
		self.bound_vertex_buffers[binding] = cached
	end

	cached.buffer = buffer
	cached.offset = offset
end

function CommandBuffer:BindDescriptorSets(pipeline_bind_point, pipelineLayout, descriptorSets, dynamicOffsets, firstSet)
	self.bound_descriptor_sets = self.bound_descriptor_sets or {}
	local bind_key = pipeline_bind_point

	if
		descriptor_set_binding_matches(self.bound_descriptor_sets[bind_key], pipelineLayout, descriptorSets, dynamicOffsets, firstSet)
	then
		return
	end

	local setCount = #descriptorSets
	local setArray = get_cached_ffi_array(self, "cached_vk_descriptor_set_arrays", VkDescriptorSetArray, setCount)
	keepalive(self, descriptorSets)

	for i = 1, setCount do
		local ds = descriptorSets[i]
		setArray[i - 1] = ds.ptr[0]
	end

	keepalive(self, pipelineLayout)
	local dynamicOffsetCount = 0
	local pDynamicOffsets = nil
	local dynamicOffsetsType = type(dynamicOffsets)

	if dynamicOffsetsType == "table" then
		dynamicOffsetCount = #dynamicOffsets
		pDynamicOffsets = get_cached_ffi_array(self, "cached_uint32_arrays", UInt32Array, dynamicOffsetCount)

		for i = 1, dynamicOffsetCount do
			local offset = dynamicOffsets[i]
			pDynamicOffsets[i - 1] = offset
		end
	elseif dynamicOffsetsType == "number" and dynamicOffsets > 0 then
		dynamicOffsetCount = 1
		pDynamicOffsets = self.cached_uint32_array1 or UInt32Array1()
		self.cached_uint32_array1 = pDynamicOffsets
		pDynamicOffsets[0] = dynamicOffsets
	end

	vulkan.lib.vkCmdBindDescriptorSets(
		self.ptr[0],
		vulkan.vk.e.VkPipelineBindPoint(pipeline_bind_point),
		pipelineLayout.ptr[0],
		firstSet or 0,
		setCount,
		setArray,
		dynamicOffsetCount,
		pDynamicOffsets
	)
	self.bound_descriptor_sets[bind_key] = capture_descriptor_set_binding(self.bound_descriptor_sets[bind_key], pipelineLayout, descriptorSets, dynamicOffsets, firstSet)
end

function CommandBuffer:Draw(vertexCount, instanceCount, firstVertex, firstInstance)
	if render.stats then render_stats.AddDrawCalls(1) end

	vulkan.lib.vkCmdDraw(
		self.ptr[0],
		vertexCount or 3,
		instanceCount or 1,
		firstVertex or 0,
		firstInstance or 0
	)
end

function CommandBuffer:BindIndexBuffer(buffer, offset, indexType)
	if indexType == "uint16_t" then indexType = "uint16" end

	if indexType == "uint32_t" then indexType = "uint32" end

	offset = offset or 0
	indexType = indexType or "uint32"
	self.bound_index_buffer = self.bound_index_buffer or {}

	if
		self.bound_index_buffer.buffer == buffer and
		self.bound_index_buffer.offset == offset and
		self.bound_index_buffer.index_type == indexType
	then
		return
	end

	keepalive(self, buffer)
	vulkan.lib.vkCmdBindIndexBuffer(self.ptr[0], buffer.ptr[0], offset, vulkan.vk.e.VkIndexType(indexType))
	self.bound_index_buffer.buffer = buffer
	self.bound_index_buffer.offset = offset
	self.bound_index_buffer.index_type = indexType
end

function CommandBuffer:DrawIndexed(indexCount, instanceCount, firstIndex, vertexOffset, firstInstance)
	if render.stats then render_stats.AddDrawCalls(1) end

	vulkan.lib.vkCmdDrawIndexed(
		self.ptr[0],
		indexCount,
		instanceCount or 1,
		firstIndex or 0,
		vertexOffset or 0,
		firstInstance or 0
	)
end

function CommandBuffer:DrawIndirect(buffer, offset, drawCount, stride)
	if render.stats then render_stats.AddDrawCalls(drawCount or 1) end

	keepalive(self, buffer)
	vulkan.lib.vkCmdDrawIndirect(
		self.ptr[0],
		buffer.ptr[0],
		offset or 0,
		drawCount or 1,
		stride or ffi.sizeof(vulkan.vk.VkDrawIndirectCommand)
	)
end

function CommandBuffer:DrawIndexedIndirect(buffer, offset, drawCount, stride)
	if render.stats then render_stats.AddDrawCalls(drawCount or 1) end

	keepalive(self, buffer)
	vulkan.lib.vkCmdDrawIndexedIndirect(
		self.ptr[0],
		buffer.ptr[0],
		offset or 0,
		drawCount or 1,
		stride or ffi.sizeof(vulkan.vk.VkDrawIndexedIndirectCommand)
	)
end

function CommandBuffer:DrawIndexedIndirectCount(buffer, offset, count_buffer, count_offset, max_draw_count, stride)
	if render.stats then render_stats.AddDrawCalls(max_draw_count) end

	keepalive(self, buffer)
	keepalive(self, count_buffer)
	vulkan.lib.vkCmdDrawIndexedIndirectCount(
		self.ptr[0],
		buffer.ptr[0],
		offset,
		count_buffer.ptr[0],
		count_offset,
		max_draw_count,
		stride
	)
end

function CommandBuffer:SetCullMode(cull_mode)
	if not should_apply_dynamic_state(self, "cull_mode", cull_mode or "back") then
		return
	end

	local mode = vulkan.vk.e.VkCullModeFlagBits(cull_mode or "back")

	if vulkan.ext.vkCmdSetCullModeEXT then
		vulkan.ext.vkCmdSetCullModeEXT(self.ptr[0], mode)
	elseif vulkan.lib.vkCmdSetCullMode then
		vulkan.lib.vkCmdSetCullMode(self.ptr[0], mode)
	end
end

function CommandBuffer:SetLineWidth(width)
	if not should_apply_dynamic_state(self, "line_width", width) then return end

	vulkan.lib.vkCmdSetLineWidth(self.ptr[0], width)
end

function CommandBuffer:SetFrontFace(front_face)
	if not should_apply_dynamic_state(self, "front_face", front_face or "clockwise") then
		return
	end

	local face = vulkan.vk.e.VkFrontFace(front_face or "clockwise")

	if vulkan.ext.vkCmdSetFrontFaceEXT then
		vulkan.ext.vkCmdSetFrontFaceEXT(self.ptr[0], face)
	elseif vulkan.lib.vkCmdSetFrontFace then
		vulkan.lib.vkCmdSetFrontFace(self.ptr[0], face)
	end
end

function CommandBuffer:SetDepthTestEnable(enabled)
	if
		not should_apply_dynamic_state(self, "depth_test_enable", normalize_bool(enabled))
	then
		return
	end

	if vulkan.ext.vkCmdSetDepthTestEnableEXT then
		vulkan.ext.vkCmdSetDepthTestEnableEXT(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	elseif vulkan.lib.vkCmdSetDepthTestEnable then
		vulkan.lib.vkCmdSetDepthTestEnable(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	end
end

function CommandBuffer:SetDepthWriteEnable(enabled)
	if
		not should_apply_dynamic_state(self, "depth_write_enable", normalize_bool(enabled))
	then
		return
	end

	if vulkan.ext.vkCmdSetDepthWriteEnableEXT then
		vulkan.ext.vkCmdSetDepthWriteEnableEXT(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	elseif vulkan.lib.vkCmdSetDepthWriteEnable then
		vulkan.lib.vkCmdSetDepthWriteEnable(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	end
end

function CommandBuffer:SetDepthCompareOp(compare_op)
	if not should_apply_dynamic_state(self, "depth_compare_op", compare_op or "less") then
		return
	end

	local op = vulkan.vk.e.VkCompareOp(compare_op or "less")

	if vulkan.ext.vkCmdSetDepthCompareOpEXT then
		vulkan.ext.vkCmdSetDepthCompareOpEXT(self.ptr[0], op)
	elseif vulkan.lib.vkCmdSetDepthCompareOp then
		vulkan.lib.vkCmdSetDepthCompareOp(self.ptr[0], op)
	end
end

function CommandBuffer:SetDepthBiasEnable(enabled)
	if
		not should_apply_dynamic_state(self, "depth_bias_enable", normalize_bool(enabled))
	then
		return
	end

	if vulkan.ext.vkCmdSetDepthBiasEnableEXT then
		vulkan.ext.vkCmdSetDepthBiasEnableEXT(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	elseif vulkan.lib.vkCmdSetDepthBiasEnable then
		vulkan.lib.vkCmdSetDepthBiasEnable(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	end
end

function CommandBuffer:SetDepthBias(constant_factor, clamp, slope_factor)
	constant_factor = constant_factor or 0
	clamp = clamp or 0
	slope_factor = slope_factor or 0
	local device = self.command_pool and self.command_pool.device

	if device and not device.supports_depth_bias_clamp then clamp = 0 end

	if
		not should_apply_dynamic_state_tuple3(self, "depth_bias", constant_factor, clamp, slope_factor)
	then
		return
	end

	vulkan.lib.vkCmdSetDepthBias(self.ptr[0], constant_factor, clamp, slope_factor)
end

function CommandBuffer:SetPrimitiveRestartEnable(enabled)
	if
		not should_apply_dynamic_state(self, "primitive_restart_enable", normalize_bool(enabled))
	then
		return
	end

	if vulkan.ext.vkCmdSetPrimitiveRestartEnableEXT then
		vulkan.ext.vkCmdSetPrimitiveRestartEnableEXT(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	elseif vulkan.lib.vkCmdSetPrimitiveRestartEnable then
		vulkan.lib.vkCmdSetPrimitiveRestartEnable(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	end
end

function CommandBuffer:SetRasterizerDiscardEnable(enabled)
	if
		not should_apply_dynamic_state(self, "rasterizer_discard_enable", normalize_bool(enabled))
	then
		return
	end

	if vulkan.ext.vkCmdSetRasterizerDiscardEnableEXT then
		vulkan.ext.vkCmdSetRasterizerDiscardEnableEXT(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	elseif vulkan.lib.vkCmdSetRasterizerDiscardEnable then
		vulkan.lib.vkCmdSetRasterizerDiscardEnable(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	end
end

function CommandBuffer:SetDepthClampEnable(enabled)
	if
		not should_apply_dynamic_state(self, "depth_clamp_enable", normalize_bool(enabled))
	then
		return
	end

	if vulkan.ext.vkCmdSetDepthClampEnableEXT then
		vulkan.ext.vkCmdSetDepthClampEnableEXT(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	elseif vulkan.lib.vkCmdSetDepthClampEnable then
		vulkan.lib.vkCmdSetDepthClampEnable(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	end
end

function CommandBuffer:SetPolygonMode(polygon_mode)
	local device = self.command_pool and self.command_pool.device

	if
		polygon_mode and
		polygon_mode ~= "fill" and
		polygon_mode ~= "fill_rectangle_nv" and
		(
			not device or
			not device.fill_mode_non_solid_enabled
		)
	then
		polygon_mode = "fill"
	end

	if not should_apply_dynamic_state(self, "polygon_mode", polygon_mode or "fill") then
		return
	end

	if vulkan.ext.vkCmdSetPolygonModeEXT then
		vulkan.ext.vkCmdSetPolygonModeEXT(self.ptr[0], vulkan.vk.e.VkPolygonMode(polygon_mode or "fill"))
	end
end

function CommandBuffer:SetPrimitiveTopology(topology)
	if
		not should_apply_dynamic_state(self, "primitive_topology", topology or "triangle_list")
	then
		return
	end

	local topo = vulkan.vk.e.VkPrimitiveTopology(topology or "triangle_list")

	if vulkan.ext.vkCmdSetPrimitiveTopologyEXT then
		vulkan.ext.vkCmdSetPrimitiveTopologyEXT(self.ptr[0], topo)
	elseif vulkan.lib.vkCmdSetPrimitiveTopology then
		vulkan.lib.vkCmdSetPrimitiveTopology(self.ptr[0], topo)
	end
end

function CommandBuffer:SetViewport(x, y, width, height, minDepth, maxDepth)
	assert(width > 0)
	assert(height > 0)
	x = x or 0.0
	y = y or 0.0
	minDepth = minDepth or 0.0
	maxDepth = maxDepth or 1.0

	if
		not should_apply_dynamic_state_tuple6(self, "viewport0", x, y, width, height, minDepth, maxDepth)
	then
		return
	end

	local viewport = self.cached_viewport0 or vulkan.vk.VkViewport()
	self.cached_viewport0 = viewport
	viewport.x = x
	viewport.y = y
	viewport.width = width
	viewport.height = height
	viewport.minDepth = minDepth
	viewport.maxDepth = maxDepth
	vulkan.lib.vkCmdSetViewport(self.ptr[0], 0, 1, viewport)
end

function CommandBuffer:SetScissor(x, y, width, height)
	assert(width > 0)
	assert(height > 0)
	x = x or 0
	y = y or 0

	if not should_apply_dynamic_state_tuple4(self, "scissor0", x, y, width, height) then
		return
	end

	local scissor = self.cached_scissor0 or vulkan.vk.VkRect2D()
	self.cached_scissor0 = scissor
	scissor.offset.x = x
	scissor.offset.y = y
	scissor.extent.width = width
	scissor.extent.height = height
	vulkan.lib.vkCmdSetScissor(self.ptr[0], 0, 1, scissor)
end

function CommandBuffer:SetStencilReference(face_mask, reference)
	if
		not should_apply_dynamic_state(self, stencil_reference_keys[face_mask], reference)
	then
		return
	end

	vulkan.lib.vkCmdSetStencilReference(self.ptr[0], vulkan.vk.e.VkStencilFaceFlagBits(face_mask), reference)
end

function CommandBuffer:SetStencilCompareMask(face_mask, compare_mask)
	if
		not should_apply_dynamic_state(self, stencil_compare_mask_keys[face_mask], compare_mask)
	then
		return
	end

	vulkan.lib.vkCmdSetStencilCompareMask(self.ptr[0], vulkan.vk.e.VkStencilFaceFlagBits(face_mask), compare_mask)
end

function CommandBuffer:SetStencilWriteMask(face_mask, write_mask)
	if
		not should_apply_dynamic_state(self, stencil_write_mask_keys[face_mask], write_mask)
	then
		return
	end

	vulkan.lib.vkCmdSetStencilWriteMask(self.ptr[0], vulkan.vk.e.VkStencilFaceFlagBits(face_mask), write_mask)
end

function CommandBuffer:SetStencilTestEnable(enabled)
	if
		not should_apply_dynamic_state(self, "stencil_test_enable", normalize_bool(enabled))
	then
		return
	end

	if vulkan.ext.vkCmdSetStencilTestEnableEXT then
		vulkan.ext.vkCmdSetStencilTestEnableEXT(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	elseif vulkan.lib.vkCmdSetStencilTestEnable then
		vulkan.lib.vkCmdSetStencilTestEnable(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	end
end

function CommandBuffer:SetStencilOp(face_mask, fail_op, pass_op, depth_fail_op, compare_op)
	if
		not should_apply_dynamic_state_tuple4(
			self,
			stencil_op_keys[face_mask],
			fail_op,
			pass_op,
			depth_fail_op,
			compare_op
		)
	then
		return
	end

	local face = vulkan.vk.e.VkStencilFaceFlagBits(face_mask)
	local fail = vulkan.vk.e.VkStencilOp(fail_op)
	local pass = vulkan.vk.e.VkStencilOp(pass_op)
	local dfail = vulkan.vk.e.VkStencilOp(depth_fail_op)
	local comp = vulkan.vk.e.VkCompareOp(compare_op)

	if vulkan.ext.vkCmdSetStencilOpEXT then
		vulkan.ext.vkCmdSetStencilOpEXT(self.ptr[0], face, fail, pass, dfail, comp)
	elseif vulkan.lib.vkCmdSetStencilOp then
		vulkan.lib.vkCmdSetStencilOp(self.ptr[0], face, fail, pass, dfail, comp)
	end
end

function CommandBuffer:SetBlendConstants(r, g, b, a)
	r = r or 0.0
	g = g or 0.0
	b = b or 0.0
	a = a or 0.0

	if not should_apply_dynamic_state_tuple4(self, "blend_constants", r, g, b, a) then
		return
	end

	local constants = self.cached_blend_constants or ffi.new("float[4]")
	self.cached_blend_constants = constants
	constants[0] = r
	constants[1] = g
	constants[2] = b
	constants[3] = a
	vulkan.lib.vkCmdSetBlendConstants(self.ptr[0], constants)
end

function CommandBuffer:SetColorBlendEnable(first_attachment, blend_enable)
	if not vulkan.ext.vkCmdSetColorBlendEnableEXT then return end

	if not self.ptr or self.ptr[0] == nil or self.is_recording ~= true then
		return
	end

	if
		not should_apply_dynamic_state(self, color_blend_enable_keys[first_attachment or 0], blend_enable)
	then
		return
	end

	local enable_array
	local count

	if type(blend_enable) == "boolean" then
		enable_array = UInt32Array1(blend_enable and 1 or 0)
		count = 1
	elseif type(blend_enable) == "table" then
		count = #blend_enable

		if count <= 0 then return end

		enable_array = UInt32Array(count)

		for i = 1, count do
			enable_array[i - 1] = blend_enable[i] and 1 or 0
		end
	else
		error("blend_enable must be a boolean or table of booleans")
	end

	vulkan.ext.vkCmdSetColorBlendEnableEXT(self.ptr[0], first_attachment or 0, count, enable_array)
end

function CommandBuffer:SetColorWriteMask(first_attachment, color_write_mask)
	if not vulkan.ext.vkCmdSetColorWriteMaskEXT then return end

	if
		not should_apply_dynamic_state(self, color_write_mask_keys[first_attachment or 0], color_write_mask)
	then
		return
	end

	local mask_array
	local count

	if type(color_write_mask) == "table" then
		count = #color_write_mask
		mask_array = UInt32Array(count)

		for i = 1, count do
			mask_array[i - 1] = normalize_color_write_mask(color_write_mask[i])
		end
	else
		count = 1
		mask_array = UInt32Array1(normalize_color_write_mask(color_write_mask))
	end

	vulkan.ext.vkCmdSetColorWriteMaskEXT(self.ptr[0], first_attachment or 0, count, mask_array)
end

function CommandBuffer:SetLogicOpEnable(enabled)
	if not should_apply_dynamic_state(self, "logic_op_enable", normalize_bool(enabled)) then
		return
	end

	if vulkan.ext.vkCmdSetLogicOpEnableEXT then
		vulkan.ext.vkCmdSetLogicOpEnableEXT(self.ptr[0], normalize_bool(enabled) and 1 or 0)
	end
end

function CommandBuffer:SetLogicOp(logic_op)
	if not should_apply_dynamic_state(self, "logic_op", logic_op or "copy") then
		return
	end

	local op = vulkan.vk.e.VkLogicOp(logic_op or "copy")

	if vulkan.ext.vkCmdSetLogicOpEXT then
		vulkan.ext.vkCmdSetLogicOpEXT(self.ptr[0], op)
	end
end

function CommandBuffer:BeginConditionalRendering(buffer, offset, inverted)
	if not buffer then return end

	if not vulkan.ext.vkCmdBeginConditionalRenderingEXT then return end

	local flags = inverted and
		vulkan.vk.VkConditionalRenderingFlagBitsEXT.VK_CONDITIONAL_RENDERING_INVERTED_BIT_EXT or
		0
	local conditional_rendering_begin = vulkan.vk.s.ConditionalRenderingBeginInfoEXT{
		buffer = buffer.ptr[0],
		offset = offset or 0,
		flags = flags,
	}
	vulkan.ext.vkCmdBeginConditionalRenderingEXT(self.ptr[0], conditional_rendering_begin)
end

function CommandBuffer:EndConditionalRendering()
	if not vulkan.ext.vkCmdEndConditionalRenderingEXT then return end

	vulkan.ext.vkCmdEndConditionalRenderingEXT(self.ptr[0])
end

function CommandBuffer:CopyQueryPoolResults(query_pool, first_query, query_count, dst_buffer, dst_offset, stride, flags)
	vulkan.lib.vkCmdCopyQueryPoolResults(
		self.ptr[0],
		query_pool.ptr[0],
		first_query,
		query_count,
		dst_buffer.ptr[0],
		dst_offset,
		stride,
		flags
	)
end

function CommandBuffer:SetColorBlendEquation(first_attachment, blend_equation)
	if not vulkan.ext.vkCmdSetColorBlendEquationEXT then return end

	if
		not should_apply_dynamic_state(self, color_blend_equation_keys[first_attachment or 0], blend_equation)
	then
		return
	end

	vulkan.ext.vkCmdSetColorBlendEquationEXT(
		self.ptr[0],
		first_attachment or 0,
		1,
		vulkan.vk.s.ColorBlendEquationEXT{
			srcColorBlendFactor = blend_equation.src_color_blend_factor,
			dstColorBlendFactor = blend_equation.dst_color_blend_factor,
			colorBlendOp = blend_equation.color_blend_op,
			srcAlphaBlendFactor = blend_equation.src_alpha_blend_factor,
			dstAlphaBlendFactor = blend_equation.dst_alpha_blend_factor,
			alphaBlendOp = blend_equation.alpha_blend_op,
		}
	)
end

function CommandBuffer:PushConstants(layout, stage, binding, data_size, data)
	-- push constants are one block shared by everything recorded here, see EasyPipeline:ShouldPushConstants
	self.push_serial = (self.push_serial or 0) + 1
	vulkan.lib.vkCmdPushConstants(
		self.ptr[0],
		layout.ptr[0],
		vulkan.vk.e.VkShaderStageFlagBits(stage),
		binding,
		data_size,
		data
	)
end

function CommandBuffer:ClearColorImage(config)
	local clear_value = vulkan.vk.VkClearColorValue()
	clear_value.float32[0] = (config.color and config.color[1]) or 0.0
	clear_value.float32[1] = (config.color and config.color[2]) or 0.0
	clear_value.float32[2] = (config.color and config.color[3]) or 0.0
	clear_value.float32[3] = (config.color and config.color[4]) or 1.0
	local subresource_range = vulkan.vk.VkImageSubresourceRange()
	subresource_range.aspectMask = vulkan.vk.e.VkImageAspectFlagBits(config.aspect_mask or "color")
	subresource_range.baseMipLevel = config.base_mip_level or 0
	subresource_range.levelCount = config.level_count or 1
	subresource_range.baseArrayLayer = config.base_array_layer or 0
	subresource_range.layerCount = config.layer_count or 1
	vulkan.lib.vkCmdClearColorImage(
		self.ptr[0],
		config.image.ptr[0],
		vulkan.vk.e.VkImageLayout(config.layout or "transfer_dst_optimal"),
		clear_value,
		1,
		subresource_range
	)
end

function CommandBuffer:ClearAttachments(config)
	if self.is_recording ~= true then
		error(
			"vkCmdClearAttachments: command buffer is not recording (is_recording=" .. tostring(self.is_recording) .. ")",
			2
		)
	end

	if self.is_rendering ~= true then
		error(
			"vkCmdClearAttachments: no active render pass (is_rendering=" .. tostring(self.is_rendering) .. ")",
			2
		)
	end

	local stencil_value = config.stencil

	if stencil_value == false then stencil_value = nil end

	local attachment_count = 0

	if config.color then attachment_count = attachment_count + 1 end

	if config.depth ~= nil then attachment_count = attachment_count + 1 end

	if stencil_value ~= nil then attachment_count = attachment_count + 1 end

	if attachment_count == 0 then return end

	local attachment_array = VkClearAttachmentArray(attachment_count)
	local idx = 0

	if config.color then
		local cv = vulkan.vk.VkClearValue()
		cv.color.float32[0] = config.color[1] or 0.0
		cv.color.float32[1] = config.color[2] or 0.0
		cv.color.float32[2] = config.color[3] or 0.0
		cv.color.float32[3] = config.color[4] or 1.0
		attachment_array[idx].aspectMask = vulkan.vk.e.VkImageAspectFlagBits("color")
		attachment_array[idx].colorAttachment = config.color_attachment or 0
		attachment_array[idx].clearValue = cv
		idx = idx + 1
	end

	if config.depth ~= nil then
		local cv = vulkan.vk.VkClearValue()
		cv.depthStencil.depth = config.depth
		cv.depthStencil.stencil = stencil_value or 0
		attachment_array[idx].aspectMask = vulkan.vk.e.VkImageAspectFlagBits("depth")
		attachment_array[idx].colorAttachment = 0
		attachment_array[idx].clearValue = cv
		idx = idx + 1
	end

	if stencil_value ~= nil then
		local cv = vulkan.vk.VkClearValue()
		cv.depthStencil.depth = config.depth or 1.0
		cv.depthStencil.stencil = stencil_value
		attachment_array[idx].aspectMask = vulkan.vk.e.VkImageAspectFlagBits("stencil")
		attachment_array[idx].colorAttachment = 0
		attachment_array[idx].clearValue = cv
		idx = idx + 1
	end

	local clear_rect_count = 1
	local clear_rect_array = VkClearRectArray(1)
	clear_rect_array[0].rect.offset.x = config.x or 0
	clear_rect_array[0].rect.offset.y = config.y or 0
	clear_rect_array[0].rect.extent.width = config.w or 0
	clear_rect_array[0].rect.extent.height = config.h or 0
	clear_rect_array[0].baseArrayLayer = 0
	clear_rect_array[0].layerCount = 1
	vulkan.lib.vkCmdClearAttachments(
		self.ptr[0],
		attachment_count,
		attachment_array,
		clear_rect_count,
		clear_rect_array
	)
end

function CommandBuffer:CopyImageToBuffer(config)
	vulkan.lib.vkCmdCopyImageToBuffer(
		self.ptr[0],
		config.image.ptr[0],
		vulkan.vk.e.VkImageLayout(config.image_layout or "transfer_src_optimal"),
		config.buffer.ptr[0],
		1,
		vulkan.vk.VkBufferImageCopy{
			bufferOffset = config.buffer_offset or 0,
			bufferRowLength = 0,
			bufferImageHeight = 0,
			imageSubresource = vulkan.vk.s.ImageSubresourceLayers{
				aspectMask = config.aspect_mask or "color",
				mipLevel = config.mip_level or 0,
				baseArrayLayer = config.base_array_layer or 0,
				layerCount = config.layer_count or 1,
			},
			imageOffset = {x = config.x or 0, y = config.y or 0, z = 0},
			imageExtent = {
				width = config.width,
				height = config.height,
				depth = config.depth or 1,
			},
		}
	)
end

function CommandBuffer:Dispatch(groupCountX, groupCountY, groupCountZ)
	vulkan.lib.vkCmdDispatch(self.ptr[0], groupCountX or 1, groupCountY or 1, groupCountZ or 1)
end

function CommandBuffer:DispatchIndirect(buffer, offset)
	keepalive(self, buffer)
	vulkan.lib.vkCmdDispatchIndirect(self.ptr[0], buffer.ptr[0], offset or 0)
end

local format_to_aspect = {}

if true then
	for _, n in pairs(vulkan.vk.VkFormat) do
		local format = vulkan.vk.str.VkFormat(n)

		if format then
			local aspect

			if format:match("d%d+.*s%d+") or format:match("s%d+.*d%d+") then
				aspect = {"depth", "stencil"}
			elseif format:match("^d%d") or format:match("depth") then
				aspect = "depth"
			elseif format:match("^s%d") or format:match("stencil") then
				aspect = "stencil"
			else
				aspect = "color"
			end

			format_to_aspect[format] = aspect
		end
	end
end

local stage_map = {
	compute = "compute_shader",
	fragment = "fragment_shader",
	transfer = "transfer",
	vertex = "vertex_shader",
	vertex_input = "vertex_input",
	all_commands = "all_commands",
	top_of_pipe = "top_of_pipe",
	color_attachment_output = "color_attachment_output",
	early_fragment_tests = "early_fragment_tests",
	late_fragment_tests = "late_fragment_tests",
}

local function translate_stage(stage)
	if type(stage) == "table" then
		local out = {}

		for i, v in ipairs(stage) do
			out[i] = stage_map[v] or v
		end

		return out
	end

	return stage_map[stage] or stage
end

local memory_barrier_scratch = VkMemoryBarrier2Array(1)
local image_barrier_scratch = VkImageMemoryBarrier2Array(8)
local image_barrier_capacity = 8
local buffer_barrier_scratch = VkBufferMemoryBarrier2Array(8)
local buffer_barrier_capacity = 8
local dependency_info = vulkan.vk.VkDependencyInfo()
dependency_info.sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_DEPENDENCY_INFO
local memory_read_write = vulkan.vk.e.VkAccessFlagBits({"memory_read", "memory_write"})
-- barriers written for the graphics queue name graphics stages and accesses; on a compute only queue they become all
-- commands and memory access, the semaphores between the queues order the graphics side
local COMPUTE_QUEUE_STAGES = vulkan.vk.e.VkPipelineStageFlagBits{
	"top_of_pipe",
	"bottom_of_pipe",
	"draw_indirect",
	"compute_shader",
	"transfer",
	"host",
	"all_commands",
	"acceleration_structure_build_khr",
	"ray_tracing_shader_khr",
}
local COMPUTE_QUEUE_ACCESS = vulkan.vk.e.VkAccessFlagBits{
	"indirect_command_read",
	"uniform_read",
	"shader_read",
	"shader_write",
	"transfer_read",
	"transfer_write",
	"host_read",
	"host_write",
	"memory_read",
	"memory_write",
	"acceleration_structure_read_khr",
	"acceleration_structure_write_khr",
}
local ALL_COMMANDS = vulkan.vk.e.VkPipelineStageFlagBits("all_commands")
-- emulated acceleration structures are built with compute and transfer and read as storage buffers
local ACCELERATION_STRUCTURE_STAGES = vulkan.vk.e.VkPipelineStageFlagBits{"acceleration_structure_build_khr", "ray_tracing_shader_khr"}
local EMULATED_STAGES = vulkan.vk.e.VkPipelineStageFlagBits{"compute_shader", "transfer"}
local ACCELERATION_STRUCTURE_ACCESS = vulkan.vk.e.VkAccessFlagBits{"acceleration_structure_read_khr", "acceleration_structure_write_khr"}
local EMULATED_ACCESS = vulkan.vk.e.VkAccessFlagBits{"shader_read", "shader_write", "transfer_read", "transfer_write"}

local function queue_stage(self, mask)
	if
		self.emulated_acceleration_structures and
		bit.band(mask, ACCELERATION_STRUCTURE_STAGES) ~= 0
	then
		mask = bit.bor(bit.band(mask, bit.bnot(ACCELERATION_STRUCTURE_STAGES)), EMULATED_STAGES)
	end

	if self.compute_only and bit.band(mask, bit.bnot(COMPUTE_QUEUE_STAGES)) ~= 0 then
		return ALL_COMMANDS
	end

	return mask
end

local function queue_access(self, mask)
	if
		self.emulated_acceleration_structures and
		bit.band(mask, ACCELERATION_STRUCTURE_ACCESS) ~= 0
	then
		mask = bit.bor(bit.band(mask, bit.bnot(ACCELERATION_STRUCTURE_ACCESS)), EMULATED_ACCESS)
	end

	if self.compute_only and bit.band(mask, bit.bnot(COMPUTE_QUEUE_ACCESS)) ~= 0 then
		return bit.bor(bit.band(mask, COMPUTE_QUEUE_ACCESS), memory_read_write)
	end

	return mask
end

function CommandBuffer:PipelineBarrier(config)
	local srcStage = queue_stage(
		self,
		vulkan.vk.e.VkPipelineStageFlagBits(translate_stage(config.srcStage or "compute"))
	)
	local dstStage = queue_stage(
		self,
		vulkan.vk.e.VkPipelineStageFlagBits(translate_stage(config.dstStage or "fragment"))
	)
	local imageBarriers = nil
	local imageBarrierCount = 0
	local bufferBarriers = nil
	local bufferBarrierCount = 0
	local memoryBarriers = nil
	local memoryBarrierCount = 0

	if config.memoryBarrier then
		memoryBarrierCount = 1
		memoryBarriers = memory_barrier_scratch
		local mb = memoryBarriers[0]
		mb.sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_MEMORY_BARRIER_2
		mb.srcStageMask = srcStage
		mb.dstStageMask = dstStage
		mb.srcAccessMask = memory_read_write
		mb.dstAccessMask = memory_read_write
	end

	if config.imageBarriers then
		imageBarrierCount = #config.imageBarriers

		if imageBarrierCount > image_barrier_capacity then
			image_barrier_capacity = imageBarrierCount * 2
			image_barrier_scratch = VkImageMemoryBarrier2Array(image_barrier_capacity)
		end

		imageBarriers = image_barrier_scratch

		for i, barrier in ipairs(config.imageBarriers) do
			local aspect = barrier.aspect

			if not aspect and barrier.image.format then
				aspect = assert(format_to_aspect[barrier.image.format])
			end

			aspect = aspect or "color"
			local old_layout = barrier.oldLayout or "undefined"
			local new_layout = barrier.newLayout or "general"

			if type(aspect) == "table" then
				if old_layout == "depth_attachment_optimal" then
					old_layout = "depth_stencil_attachment_optimal"
				elseif old_layout == "depth_read_only_optimal" then
					old_layout = "depth_stencil_read_only_optimal"
				end

				if new_layout == "depth_attachment_optimal" then
					new_layout = "depth_stencil_attachment_optimal"
				elseif new_layout == "depth_read_only_optimal" then
					new_layout = "depth_stencil_read_only_optimal"
				end
			end

			barrier.image.layout = new_layout
			local imb = imageBarriers[i - 1]
			imb.sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2
			imb.srcStageMask = srcStage
			imb.dstStageMask = dstStage
			imb.srcAccessMask = queue_access(self, vulkan.vk.e.VkAccessFlagBits(barrier.srcAccessMask or "none"))
			imb.dstAccessMask = queue_access(self, vulkan.vk.e.VkAccessFlagBits(barrier.dstAccessMask or "none"))
			imb.oldLayout = vulkan.vk.e.VkImageLayout(old_layout)
			imb.newLayout = vulkan.vk.e.VkImageLayout(new_layout)
			imb.srcQueueFamilyIndex = 0xFFFFFFFF
			imb.dstQueueFamilyIndex = 0xFFFFFFFF
			imb.image = barrier.image.ptr[0]
			imb.subresourceRange.aspectMask = vulkan.vk.e.VkImageAspectFlagBits(aspect)
			imb.subresourceRange.baseMipLevel = barrier.base_mip_level or 0
			imb.subresourceRange.levelCount = barrier.level_count or
				(
					barrier.image.GetMipLevels and
					barrier.image:GetMipLevels() or
					1
				)
			imb.subresourceRange.baseArrayLayer = barrier.base_array_layer or 0
			imb.subresourceRange.layerCount = barrier.layer_count or
				(
					barrier.image.GetArrayLayers and
					barrier.image:GetArrayLayers() or
					1
				)
		end
	end

	if config.bufferBarriers then
		bufferBarrierCount = #config.bufferBarriers

		if bufferBarrierCount > buffer_barrier_capacity then
			buffer_barrier_capacity = bufferBarrierCount * 2
			buffer_barrier_scratch = VkBufferMemoryBarrier2Array(buffer_barrier_capacity)
		end

		bufferBarriers = buffer_barrier_scratch

		for i, barrier in ipairs(config.bufferBarriers) do
			local bmb = bufferBarriers[i - 1]
			bmb.sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2
			bmb.srcStageMask = srcStage
			bmb.dstStageMask = dstStage
			bmb.srcAccessMask = queue_access(self, vulkan.vk.e.VkAccessFlagBits(barrier.srcAccessMask or "host_write"))
			bmb.dstAccessMask = queue_access(
				self,
				vulkan.vk.e.VkAccessFlagBits(barrier.dstAccessMask or "vertex_attribute_read")
			)
			bmb.srcQueueFamilyIndex = 0xFFFFFFFF
			bmb.dstQueueFamilyIndex = 0xFFFFFFFF
			bmb.buffer = barrier.buffer.ptr[0]
			bmb.offset = barrier.offset or 0
			bmb.size = barrier.size or 0xFFFFFFFFFFFFFFFFULL
		end
	end

	dependency_info.memoryBarrierCount = memoryBarrierCount
	dependency_info.pMemoryBarriers = memoryBarriers
	dependency_info.bufferMemoryBarrierCount = bufferBarrierCount
	dependency_info.pBufferMemoryBarriers = bufferBarriers
	dependency_info.imageMemoryBarrierCount = imageBarrierCount
	dependency_info.pImageMemoryBarriers = imageBarriers
	vulkan.lib.vkCmdPipelineBarrier2(self.ptr[0], dependency_info)
end

function CommandBuffer:CopyBuffer(src, dst, regions, region_count)
	keepalive(self, src)
	keepalive(self, dst)
	vulkan.lib.vkCmdCopyBuffer(self.ptr[0], src.ptr[0], dst.ptr[0], region_count, regions)
end

function CommandBuffer:CopyImageToImage(srcImage, dstImage, width, height, srcX, srcY, dstX, dstY)
	local config

	if type(srcImage) == "table" and dstImage == nil then
		config = srcImage
	else
		config = {
			src_image = srcImage,
			dst_image = dstImage,
			width = width,
			height = height,
			src_x = srcX,
			src_y = srcY,
			dst_x = dstX,
			dst_y = dstY,
		}
	end

	local region = vulkan.vk.VkImageCopy{
		srcSubresource = vulkan.vk.s.ImageSubresourceLayers{
			aspectMask = config.aspect_mask or "color",
			mipLevel = config.src_mip_level or 0,
			baseArrayLayer = config.src_base_array_layer or 0,
			layerCount = config.src_layer_count or config.layer_count or 1,
		},
		srcOffset = vulkan.vk.VkOffset3D{
			x = config.src_x or 0,
			y = config.src_y or 0,
			z = config.src_z or 0,
		},
		dstSubresource = vulkan.vk.s.ImageSubresourceLayers{
			aspectMask = config.aspect_mask or "color",
			mipLevel = config.dst_mip_level or 0,
			baseArrayLayer = config.dst_base_array_layer or 0,
			layerCount = config.dst_layer_count or config.layer_count or 1,
		},
		dstOffset = vulkan.vk.VkOffset3D{
			x = config.dst_x or 0,
			y = config.dst_y or 0,
			z = config.dst_z or 0,
		},
		extent = vulkan.vk.VkExtent3D{
			width = config.width,
			height = config.height,
			depth = config.depth or 1,
		},
	}
	vulkan.lib.vkCmdCopyImage(
		self.ptr[0],
		config.src_image.ptr ~= nil and config.src_image.ptr[0] or config.src_image,
		vulkan.vk.e.VkImageLayout(config.src_layout or "transfer_src_optimal"),
		config.dst_image.ptr ~= nil and config.dst_image.ptr[0] or config.dst_image,
		vulkan.vk.e.VkImageLayout(config.dst_layout or "transfer_dst_optimal"),
		1,
		region
	)
end

function CommandBuffer:CopyBufferToImage(buffer, image, width, height, x, y, z, layer_count)
	vulkan.lib.vkCmdCopyBufferToImage(
		self.ptr[0],
		buffer.ptr[0],
		image.ptr[0],
		vulkan.vk.e.VkImageLayout("transfer_dst_optimal"),
		1,
		vulkan.vk.VkBufferImageCopy{
			bufferOffset = 0,
			bufferRowLength = 0,
			bufferImageHeight = 0,
			imageSubresource = vulkan.vk.s.ImageSubresourceLayers{
				aspectMask = "color",
				mipLevel = 0,
				baseArrayLayer = 0,
				layerCount = layer_count or 1,
			},
			imageOffset = vulkan.vk.VkOffset3D{x = x or 0, y = y or 0, z = z or 0},
			imageExtent = vulkan.vk.VkExtent3D{width = width, height = height, depth = 1},
		}
	)
end

function CommandBuffer:CopyBufferToImageMip(buffer, image, width, height, mip_level, buffer_offset, buffer_size, layer_count)
	vulkan.lib.vkCmdCopyBufferToImage(
		self.ptr[0],
		buffer.ptr[0],
		image.ptr[0],
		vulkan.vk.e.VkImageLayout("transfer_dst_optimal"),
		1,
		vulkan.vk.VkBufferImageCopy{
			bufferOffset = buffer_offset or 0,
			bufferRowLength = 0,
			bufferImageHeight = 0,
			imageSubresource = vulkan.vk.s.ImageSubresourceLayers{
				aspectMask = "color",
				mipLevel = mip_level or 0,
				baseArrayLayer = 0,
				layerCount = layer_count or 1,
			},
			imageOffset = {x = 0, y = 0, z = 0},
			imageExtent = {width = width, height = height, depth = 1},
		}
	)
end

function CommandBuffer:BlitImage(config)
	local srcSubresource = vulkan.vk.VkImageSubresourceLayers()
	srcSubresource.aspectMask = vulkan.vk.e.VkImageAspectFlagBits("color")
	srcSubresource.mipLevel = config.src_mip_level or 0
	srcSubresource.baseArrayLayer = config.src_base_array_layer or 0
	srcSubresource.layerCount = config.src_layer_count or 1
	local dstSubresource = vulkan.vk.VkImageSubresourceLayers()
	dstSubresource.aspectMask = vulkan.vk.e.VkImageAspectFlagBits("color")
	dstSubresource.mipLevel = config.dst_mip_level or 0
	dstSubresource.baseArrayLayer = config.dst_base_array_layer or 0
	dstSubresource.layerCount = config.dst_layer_count or 1
	local region = vulkan.vk.VkImageBlit()
	region.srcSubresource = srcSubresource
	local src_x, src_y = config.src_x or 0, config.src_y or 0
	local dst_x, dst_y = config.dst_x or 0, config.dst_y or 0
	region.srcOffsets[0].x = src_x
	region.srcOffsets[0].y = src_y
	region.srcOffsets[0].z = 0
	region.srcOffsets[1].x = src_x + config.src_width
	region.srcOffsets[1].y = src_y + config.src_height
	region.srcOffsets[1].z = config.src_depth or 1
	region.dstSubresource = dstSubresource
	region.dstOffsets[0].x = dst_x
	region.dstOffsets[0].y = dst_y
	region.dstOffsets[0].z = 0
	region.dstOffsets[1].x = dst_x + config.dst_width
	region.dstOffsets[1].y = dst_y + config.dst_height
	region.dstOffsets[1].z = config.dst_depth or 1
	vulkan.lib.vkCmdBlitImage(
		self.ptr[0],
		config.src_image.ptr[0],
		vulkan.vk.e.VkImageLayout(config.src_layout or "transfer_src_optimal"),
		config.dst_image.ptr[0],
		vulkan.vk.e.VkImageLayout(config.dst_layout or "transfer_dst_optimal"),
		1,
		region,
		vulkan.vk.e.VkFilter(config.filter or "linear")
	)
end

if os.getenv("GOLUWA_CHECKPOINTS") then
	import("goluwa/render/vulkan/internal/checkpoints.lua").Instrument(
		CommandBuffer,
		{
			"PipelineBarrier",
			"Dispatch",
			"DispatchIndirect",
			"CopyBuffer",
			"FillBuffer",
			"UpdateBuffer",
			"CopyImageToImage",
			"CopyBufferToImage",
			"CopyBufferToImageMip",
			"CopyImageToBuffer",
			"BlitImage",
			"ClearColorImage",
			"BeginRendering",
			"DrawIndexedIndirectCount",
		}
	)
end

return CommandBuffer:Register()
