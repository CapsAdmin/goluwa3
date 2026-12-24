local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local ImageView = import("goluwa/render/vulkan/internal/image_view.lua")
local CommandPool = import("goluwa/render/vulkan/internal/command_pool.lua")
local Fence = import("goluwa/render/vulkan/internal/fence.lua")
local Memory = import("goluwa/render/vulkan/internal/memory.lua")
local image_pool = import("goluwa/render/vulkan/internal/image_pool.lua")
local Image = objects.CreateTemplate("vulkan_image")
local VkImageBox = ffi.typeof("$[1]", vulkan.vk.VkImage)

local function build_image_memory_name(name)
	if not name or name == "" then return nil end

	return name .. " memory"
end

vulkan.SetupDebugFunctions(
	Image,
	vulkan.vk.VkObjectType.VK_OBJECT_TYPE_IMAGE,
	{
		onSetDebugName = function(self, name)
			if self.memory and self.memory.SetDebugName then
				self.memory:SetDebugName(build_image_memory_name(name))
			end
		end,
		onSetObjectTag = function(self, key, value)
			if self.memory and self.memory.SetObjectTag then
				self.memory:SetObjectTag(key, value)
			end
		end,
	}
)

function Image.New(config)
	config = config or {}
	assert(config.device)
	assert(config.width)
	assert(config.height)
	assert(config.format)
	assert(config.usage)
	local ptr = VkImageBox()
	local mip_levels = config.mip_levels or 1
	vulkan.assert(
		vulkan.lib.vkCreateImage(
			config.device.ptr[0],
			vulkan.vk.s.ImageCreateInfo{
				flags = config.flags,
				imageType = config.image_type or "2d",
				format = config.format,
				extent = vulkan.vk.VkExtent3D{
					width = config.width,
					height = config.height,
					depth = config.depth or 1,
				},
				mipLevels = mip_levels,
				arrayLayers = config.array_layers or 1,
				samples = config.samples or "1",
				tiling = config.tiling or "optimal",
				usage = config.usage,
				sharingMode = config.device.queue_family_count > 1 and "concurrent" or "exclusive",
				initialLayout = config.initial_layout or "undefined",
				queueFamilyIndexCount = config.device.queue_family_count > 1 and config.device.queue_family_count or 0,
				pQueueFamilyIndices = config.device.queue_family_count > 1 and
					config.device.queue_family_indices or
					nil,
			},
			nil,
			ptr
		),
		"failed to create image"
	)
	local self = Image:CreateObject{
		ptr = ptr,
		device = config.device,
		width = config.width,
		height = config.height,
		depth = config.depth or 1,
		format = config.format,
		samples = config.samples or "1",
		usage = config.usage,
		mip_levels = mip_levels,
		array_layers = config.array_layers or 1,
		layout = config.initial_layout or "undefined",
	}
	local requirements = config.device:GetImageMemoryRequirements(self)
	assert(requirements.size > 0)
	local type_index = config.device.physical_device:FindMemoryType(requirements.memoryTypeBits, config.properties or "device_local")

	if config.pooled then
		self.pool_allocation = image_pool.Allocate(config.device, type_index, requirements.size, requirements.alignment)

		if self.pool_allocation then
			self:BindMemory()
			return self
		end
	end

	self.memory = Memory.New(
		config.device,
		{
			size = requirements.size,
			type_index = type_index,
			label = string.format(
				"image %dx%dx%d format=%s usage=%s size=%d",
				config.width,
				config.height,
				config.depth or 1,
				tostring(config.format),
				table.concat(config.usage, ","),
				requirements.size
			),
		}
	)
	self:BindMemory()
	return self
end

function Image:BindMemory()
	local allocation = self.pool_allocation
	vulkan.assert(
		vulkan.lib.vkBindImageMemory(
			self.device.ptr[0],
			self.ptr[0],
			(allocation and allocation.block.memory or self.memory).ptr[0],
			allocation and allocation.offset or 0
		),
		"failed to bind image memory"
	)
end

function Image:OnRemove()
	if self.dont_destroy then return end

	if self.device:IsValid() then
		local device = self.device
		local device_ptr = device.ptr[0]
		local image_ptr = self.ptr[0]
		self.ptr[0] = nil
		local pool_allocation = self.pool_allocation

		device:DeferRelease(function()
			vulkan.lib.vkDestroyImage(device_ptr, image_ptr, nil)

			if pool_allocation then image_pool.Free(pool_allocation) end
		end)
	end

	if self.memory and self.memory:IsValid() then
		self.memory:Remove()
		self.memory = nil
	end
end

function Image:GetWidth()
	return self.width
end

function Image:GetHeight()
	return self.height
end

function Image:GetDepth()
	return self.depth
end

function Image:GetMipLevels()
	return self.mip_levels or 1
end

function Image:GetArrayLayers()
	return self.array_layers or 1
end

function Image:CreateView(config)
	return ImageView.New{
		device = self.device,
		image = self,
		view_type = config.view_type,
		format = config.format or self.format,
		level_count = config.level_count or self.mip_levels or 1,
		aspect = config.aspect,
		layer_count = config.layer_count or self.array_layers or 1,
		base_array_layer = config.base_array_layer,
		base_mip_level = config.base_mip_level,
		component_r = config.component_r,
		component_g = config.component_g,
		component_b = config.component_b,
		component_a = config.component_a,
		flags = config.flags,
		usage = config.usage,
	}
end

function Image:TransitionLayout(old_layout, new_layout, cmd)
	local render = import("goluwa/render/render.lua")
	local owns_cmd = not cmd

	if owns_cmd then
		cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin()
	end

	local src_access = "none"
	local dst_access = "none"
	local src_stage = "top_of_pipe"
	local dst_stage = "fragment"

	if old_layout == "undefined" then
		src_access = "none"
		src_stage = "top_of_pipe"
	end

	if new_layout == "shader_read_only_optimal" then
		dst_access = "shader_read"
		dst_stage = "fragment"
	end

	cmd:PipelineBarrier{
		srcStage = src_stage,
		dstStage = dst_stage,
		imageBarriers = {
			{
				image = self,
				srcAccessMask = src_access,
				dstAccessMask = dst_access,
				oldLayout = old_layout,
				newLayout = new_layout,
			},
		},
	}

	if not owns_cmd then return end

	cmd:End()
	render.SubmitAndWait(cmd)
end

return Image:Register()
