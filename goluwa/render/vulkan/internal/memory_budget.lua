local ffi = require("ffi")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local memory_budget = {}
local DEVICE_LOCAL = 1
local BudgetBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceMemoryBudgetPropertiesEXT)
local PropertiesBox = ffi.typeof("$[1]", vulkan.vk.VkPhysicalDeviceMemoryProperties2)
local supported = setmetatable({}, {__mode = "k"})

local function is_supported(physical_device)
	if supported[physical_device] == nil then
		supported[physical_device] = false

		for _, name in ipairs(physical_device:GetAvailableDeviceExtensions()) do
			if name == "VK_EXT_memory_budget" then supported[physical_device] = true end
		end
	end

	return supported[physical_device]
end

-- bytes of the gpu's own memory: how much can still be allocated next to what every process has, how much there is, and
-- how much this process has. nil where the driver can't tell
function memory_budget.Get(physical_device)
	if not is_supported(physical_device) then return nil end

	local types = vulkan.vk.VkStructureType
	local budget = BudgetBox()
	budget[0].sType = types.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT
	local properties = PropertiesBox()
	properties[0].sType = types.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_PROPERTIES_2
	properties[0].pNext = budget
	vulkan.lib.vkGetPhysicalDeviceMemoryProperties2(physical_device.ptr[0], properties)
	local heaps = properties[0].memoryProperties
	local index, size = nil, 0

	for i = 0, heaps.memoryHeapCount - 1 do
		local heap = heaps.memoryHeaps[i]

		if
			bit.band(tonumber(heap.flags), DEVICE_LOCAL) ~= 0 and
			tonumber(heap.size) > size
		then
			index, size = i, tonumber(heap.size)
		end
	end

	if not index then return nil end

	local used = tonumber(budget[0].heapUsage[index])
	return math.max(tonumber(budget[0].heapBudget[index]) - used, 0), size, used
end

return memory_budget
