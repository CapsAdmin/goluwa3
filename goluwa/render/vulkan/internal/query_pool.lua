local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local QueryPool = objects.CreateTemplate("vulkan_query_pool")
local VkQueryPoolBox = ffi.typeof("$[1]", vulkan.vk.VkQueryPool)

function QueryPool.New(device, query_type, query_count, statistics)
	local ptr = VkQueryPoolBox()
	local createInfo = vulkan.vk.s.QueryPoolCreateInfo{
		queryType = vulkan.vk.e.VkQueryType(query_type or "occlusion"),
		queryCount = query_count or 1,
		pipelineStatistics = statistics and vulkan.vk.e.VkQueryPipelineStatisticFlagBits(statistics) or 0,
		flags = 0,
	}
	vulkan.assert(
		vulkan.lib.vkCreateQueryPool(device.ptr[0], createInfo, nil, ptr),
		"failed to create query pool"
	)
	return QueryPool:CreateObject{
		ptr = ptr,
		device = device,
		query_count = query_count or 1,
	}
end

function QueryPool:OnRemove()
	if self.device:IsValid() then
		self.device:WaitIdle()
		vulkan.lib.vkDestroyQueryPool(self.device.ptr[0], self.ptr[0], nil)
	end
end

function QueryPool:Reset(cmd, first_query, query_count)
	vulkan.lib.vkCmdResetQueryPool(cmd.ptr[0], self.ptr[0], first_query or 0, query_count or self.query_count)
end

function QueryPool:Begin(cmd, query_index)
	vulkan.lib.vkCmdBeginQuery(cmd.ptr[0], self.ptr[0], query_index, 0)
end

function QueryPool:End(cmd, query_index)
	vulkan.lib.vkCmdEndQuery(cmd.ptr[0], self.ptr[0], query_index)
end

function QueryPool:WriteTimestamp(cmd, query_index, stage)
	vulkan.lib.vkCmdWriteTimestamp(
		cmd.ptr[0],
		vulkan.vk.e.VkPipelineStageFlagBits(stage or "bottom_of_pipe"),
		self.ptr[0],
		query_index
	)
end

function QueryPool:GetResults(first_query, query_count, data_size, flags)
	local results = ffi.new("uint64_t[?]", query_count or 1)
	local result = vulkan.lib.vkGetQueryPoolResults(
		self.device.ptr[0],
		self.ptr[0],
		first_query or 0,
		query_count or 1,
		data_size or ffi.sizeof("uint64_t") * (query_count or 1),
		results,
		ffi.sizeof("uint64_t"),
		flags or
			bit.bor(
				vulkan.vk.VkQueryResultFlagBits.VK_QUERY_RESULT_64_BIT,
				vulkan.vk.VkQueryResultFlagBits.VK_QUERY_RESULT_WAIT_BIT
			)
	)

	if result == 0 then return results end

	return nil
end

return QueryPool:Register()
