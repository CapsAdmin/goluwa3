local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local RENDER_NOOP = _G.RENDER_NOOP or false
local Queue = objects.CreateTemplate("vulkan_queue")
local VkQueueBox = ffi.typeof("$[1]", vulkan.vk.VkQueue)
local VkSemaphoreArray = ffi.typeof("$[?]", vulkan.vk.VkSemaphore)
local UInt32Array = ffi.typeof("uint32_t[?]")
local VkCommandBufferArray = ffi.typeof("$[?]", vulkan.vk.VkCommandBuffer)

function Queue.New(device, family, index)
	local ptr = VkQueueBox()
	vulkan.lib.vkGetDeviceQueue(device.ptr[0], family, index or 0, ptr)
	return Queue:CreateObject{ptr = ptr, device = device, pending_submissions = {}}
end

function Queue:OnRemove() end

function Queue:TrackSubmission(commandBuffer, fence, submissionResources)
	if commandBuffer.on_submit then commandBuffer.on_submit(commandBuffer) end

	local serial = self.device:AllocateSubmissionSerial()
	local keepalive_resources = commandBuffer.keepalive_resources
	commandBuffer.keepalive_resources = nil
	local submission = {
		serial = serial,
		commandBuffer = commandBuffer,
		resources = submissionResources,
		keepalive_resources = keepalive_resources,
		fence = fence,
	}

	if fence then self.pending_submissions[fence] = submission end

	return submission
end

function Queue:RetireFence(fence)
	if not fence or not self.pending_submissions then return end

	local submission = self.pending_submissions[fence]

	if not submission then return end

	self.pending_submissions[fence] = nil
	self.device:MarkSubmissionCompleted(submission.serial)
end

function Queue:HasPendingSubmission(fence)
	return fence ~= nil and
		self.pending_submissions ~= nil and
		self.pending_submissions[fence] ~= nil
end

function Queue:Submit(commandBuffer, imageAvailableSemaphore, renderFinishedSemaphore, inFlightFence)
	if RENDER_NOOP then
		local submission = self:TrackSubmission(
			commandBuffer,
			inFlightFence,
			{imageAvailableSemaphore, renderFinishedSemaphore}
		)
		self:RetireFence(submission.fence)
		return
	end

	local waitStages = imageAvailableSemaphore and
		ffi.new("uint32_t[1]", vulkan.vk.e.VkPipelineStageFlagBits("color_attachment_output")) or
		nil
	vulkan.assert(
		vulkan.lib.vkQueueSubmit(
			self.ptr[0],
			1,
			vulkan.vk.s.SubmitInfo{
				waitSemaphoreCount = imageAvailableSemaphore and 1 or 0,
				pWaitSemaphores = imageAvailableSemaphore and imageAvailableSemaphore.ptr or nil,
				pWaitDstStageMask = waitStages,
				commandBufferCount = 1,
				pCommandBuffers = commandBuffer.ptr,
				signalSemaphoreCount = 1,
				pSignalSemaphores = renderFinishedSemaphore.ptr,
			},
			inFlightFence.ptr[0]
		),
		"failed to submit queue"
	)
	self:TrackSubmission(commandBuffer, inFlightFence, {imageAvailableSemaphore, renderFinishedSemaphore})
end

function Queue:SubmitWith(commandBuffer, waits, signals, fence)
	if RENDER_NOOP then
		local submission = self:TrackSubmission(commandBuffer, fence, {})

		if fence then self:RetireFence(fence) end

		return submission
	end

	local wait_semaphores = VkSemaphoreArray(math.max(#waits, 1))
	local wait_stages = UInt32Array(math.max(#waits, 1))
	local signal_semaphores = VkSemaphoreArray(math.max(#signals, 1))

	for i, wait in ipairs(waits) do
		wait_semaphores[i - 1] = wait.semaphore.ptr[0]
		wait_stages[i - 1] = vulkan.vk.e.VkPipelineStageFlagBits(wait.stage)
	end

	for i, semaphore in ipairs(signals) do
		signal_semaphores[i - 1] = semaphore.ptr[0]
	end

	vulkan.assert(
		vulkan.lib.vkQueueSubmit(
			self.ptr[0],
			1,
			vulkan.vk.s.SubmitInfo{
				waitSemaphoreCount = #waits,
				pWaitSemaphores = wait_semaphores,
				pWaitDstStageMask = wait_stages,
				commandBufferCount = 1,
				pCommandBuffers = commandBuffer.ptr,
				signalSemaphoreCount = #signals,
				pSignalSemaphores = signal_semaphores,
			},
			fence and fence.ptr[0] or nil
		),
		"failed to submit queue"
	)
	return self:TrackSubmission(commandBuffer, fence, {waits, signals})
end

function Queue:SubmitNoWait(commandBuffer, fence)
	if RENDER_NOOP then
		self:RetireFence(self:TrackSubmission(commandBuffer, fence, {}).fence)
		return
	end

	local submission = self:TrackSubmission(commandBuffer, fence, {})
	vulkan.assert(
		vulkan.lib.vkQueueSubmit(
			self.ptr[0],
			1,
			vulkan.vk.s.SubmitInfo{
				waitSemaphoreCount = 0,
				pWaitSemaphores = nil,
				pWaitDstStageMask = nil,
				commandBufferCount = 1,
				pCommandBuffers = commandBuffer.ptr,
				signalSemaphoreCount = 0,
				pSignalSemaphores = nil,
			},
			fence.ptr[0]
		),
		"failed to submit queue"
	)
	return submission
end

-- runs them after each other. One that was begun as "simultaneous" can be there more than once
function Queue:SubmitMany(commandBuffers, fence)
	local submission = self:TrackSubmission(commandBuffers[1], fence, commandBuffers)

	if RENDER_NOOP then
		self:RetireFence(submission.fence)
		return
	end

	local list = VkCommandBufferArray(#commandBuffers)

	for i, cmd in ipairs(commandBuffers) do
		list[i - 1] = cmd.ptr[0]
	end

	vulkan.assert(
		vulkan.lib.vkQueueSubmit(
			self.ptr[0],
			1,
			vulkan.vk.s.SubmitInfo{
				waitSemaphoreCount = 0,
				pWaitSemaphores = nil,
				pWaitDstStageMask = nil,
				commandBufferCount = #commandBuffers,
				pCommandBuffers = list,
				signalSemaphoreCount = 0,
				pSignalSemaphores = nil,
			},
			fence.ptr[0]
		),
		"failed to submit queue"
	)
	return submission
end

function Queue:SubmitFenced(commandBuffer, waitSemaphore, fence)
	if RENDER_NOOP then
		self:RetireFence(self:TrackSubmission(commandBuffer, fence, {}).fence)
		return
	end

	local submission = self:TrackSubmission(commandBuffer, fence, {})
	local waitSemaphoreCount = waitSemaphore and 1 or 0
	local waitStages = waitSemaphore and
		ffi.new("uint32_t[1]", vulkan.vk.e.VkPipelineStageFlagBits("color_attachment_output")) or
		nil
	vulkan.assert(
		vulkan.lib.vkQueueSubmit(
			self.ptr[0],
			1,
			vulkan.vk.s.SubmitInfo{
				waitSemaphoreCount = waitSemaphoreCount,
				pWaitSemaphores = waitSemaphore and waitSemaphore.ptr or nil,
				pWaitDstStageMask = waitStages,
				commandBufferCount = 1,
				pCommandBuffers = commandBuffer.ptr,
				signalSemaphoreCount = 0,
				pSignalSemaphores = nil,
			},
			fence.ptr[0]
		),
		"failed to submit queue (fenced)"
	)
	return submission
end

return Queue:Register()
