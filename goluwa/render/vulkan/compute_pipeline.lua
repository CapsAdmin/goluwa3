local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local ShaderModule = import("goluwa/render/vulkan/internal/shader_module.lua")
local shader_entry = import("goluwa/render/shader_entry.lua")
local DescriptorSetLayout = import("goluwa/render/vulkan/internal/descriptor_set_layout.lua")
local PipelineLayout = import("goluwa/render/vulkan/internal/pipeline_layout.lua")
local ComputePipelineInternal = import("goluwa/render/vulkan/internal/compute_pipeline.lua")
local DescriptorPool = import("goluwa/render/vulkan/internal/descriptor_pool.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local render = import("goluwa/render/render.lua")
local common = import("goluwa/render/vulkan/pipeline_common.lua")
local bindless = import("goluwa/render/vulkan/bindless.lua")
local checkpoints = import("goluwa/render/vulkan/internal/checkpoints.lua")
local RayTracingPipelineInternal = import("goluwa/render/vulkan/internal/ray_tracing_pipeline.lua")
local ComputePipeline = objects.CreateTemplate("render_compute_pipeline")
local RAY_TRACING_STAGE_BITS = 0x100 + 0x200 + 0x400 + 0x800

local function normalize_compat_config(config)
	if config.shader_stages then return config end

	local descriptor_sets = {}

	if config.descriptor_layout then
		for _, ds in ipairs(config.descriptor_layout) do
			descriptor_sets[#descriptor_sets + 1] = {
				type = ds.type,
				binding_index = ds.binding_index,
				count = ds.count,
				set_index = ds.set_index or 0,
			}
		end
	end

	local max_push_size = 0

	for _, range in ipairs(config.push_constant_ranges or {}) do
		max_push_size = math.max(max_push_size, (range.offset or 0) + (range.size or 0))
	end

	return {
		DescriptorSetCount = config.DescriptorSetCount or config.descriptor_set_count,
		LocalSize = config.LocalSize or config.local_size or config.workgroup_size,
		pool_sizes = config.pool_sizes,
		descriptor_pool = config.descriptor_pool,
		shader_stages = {
			{
				type = "compute",
				code = assert(config.shader, "ComputePipeline.New: shader is required"),
				descriptor_sets = descriptor_sets,
				push_constants = max_push_size > 0 and {
					offset = 0,
					size = max_push_size,
				} or nil,
			},
		},
	}
end

local function build_descriptor_layouts(config)
	local layout_maps = {}
	local pool_size_map = {}
	local descriptor_binding_counts = {}
	local uniform_buffers = {}
	local all_stage_bits = 0
	local max_push_end = 0
	local has_push_constants = false

	for _, stage in ipairs(config.shader_stages) do
		if stage.type ~= "compute" then
			error("ComputePipeline.New: only compute shader stages are supported", 3)
		end

		local stage_bits = config.ray_tracing and
			RAY_TRACING_STAGE_BITS or
			common.get_shader_stage_bits_u32(stage.type)
		all_stage_bits = bit.bor(all_stage_bits, stage_bits)

		for _, ds in ipairs(stage.descriptor_sets or {}) do
			local set_index = ds.set_index or 0
			local binding_index = assert(ds.binding_index, "ComputePipeline.New: descriptor binding_index is required")
			layout_maps[set_index] = layout_maps[set_index] or {}
			local layout_map = layout_maps[set_index]

			if layout_map[binding_index] then
				layout_map[binding_index].stageFlags = bit.bor(layout_map[binding_index].stageFlags, stage_bits)
			else
				layout_map[binding_index] = {
					binding_index = binding_index,
					type = ds.type,
					stageFlags = stage_bits,
					count = ds.count or 1,
				}

				if set_index ~= bindless.SET_INDEX then
					pool_size_map[ds.type] = (pool_size_map[ds.type] or 0) + (ds.count or 1)
				end
			end

			descriptor_binding_counts[set_index] = descriptor_binding_counts[set_index] or {}
			descriptor_binding_counts[set_index][binding_index] = layout_map[binding_index].count or 1

			if ds.type == "uniform_buffer" or ds.type == "uniform_buffer_dynamic" then
				uniform_buffers[binding_index] = ds.args and ds.args[1] or nil
			end
		end

		if stage.push_constants then
			has_push_constants = true
			local offset = stage.push_constants.offset or 0
			local size = assert(stage.push_constants.size, "ComputePipeline.New: push constants size is required")
			max_push_end = math.max(max_push_end, offset + size)
		end
	end

	local push_constant_ranges = {}

	if has_push_constants then
		push_constant_ranges[1] = {
			stage = all_stage_bits,
			offset = 0,
			size = max_push_end,
		}
	end

	local descriptor_set_layouts = {}
	local max_set_index = 0

	for set_index in pairs(layout_maps) do
		max_set_index = math.max(max_set_index, set_index)
	end

	local bindless_state = bindless.Get(config.vulkan_instance.device)

	for set_index = 0, max_set_index do
		if set_index == bindless.SET_INDEX and layout_maps[set_index] then
			descriptor_set_layouts[set_index + 1] = bindless_state.layout
			descriptor_binding_counts[set_index] = bindless_state.binding_counts
		else
			local layout_map = layout_maps[set_index] or {}
			local layout = {}

			for _, entry in pairs(layout_map) do
				layout[#layout + 1] = entry
			end

			table.sort(layout, function(a, b)
				return a.binding_index < b.binding_index
			end)

			descriptor_set_layouts[set_index + 1] = DescriptorSetLayout.New(config.vulkan_instance.device, layout)
		end
	end

	local pool_sizes = {}

	for descriptor_type, count in pairs(pool_size_map) do
		pool_sizes[#pool_sizes + 1] = {
			type = descriptor_type,
			count = count,
		}
	end

	return {
		descriptor_set_layouts = descriptor_set_layouts,
		pool_sizes = pool_sizes,
		descriptor_binding_counts = descriptor_binding_counts,
		uniform_buffers = uniform_buffers,
		push_constant_ranges = push_constant_ranges,
	}
end

common.bind_texture_registry(ComputePipeline)
common.bind_descriptor_set_methods(ComputePipeline)

function ComputePipeline.New(vulkan_instance, raw_config)
	local config = normalize_compat_config(raw_config)
	config.vulkan_instance = vulkan_instance
	local self = ComputePipeline:CreateObject{
		vulkan_instance = vulkan_instance,
		config = config,
	}
	local stage = assert(
		config.shader_stages and config.shader_stages[1],
		"ComputePipeline.New: shader_stages[1] is required"
	)
	local local_size = config.LocalSize

	if type(local_size) == "number" then
		local_size = {x = local_size, y = local_size, z = 1}
	elseif type(local_size) ~= "table" then
		local_size = {x = 8, y = 8, z = 1}
	else
		local_size = {
			x = local_size.x or local_size[1] or 8,
			y = local_size.y or local_size[2] or 8,
			z = local_size.z or local_size[3] or 1,
		}
	end

	local shader

	if not config.ray_tracing then
		shader = ShaderModule.New(
			vulkan_instance.device,
			shader_entry.Build(
				"compute",
				assert(stage.code, "ComputePipeline.New: compute shader code is required"),
				{local_size = local_size}
			),
			"compute",
			config.name
		)
	end

	local descriptor_info = build_descriptor_layouts(config)

	if #descriptor_info.push_constant_ranges > 0 then
		local device_properties = vulkan_instance.physical_device:GetProperties()
		local max_push_constants_size = device_properties.limits.maxPushConstantsSize
		local range = descriptor_info.push_constant_ranges[1]

		if range.size > max_push_constants_size then
			error(
				string.format(
					"ComputePipeline.New: push constants size %d exceeds device limit %d",
					range.size,
					max_push_constants_size
				),
				3
			)
		end
	end

	local pipeline_layout = PipelineLayout.New(
		vulkan_instance.device,
		descriptor_info.descriptor_set_layouts,
		descriptor_info.push_constant_ranges
	)
	local pipeline

	if config.ray_tracing then
		pipeline = RayTracingPipelineInternal.New(
			vulkan_instance.device,
			{
				name = config.name,
				stages = {
					{name = "raygeneration", code = shader_entry.Build("raygeneration", stage.code)},
					{name = "closesthit", code = config.ray_tracing.closesthit},
					{name = "miss", code = config.ray_tracing.miss},
					config.ray_tracing.anyhit and {name = "anyhit", code = config.ray_tracing.anyhit} or nil,
				},
				pipeline_layout = pipeline_layout,
				max_recursion_depth = 1,
				max_ray_payload_size = 4,
			}
		)
	else
		pipeline = ComputePipelineInternal.New(
			vulkan_instance.device,
			shader,
			pipeline_layout,
			config.name,
			config.persist_pipeline
		)
	end

	local descriptor_set_count = config.DescriptorSetCount or 1
	local pool_sizes = config.pool_sizes or config.descriptor_pool or descriptor_info.pool_sizes
	local descriptor_pools = {}
	local descriptor_sets = {}

	if #descriptor_info.descriptor_set_layouts > 0 then
		local bindless_state = bindless.Get(vulkan_instance.device)
		local own_set_count = 0

		for _, layout in ipairs(descriptor_info.descriptor_set_layouts) do
			if layout ~= bindless_state.layout then own_set_count = own_set_count + 1 end
		end

		if own_set_count > 0 then
			local pool_sizes_for_all_sets = {}

			for i, pool_size in ipairs(pool_sizes) do
				pool_sizes_for_all_sets[i] = {type = pool_size.type, count = pool_size.count * descriptor_set_count}
			end

			if not pool_sizes_for_all_sets[1] then
				pool_sizes_for_all_sets[1] = {type = "sampler", count = 1}
			end

			descriptor_pools[1] = DescriptorPool.New(vulkan_instance.device, pool_sizes_for_all_sets, own_set_count * descriptor_set_count)
		end

		for frame = 1, descriptor_set_count do
			local frame_sets = {}

			for i, layout in ipairs(descriptor_info.descriptor_set_layouts) do
				if layout == bindless_state.layout then
					frame_sets[i] = bindless_state.set
				else
					frame_sets[i] = descriptor_pools[1]:AllocateDescriptorSet(layout)
				end
			end

			descriptor_sets[frame] = frame_sets
		end
	end

	self.shader = shader
	self.ray_tracing = config.ray_tracing ~= nil
	self.pipeline = pipeline
	self.pipeline_layout = pipeline_layout
	self.descriptor_set_layouts = descriptor_info.descriptor_set_layouts
	self.descriptor_binding_counts = descriptor_info.descriptor_binding_counts
	self.descriptor_pools = descriptor_pools
	self.descriptor_sets = descriptor_sets
	self.push_constant_ranges = descriptor_info.push_constant_ranges
	self.uniform_buffers = descriptor_info.uniform_buffers
	self.local_size = local_size
	self:InitializeTextureRegistry(vulkan_instance.device)
	self.PushConstants = common.push_constants

	for frame_index = 1, descriptor_set_count do
		for _, shader_stage in ipairs(config.shader_stages or {}) do
			if shader_stage.descriptor_sets then
				for _, ds in ipairs(shader_stage.descriptor_sets) do
					if ds.args then
						local args = ds.args

						if type(args) == "function" then args = args() end

						if type(args) ~= "table" then args = {args} end

						self:UpdateDescriptorSet(ds.type, frame_index, ds.binding_index, ds.set_index or 0, unpack(args))
					end
				end
			end
		end
	end

	self.sampler_config = common.normalize_pipeline_sampler_config(config.Sampler or config.sampler)
	return self
end

function ComputePipeline:GetDescriptorSetCount()
	return self.descriptor_sets and #self.descriptor_sets or 0
end

function ComputePipeline:GetUniformBuffer(binding_index)
	local ub = self.uniform_buffers[binding_index]

	if not ub then
		error("Invalid uniform buffer binding index: " .. tostring(binding_index), 2)
	end

	return ub
end

function ComputePipeline:Wait()
	self.pipeline:Wait()
end

function ComputePipeline:Bind(cmd, frame_index, dynamic_offsets)
	frame_index = frame_index or 1

	if not self.ray_tracing then
		self.pipeline:Wait()
		cmd:BindPipeline(self.pipeline, "compute")
	end

	if self.descriptor_sets and #self.descriptor_sets > 0 then
		if not self.ray_tracing then
			local sets = self.descriptor_sets[frame_index] or self.descriptor_sets[1]
			cmd:BindDescriptorSets("compute", self.pipeline_layout, sets, dynamic_offsets, 0)
		end
	end
end

function ComputePipeline:Dispatch(cmd, group_count_x, group_count_y, group_count_z, frame_index, dynamic_offsets)
	if checkpoints.enabled then
		cmd.checkpoint_context = self.config.name
		checkpoints.Set(cmd, "dispatch " .. tostring(self.config.name))
	end

	self:Bind(cmd, frame_index, dynamic_offsets)
	cmd:Dispatch(group_count_x or 1, group_count_y or 1, group_count_z or 1)
end

function ComputePipeline:DispatchIndirect(cmd, buffer, offset, frame_index, dynamic_offsets)
	if checkpoints.enabled then
		cmd.checkpoint_context = self.config.name
		checkpoints.Set(cmd, "dispatch indirect " .. tostring(self.config.name))
	end

	self:Bind(cmd, frame_index, dynamic_offsets)
	cmd:DispatchIndirect(buffer, offset)
end

function ComputePipeline:DispatchForSize(cmd, width, height, depth, frame_index, dynamic_offsets)
	if self.ray_tracing then
		self:Bind(cmd, frame_index, dynamic_offsets)
		self.pipeline:DispatchRays(
			cmd,
			width or 1,
			height or 1,
			depth or 1,
			self.descriptor_sets[frame_index or 1] or self.descriptor_sets[1],
			dynamic_offsets
		)
		return
	end

	local ls = self.local_size
	local gx = math.ceil((width or 1) / math.max(ls.x, 1))
	local gy = math.ceil((height or 1) / math.max(ls.y, 1))
	local gz = math.ceil((depth or 1) / math.max(ls.z, 1))
	self:Dispatch(cmd, gx, gy, gz, frame_index, dynamic_offsets)
end

function ComputePipeline:OnRemove()
	if self.pipeline then self.pipeline:Remove() end

	if self.shader then self.shader:Remove() end

	if self.descriptor_pools then
		for _, pool in ipairs(self.descriptor_pools) do
			if pool then pool:Remove() end
		end
	end

	if self.descriptor_set_layouts then
		for _, layout in ipairs(self.descriptor_set_layouts) do
			if layout ~= self.bindless.layout then layout:Remove() end
		end
	end

	if self.pipeline_layout then self.pipeline_layout:Remove() end
end

return ComputePipeline:Register()
