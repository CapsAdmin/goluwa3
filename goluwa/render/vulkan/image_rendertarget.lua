local startup = import("goluwa/startup.lua")
local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local Image = import("goluwa/render/vulkan/internal/image.lua")
local ImageView = import("goluwa/render/vulkan/internal/image_view.lua")
local CommandBuffer = import("goluwa/render/vulkan/internal/command_buffer.lua")
local Semaphore = import("goluwa/render/vulkan/internal/semaphore.lua")
local Fence = import("goluwa/render/vulkan/internal/fence.lua")
local Buffer = import("goluwa/render/vulkan/internal/buffer.lua")
local SwapChain = import("goluwa/render/vulkan/internal/swap_chain.lua")
local RenderPass = import("goluwa/render/vulkan/internal/render_pass.lua")
local Framebuffer = import("goluwa/render/vulkan/internal/framebuffer.lua")
local Texture = import("goluwa/render/texture.lua")
local event = import("goluwa/event.lua")
local RENDER_NOOP = _G.RENDER_NOOP or false
local render = import("goluwa/render/render.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local hdr_output = import("goluwa/render/hdr_output.lua")
local frame_pacer = import("goluwa/render/frame_pacer.lua")
local ImageRenderTarget = objects.CreateTemplate("render_image_rendertarget")
local default_config = {
	offscreen = false,
	enable_hdr = false,
	present_mode = "fifo_khr",
	image_count = nil,
	clipped = true,
	image_usage = nil,
	acquire_timeout = ffi.cast("uint64_t", -1),
	pre_transform = nil,
	width = 512,
	height = 512,
	format = nil,
	usage = nil,
	samples = nil,
	final_layout = "color_attachment_optimal",
}

local function choose_format(self)
	if self.config.offscreen then
		self.color_format = self.config.format or "r8g8b8a8_unorm"
		self.samples = self.config.samples or "1"

		if self.samples == "max" then
			self.samples = self.vulkan_instance.physical_device:GetMaxSampleCount()
		end

		self.depth_format = "d32_sfloat_s8_uint"
		self.final_layout = self.config.final_layout or "color_attachment_optimal"
		self.extent = {width = self.config.width, height = self.config.height}
		return
	end

	self.surface_capabilities = self.vulkan_instance.physical_device:GetSurfaceCapabilities(self.vulkan_instance.surface)
	self.surface_formats = self.vulkan_instance.physical_device:GetSurfaceFormats(self.vulkan_instance.surface)

	if self.surface_capabilities.currentExtent.width == 0xFFFFFFFF then
		if self.config.width and self.config.height then
			self.surface_capabilities.currentExtent.width = self.config.width
			self.surface_capabilities.currentExtent.height = self.config.height
		else
			error("Surface extent is undefined and no window size provided in config!")
		end
	end

	if #self.surface_formats == 0 then
		error("No surface formats available! Surface may not be properly initialized.")
	end

	local chosen_format_index = self.config.surface_format_index

	if not chosen_format_index then
		if self.config.enable_hdr then
			local preferred = {
				{"r16g16b16a16_sfloat", "extended_srgb_linear_ext"},
				{"a2b10g10r10_unorm_pack32", "hdr10_st2084_ext"},
				{"a2r10g10b10_unorm_pack32", "hdr10_st2084_ext"},
				{"r16g16b16a16_sfloat", "hdr10_st2084_ext"},
			}

			for _, pair in ipairs(preferred) do
				for i, available in ipairs(self.surface_formats) do
					if available.format == pair[1] and available.color_space == pair[2] then
						chosen_format_index = i

						break
					end
				end

				if chosen_format_index then break end
			end

			if not chosen_format_index then
				logf(
					"[render] HDR requested but the surface offers no scRGB or HDR10 format, using SDR\n"
				)
			end
		end

		if not chosen_format_index then
			local preferred_formats = {
				"b8g8r8a8_unorm",
				"r8g8b8a8_unorm",
				"b8g8r8a8_srgb",
				"r8g8b8a8_srgb",
				"a2b10g10r10_unorm_pack32",
				"a2r10g10b10_unorm_pack32",
				"r16g16b16a16_sfloat",
			}

			for _, preferred in ipairs(preferred_formats) do
				for i, available in ipairs(self.surface_formats) do
					if available.format == preferred then
						chosen_format_index = i

						break
					end
				end

				if chosen_format_index then break end
			end
		end
	end

	chosen_format_index = chosen_format_index or 1

	if chosen_format_index > #self.surface_formats then
		error(
			"Invalid surface_format_index: " .. chosen_format_index .. " (max: " .. (
					#self.surface_formats
				) .. ")"
		)
	end

	if self.surface_formats[chosen_format_index].format == "undefined" then
		error("selected surface format is undefined!")
	end

	self.samples = self.config.samples or "4"

	if self.samples == "max" then
		self.samples = self.vulkan_instance.physical_device:GetMaxSampleCount()
	end

	self.depth_format = "d32_sfloat_s8_uint"
	self.surface_format = self.surface_formats[chosen_format_index]
	self.color_format = self:IsHDR() and "r16g16b16a16_sfloat" or self.surface_format.format
end

local function create_swapchain(self)
	if self.config.offscreen then
		local usage = self.config.usage or {"color_attachment", "sampled"}
		local texture = Texture.New{
			width = self.extent.width,
			height = self.extent.height,
			format = self.color_format,
			buffer = false,
			image = {
				width = self.extent.width,
				height = self.extent.height,
				format = self.color_format,
				usage = usage,
				properties = "device_local",
				samples = self.samples,
			},
			view = {
				format = self.color_format,
				aspect = "color",
			},
			sampler = false,
		}
		self.textures = {texture}
		return
	end

	local supported_present_modes = {}

	for _, mode in ipairs(self.vulkan_instance.physical_device:GetPresentModes(self.vulkan_instance.surface)) do
		supported_present_modes[vulkan.vk.str.VkPresentModeKHR(mode)] = true
	end

	local present_mode = self.config.present_mode or "fifo_khr"

	if not supported_present_modes[present_mode] then
		for _, fallback in ipairs{"mailbox_khr", "immediate_khr", "fifo_relaxed_khr", "fifo_khr"} do
			if supported_present_modes[fallback] then
				if fallback ~= present_mode then
					logn("Present mode " .. present_mode .. " not supported; using " .. fallback)
				end

				present_mode = fallback

				break
			end
		end
	end

	local old_swapchain = self.swapchain
	self.swapchain = SwapChain.New{
		device = self.vulkan_instance.device,
		surface = self.vulkan_instance.surface,
		surface_format = self.surface_format,
		surface_capabilities = self.surface_capabilities,
		image_count = self.config.image_count or
			(
				self.surface_capabilities.minImageCount + 1
			),
		present_mode = present_mode,
		composite_alpha = self.config.composite_alpha,
		clipped = self.config.clipped,
		image_usage = self.config.image_usage,
		pre_transform = self.config.pre_transform,
		old_swapchain = old_swapchain,
	}

	if old_swapchain then old_swapchain:Remove() end

	if self.hdr_metadata and self:IsHDR() then
		self.swapchain:SetHdrMetadata(self.hdr_metadata)
	end

	local textures = {}

	for i, img in ipairs(self.swapchain:GetImages()) do
		textures[i] = Texture.New{
			format = self.surface_format.format,
			image = img,
			view = {format = self.surface_format.format},
			sampler = false,
		}
	end

	self.textures = textures
end

local function create_depth_buffer(self)
	local extent = self.config.offscreen and self.extent or self.surface_capabilities.currentExtent
	self.depth_texture = Texture.New{
		width = extent.width,
		height = extent.height,
		format = self.depth_format,
		buffer = false,
		image = {
			width = extent.width,
			height = extent.height,
			format = self.depth_format,
			usage = {"depth_stencil_attachment"},
			properties = "device_local",
			samples = self.samples,
		},
		view = {
			format = self.depth_format,
			aspect = {"depth", "stencil"},
		},
		sampler = false,
	}
end

local function create_hdr_layer(self)
	if not self:IsHDR() then
		self.hdr_layer = nil
		return
	end

	local extent = self.surface_capabilities.currentExtent
	self.hdr_layer = Texture.New{
		width = extent.width,
		height = extent.height,
		format = self.color_format,
		image = {
			usage = {"color_attachment", "sampled", "transfer_src"},
			properties = "device_local",
		},
		sampler = {
			min_filter = "nearest",
			mag_filter = "nearest",
		},
	}
	self.hdr_layer.gamma_encoded = true
	self.hdr_layer:GetImage().frame_target = true
end

local function create_frame_generation(self)
	if not self.frame_composer then return end

	local extent = self.surface_capabilities.currentExtent

	local function layer(name)
		local texture = Texture.New{
			width = extent.width,
			height = extent.height,
			format = self.color_format,
			image = {
				usage = {"color_attachment", "sampled", "transfer_src"},
				properties = "device_local",
			},
			sampler = {
				min_filter = "nearest",
				mag_filter = "nearest",
			},
		}
		texture:SetDebugName(name)
		texture.gamma_encoded = self.hdr_layer ~= nil
		return texture
	end

	self.ui_layer = layer("frame generation ui layer")
	self.ui_layer:GetImage().frame_target = true

	if self.hdr_layer then
		self.compose_targets = {layer("frame generation generated"), layer("frame generation real")}
	end

	self.frame_pacer = frame_pacer.New{
		vulkan_instance = self.vulkan_instance,
		format = self.surface_format.format,
		width = extent.width,
		height = extent.height,
		swapchain = self.swapchain,
		swapchain_images = self.swapchain:GetImages(),
	}
end

local function remove_frame_generation(self)
	if self.frame_pacer then
		self.frame_pacer:Remove()
		self.frame_pacer = nil
	end

	if self.ui_layer then
		self.ui_layer:Remove()
		self.ui_layer = nil
	end

	if self.compose_targets then
		for _, texture in ipairs(self.compose_targets) do
			texture:Remove()
		end

		self.compose_targets = nil
	end
end

local function create_msaa_buffer(self)
	local extent = self.config.offscreen and self.extent or self.surface_capabilities.currentExtent

	if self.samples ~= "1" then
		local format = self.color_format
		self.msaa_image = Texture.New{
			width = extent.width,
			height = extent.height,
			format = format,
			buffer = false,
			image = {
				width = extent.width,
				height = extent.height,
				format = format,
				usage = {"color_attachment"},
				properties = "device_local",
				samples = self.samples,
			},
			view = {format = format},
			sampler = false,
		}
	end
end

local function create_per_frame_resources(self)
	if self.config.offscreen then
		if self.command_buffers and #self.command_buffers == 1 then return end

		self.command_buffers = {}
		self.command_buffers[1] = self.vulkan_instance.command_pool:AllocateCommandBuffer()
		return
	end

	if self.command_buffers and #self.command_buffers == #self.textures then
		return
	end

	if self.in_flight_fences then
		for _, fence in ipairs(self.in_flight_fences) do
			fence:Remove()
		end
	end

	if self.image_available_semaphores then
		for _, semaphore in ipairs(self.image_available_semaphores) do
			semaphore:Remove()
		end
	end

	if self.render_finished_semaphores then
		for _, semaphore in ipairs(self.render_finished_semaphores) do
			semaphore:Remove()
		end
	end

	self.command_buffers = {}
	self.image_available_semaphores = {}
	self.render_finished_semaphores = {}
	self.in_flight_fences = {}

	for i = 1, #self.textures do
		self.command_buffers[i] = self.vulkan_instance.command_pool:AllocateCommandBuffer()
		self.image_available_semaphores[i] = Semaphore.New(self.vulkan_instance.device)
		self.render_finished_semaphores[i] = Semaphore.New(self.vulkan_instance.device)
		self.in_flight_fences[i] = Fence.New(self.vulkan_instance.device)
	end

	self.current_frame = 0
end

function ImageRenderTarget.New(vulkan_instance, config)
	config = config or {}

	for k, v in pairs(default_config) do
		if config[k] == nil then config[k] = v end
	end

	if config.width == 0 then config.width = 512 end

	if config.height == 0 then config.height = 512 end

	local self = ImageRenderTarget:CreateObject({config = config})
	self.vulkan_instance = vulkan_instance
	self.current_frame = 0
	self.texture_index = 1
	choose_format(self)
	create_swapchain(self)
	create_hdr_layer(self)
	create_frame_generation(self)
	create_depth_buffer(self)
	create_msaa_buffer(self)
	create_per_frame_resources(self)

	if config.offscreen then self.image = self:GetImage() end

	return self
end

function ImageRenderTarget:GetTexture()
	return self.ui_layer or self.hdr_layer or self.textures[self.texture_index]
end

-- composer(cmd, ui_layer, generated, real) renders both presented images from the frame's ui layer and returns whether the generated one is presented; nil turns frame generation off
function ImageRenderTarget:SetFrameGeneration(composer)
	if self.config.offscreen or self.frame_composer == composer then return end

	remove_frame_generation(self)
	self.frame_composer = composer
	self:RebuildFramebuffers()
end

-- what reaches the screen this frame: with frame generation the composed real frame, valid from PostRenderPass on
function ImageRenderTarget:GetOutputTexture()
	if self.frame_pacer then return self.present_targets[2] end

	return self:GetTexture()
end

function ImageRenderTarget:GetFramePacer()
	return self.frame_pacer
end

function ImageRenderTarget:GetImage()
	return self:GetTexture():GetImage()
end

function ImageRenderTarget:GetColorFormat()
	return self.color_format
end

function ImageRenderTarget:GetDepthFormat()
	return self.depth_format
end

function ImageRenderTarget:GetSamples()
	return self.samples
end

function ImageRenderTarget:RequiresManualGamma()
	if self.hdr_layer then return true end

	if self.color_format:ends_with("_srgb") then return false end

	if self.color_format:ends_with("_sfloat") then return false end

	if
		self.surface_format and
		self.surface_format.color_space:find("_linear_", nil, true)
	then
		return false
	end

	return true
end

function ImageRenderTarget:GetColorBits()
	return tonumber(self.color_format:match("r(%d+)"))
end

function ImageRenderTarget:GetColorSpace()
	return self.surface_format and self.surface_format.color_space or "srgb_nonlinear_khr"
end

function ImageRenderTarget:IsHDR()
	local cs = self:GetColorSpace()
	return cs == "extended_srgb_linear_ext" or cs == "hdr10_st2084_ext"
end

function ImageRenderTarget:SetHDRMetadata(t)
	self.hdr_metadata = t

	if not self.swapchain or not self:IsHDR() then return false end

	self.hdr_metadata_applied = self.swapchain:SetHdrMetadata(t)
	return self.hdr_metadata_applied
end

function ImageRenderTarget:GetImageView()
	return self:GetTexture():GetView()
end

function ImageRenderTarget:GetMSAAImageView()
	return self.msaa_image:GetView()
end

function ImageRenderTarget:GetDepthImageView()
	return self.depth_texture:GetView()
end

function ImageRenderTarget:WaitForPreviousFrame()
	local next_frame = (self.current_frame % #self.textures) + 1

	if self.in_flight_fences and self.in_flight_fences[next_frame] then
		local fence = self.in_flight_fences[next_frame]

		if not RENDER_NOOP or self.vulkan_instance.queue:HasPendingSubmission(fence) then
			fence:Wait()
		end

		self.vulkan_instance.queue:RetireFence(self.in_flight_fences[next_frame])
	end
end

local function transition_render_attachments(self, cmd)
	render.TransitionResourceTo(
		self:GetImage(),
		"color_attachment_optimal",
		{
			cmd = cmd,
			srcStage = self.config.offscreen and
				"top_of_pipe" or
				(
					self.hdr_layer or
					self.ui_layer
				)
				and
				"fragment" or
				"color_attachment_output",
			srcAccess = "none",
			dstStage = "color_attachment_output",
			dstAccess = "color_attachment_write",
		}
	)

	if self.depth_texture then
		render.TransitionResourceTo(
			self.depth_texture,
			"depth_stencil_attachment_optimal",
			{
				cmd = cmd,
				srcStage = self.config.offscreen and "top_of_pipe" or "color_attachment_output",
				srcAccess = "none",
				dstStage = "early_fragment_tests",
				dstAccess = "depth_stencil_attachment_write",
			}
		)
	end

	if self.msaa_image then
		render.TransitionResourceTo(
			self.msaa_image,
			"color_attachment_optimal",
			{
				cmd = cmd,
				srcStage = self.config.offscreen and "top_of_pipe" or "color_attachment_output",
				srcAccess = "none",
				dstStage = "color_attachment_output",
				dstAccess = "color_attachment_write",
			}
		)
	end
end

local function build_render_config(self, load_op)
	local extent = self:GetExtent()
	local render_config = {
		color_image_view = self:GetImageView(),
		w = extent.width,
		h = extent.height,
		clear_color = self.ui_layer and
			{0.0, 0.0, 0.0, 0.0} or
			self.config.offscreen and
			{0.0, 0.0, 0.0, 1.0} or
			{0.2, 0.2, 0.2, 1.0},
	}
	render_config.depth_image_view = self:GetDepthImageView()
	render_config.stencil_image_view = self:GetDepthImageView()
	render_config.clear_depth = 1.0
	render_config.clear_stencil = 0
	-- the pass can be paused
	render_config.depth_store = true
	render_config.stencil_store = true

	if load_op then render_config.load_op = load_op end

	if not self.config.offscreen and self.samples ~= "1" then
		render_config.msaa_image_view = self:GetMSAAImageView()
	end

	return render_config
end

local function get_frame_part(self, frame_index)
	self.frame_parts = self.frame_parts or {}
	local part = self.frame_parts[frame_index]

	if not part then
		local device = self.vulkan_instance.device
		part = {
			command_buffers = {},
			graphics_done = Semaphore.New(device),
			compute_done = Semaphore.New(device),
		}
		self.frame_parts[frame_index] = part
	end

	return part
end

local function take_keepalive(part, cmd)
	for _, resource in ipairs(cmd.keepalive_resources or {}) do
		part.keepalive[#part.keepalive + 1] = resource
	end

	cmd.keepalive_resources = nil
end

local function take_waits(part)
	local waits = part.waits
	part.waits = {}
	return waits
end

function ImageRenderTarget:SplitFrame(signal)
	local part = self.frame_part
	local cmd = self.frame_cmd
	gpu_timing.EndScope(cmd, "gpu_frame")
	cmd:End()
	take_keepalive(part, cmd)
	self.vulkan_instance.queue:SubmitWith(cmd, take_waits(part), signal and {signal} or {}, nil)
	part.used = part.used + 1
	local next_cmd = part.command_buffers[part.used]

	if not next_cmd then
		next_cmd = self.vulkan_instance.command_pool:AllocateCommandBuffer()
		part.command_buffers[part.used] = next_cmd
	end

	next_cmd:Reset()
	next_cmd:Begin()
	gpu_timing.BeginCommandBuffer(next_cmd)
	gpu_timing.BeginScope(next_cmd, "gpu_frame")

	for i, stacked in ipairs(render.command_buffer_stack) do
		if stacked == cmd then render.command_buffer_stack[i] = next_cmd end
	end

	self.frame_cmd = next_cmd
	return next_cmd
end

function ImageRenderTarget:BeginCompute()
	local part = self.frame_part

	if part.compute_recording then return part.compute_cmd end

	assert(not part.compute_submitted, "the compute queue runs one segment per frame")
	self:SplitFrame(part.graphics_done)
	local cmd = part.compute_cmd

	if not cmd then
		cmd = self.vulkan_instance.compute_command_pool:AllocateCommandBuffer()
		part.compute_cmd = cmd
	end

	cmd:Reset()
	cmd:Begin()
	gpu_timing.BeginCommandBuffer(cmd)
	gpu_timing.BeginScope(cmd, "gpu_compute")
	part.compute_recording = true
	return cmd
end

function ImageRenderTarget:IsComputing()
	return self.frame_part ~= nil and self.frame_part.compute_recording == true
end

local function submit_compute(self)
	local part = self.frame_part
	local cmd = part.compute_cmd
	gpu_timing.EndScope(cmd, "gpu_compute")
	cmd:End()
	take_keepalive(part, cmd)
	self.vulkan_instance.compute_queue:SubmitWith(
		cmd,
		{{semaphore = part.graphics_done, stage = "all_commands"}},
		{part.compute_done},
		nil
	)
	part.compute_recording = false
	part.compute_submitted = true
end

function ImageRenderTarget:JoinCompute()
	local part = self.frame_part

	if not part.compute_recording then return end

	submit_compute(self)
	self:SplitFrame(nil)
	part.waits[#part.waits + 1] = {semaphore = part.compute_done, stage = "all_commands"}
end

local function finish_frame_parts(self, command_buffer)
	local part = self.frame_part

	if part.compute_recording then
		submit_compute(self)
		part.waits[#part.waits + 1] = {semaphore = part.compute_done, stage = "all_commands"}
	end

	take_keepalive(part, command_buffer)
	command_buffer.keepalive_resources = part.keepalive
	part.keepalive = {}
	return take_waits(part)
end

function ImageRenderTarget:BeginFrame()
	local frame_index = (self.current_frame % #self.textures) + 1
	self.captured_this_frame = false

	if self.in_flight_fences and self.in_flight_fences[frame_index] then
		local fence = self.in_flight_fences[frame_index]

		if not RENDER_NOOP or self.vulkan_instance.queue:HasPendingSubmission(fence) then
			local wait_started = startup.Start()
			fence:Wait()
			render.AddWaitTime(wait_started)
			startup.Add("gpu: wait for previous frame", wait_started)

			if not RENDER_NOOP then fence:Reset() end
		end

		self.vulkan_instance.queue:RetireFence(self.in_flight_fences[frame_index])
	end

	local texture_index

	if RENDER_NOOP then
		self.texture_index = frame_index
		texture_index = self.texture_index - 1
	elseif self.frame_pacer then
		if self.frame_pacer:IsOutOfDate() then
			self:RebuildFramebuffers()
			return nil
		end

		self.present_targets = {self.frame_pacer:BeginFrame()}
		self.texture_index = frame_index
	elseif self.swapchain then
		local acquire_started = startup.Start()
		texture_index = self.swapchain:GetNextImage(self.image_available_semaphores[frame_index])
		render.AddWaitTime(acquire_started)
		startup.Add("gpu: swapchain acquire", acquire_started)

		if texture_index == nil then
			self:RebuildFramebuffers()
			return nil
		end

		self.texture_index = texture_index + 1
	else
		self.texture_index = 1
		texture_index = 0
	end

	self.current_frame = frame_index
	local part = get_frame_part(self, frame_index)
	part.used = 0
	part.keepalive = {}
	part.waits = {}
	part.compute_recording = false
	part.compute_submitted = false
	self.frame_part = part
	local cmd = self.command_buffers[frame_index]
	self.frame_cmd = cmd
	cmd:Reset()
	cmd:Begin()
	gpu_timing.BeginFrame(cmd)
	local extent = self:GetExtent()
	render.PushCommandBuffer(cmd)
	event.Call("PreRenderPass")
	render.PopCommandBuffer()
	cmd = self.frame_cmd
	transition_render_attachments(self, cmd)
	cmd:BeginRendering(build_render_config(self))
	cmd:SetViewport(0, 0, extent.width, extent.height, 0, 1)
	cmd:SetScissor(0, 0, extent.width, extent.height)
	return cmd
end

local function end_generated_frame(self, command_buffer)
	local generated, real = self.present_targets[1], self.present_targets[2]
	local compose_generated, compose_real = generated, real

	if self.compose_targets then
		compose_generated, compose_real = self.compose_targets[1], self.compose_targets[2]
	end

	local present_generated = self.frame_composer(command_buffer, self.ui_layer, compose_generated, compose_real)

	if self.compose_targets then
		hdr_output.Resolve(command_buffer, compose_real, real, self:GetColorSpace())

		if present_generated then
			hdr_output.Resolve(command_buffer, compose_generated, generated, self:GetColorSpace())
		end
	end

	event.Call("PostRenderPass", command_buffer)

	for _, texture in ipairs(self.present_targets) do
		render.TransitionResourceTo(
			texture:GetImage(),
			"transfer_src_optimal",
			{
				cmd = command_buffer,
				srcStage = "all_commands",
				srcAccess = "memory_write",
				dstStage = "transfer",
				dstAccess = "transfer_read",
			}
		)
	end

	gpu_timing.EndScope(command_buffer, "gpu_frame")
	command_buffer:End()
	local waits = finish_frame_parts(self, command_buffer)
	local ready_generated, ready_real = self.frame_pacer:GetReadySemaphores()
	self.vulkan_instance.queue:SubmitWith(
		command_buffer,
		waits,
		present_generated and {ready_generated, ready_real} or {ready_real},
		self.in_flight_fences[self.current_frame]
	)
	self.frame_pacer:Queue(self.vulkan_instance.queue, present_generated)
end

function ImageRenderTarget:EndFrame()
	local command_buffer = self.frame_cmd
	command_buffer:EndRendering()

	if self.frame_pacer then return end_generated_frame(self, command_buffer) end

	event.Call("PostRenderPass", command_buffer)
	local output = self.textures[self.texture_index]

	if self.hdr_layer then
		hdr_output.Resolve(command_buffer, self.hdr_layer, output, self:GetColorSpace())
	end

	local final_layout = self.config.offscreen and self.final_layout or "present_src_khr"
	local dst_stage = self.config.offscreen and "transfer" or "color_attachment_output"
	local dst_access = self.config.offscreen and "transfer_read" or "none"
	render.TransitionResourceFrom(
		output:GetImage(),
		final_layout,
		{
			cmd = command_buffer,
			srcStage = "color_attachment_output",
			srcAccess = "color_attachment_write",
			dstStage = dst_stage,
			dstAccess = dst_access,
		}
	)
	gpu_timing.EndScope(command_buffer, "gpu_frame")
	command_buffer:End()
	local waits = finish_frame_parts(self, command_buffer)

	if RENDER_NOOP and not self.config.offscreen then return end

	if self.config.offscreen then
		local fence = Fence.New(self.vulkan_instance.device)
		local queue = self.vulkan_instance.queue

		if not RENDER_NOOP then fence:Reset() end

		queue:SubmitWith(command_buffer, waits, {}, fence)

		if not RENDER_NOOP then fence:Wait() end

		queue:RetireFence(fence)
	else
		if not self.captured_this_frame then
			table.insert(
				waits,
				1,
				{
					semaphore = self.image_available_semaphores[self.current_frame],
					stage = "color_attachment_output",
				}
			)
		end

		self.vulkan_instance.queue:SubmitWith(
			command_buffer,
			waits,
			{self.render_finished_semaphores[self.texture_index]},
			self.in_flight_fences[self.current_frame]
		)

		if
			not self.swapchain:Present(
				self.render_finished_semaphores[self.texture_index],
				self.vulkan_instance.queue,
				ffi.new("uint32_t[1]", self.texture_index - 1)
			)
		then
			self:RebuildFramebuffers()
		end
	end
end

-- the image can be read between these two, what is in it and in the depth buffer is kept. nil when it cannot be
-- paused: with frame generation the ui is on a layer of its own without the scene, and a multisampled one is not
-- resolved until the pass ends
function ImageRenderTarget:PauseRendering(cmd)
	if
		cmd ~= self.frame_cmd or
		not cmd.is_rendering or
		self.ui_layer or
		self.samples ~= "1"
	then
		return nil
	end

	cmd:EndRendering()
	return self:GetImage()
end

function ImageRenderTarget:ResumeRendering(cmd)
	local extent = self:GetExtent()
	cmd:PipelineBarrier{
		srcStage = "late_fragment_tests",
		dstStage = {"early_fragment_tests", "late_fragment_tests"},
		memoryBarrier = true,
	}
	cmd:BeginRendering(build_render_config(self, "load"))
	cmd:SetViewport(0, 0, extent.width, extent.height, 0, 1)
	cmd:SetScissor(0, 0, extent.width, extent.height)
end

function ImageRenderTarget:Capture()
	local cmd = self:GetCommandBuffer()

	if not cmd or not cmd.is_recording or not cmd.is_rendering then return nil end

	if RENDER_NOOP then return nil end

	local device = self.vulkan_instance.device
	local queue = self.vulkan_instance.queue
	local image = self:GetImage()
	local extent = self:GetExtent()
	local width = extent.width
	local height = extent.height
	local format = image.format
	local bytes_per_pixel = render.GetVulkanFormatSize(format)
	local byte_size = width * height * bytes_per_pixel
	render.FlushCallbacks("capture")
	cmd:EndRendering()
	local staging = Buffer.New{
		device = device,
		size = byte_size,
		usage = "transfer_dst",
		properties = {"host_visible", "host_coherent"},
		name = "capture staging",
	}
	render.TransitionResourceToTransferSrc(image, {cmd = cmd})
	cmd:CopyImageToBuffer{
		image = image,
		image_layout = "transfer_src_optimal",
		buffer = staging,
		aspect_mask = "color",
		mip_level = 0,
		base_array_layer = 0,
		layer_count = 1,
		width = width,
		height = height,
		depth = 1,
	}
	render.TransitionResourceToColorAttachment(image, {cmd = cmd, load_op = "load"})
	cmd:End()
	local fence = Fence.New(device)
	fence:Reset()
	local waits = finish_frame_parts(self, cmd)

	if self.image_available_semaphores then
		table.insert(
			waits,
			1,
			{
				semaphore = self.image_available_semaphores[self.current_frame],
				stage = "color_attachment_output",
			}
		)
	end

	queue:SubmitWith(cmd, waits, {}, fence)
	fence:Wait()
	queue:RetireFence(fence)
	local mapped = assert(staging:Map(), "capture: failed to map staging buffer")
	local pixels = ffi.new("uint8_t[?]", byte_size)
	ffi.copy(pixels, mapped, byte_size)
	staging:Unmap()
	cmd:Reset()
	cmd:Begin()
	image.layout = nil

	if self.depth_texture then self.depth_texture:GetImage().layout = nil end

	if self.msaa_image then self.msaa_image:GetImage().layout = nil end

	transition_render_attachments(self, cmd)
	cmd:BeginRendering(build_render_config(self, "load"))
	cmd:SetViewport(0, 0, width, height, 0, 1)
	cmd:SetScissor(0, 0, width, height, 0, 1)
	self.captured_this_frame = true
	return Texture.TextureDownloaded:CreateObject{
		pixels = pixels,
		width = width,
		height = height,
		format = format,
		gamma_encoded = self.hdr_layer ~= nil,
		base_array_layer = 0,
		bytes_per_pixel = bytes_per_pixel,
		size = byte_size,
	}
end

function ImageRenderTarget:RebuildFramebuffers()
	if self.config.offscreen then return end

	remove_frame_generation(self)
	local device = self.vulkan_instance.device
	device:WaitIdle()
	device:FlushDeferredReleases(true)
	self.surface_capabilities = self.vulkan_instance.physical_device:GetSurfaceCapabilities(self.vulkan_instance.surface)

	if self.config.width and self.config.height then
		self.surface_capabilities.currentExtent.width = self.config.width
		self.surface_capabilities.currentExtent.height = self.config.height
	end

	if self.textures then
		for _, texture in ipairs(self.textures) do
			texture:Remove()
		end
	end

	if self.hdr_layer then self.hdr_layer:Remove() end

	if self.depth_texture then self.depth_texture:Remove() end

	if self.msaa_image then self.msaa_image:Remove() end

	choose_format(self)
	create_swapchain(self)
	create_hdr_layer(self)
	create_frame_generation(self)
	create_depth_buffer(self)
	create_msaa_buffer(self)
	create_per_frame_resources(self)
end

function ImageRenderTarget:GetCommandBuffer()
	return self.frame_cmd or self.command_buffers[self.current_frame]
end

function ImageRenderTarget:GetCurrentFrame()
	return self.current_frame
end

function ImageRenderTarget:GetExtent()
	if self.config.offscreen then return self.extent end

	return self.surface_capabilities.currentExtent
end

function ImageRenderTarget:GetSwapchainImageCount()
	return #self.textures
end

function ImageRenderTarget:Clear(r, g, b, a, depth, stencil)
	local cmd = render.GetCommandBuffer()
	local extent = self:GetExtent()
	cmd:ClearAttachments{
		color = {r, g, b, a},
		depth = depth,
		stencil = stencil,
		w = extent.width,
		h = extent.height,
	}
end

function ImageRenderTarget:WriteMode(cmd)
	if not self.config.offscreen then return end

	render.TransitionResourceFrom(
		self:GetImage(),
		"color_attachment_optimal",
		{
			cmd = cmd,
			srcStage = "fragment",
			srcAccess = "shader_read",
			dstStage = "all_commands",
			dstAccess = "color_attachment_write",
		}
	)
end

function ImageRenderTarget:ReadMode(cmd)
	if not self.config.offscreen then return end

	render.TransitionResourceTo(
		self:GetImage(),
		"shader_read_only_optimal",
		{
			cmd = cmd,
			srcStage = "all_commands",
			srcAccess = "color_attachment_write",
			dstStage = "fragment",
			dstAccess = "shader_read",
		}
	)
end

return ImageRenderTarget:Register()
