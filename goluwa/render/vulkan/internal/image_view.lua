local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local ImageView = objects.CreateTemplate("vulkan_image_view")
vulkan.SetupDebugFunctions(ImageView, vulkan.vk.VkObjectType.VK_OBJECT_TYPE_IMAGE_VIEW)
local VkImageViewBox = ffi.typeof("$[1]", vulkan.vk.VkImageView)

function ImageView.New(config)
	config = config or {}
	assert(config.device)
	assert(config.image)
	assert(config.format)
	local ptr = VkImageViewBox()
	local usage_info = config.usage and vulkan.vk.s.ImageViewUsageCreateInfo{usage = config.usage}
	vulkan.assert(
		vulkan.lib.vkCreateImageView(
			config.device.ptr[0],
			vulkan.vk.s.ImageViewCreateInfo{
				pNext = usage_info,
				flags = config.flags,
				image = config.image.ptr[0],
				viewType = config.view_type or "2d",
				format = config.format,
				components = {
					r = config.component_r or "identity",
					g = config.component_g or "identity",
					b = config.component_b or "identity",
					a = config.component_a or "identity",
				},
				subresourceRange = {
					aspectMask = config.aspect or "color",
					baseMipLevel = config.base_mip_level or 0,
					levelCount = config.level_count or 1,
					baseArrayLayer = config.base_array_layer or 0,
					layerCount = config.layer_count or 1,
				},
			},
			nil,
			ptr
		),
		"failed to create image view"
	)
	return ImageView:CreateObject{
		ptr = ptr,
		device = config.device,
		image = config.image,
		format = config.format,
		aspect = config.aspect or "color",
		view_type = config.view_type or "2d",
	}
end

function ImageView:OnRemove()
	if self.device:IsValid() then
		local device = self.device
		local device_ptr = device.ptr[0]
		local view_ptr = self.ptr[0]
		self.ptr[0] = nil

		device:DeferRelease(function()
			vulkan.lib.vkDestroyImageView(device_ptr, view_ptr, nil)
		end)
	end
end

return ImageView:Register()
