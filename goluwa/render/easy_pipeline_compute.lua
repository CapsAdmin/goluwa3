local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local render = import("goluwa/render/render.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local GraphicsPipeline = import("goluwa/render/vulkan/graphics_pipeline.lua")
local UniformBuffer = import("goluwa/render/uniform_buffer.lua")
local Framebuffer = import("goluwa/render/framebuffer.lua")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local base = import("goluwa/render/easy_pipeline_base.lua")
local EasyPipeline = base.EasyPipeline
local resolve_draw_frame_index = base.resolve_draw_frame_index
local resolve_draw_framebuffer = base.resolve_draw_framebuffer
local get_compute_sampled_descriptor = base.get_compute_sampled_descriptor
local EasyPipelineCompute = objects.CreateTemplate("render_easy_pipeline_compute")

do
	EasyPipelineCompute.Base = EasyPipeline

	function EasyPipelineCompute:UploadConstants()
		self.dynamic_offsets = nil

		if self.uniform_buffer_order[1] then
			local offsets = {}
			local frame_index = render.GetCurrentFrame() or 1

			for i, name in ipairs(self.uniform_buffer_order) do
				local info = self.uniform_buffer_types[name]
				local data = info.ubo:GetData()
				base.upload_block(self, info.block, data, name)
				offsets[i] = info.ubo:Upload(frame_index)
			end

			self.dynamic_offsets = offsets
		end

		self:UploadPushConstants()
	end

	function EasyPipelineCompute:Dispatch(cmd, group_count_x, group_count_y, group_count_z, frame_index, dynamic_offsets)
		if not self.pipeline or not self.pipeline.Dispatch then
			error("EasyPipeline:Dispatch is only available for compute pipelines", 2)
		end

		cmd = cmd or render.GetCommandBuffer()
		render.PushCommandBuffer(cmd)

		if self.on_draw then
			self:on_draw(cmd)
		else
			self:UploadConstants()
			local descriptor_slot = frame_index or self._descriptor_slot
			self.pipeline:Dispatch(
				cmd,
				group_count_x or 1,
				group_count_y or 1,
				group_count_z or 1,
				descriptor_slot,
				dynamic_offsets or self.dynamic_offsets
			)
		end

		render.PopCommandBuffer()
	end

	function EasyPipelineCompute:DispatchIndirect(cmd, buffer, offset, frame_index)
		cmd = cmd or render.GetCommandBuffer()
		render.PushCommandBuffer(cmd)
		self:UploadConstants()
		self.pipeline:DispatchIndirect(
			cmd,
			buffer,
			offset,
			frame_index or self._descriptor_slot,
			self.dynamic_offsets
		)
		render.PopCommandBuffer()
	end

	function EasyPipelineCompute:DispatchForSize(cmd, width, height, depth, frame_index, dynamic_offsets)
		if not self.pipeline or not self.pipeline.DispatchForSize then
			error("EasyPipeline:DispatchForSize is only available for compute pipelines", 2)
		end

		cmd = cmd or render.GetCommandBuffer()
		render.PushCommandBuffer(cmd)

		if self.on_draw then
			self:on_draw(cmd)
		else
			self:UploadConstants()
			local descriptor_slot = frame_index or self._descriptor_slot
			self.pipeline:DispatchForSize(
				cmd,
				width,
				height,
				depth,
				descriptor_slot,
				dynamic_offsets or self.dynamic_offsets
			)
		end

		render.PopCommandBuffer()
	end

	function EasyPipelineCompute:GetBindingIndex(name)
		return self.binding_of_name[name] or
			error(
				"EasyPipeline: pipeline " .. tostring(self.config.Name) .. " has no image named " .. tostring(name),
				2
			)
	end

	function EasyPipelineCompute:BindStorageImage(cmd, slot, name, texture)
		cmd = cmd or render.GetCommandBuffer()
		render.TransitionResourceToComputeStorage(texture, {cmd = cmd})
		self:UpdateDescriptorSet("storage_image", slot, self:GetBindingIndex(name), 0, texture:GetView())
	end

	function EasyPipelineCompute:BindSampledImage(cmd, slot, name, texture)
		cmd = cmd or render.GetCommandBuffer()
		local view, sampler = get_compute_sampled_descriptor(texture)
		self:UpdateDescriptorSet("combined_image_sampler", slot, self:GetBindingIndex(name), 0, view, sampler)
	end

	function EasyPipelineCompute:GetNextDescriptorSlot(cmd)
		cmd = cmd or render.GetCommandBuffer()

		if not self._descriptor_slot or self._descriptor_slot_cmd ~= cmd then
			self._descriptor_slot_cmd = cmd
			self._descriptor_slot = 0
		end

		self._descriptor_slot = self._descriptor_slot + 1
		return self._descriptor_slot
	end

	function EasyPipelineCompute:Bind(cmd, resources)
		cmd = cmd or render.GetCommandBuffer()
		local slot = self:GetNextDescriptorSlot(cmd)

		if resources.storage then
			for i, tex in ipairs(resources.storage) do
				render.TransitionResourceToComputeStorage(tex, {cmd = cmd})
				self:UpdateDescriptorSet(
					"storage_image",
					slot,
					self._storage_bindings[i],
					0,
					tex:GetView()
				)
			end
		end

		if resources.sampled then
			for i, tex in ipairs(resources.sampled) do
				local view, sampler = get_compute_sampled_descriptor(tex)
				self:UpdateDescriptorSet(
					"combined_image_sampler",
					slot,
					self._sampled_bindings[i],
					0,
					view,
					sampler
				)
			end
		end

		if resources.buffers then
			for i, buf in ipairs(resources.buffers) do
				self:UpdateDescriptorSet(
					"storage_buffer",
					slot,
					self._buffer_bindings[i],
					0,
					buf,
					buf:GetSize()
				)
			end
		end

		return slot
	end

	local config_keys = list.to_set{
		"Name",
		"Write",
		"Source",
		"Block",
		"OnDraw",
		"Shader",
		"CustomDeclarations",
		"UniformBuffers",
		"StorageImages",
		"SampledImages",
		"StorageBuffers",
		"DescriptorSets",
		"RayGeneration",
		"Bindless",
		"LocalSize",
		"DescriptorSetCount",
		"TimingGroup",
		"OnPreDraw",
		"ColorFormat",
		"DepthFormat",
		"DescriptorSetsPerFrame",
		"DontCreateFramebuffers",
		"LazyFramebuffers",
		"FramebufferCount",
		"FramebufferSize",
		"Scale",
		"DepthClear",
		"ReadOnlyDepth",
		"ClearColors",
		"MipMapLevels",
		"ColorImageUsage",
	}

	local function build_compute(config)
		local write = config.Write
		local source = config.Source

		if type(config.Block) == "table" then
			write = write or config.Block.Write
			source = source or config.Block.Source
		end

		local self = EasyPipelineCompute:CreateObject()
		self.on_draw = config.OnDraw or nil
		self.config = config
		local block = config.Block or {}
		local uniform_buffers = {}
		local uniform_buffer_types = {}
		local uniform_buffer_order = {}
		local push_constant_size = 0

		if #block > 0 then
			block.Name = "_u_compute"
			block._is_unnamed = true

			if block.Write == nil and write then block.Write = write end

			if block.Source == nil and source then block.Source = source end

			local struct_name, ctype = EasyPipeline.BuildPushConstantBlock(block.Name, block)
			push_constant_size = ffi.sizeof(ctype)
			self.push_constant_structs = {[struct_name] = ctype()}
			self.push_constant_blocks = {[block.Name] = block}
			self.push_constant_block_order = {block.Name}
			self.push_constant_block_offsets = {[block.Name] = 0}
			self.push_constant_size = push_constant_size
			self.push_constant_source = source
			self.push_constant_write = write
		else
			self.push_constant_structs = {}
			self.push_constant_blocks = {}
			self.push_constant_block_order = {}
			self.push_constant_block_offsets = {}
			self.push_constant_size = 0
			self.push_constant_source = nil
			self.push_constant_write = nil
		end

		self.uniform_buffer_order = uniform_buffer_order
		self.uniform_buffer_types = uniform_buffer_types
		self.uniform_buffers = uniform_buffers
		self.push_constant_cache_by_cmd = setmetatable({}, {__mode = "k"})
		self._push_constant_stages = {"compute"}
		local buffer_bindings = {}

		for _, info in ipairs(config.StorageBuffers or {}) do
			buffer_bindings[#buffer_bindings + 1] = info.binding_index
		end

		self._buffer_bindings = buffer_bindings
		local bindless_descriptor_capacities = render.GetBindlessDescriptorCapacities()
		local bindless_texture_capacity = bindless_descriptor_capacities.textures
		local bindless_cubemap_capacity = bindless_descriptor_capacities.cubemaps
		local bindless_view_capacity = bindless_descriptor_capacities.views
		local bindless_sampler_capacity = bindless_descriptor_capacities.samplers
		local ray_generation = config.RayGeneration
		local shader_header = glsl_meta.build_shader_header(
			bindless_texture_capacity,
			bindless_cubemap_capacity,
			ray_generation and
				{
					"#extension GL_EXT_ray_tracing : require",
					ray_generation.extension or
					"",
					"#define texture(s, uv) textureLod(s, uv, 0.0)",
					"#define gl_GlobalInvocationID gl_LaunchIDEXT",
				} or
				{"#extension GL_NV_compute_shader_derivatives : require"},
			bindless_view_capacity,
			bindless_sampler_capacity,
			render.GetDevice()
		)
		local push_constant_glsl = ""

		if #block > 0 then
			push_constant_glsl = "layout(push_constant, scalar) uniform ComputeConstants {\n" .. glsl_meta.build_glsl_fields(block.Block) .. "} compute;\n\n"
		end

		local descriptor_sets = config.Bindless == false and
			{} or
			glsl_meta.build_base_descriptor_sets(
				bindless_texture_capacity,
				bindless_cubemap_capacity,
				bindless_view_capacity,
				bindless_sampler_capacity
			)

		for _, info in ipairs(config.StorageBuffers or {}) do
			descriptor_sets[#descriptor_sets + 1] = {
				type = "storage_buffer",
				binding_index = info.binding_index,
				stageFlags = "compute",
				set_index = info.set_index or 0,
				count = info.count,
			}
		end

		for _, ds in ipairs(config.DescriptorSets or {}) do
			descriptor_sets[#descriptor_sets + 1] = ds
		end

		local next_uniform_binding = {}

		for _, desc in ipairs(descriptor_sets) do
			local set_index = desc.set_index or 0

			if desc.binding_index >= (next_uniform_binding[set_index] or 0) then
				next_uniform_binding[set_index] = desc.binding_index + 1
			end
		end

		for _, block_info in ipairs(config.UniformBuffers or {}) do
			if block_info.Name == nil then
				error("EasyPipelineCompute.New: uniform buffer is missing a name", 2)
			end

			local info = {}

			for key, value in pairs(block_info) do
				info[key] = value
			end

			if info.binding_index ~= nil then
				error(
					"EasyPipelineCompute.New: uniform buffer " .. info.Name .. " in pipeline " .. tostring(config.Name) .. " has a binding_index, uniform buffer bindings are assigned automatically",
					2
				)
			end

			local set_index = info.set_index or 0
			info.binding_index = next_uniform_binding[set_index] or 0
			next_uniform_binding[set_index] = info.binding_index + 1
			glsl_meta.hoist_inline_block_metadata(info)
			info._writers = info._writers or glsl_meta.collect_block_writers(info.Block)
			info.Block = glsl_meta.flatten_fields(info.Block)

			if not info.Block[1] then
				error(
					"EasyPipelineCompute.New: uniform buffer " .. tostring(info.Name) .. " has no fields",
					2
				)
			end

			local ffi_code = glsl_meta.build_ffi_struct("scalar", info.Block)
			local glsl_fields, glsl_structs = glsl_meta.build_glsl_fields(info.Block)
			local ubo = UniformBuffer.New(
				ffi_code,
				(config.Name or "pipeline") .. ".ubo." .. info.Name,
				info.UploadScope == "persistent_keyed" and
					UniformBuffer.PERSISTENT_KEYED_INITIAL_SLOTS or
					nil
			)
			info.Source = glsl_meta.normalize_block_source(
				info,
				ffi.sizeof(ubo.struct),
				glsl_meta.get_scalar_block_alignment(info.Block),
				"uniform buffer block"
			)
			local block_type_name = glsl_meta.normalize_block_type_name(info.Name)
			uniform_buffer_order[#uniform_buffer_order + 1] = info.Name
			uniform_buffer_types[info.Name] = {
				ubo = ubo,
				block = info,
				debug_name = (config.Name or "pipeline") .. ".ubo." .. info.Name,
				field_descriptors = glsl_meta.build_field_descriptors(ubo.struct, info.Block),
				glsl = string.format(
					"%slayout(scalar, set = %d, binding = %d) uniform %s {\n%s} %s;",
					glsl_structs,
					info.set_index or 0,
					info.binding_index,
					block_type_name,
					glsl_fields,
					info.Name
				),
			}
			uniform_buffers[info.Name] = ubo
			descriptor_sets[#descriptor_sets + 1] = {
				type = "uniform_buffer_dynamic",
				binding_index = info.binding_index,
				set_index = info.set_index or 0,
				args = {ubo.buffer, ubo.aligned_size},
			}
		end

		local local_size = config.LocalSize or {x = 8, y = 8, z = 1}
		local local_size_glsl = ""
		local uniform_buffer_glsl = ""

		if local_size and not ray_generation then
			if type(local_size) == "number" then
				local_size = {x = local_size, y = local_size, z = 1}
			else
				local_size = {
					x = local_size.x or local_size[1] or 8,
					y = local_size.y or local_size[2] or 8,
					z = local_size.z or local_size[3] or 1,
				}
			end

			local_size_glsl = string.format(
				"layout(local_size_x = %d, local_size_y = %d, local_size_z = %d) in;\n\n",
				local_size.x,
				local_size.y,
				local_size.z
			)
		end

		for _, name in ipairs(uniform_buffer_order) do
			uniform_buffer_glsl = uniform_buffer_glsl .. uniform_buffer_types[name].glsl .. "\n\n"
		end

		local ray_tracing

		if ray_generation then
			ray_tracing = {
				closesthit = "#version 460\n#extension GL_EXT_ray_tracing : require\nlayout(location = 0) rayPayloadInEXT int payload;\nvoid main() {}\n",
				miss = "#version 460\n#extension GL_EXT_ray_tracing : require\nlayout(location = 0) rayPayloadInEXT int payload;\nvoid main() {}\n",
				anyhit = ray_generation.anyhit and
					shader_header .. (
						config.CustomDeclarations or
						""
					) .. uniform_buffer_glsl .. ray_generation.anyhit or
					nil,
			}
		end

		self.pipeline = render.CreateComputePipeline{
			name = config.Name,
			ray_tracing = ray_tracing,
			DescriptorSetCount = config.DescriptorSetCount or
				(
					render.target:IsValid() and
					render.target.image_count
				)
				or
				1,
			LocalSize = local_size,
			shader_stages = {
				{
					type = "compute",
					code = shader_header .. (
							config.CustomDeclarations or
							""
						) .. (
							ray_generation and
							ray_generation.declarations or
							""
						) .. local_size_glsl .. push_constant_glsl .. uniform_buffer_glsl .. (
							config.Shader or
							""
						),
					descriptor_sets = descriptor_sets,
					push_constants = push_constant_size > 0 and
						{
							offset = 0,
							size = push_constant_size,
						} or
						nil,
				},
			},
		}
		return self
	end

	local function get_first_free_binding(config)
		local next_binding = 0

		for _, ds in ipairs(config.DescriptorSets or {}) do
			if (ds.set_index or 0) == 0 and ds.binding_index >= next_binding then
				next_binding = ds.binding_index + 1
			end
		end

		for _, info in ipairs(config.StorageBuffers or {}) do
			if info.binding_index >= next_binding then
				next_binding = info.binding_index + 1
			end
		end

		return next_binding
	end

	local function check_image_entry(info, allowed, what, constructor, pipeline_name)
		for key in pairs(info) do
			if not allowed[key] then
				error(
					constructor .. ": unknown " .. what .. " key " .. tostring(key) .. " in pipeline " .. tostring(pipeline_name),
					4
				)
			end
		end

		if type(info.Name) ~= "string" then
			error(
				constructor .. ": a " .. what .. " in pipeline " .. tostring(pipeline_name) .. " needs a Name",
				4
			)
		end
	end

	local function expand_attachment_images(config)
		if not config.StorageImages then return config, "" end

		local color_formats, debug_views = glsl_meta.get_color_formats(config)
		local attachment_index_of_name = base.get_attachment_index_of_name(debug_views)
		local images = {}
		local writers = {}
		local first_image

		for i, info in ipairs(config.StorageImages) do
			local shorthand = info.Attachment ~= nil

			for key in pairs(info) do
				if key ~= "Attachment" and key ~= "DstStage" then shorthand = false end
			end

			if shorthand then
				local index = attachment_index_of_name[info.Attachment] or
					error(
						"EasyPipelineCompute.New: " .. tostring(config.Name) .. " has no attachment named " .. tostring(info.Attachment),
						3
					)
				local format = color_formats[index]
				local qualifier = glsl_meta.STORAGE_IMAGE_FORMATS[format] or
					error(
						"EasyPipelineCompute.New: attachment " .. info.Attachment .. " of " .. tostring(config.Name) .. " has format " .. tostring(format) .. ", which compute cannot write",
						3
					)
				local name = "out_" .. info.Attachment
				local components = #debug_views[index].swizzle
				local value_type = components == 1 and "float" or "vec" .. components
				local padded = components == 4 and
					"value" or
					components == 3 and
					"vec4(value, 1.0)" or
					components == 2 and
					"vec4(value, 0.0, 0.0)" or
					"vec4(value, 0.0, 0.0, 0.0)"
				images[i] = {
					Name = name,
					Format = qualifier,
					Access = "writeonly",
					Attachment = info.Attachment,
					DstStage = info.DstStage or "all_commands",
				}
				first_image = first_image or name
				writers[#writers + 1] = string.format(
					"void set_%s(%s value) { imageStore(%s, pass_pixel, %s); }\n",
					info.Attachment,
					value_type,
					name,
					padded
				)
			else
				images[i] = info
			end
		end

		if not first_image then return config, "" end

		local expanded = table.shallow_copy(config)
		expanded.StorageImages = images
		return expanded,
		table.concat{
			"ivec2 pass_pixel;\nivec2 pass_size;\nvec2 pass_coord;\nvec2 in_uv;\n",
			"bool pass_init() {\n",
			"\tpass_pixel = ivec2(gl_GlobalInvocationID.xy);\n",
			"\tpass_size = imageSize(",
			first_image,
			");\n",
			"\tpass_coord = vec2(pass_pixel) + 0.5;\n",
			"\tin_uv = pass_coord / vec2(pass_size);\n",
			"\treturn all(lessThan(pass_pixel, pass_size));\n}\n",
			table.concat(writers),
		}
	end

	local function declare_images(config, storage_keys, sampled_keys, constructor, helper_glsl)
		local storage_images = {}
		local sampled_images = {}
		local descriptor_sets = {}
		local declarations = {}
		local binding_of_name = {}
		local next_binding = get_first_free_binding(config)

		for _, ds in ipairs(config.DescriptorSets or {}) do
			descriptor_sets[#descriptor_sets + 1] = ds
		end

		for _, info in ipairs(config.StorageImages or {}) do
			check_image_entry(info, storage_keys, "storage image", constructor, config.Name)

			if type(info.Format) ~= "string" then
				error(
					constructor .. ": storage image " .. info.Name .. " in pipeline " .. tostring(config.Name) .. " needs a Format",
					3
				)
			end

			storage_images[#storage_images + 1] = {
				binding_index = next_binding,
				set_index = 0,
				attachment = info.Attachment,
				get_texture = info.GetTexture,
				dst_stage = info.DstStage,
			}
			descriptor_sets[#descriptor_sets + 1] = {
				type = "storage_image",
				binding_index = next_binding,
				stageFlags = "compute",
				set_index = 0,
			}
			declarations[#declarations + 1] = string.format(
				"layout(set = 0, binding = %d, %s) uniform %s%s %s;\n",
				next_binding,
				info.Format,
				info.Access and info.Access .. " " or "",
				info.Type or "image2D",
				info.Name
			)
			binding_of_name[info.Name] = next_binding
			next_binding = next_binding + 1
		end

		for _, info in ipairs(config.SampledImages or {}) do
			check_image_entry(info, sampled_keys, "sampled image", constructor, config.Name)
			sampled_images[#sampled_images + 1] = {
				binding_index = next_binding,
				set_index = 0,
				get_texture = info.GetTexture,
				get_descriptor = info.GetDescriptor,
			}
			descriptor_sets[#descriptor_sets + 1] = {
				type = "combined_image_sampler",
				binding_index = next_binding,
				stageFlags = "compute",
				set_index = 0,
			}
			declarations[#declarations + 1] = string.format(
				"layout(set = 0, binding = %d) uniform %s %s;\n",
				next_binding,
				info.Type or "sampler2D",
				info.Name
			)
			binding_of_name[info.Name] = next_binding
			next_binding = next_binding + 1
		end

		local compute_config = table.copy(config)
		compute_config.StorageImages = nil
		compute_config.SampledImages = nil
		compute_config.DescriptorSets = descriptor_sets
		compute_config.CustomDeclarations = table.concat(declarations) .. (
				helper_glsl or
				""
			) .. (
				config.CustomDeclarations or
				""
			)
		return compute_config, storage_images, sampled_images, binding_of_name
	end

	local storage_image_keys = list.to_set{"Name", "Format", "Access", "Type", "Attachment", "GetTexture", "DstStage"}
	local sampled_image_keys = list.to_set{"Name", "Type", "GetTexture", "GetDescriptor"}

	function EasyPipelineCompute.New(config)
		base.check_config_keys(config, config_keys, "EasyPipelineCompute.New")
		local frame_span = math.max(render.GetSwapchainImageCount() or 1, 1)
		local slots_per_frame = config.DescriptorSetsPerFrame or 16

		if not config.Shader then
			if not config.OnDraw then
				error(
					"EasyPipelineCompute.New: " .. tostring(config.Name) .. " has neither a Shader nor an OnDraw",
					2
				)
			end

			local self = EasyPipelineCompute:CreateObject()
			self.config = config
			self.on_pre_draw = config.OnPreDraw
			self.on_draw = config.OnDraw
			self.uniform_buffer_types = {}
			self.actual_color_formats = {}
			self.debug_views = {}
			self.attachment_index_of_name = {}
			self.compute_pass_frame_span = frame_span
			self.compute_pass_slots_per_frame = slots_per_frame
			return self
		end

		local expanded, helper_glsl = expand_attachment_images(config)
		local compute_config, storage_images, sampled_images, binding_of_name = declare_images(
			expanded,
			storage_image_keys,
			sampled_image_keys,
			"EasyPipelineCompute.New",
			helper_glsl
		)
		compute_config.OnDraw = nil

		if compute_config.DescriptorSetCount == nil then
			compute_config.DescriptorSetCount = math.max(frame_span * slots_per_frame, config.FramebufferCount or 1)
		end

		local self = build_compute(compute_config)
		local storage_bindings = {}
		local sampled_bindings = {}

		for i, info in ipairs(storage_images) do
			storage_bindings[i] = info.binding_index
		end

		for i, info in ipairs(sampled_images) do
			sampled_bindings[i] = info.binding_index
		end

		self.config = config
		self.actual_color_formats, self.debug_views = glsl_meta.get_color_formats(config)
		self.attachment_index_of_name = base.get_attachment_index_of_name(self.debug_views)
		self.on_pre_draw = config.OnPreDraw or nil
		self.on_draw = config.OnDraw or nil
		self.storage_images = storage_images
		self.sampled_images = sampled_images
		self._storage_bindings = storage_bindings
		self._sampled_bindings = sampled_bindings
		self.binding_of_name = binding_of_name
		self.compute_pass_frame_span = frame_span
		self.compute_pass_slots_per_frame = slots_per_frame

		if
			not config.DontCreateFramebuffers and
			(
				#self.actual_color_formats > 0 or
				config.DepthFormat
			)
		then
			self.lazy_framebuffers = config.LazyFramebuffers

			if not self.lazy_framebuffers then self:RecreateFramebuffers() end

			if not self.config.FramebufferSize then
				self:AddGlobalEvent("WindowFramebufferResized")
			end
		end

		return self
	end

	function EasyPipelineCompute:RecreateFramebuffers()
		self:CreateOwnedFramebuffers({color_image_usage = {"storage"}})
	end

	local storage_transition = {}
	local read_transition = {srcAccess = "shader_write", dstAccess = "shader_read"}

	function EasyPipelineCompute:Draw(cmd, framebuffer, frame_index)
		cmd = cmd or render.GetCommandBuffer()
		local resolved_frame_index = resolve_draw_frame_index(self, frame_index)
		local fb = resolve_draw_framebuffer(self, framebuffer, resolved_frame_index)

		if not fb and not self.on_draw then
			error(
				"EasyPipelineCompute: " .. tostring(self.name) .. " has no framebuffer to size its dispatch, give it a ColorFormat or an OnDraw",
				2
			)
		end

		local timing_name = self.name
		local descriptor_count = self.pipeline and self:GetDescriptorSetCount()

		if timing_name then
			gpu_timing.BeginScope(cmd, timing_name, self.config.TimingGroup)

			if fb then gpu_timing.SetInfo(timing_name, "pixels", fb.width * fb.height) end
		end

		render.PushCommandBuffer(cmd)
		local current_frame_index = render.GetCurrentFrame() or frame_index or 1

		if current_frame_index < 1 then current_frame_index = 1 end

		if current_frame_index > self.compute_pass_frame_span then
			current_frame_index = ((current_frame_index - 1) % self.compute_pass_frame_span) + 1
		end

		if
			self._compute_pass_descriptor_cmd ~= cmd or
			self._compute_pass_descriptor_serial ~= render.frame_serial
		then
			self._compute_pass_descriptor_cmd = cmd
			self._compute_pass_descriptor_serial = render.frame_serial
			self._compute_pass_descriptor_slot = 0
		end

		local descriptor_slot = (self._compute_pass_descriptor_slot or 0) + 1
		local descriptor_frame_index = ((current_frame_index - 1) * self.compute_pass_slots_per_frame) + descriptor_slot

		if
			descriptor_count and
			descriptor_count > 0 and
			descriptor_frame_index > descriptor_count
		then
			error(
				string.format(
					"EasyPipelineCompute: %s descriptor set ring exhausted for frame %d (%d > %d)",
					tostring(self.name),
					current_frame_index,
					descriptor_frame_index,
					descriptor_count
				),
				2
			)
		end

		self._compute_pass_descriptor_slot = descriptor_slot

		if not self.pipeline then
			if self.on_pre_draw then
				self.on_pre_draw(self, cmd, resolved_frame_index, descriptor_frame_index)
			end

			self:on_draw(cmd, nil, resolved_frame_index, descriptor_frame_index)
			render.PopCommandBuffer()

			if timing_name then gpu_timing.EndScope(cmd, timing_name) end

			return
		end

		local transitioned_textures = self.transitioned_textures or {}
		local transitioned_stages = self.transitioned_stages or {}
		self.transitioned_textures, self.transitioned_stages = transitioned_textures, transitioned_stages
		local transitioned_count = 0

		if self.on_pre_draw then
			self.on_pre_draw(self, cmd, resolved_frame_index, descriptor_frame_index)
		end

		for _, info in ipairs(self.storage_images) do
			if not info.get_texture and type(info.attachment) ~= "string" then
				error(
					"EasyPipelineCompute: storage image binding " .. info.binding_index .. " in pipeline " .. tostring(self.name) .. " needs GetTexture or the name of an attachment to be drawn",
					2
				)
			end

			local texture = info.get_texture and
				info.get_texture(self, fb, resolved_frame_index) or
				fb:GetAttachment(info.attachment)
			assert(
				texture,
				self.name .. " is missing compute output texture for binding " .. tostring(info.binding_index)
			)
			storage_transition.cmd = cmd
			render.TransitionResourceToComputeStorage(texture, storage_transition)
			self:UpdateDescriptorSet(
				"storage_image",
				descriptor_frame_index,
				info.binding_index,
				info.set_index,
				texture:GetView()
			)
			transitioned_count = transitioned_count + 1
			transitioned_textures[transitioned_count] = texture
			transitioned_stages[transitioned_count] = info.dst_stage or "fragment"
		end

		for _, info in ipairs(self.sampled_images) do
			local view
			local sampler
			local layout

			if info.get_descriptor then
				local descriptor = info.get_descriptor(self, fb, resolved_frame_index)

				if type(descriptor) == "table" then
					view = descriptor[1]
					sampler = descriptor[2]
					layout = descriptor[3]
				end
			elseif info.get_texture then
				view, sampler = get_compute_sampled_descriptor(info.get_texture(self, fb, resolved_frame_index))
			else
				view, sampler = get_compute_sampled_descriptor(nil)
			end

			if not view or not sampler then
				view, sampler = get_compute_sampled_descriptor(nil)
				layout = nil
			end

			if layout then
				self:UpdateDescriptorSet(
					"combined_image_sampler",
					descriptor_frame_index,
					info.binding_index,
					info.set_index,
					view,
					sampler,
					self.pipeline:GetFallbackView(),
					self.pipeline:GetFallbackSampler(),
					layout
				)
			else
				self:UpdateDescriptorSet(
					"combined_image_sampler",
					descriptor_frame_index,
					info.binding_index,
					info.set_index,
					view,
					sampler
				)
			end
		end

		if self.config.RayGeneration then
			cmd:PipelineBarrier{
				srcStage = "all_commands",
				dstStage = "ray_tracing_shader_khr",
				memoryBarrier = true,
			}
		end

		if self.on_draw then
			self:on_draw(cmd, fb, resolved_frame_index, descriptor_frame_index)
		else
			self:UploadConstants()
			self.pipeline:DispatchForSize(
				cmd,
				fb.width,
				fb.height,
				1,
				descriptor_frame_index,
				self.dynamic_offsets
			)
		end

		read_transition.cmd = cmd
		read_transition.srcStage = self.config.RayGeneration and "ray_tracing_shader_khr" or "compute"

		for i = 1, transitioned_count do
			read_transition.dstStage = transitioned_stages[i]
			render.TransitionResourceFrom(transitioned_textures[i], "shader_read_only_optimal", read_transition)
			transitioned_textures[i] = nil
		end

		render.PopCommandBuffer()

		if timing_name then gpu_timing.EndScope(cmd, timing_name) end
	end

	EasyPipelineCompute:Register()
end

return EasyPipelineCompute
