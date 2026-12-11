local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local pipeline_names = import("goluwa/render/vulkan/internal/pipeline_names.lua")
local pipeline_statistics = import("goluwa/render/vulkan/internal/pipeline_statistics.lua")
local ShaderModule = import("goluwa/render/vulkan/internal/shader_module.lua")
local ComputePipeline = objects.CreateTemplate("vulkan_compute_pipeline")
local VkPipelineBox = ffi.typeof("$[1]", vulkan.vk.VkPipeline)
local VkComputePipelineCreateInfoBox = ffi.typeof("$[1]", vulkan.vk.VkComputePipelineCreateInfo)

local function start(self)
	if self.__removed then return end

	self.started = true
	self.err = self.shader_module:GetError()

	if self.err then return end

	local info = vulkan.vk.s.PipelineShaderStageCreateInfo{
		stage = vulkan.vk.e.VkShaderStageFlagBits("compute"),
		module = self.shader_module.ptr[0],
		pName = "main",
	}
	local computePipelineCreateInfo = vulkan.vk.s.ComputePipelineCreateInfo{
		stage = info,
		layout = self.pipeline_layout.ptr[0],
		basePipelineHandle = nil,
		basePipelineIndex = -1,
	}
	local info_box = VkComputePipelineCreateInfoBox()
	info_box[0] = computePipelineCreateInfo
	self.job = self.device.pipeline_cache:RunCreate(
		vulkan.lib.vkCreateComputePipelines,
		info_box,
		self.ptr,
		"compute",
		self.name,
		{self.shader_module},
		self.persist
	)
	self.keep = {info, computePipelineCreateInfo, info_box}
end

function ComputePipeline.New(device, shaderModule, pipelineLayout, name, persist)
	local self = ComputePipeline:CreateObject{
		device = device,
		ptr = VkPipelineBox(),
		name = name,
		persist = persist,
		shader_module = shaderModule,
		pipeline_layout = pipelineLayout,
		started = false,
	}
	ShaderModule.WhenReady({shaderModule}, start, self)
	return self
end

function ComputePipeline:IsReady()
	return self.started and not self.err and (not self.job or self.job:IsDone())
end

function ComputePipeline:GetError()
	return self.err or self.job and self.job.err
end

function ComputePipeline:Wait()
	if not self.started then self.shader_module:Wait() end

	if self.err then error(self.err, 0) end

	local job = self.job

	if job then
		self.job = nil
		self.device.pipeline_cache:WaitForJob(job, "compute", self.name)
		pipeline_names.Register("compute", self.ptr[0], self.name)

		if self.device.capture_pipeline_statistics then
			pipeline_statistics.Report(self.device, self.ptr[0], "compute", self.name)
		end

		self.keep = nil
	end
end

function ComputePipeline:OnRemove()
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

return ComputePipeline:Register()
