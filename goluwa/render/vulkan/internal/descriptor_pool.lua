local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local DescriptorPool = objects.CreateTemplate("vulkan_descriptor_pool")
local VkDescriptorPoolSizeArray = ffi.typeof("$[?]", vulkan.vk.VkDescriptorPoolSize)
local VkDescriptorPoolBox = ffi.typeof("$[1]", vulkan.vk.VkDescriptorPool)
local VkDescriptorSetBox = ffi.typeof("$[1]", vulkan.vk.VkDescriptorSet)

function DescriptorPool.New(device, poolSizes, maxSets)
	local poolSizeArray = VkDescriptorPoolSizeArray(#poolSizes)
	local has_dynamic_buffer = false

	for i, ps in ipairs(poolSizes) do
		poolSizeArray[i - 1].type = vulkan.vk.e.VkDescriptorType(device:GetDescriptorType(ps.type))
		poolSizeArray[i - 1].descriptorCount = ps.count or 1

		if ps.type == "uniform_buffer_dynamic" or ps.type == "storage_buffer_dynamic" then
			has_dynamic_buffer = true
		end
	end

	local poolInfo = vulkan.vk.s.DescriptorPoolCreateInfo{
		flags = {"free_descriptor_set", "update_after_bind"},
		poolSizeCount = #poolSizes,
		pPoolSizes = poolSizeArray,
		maxSets = maxSets or 1,
	}
	local ptr = VkDescriptorPoolBox()
	vulkan.assert(
		vulkan.lib.vkCreateDescriptorPool(device.ptr[0], poolInfo, nil, ptr),
		"failed to create descriptor pool"
	)
	return DescriptorPool:CreateObject{
		device = device,
		ptr = ptr,
		poolSizeArray = poolSizeArray,
		available_sets = maxSets or 1,
	}
end

function DescriptorPool:OnRemove()
	if self.device:IsValid() then
		local device = self.device
		local device_ptr = device.ptr[0]
		local pool_ptr = self.ptr[0]
		self.ptr[0] = nil

		device:DeferRelease(function()
			vulkan.lib.vkDestroyDescriptorPool(device_ptr, pool_ptr, nil)
		end)
	end
end

function DescriptorPool:Reset()
	vulkan.assert(
		vulkan.lib.vkResetDescriptorPool(self.device.ptr[0], self.ptr[0], 0),
		"failed to reset descriptor pool"
	)
end

function DescriptorPool:AllocateDescriptorSet(layout)
	local allocInfo = vulkan.vk.s.DescriptorSetAllocateInfo{
		descriptorPool = self.ptr[0],
		descriptorSetCount = 1,
		pSetLayouts = layout.ptr,
	}
	local ptr = VkDescriptorSetBox()
	vulkan.assert(
		vulkan.lib.vkAllocateDescriptorSets(self.device.ptr[0], allocInfo, ptr),
		"failed to allocate descriptor set"
	)
	self.available_sets = self.available_sets - 1
	return {ptr = ptr, device = self.device}
end

function DescriptorPool:FreeDescriptorSet(set)
	local device_ptr = self.device.ptr[0]
	local pool_ptr = self.ptr[0]
	local set_ptr = set.ptr

	self.device:DeferRelease(function()
		vulkan.lib.vkFreeDescriptorSets(device_ptr, pool_ptr, 1, set_ptr)
		self.available_sets = self.available_sets + 1
	end)
end

return DescriptorPool:Register()
