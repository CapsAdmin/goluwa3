local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local render = import("goluwa/render/render.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local upload_probe = import("goluwa/render/upload_probe.lua")
local GraphicsPipeline = import("goluwa/render/vulkan/graphics_pipeline.lua")
local UniformBuffer = import("goluwa/render/uniform_buffer.lua")
local system = import("goluwa/system.lua")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local base = import("goluwa/render/easy_pipeline_base.lua")
local EasyPipeline = base.EasyPipeline
local resolve_constant_placement = base.resolve_constant_placement
local get_constant_stage_config = base.get_constant_stage_config
local resolve_draw_frame_index = base.resolve_draw_frame_index
local resolve_draw_framebuffer = base.resolve_draw_framebuffer
local upload_block = base.upload_block
local upload_ubo = base.upload_ubo
local get_compute_sampled_descriptor = base.get_compute_sampled_descriptor
local EasyPipelineGraphics = objects.CreateTemplate("render_easy_pipeline_graphics")

do
	EasyPipelineGraphics.Base = EasyPipeline
	local struct_names = {}

	function EasyPipelineGraphics:PushConstantBlocks()
		local cmd = render.GetCommandBuffer()
		local pipeline_key = self.pipeline
		local probe_enabled = upload_probe.IsEnabled()

		for _, stage_name in ipairs(self.active_stages) do
			local stage_blocks = self._per_stage_push_blocks[stage_name]

			if stage_blocks then
				for _, name in ipairs(self.push_constant_block_order) do
					if stage_blocks[name] then
						local block = self.push_constant_blocks[name]
						local struct_name = struct_names[name]

						if not struct_name then
							struct_name = name:sub(1, 1):upper() .. name:sub(2) .. "Constants"
							struct_names[name] = struct_name
						end

						local constants = self.constant_structs[struct_name]
						local offset = self.push_constant_block_offsets[name]
						local constants_size = ffi.sizeof(constants)
						upload_block(self, block, constants, name)

						if
							self:ShouldPushConstants(cmd, pipeline_key, stage_name, offset, constants, constants_size)
						then
							if probe_enabled then
								upload_probe.RecordUpload(block.debug_name, block.field_descriptors, constants, constants_size, true)
							end

							self.pipeline:PushConstants(cmd, stage_name, offset, constants, constants_size)
						end
					end
				end
			end
		end
	end

	function EasyPipelineGraphics:UploadConstants()
		self:PushConstantBlocks()
		self:UploadUniformsAndBind()
	end

	local function upload_uniform_offsets(self)
		local memo_key_function = self.uniform_memo_key
		local memo_key, memo_version, memo_entry
		local frame_index = render.GetCurrentFrame()
		local frame_number = system.GetFrameNumber and system.GetFrameNumber() or 0

		if memo_key_function then
			memo_key, memo_version = memo_key_function()

			if memo_key then
				memo_entry = self.uniform_memo[memo_key]

				if
					memo_entry and
					memo_entry.frame_number == frame_number and
					memo_entry.frame_index == frame_index and
					memo_entry.version == memo_version
				then
					return memo_entry.offsets, frame_index
				end

				if not memo_entry then
					memo_entry = {offsets = {}}
					self.uniform_memo[memo_key] = memo_entry
				end
			end
		end

		local probe_enabled = upload_probe.IsEnabled()
		local offsets = memo_entry and memo_entry.offsets or self.uniform_offsets
		local record_upload = upload_probe.RecordUpload
		local record_cache_access = upload_probe.RecordCacheAccess
		local bytes_equal = self._BytesEqual

		for i, name in ipairs(self.uniform_buffer_order) do
			local info = self.uniform_buffer_types[name]
			offsets[i] = upload_ubo(
				self,
				info,
				frame_index,
				frame_number,
				probe_enabled,
				record_upload,
				record_cache_access,
				bytes_equal
			)
		end

		if memo_entry then
			memo_entry.frame_number = frame_number
			memo_entry.frame_index = frame_index
			memo_entry.version = memo_version
		end

		return self.uniform_buffer_count > 0 and offsets or nil, frame_index
	end

	function EasyPipelineGraphics:UploadUniformsAndBind()
		local cmd = render.GetCommandBuffer()
		local offsets, frame_index = upload_uniform_offsets(self)
		self.dynamic_offsets = offsets

		if offsets then self.pipeline:Bind(cmd, frame_index, offsets) end
	end

	function EasyPipelineGraphics:UploadUniformsRebindDescriptor()
		local cmd = render.GetCommandBuffer()
		local offsets, frame_index = upload_uniform_offsets(self)
		self.dynamic_offsets = offsets

		if offsets then self.pipeline:BindDescriptors(cmd, frame_index, offsets) end
	end

	function EasyPipelineGraphics:UploadConstantsBound()
		local bound = render.GetCommandBuffer().bound_pipelines

		if not (bound and bound.graphics == self.pipeline.pipeline) then
			return self:UploadConstants()
		end

		self:PushConstantBlocks()
		self:UploadUniformsRebindDescriptor()
	end

	function EasyPipelineGraphics:BeginDraw(cmd, framebuffer, frame_index)
		cmd = cmd or render.GetCommandBuffer()
		local fb = resolve_draw_framebuffer(self, framebuffer, frame_index)

		if fb then fb:Begin(cmd) end

		if not fb then
			local size = render.GetRenderImageSize()

			if size and size.x > 0 and size.y > 0 then
				cmd:SetViewport(0, 0, size.x, size.y, 0, 1)
				cmd:SetScissor(0, 0, size.x, size.y)
			end
		end

		self:Bind(cmd, frame_index)
		return fb
	end

	function EasyPipelineGraphics:EndDraw(cmd, framebuffer)
		cmd = cmd or render.GetCommandBuffer()

		if framebuffer then framebuffer:End(cmd) end
	end

	function EasyPipelineGraphics:Draw(cmd, framebuffer, frame_index, vertex_count)
		cmd = cmd or render.GetCommandBuffer()
		vertex_count = vertex_count or 3
		local resolved_frame_index = resolve_draw_frame_index(self, frame_index)
		local fb = resolve_draw_framebuffer(self, framebuffer, resolved_frame_index)
		local load_op

		if not framebuffer and self.config.TargetFramebuffer then
			fb = self.config.TargetFramebuffer()
			load_op = "load"
		end

		local timing_name = self.name

		if timing_name then
			gpu_timing.BeginScope(cmd, timing_name, self.config.TimingGroup)
		end

		render.PushCommandBuffer(cmd)

		if self.on_pre_draw then self.on_pre_draw(self, cmd, resolved_frame_index) end

		if fb then fb:Begin(cmd, load_op) end

		if not fb then
			local size = render.GetRenderImageSize()

			if size and size.x > 0 and size.y > 0 then
				cmd:SetViewport(0, 0, size.x, size.y, 0, 1)
				cmd:SetScissor(0, 0, size.x, size.y)
			end
		end

		self:Bind(cmd, resolved_frame_index)

		if self.on_draw then
			self:on_draw(cmd)
		else
			self:UploadConstants()
			cmd:Draw(vertex_count, 1, 0, 0)
		end

		if fb then fb:End(cmd) end

		render.PopCommandBuffer()

		if timing_name then gpu_timing.EndScope(cmd, timing_name) end
	end

	function EasyPipelineGraphics:PushConstants(...)
		return self.pipeline:PushConstants(...)
	end

	local function get_glsl_push_constants(config, push_constant_block_offsets, stage, header)
		local stage_config = get_constant_stage_config(config, stage)

		if not stage_config or not stage_config.PushConstants then return "" end

		local blocks = stage_config.PushConstants
		local str = ""

		for _, block in ipairs(blocks) do
			local struct_name = block.Name:sub(1, 1):upper() .. block.Name:sub(2) .. "Constants"
			local glsl_fields, glsl_structs = glsl_meta.build_glsl_fields(block.Block)
			str = str .. glsl_structs .. "struct " .. struct_name .. " {\n" .. glsl_fields .. "};\n\n"
		end

		str = str .. "struct Constants {\n"

		for _, block in ipairs(blocks) do
			local struct_name = block.Name:sub(1, 1):upper() .. block.Name:sub(2) .. "Constants"
			local offset = push_constant_block_offsets[block.Name]
			str = str .. "    [vk::offset(" .. offset .. ")] " .. struct_name .. " pc_" .. block.Name .. ";\n"
		end

		str = str .. "};\n[vk::push_constant] ConstantBuffer<Constants> pc;\n\n"

		for _, block in ipairs(blocks) do
			if block._is_unnamed then
				str = str .. "#define U pc.pc_" .. block.Name .. "\n"
			else
				-- slang's preprocessor expands a self referential macro again when it is the argument of another macro
				str = str .. "#define " .. block.Name .. " pc.pc_" .. block.Name .. "\n"
			end
		end

		str = str .. "\n"
		return str
	end

	local function get_glsl_uniform_buffers(config, uniform_buffer_types, stage)
		local stage_config = get_constant_stage_config(config, stage)

		if not stage_config or not stage_config.UniformBuffers then return "" end

		local glsl = ""

		for _, block in ipairs(stage_config.UniformBuffers) do
			glsl = glsl .. uniform_buffer_types[block.Name].glsl .. "\n\n"

			if block._is_unnamed then
				glsl = glsl .. "#define U " .. block.Name .. "\n\n"
			end
		end

		return glsl
	end

	local function build_shader_stage(
		config,
		type_name,
		input,
		output,
		custom_declarations,
		shader,
		extra,
		header,
		ds,
		pc_info,
		pcbo,
		uniform_buffer_types
	)
		local stage_config = get_constant_stage_config(config, type_name)

		if
			not stage_config or
			not stage_config.Shader and
			type_name ~= "vertex" or
			not shader
		then
			if type_name == "vertex" and (not stage_config or not stage_config.Shader) then
				return
			end

			return
		end

		local code = header .. (input or "") .. (output or "")
		code = code .. get_glsl_push_constants(config, pcbo, type_name, header)
		code = code .. get_glsl_uniform_buffers(config, uniform_buffer_types, type_name)
		code = code .. (custom_declarations or "")
		code = code .. (shader or "")

		-- slang only keeps pervertex on an entry point parameter, and once one input is a parameter it renumbers the global ones, so every input becomes a parameter
		if type_name == "fragment" and code:find("pervertex in", 1, true) then
			local params = {}
			local copies = {}
			code = code:gsub("layout%s*%(%s*location%s*=%s*(%d+)%s*%)%s*([%w%s]-)in%s+([%w_]+)%s+([%w_]+)%s*(%[?%d*%]?)%s*;", function(location, qualifiers, input_type, name, array)
				params[#params + 1] = "[vk::location(" .. location .. ")] " .. qualifiers .. input_type .. " " .. name .. "_param"

				if qualifiers:find("pervertex", 1, true) then
					copies[#copies + 1] = "\tfor (uint i = 0u; i < 3u; i++) " .. name .. "[i] = GetAttributeAtVertex(" .. name .. "_param, i);\n"
				else
					copies[#copies + 1] = "\t" .. name .. " = " .. name .. "_param;\n"
				end

				return "static " .. input_type .. " " .. name .. array .. ";"
			end)
			code = code:gsub("void%s+main%s*%(%s*%)", "void fragment_main()", 1) .. "\nvoid main(" .. table.concat(params, ", ") .. ") {\n" .. table.concat(copies) .. "\tfragment_main();\n}\n"
		end

		-- slang removes outputs a vertex shader never writes, which the next stage may still declare as inputs
		if type_name == "vertex" then
			local defaults = {}

			for output_type, name in code:gmatch("layout%s*%(%s*location%s*=%s*%d+%s*%)%s*[%w%s]-out%s+([%w_]+)%s+([%w_]+)%s*;") do
				defaults[#defaults + 1] = "\t" .. name .. " = " .. output_type .. "(0);\n"
			end

			if defaults[1] then
				code = code:gsub("void%s+main%s*%(%s*%)", "void vertex_main()", 1) .. "\nvoid main() {\n" .. table.concat(defaults) .. "\tvertex_main();\n}\n"
			end
		end

		return {
			type = type_name,
			code = code,
			descriptor_sets = ds,
			push_constants = stage_config.PushConstants and pc_info or nil,
		}
	end

	local function build_task_mesh_stage(config, type_name, pragma, header, ds, pc_info, pcbo)
		local stage_config = get_constant_stage_config(config, type_name)

		if not stage_config or not stage_config.Shader then return end

		local code = header
		code = code .. (stage_config.CustomDeclarations or "")
		code = code .. get_glsl_push_constants(config, pcbo, type_name, header)
		code = code .. get_glsl_uniform_buffers(config, uniform_buffer_types, type_name)
		code = code .. (stage_config.Shader or "")
		return {
			type = type_name,
			code = code,
			descriptor_sets = ds,
			push_constants = stage_config.PushConstants and pc_info or nil,
		}
	end

	local config_keys = list.to_set{
		"Name",
		"TimingGroup",
		"OnPreDraw",
		"OnDraw",
		"Vertex",
		"Fragment",
		"TessellationControl",
		"TessellationEvaluation",
		"Mesh",
		"Task",
		"ConstantPlacement",
		"ColorFormat",
		"DepthFormat",
		"RasterizationSamples",
		"DescriptorSetCount",
		"DualSourceBlend",
		"ColorBlend",
		"Topology",
		"PatchControlPoints",
		"PolygonMode",
		"CullMode",
		"FrontFace",
		"DepthBias",
		"DepthBiasConstantFactor",
		"DepthBiasClamp",
		"DepthBiasSlopeFactor",
		"LineWidth",
		"DepthClamp",
		"Discard",
		"PrimitiveRestart",
		"Blend",
		"SrcColorBlendFactor",
		"DstColorBlendFactor",
		"ColorBlendOp",
		"SrcAlphaBlendFactor",
		"DstAlphaBlendFactor",
		"AlphaBlendOp",
		"ColorWriteMask",
		"LogicOpEnabled",
		"LogicOp",
		"BlendConstants",
		"SampleShading",
		"MinSampleShading",
		"Sampler",
		"DepthTest",
		"DepthWrite",
		"DepthCompareOp",
		"DepthBoundsTest",
		"StencilTest",
		"FrontStencilFailOp",
		"FrontStencilPassOp",
		"FrontStencilDepthFailOp",
		"FrontStencilCompareOp",
		"FrontStencilReference",
		"FrontStencilCompareMask",
		"FrontStencilWriteMask",
		"BackStencilFailOp",
		"BackStencilPassOp",
		"BackStencilDepthFailOp",
		"BackStencilCompareOp",
		"BackStencilReference",
		"BackStencilCompareMask",
		"BackStencilWriteMask",
		"TargetFramebuffer",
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

	function EasyPipelineGraphics.New(config)
		base.check_config_keys(config, config_keys, "EasyPipeline.New")
		local self = EasyPipelineGraphics:CreateObject()
		self.on_pre_draw = config.OnPreDraw or nil
		self.on_draw = config.OnDraw or nil
		local color_format = config.ColorFormat
		local depth_format = config.DepthFormat
		local rasterization_samples = config.RasterizationSamples
		local descriptor_set_count = config.DescriptorSetCount

		if type(color_format) == "function" then color_format = color_format() end

		if type(depth_format) == "function" then depth_format = depth_format() end

		if type(rasterization_samples) == "function" then
			rasterization_samples = rasterization_samples()
		end

		config.ColorFormat = color_format
		config.DepthFormat = depth_format
		config.RasterizationSamples = rasterization_samples
		config.DescriptorSetCount = descriptor_set_count
		local fullscreen = not config.Vertex

		if fullscreen then
			config.Vertex = {
				Shader = [[
				layout(location = 0) out float2 out_uv;
				void main() {
					float2 uv = float2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
					gl_Position = float4(uv * 2.0 - 1.0, 0.0, 1.0);
					out_uv = uv;
				}
			]],
			}
			assert(config.Fragment)
			config.Fragment.CustomDeclarations = (
					config.Fragment.CustomDeclarations or
					""
				) .. [[
			layout(location = 0) in float2 in_uv;
		]]
		end

		if type(color_format) == "table" then
			for i, format in ipairs(color_format) do
				if type(format) == "table" then
					if type(format[1]) == "function" then format[1] = format[1]() end
				end
			end
		end

		local push_constant_types = {}
		local possible_stages = {
			"task_ext",
			"mesh_ext",
			"vertex",
			"tessellation_control",
			"tessellation_evaluation",
			"fragment",
			"compute",
		}
		local push_constant_blocks = {}
		local push_constant_block_order = {}
		local push_constant_block_offsets = {}
		local uniform_buffer_types = {}
		local uniform_buffers = {}
		local actual_color_formats = {}
		local fragment_outputs = ""
		local debug_views = {}
		local color_formats = color_format

		if color_formats then
			if type(color_formats) == "string" then color_formats = {color_formats} end

			for i, format in ipairs(color_formats) do
				if type(format) == "table" then
					local actual_format = format[1]
					table.insert(actual_color_formats, actual_format)
					local max_component = 0
					local component_map = {r = 1, g = 2, b = 3, a = 4, x = 1, y = 2, z = 3, w = 4}

					for j = 2, #format do
						local swizzle = format[j][2]

						for char in swizzle:gmatch(".") do
							max_component = math.max(max_component, component_map[char] or 0)
						end
					end

					max_component = math.max(max_component, 1)
					local scalar, vector = "float", "float"

					if actual_format:ends_with("_uint") then
						scalar, vector = "uint", "uint"
					elseif actual_format:ends_with("_sint") then
						scalar, vector = "int", "int"
					end

					local output_type = max_component == 1 and scalar or vector .. max_component
					fragment_outputs = fragment_outputs .. string.format("layout(location = %d) out %s out_%d;\n", i - 1, output_type, i - 1)

					for j = 2, #format do
						local mapping = format[j]
						local name = mapping[1]
						local swizzle = mapping[2]
						local glsl_type = #swizzle == 1 and scalar or vector .. #swizzle

						if max_component == 1 then
							fragment_outputs = fragment_outputs .. string.format("void set_%s(%s val) { out_%d = val; }\n", name, glsl_type, i - 1)
						else
							fragment_outputs = fragment_outputs .. string.format("void set_%s(%s val) { out_%d.%s = val; }\n", name, glsl_type, i - 1, swizzle)
						end

						table.insert(
							debug_views,
							{
								name = name,
								attachment_index = i,
								swizzle = swizzle,
							}
						)
					end
				else
					table.insert(actual_color_formats, format)
					local out_name = "out_" .. (i - 1)

					if config.DualSourceBlend and i == 1 then
						fragment_outputs = fragment_outputs .. "static float4 out_0;\n"
					else
						fragment_outputs = fragment_outputs .. string.format("layout(location = %d) out float4 %s;\n", i - 1, out_name)
					end

					if i == 1 then
						fragment_outputs = fragment_outputs .. "#define out_color " .. out_name .. "\n"
					end

					table.insert(
						debug_views,
						{
							name = "Target " .. i,
							attachment_index = i,
							swizzle = "rgba",
						}
					)
				end
			end
		end

		if config.DualSourceBlend then
			fragment_outputs = fragment_outputs .. "static float4 out_color_dual;\n"
		end

		local constant_resolution = resolve_constant_placement(config, possible_stages)

		for _, stage_name in ipairs(possible_stages) do
			local stage_config = get_constant_stage_config(config, stage_name)

			if type(stage_config) == "table" and stage_config.PushConstants then
				for _, block in ipairs(stage_config.PushConstants) do
					if block.Name == nil then
						block.Name = "_u_" .. stage_name
						block._is_unnamed = true
					end

					if not push_constant_blocks[block.Name] then
						local struct_name, ctype = EasyPipeline.BuildPushConstantBlock(block.Name, block)
						push_constant_types[struct_name] = ctype
						push_constant_block_offsets[block.Name] = 0
						push_constant_blocks[block.Name] = block
						table.insert(push_constant_block_order, block.Name)
					end
				end
			end
		end

		local current_push_offset = 0

		for _, name in ipairs(push_constant_block_order) do
			current_push_offset = glsl_meta.align_offset(
				current_push_offset,
				glsl_meta.get_scalar_block_alignment(push_constant_blocks[name].Block)
			)
			push_constant_block_offsets[name] = current_push_offset
			local struct_name = name:sub(1, 1):upper() .. name:sub(2) .. "Constants"
			current_push_offset = current_push_offset + ffi.sizeof(push_constant_types[struct_name])
		end

		if current_push_offset > constant_resolution.push_budget then
			error(
				string.format(
					"EasyPipeline.New: resolved push constant layout requires %d bytes but the configured budget is %d",
					current_push_offset,
					constant_resolution.push_budget
				),
				2
			)
		end

		local next_uniform_binding = 0

		for _, stage_name in ipairs(possible_stages) do
			local stage_config = get_constant_stage_config(config, stage_name)

			if type(stage_config) == "table" and stage_config.DescriptorSets then
				for _, desc in ipairs(stage_config.DescriptorSets) do
					if (desc.set_index or 0) == 0 and desc.binding_index >= next_uniform_binding then
						next_uniform_binding = desc.binding_index + 1
					end
				end
			end
		end

		local uniform_buffer_order = {}

		for _, stage_name in ipairs(possible_stages) do
			local stage_config = get_constant_stage_config(config, stage_name)

			if type(stage_config) ~= "table" then goto continue end

			if stage_config.UniformBuffers then
				for _, block in ipairs(stage_config.UniformBuffers) do
					if block.Name == nil then
						block.Name = "_u_" .. stage_name
						block._is_unnamed = true
					end

					if block.binding_index ~= nil then
						error(
							"EasyPipeline.New: uniform buffer " .. block.Name .. " in pipeline " .. tostring(config.Name) .. " has a binding_index, uniform buffer bindings are assigned automatically",
							2
						)
					end

					glsl_meta.hoist_inline_block_metadata(block)
					block._writers = block._writers or glsl_meta.collect_block_writers(block.Block)
					block.Block = glsl_meta.pad_uniform_buffer_uint64(glsl_meta.flatten_fields(block.Block))

					if not block.Block[1] then
						error("Uniform buffer " .. block.Name .. " has no fields!")
					end

					if uniform_buffer_types[block.Name] then goto continue_uniform_buffer end

					local binding_index = next_uniform_binding
					next_uniform_binding = next_uniform_binding + 1
					local ffi_code = glsl_meta.build_ffi_struct("scalar", block.Block)
					local glsl_fields, glsl_structs = glsl_meta.build_glsl_fields(block.Block)
					local ubo = UniformBuffer.New(
						ffi_code,
						(config.Name or "pipeline") .. ".ubo." .. block.Name,
						block.upload_scope == "persistent_keyed" and
							UniformBuffer.PERSISTENT_KEYED_INITIAL_SLOTS or
							nil
					)
					glsl_meta.verify_layout("scalar", block.Name, block.Block, ubo.struct)
					block.Source = glsl_meta.normalize_block_source(
						block,
						ffi.sizeof(ubo.struct),
						glsl_meta.get_scalar_block_alignment(block.Block),
						"uniform buffer block"
					)
					local block_type_name = glsl_meta.normalize_block_type_name(block.Name)
					local glsl_declaration = string.format(
						"%sstruct %s {\n%s};\n[vk::binding(%d, 0)] ConstantBuffer<%s> %s;",
						glsl_structs,
						block_type_name,
						glsl_fields,
						binding_index,
						block_type_name,
						block.Name
					)
					table.insert(uniform_buffer_order, block.Name)
					uniform_buffer_types[block.Name] = {
						ubo = ubo,
						block = block,
						binding_index = binding_index,
						glsl = glsl_declaration,
						debug_name = (config.Name or "pipeline") .. ".ubo." .. block.Name,
						field_descriptors = glsl_meta.build_field_descriptors(ubo.struct, block.Block),
						offsets = {},
					}
					uniform_buffers[block.Name] = ubo

					::continue_uniform_buffer::
				end
			end

			::continue::
		end

		local constant_structs = {}

		for struct_name, ctype in pairs(push_constant_types) do
			constant_structs[struct_name] = ctype()
		end

		local active_stages = {}

		for _, s in ipairs(possible_stages) do
			local stage_config = get_constant_stage_config(config, s)

			if stage_config then
				if stage_config.Shader then table.insert(active_stages, s) end
			end
		end

		local active_stage_key = table.concat(active_stages, "|")
		self.constant_structs = constant_structs
		self.active_stages = active_stages
		self.active_stage_key = active_stage_key
		self.push_constant_blocks = push_constant_blocks
		self.push_constant_block_offsets = push_constant_block_offsets
		self.push_constant_block_order = push_constant_block_order
		self.push_constant_types = push_constant_types
		self.constant_blocks = constant_resolution.blocks
		self.constant_push_budget = constant_resolution.push_budget
		self.uniform_buffer_order = uniform_buffer_order
		self.uniform_buffer_types = uniform_buffer_types
		self.uniform_buffers = uniform_buffers
		self.push_constant_cache_by_cmd = setmetatable({}, {__mode = "k"})
		self._per_stage_push_blocks = {}

		do
			local memo_key
			local memoizable = true

			for _, name in ipairs(uniform_buffer_order) do
				local block = uniform_buffer_types[name].block

				if block.upload_scope ~= "frame" then
					if block.memo_key and (memo_key == nil or memo_key == block.memo_key) then
						memo_key = block.memo_key
					else
						memoizable = false
					end
				end
			end

			self.uniform_memo_key = memoizable and memo_key or nil
			self.uniform_memo = setmetatable({}, {__mode = "k"})
			self.uniform_offsets = {}
			self.uniform_buffer_count = #uniform_buffer_order
		end

		for _, stage_name in ipairs(possible_stages) do
			local stage_config = get_constant_stage_config(config, stage_name)

			if stage_config and stage_config.PushConstants then
				self._per_stage_push_blocks[stage_name] = {}

				for _, block in ipairs(stage_config.PushConstants) do
					self._per_stage_push_blocks[stage_name][block.Name] = true
				end
			end
		end

		local attributes = {}
		local logical_attributes = {}
		local bindings = {}
		local shader_inputs = {}
		local shader_outputs = {}
		local resolved_vertex_shader = config.Vertex and config.Vertex.Shader or nil
		local resolved_fragment_shader = config.Fragment and config.Fragment.Shader or nil

		if config.Vertex then
			shader_outputs = config.Vertex.Outputs or config.Vertex.Attributes or {}
			local vertex_bindings = config.Vertex.Bindings

			if not vertex_bindings and config.Vertex.Attributes then
				vertex_bindings = {
					{
						binding = config.Vertex.BindingIndex or 0,
						input_rate = config.Vertex.InputRate or "vertex",
						attributes = config.Vertex.Attributes,
					},
				}
			end

			if vertex_bindings then
				local location = 0

				for binding_index, binding in ipairs(vertex_bindings) do
					local binding_attributes = binding.attributes or {}
					local stride = 0
					local resolved_binding = binding.binding

					if resolved_binding == nil then resolved_binding = binding.binding_index end

					if resolved_binding == nil then resolved_binding = binding_index - 1 end

					for _, attribute in ipairs(binding_attributes) do
						local attribute_name = attribute[1]
						local attribute_type = attribute[2]
						local attribute_format = attribute[3]
						local attribute_lua_type = glsl_meta.GLSL_TO_LUA_TYPE[attribute_type]
						local location_count = glsl_meta.get_vertex_attribute_location_count(attribute_type)
						local attribute_size = location_count * render.GetVulkanFormatSize(attribute_type == "mat4" and "r32g32b32a32_sfloat" or attribute_format)
						local attribute_offset = attribute[4]

						if attribute_offset == nil then attribute_offset = stride end

						logical_attributes[#logical_attributes + 1] = {
							binding = resolved_binding,
							offset = attribute_offset,
							lua_name = attribute_name,
							lua_type = attribute_lua_type,
							format = attribute_format,
						}

						for location_offset = 0, location_count - 1 do
							local physical_name = attribute_name
							local physical_type = attribute_type
							local physical_format = attribute_format
							local physical_offset = attribute_offset

							if attribute_type == "mat4" then
								physical_name = string.format("%s_row_%d", attribute_name, location_offset)
								physical_type = "vec4"
								physical_format = "r32g32b32a32_sfloat"
								physical_offset = attribute_offset + location_offset * render.GetVulkanFormatSize(physical_format)
							end

							table.insert(
								attributes,
								{
									binding = resolved_binding,
									location = location + location_offset,
									format = physical_format,
									offset = physical_offset,
									lua_name = attribute_name,
									lua_type = attribute_lua_type,
								}
							)
						end

						glsl_meta.append_vertex_shader_input(shader_inputs, attribute)
						stride = math.max(stride, attribute_offset + attribute_size)
						location = location + location_count
					end

					if #binding_attributes > 0 then
						table.insert(
							bindings,
							{
								binding = resolved_binding,
								stride = binding.stride or stride,
								input_rate = binding.input_rate or "vertex",
							}
						)
					end
				end
			end
		end

		local bindless_descriptor_capacities = render.GetBindlessDescriptorCapacities()
		local bindless_texture_capacity = bindless_descriptor_capacities.textures
		local bindless_cubemap_capacity = bindless_descriptor_capacities.cubemaps
		local bindless_view_capacity = bindless_descriptor_capacities.views
		local bindless_sampler_capacity = bindless_descriptor_capacities.samplers
		local tess_control_outputs = (
				config.TessellationControl and
				config.TessellationControl.Outputs
			)
			or
			shader_outputs
		local tess_eval_outputs = (
				config.TessellationEvaluation and
				config.TessellationEvaluation.Outputs
			)
			or
			tess_control_outputs
		local final_fragment_inputs = config.TessellationEvaluation and tess_eval_outputs or shader_outputs
		local mesh_ext = config.Mesh or config.Task
		local shader_header = glsl_meta.build_shader_header(
			bindless_texture_capacity,
			bindless_cubemap_capacity,
			nil,
			bindless_view_capacity,
			bindless_sampler_capacity,
			render.GetDevice()
		)
		local vertex_input = ""
		local vertex_output = ""
		local tess_control_input = ""
		local tess_control_output = ""
		local tess_eval_input = ""
		local tess_eval_output = ""
		local fragment_input = ""

		for i, attr in ipairs(shader_inputs) do
			vertex_input = vertex_input .. string.format(
					"layout(location = %d) in %s in_%s;\n",
					i - 1,
					glsl_meta.slang_type(attr[2]),
					attr[1]
				)
		end

		for i, attr in ipairs(shader_outputs) do
			vertex_output = vertex_output .. string.format(
					"layout(location = %d) out %s out_%s;\n",
					i - 1,
					glsl_meta.slang_type(attr[2]),
					attr[1]
				)
			tess_control_input = tess_control_input .. string.format(
					"layout(location = %d) in %s in_%s[];\n",
					i - 1,
					glsl_meta.slang_type(attr[2]),
					attr[1]
				)
		end

		for i, attr in ipairs(tess_control_outputs) do
			tess_control_output = tess_control_output .. string.format(
					"layout(location = %d) out %s out_%s[];\n",
					i - 1,
					glsl_meta.slang_type(attr[2]),
					attr[1]
				)
			tess_eval_input = tess_eval_input .. string.format(
					"layout(location = %d) in %s in_%s[];\n",
					i - 1,
					glsl_meta.slang_type(attr[2]),
					attr[1]
				)
		end

		for i, attr in ipairs(tess_eval_outputs) do
			tess_eval_output = tess_eval_output .. string.format(
					"layout(location = %d) out %s out_%s;\n",
					i - 1,
					glsl_meta.slang_type(attr[2]),
					attr[1]
				)
		end

		for i, attr in ipairs(final_fragment_inputs) do
			fragment_input = fragment_input .. string.format(
					"layout(location = %d) in %s in_%s;\n",
					i - 1,
					glsl_meta.slang_type(attr[2]),
					attr[1]
				)
		end

		if config.Vertex and not resolved_vertex_shader and config.Vertex.Passthrough then
			resolved_vertex_shader = glsl_meta.build_passthrough_vertex_shader(config.Vertex, shader_outputs, shader_inputs)
		end

		if config.Fragment then
			resolved_fragment_shader = glsl_meta.build_fragment_shader(config.Fragment)

			-- slang can only put the Index decoration of a dual source output on an entry point parameter, not on a global
			if config.DualSourceBlend then
				resolved_fragment_shader = resolved_fragment_shader:gsub("void%s+main%s*%(%s*%)", "void fragment_main()", 1) .. [=[

				struct DualSourceOutput {
					[vk::location(0)] float4 color : SV_Target0;
					[vk::location(0)] [vk::index(1)] float4 dual : SV_Target1;
				};

				DualSourceOutput main() {
					fragment_main();
					DualSourceOutput output;
					output.color = out_0;
					output.dual = out_color_dual;
					return output;
				}
				]=]
			end
		end

		local descriptor_sets = glsl_meta.build_base_descriptor_sets(
			bindless_texture_capacity,
			bindless_cubemap_capacity,
			bindless_view_capacity,
			bindless_sampler_capacity
		)
		local uniform_buffer_order_desc = {}

		for _, stage_name in ipairs(possible_stages) do
			local stage_config = get_constant_stage_config(config, stage_name)

			if type(stage_config) == "table" then
				if stage_config.DescriptorSets then
					for _, desc in ipairs(stage_config.DescriptorSets) do
						if type(desc.args) == "function" then desc.args = desc.args() end

						table.insert(descriptor_sets, desc)
					end
				end

				if stage_config.UniformBuffers then
					for _, block in ipairs(stage_config.UniformBuffers) do
						local ubo = uniform_buffers[block.Name]
						table.insert(uniform_buffer_order_desc, block.Name)
						table.insert(
							descriptor_sets,
							{
								type = "uniform_buffer_dynamic",
								binding_index = uniform_buffer_types[block.Name].binding_index,
								args = {ubo.buffer, ubo.aligned_size},
							}
						)
					end
				end
			end
		end

		local shader_stages = {}
		local push_constant_info = nil

		if #push_constant_block_order > 0 then
			push_constant_info = {
				offset = 0,
				size = current_push_offset,
			}
		end

		local task_stage = build_task_mesh_stage(
			config,
			"task_ext",
			"task",
			shader_header,
			descriptor_sets,
			push_constant_info,
			push_constant_block_offsets,
			uniform_buffer_types
		)

		if task_stage then table.insert(shader_stages, task_stage) end

		local mesh_stage = build_task_mesh_stage(
			config,
			"mesh_ext",
			"mesh",
			shader_header,
			descriptor_sets,
			push_constant_info,
			push_constant_block_offsets,
			uniform_buffer_types
		)

		if mesh_stage then table.insert(shader_stages, mesh_stage) end

		if config.Vertex and resolved_vertex_shader then
			local vertex_stage = build_shader_stage(
				config,
				"vertex",
				vertex_input,
				vertex_output,
				config.Vertex.CustomDeclarations,
				resolved_vertex_shader,
				nil,
				shader_header,
				descriptor_sets,
				push_constant_info,
				push_constant_block_offsets,
				uniform_buffer_types
			)

			if vertex_stage then
				vertex_stage.bindings = bindings
				vertex_stage.attributes = attributes
				table.insert(shader_stages, vertex_stage)
			end
		end

		local tess_control_stage = build_shader_stage(
			config,
			"tessellation_control",
			tess_control_input,
			tess_control_output,
			config.TessellationControl and config.TessellationControl.CustomDeclarations,
			config.TessellationControl and config.TessellationControl.Shader,
			nil,
			shader_header,
			descriptor_sets,
			push_constant_info,
			push_constant_block_offsets,
			uniform_buffer_types
		)

		if tess_control_stage then table.insert(shader_stages, tess_control_stage) end

		local tess_eval_stage = build_shader_stage(
			config,
			"tessellation_evaluation",
			tess_eval_input,
			tess_eval_output,
			config.TessellationEvaluation and
				config.TessellationEvaluation.CustomDeclarations,
			config.TessellationEvaluation and config.TessellationEvaluation.Shader,
			nil,
			shader_header,
			descriptor_sets,
			push_constant_info,
			push_constant_block_offsets,
			uniform_buffer_types
		)

		if tess_eval_stage then table.insert(shader_stages, tess_eval_stage) end

		local fragment_stage = build_shader_stage(
			config,
			"fragment",
			fragment_input,
			fragment_outputs,
			config.Fragment and config.Fragment.CustomDeclarations,
			resolved_fragment_shader,
			nil,
			shader_header,
			descriptor_sets,
			push_constant_info,
			push_constant_block_offsets,
			uniform_buffer_types
		)

		if fragment_stage then table.insert(shader_stages, fragment_stage) end

		local color_blend = config.ColorBlend or {}
		local sanitized_color_blend = glsl_meta.sanitize_color_blend_attachments(color_blend.attachments)
		local pipeline_config = {
			ColorFormat = #actual_color_formats > 0 and actual_color_formats or color_format,
			DepthFormat = depth_format,
			RasterizationSamples = rasterization_samples or "1",
			DescriptorSetCount = descriptor_set_count or
				(
					render.target:IsValid() and
					render.target.image_count
				)
				or
				1,
			name = config.Name or debug.getinfo(2, "S").short_src:match("([^/]+)%.lua$"),
			shader_stages = shader_stages,
			Topology = config.Topology or "triangle_list",
			PatchControlPoints = config.PatchControlPoints or 3,
			PolygonMode = config.PolygonMode or "fill",
			CullMode = config.CullMode or (fullscreen and "none" or "back"),
			FrontFace = config.FrontFace or "counter_clockwise",
			DepthBias = config.DepthBias or false,
			DepthBiasConstantFactor = config.DepthBiasConstantFactor or 0,
			DepthBiasClamp = config.DepthBiasClamp or 0,
			DepthBiasSlopeFactor = config.DepthBiasSlopeFactor or 0,
			LineWidth = config.LineWidth or 1.0,
			DepthClamp = config.DepthClamp or false,
			Discard = config.Discard or false,
			PrimitiveRestart = config.PrimitiveRestart or false,
			Blend = config.Blend or false,
			SrcColorBlendFactor = config.SrcColorBlendFactor or "src_alpha",
			DstColorBlendFactor = config.DstColorBlendFactor or "one_minus_src_alpha",
			ColorBlendOp = config.ColorBlendOp or "add",
			SrcAlphaBlendFactor = config.SrcAlphaBlendFactor or "one",
			DstAlphaBlendFactor = config.DstAlphaBlendFactor or "zero",
			AlphaBlendOp = config.AlphaBlendOp or "add",
			ColorWriteMask = config.ColorWriteMask or "rgba",
			LogicOpEnabled = config.LogicOpEnabled or false,
			LogicOp = config.LogicOp or "copy",
			BlendConstants = config.BlendConstants or {0.0, 0.0, 0.0, 0.0},
			SampleShading = config.SampleShading or false,
			MinSampleShading = config.MinSampleShading or 0,
			Sampler = config.Sampler,
			color_blend = sanitized_color_blend,
			DepthTest = config.DepthTest,
			DepthWrite = config.DepthWrite,
			DepthCompareOp = config.DepthCompareOp,
			DepthBoundsTest = config.DepthBoundsTest,
			StencilTest = config.StencilTest,
			FrontStencilFailOp = config.FrontStencilFailOp,
			FrontStencilPassOp = config.FrontStencilPassOp,
			FrontStencilDepthFailOp = config.FrontStencilDepthFailOp,
			FrontStencilCompareOp = config.FrontStencilCompareOp,
			FrontStencilReference = config.FrontStencilReference,
			FrontStencilCompareMask = config.FrontStencilCompareMask,
			FrontStencilWriteMask = config.FrontStencilWriteMask,
			BackStencilFailOp = config.BackStencilFailOp,
			BackStencilPassOp = config.BackStencilPassOp,
			BackStencilDepthFailOp = config.BackStencilDepthFailOp,
			BackStencilCompareOp = config.BackStencilCompareOp,
			BackStencilReference = config.BackStencilReference,
			BackStencilCompareMask = config.BackStencilCompareMask,
			BackStencilWriteMask = config.BackStencilWriteMask,
		}

		if pipeline_config.DepthCompareOp == nil then
			pipeline_config.DepthCompareOp = "less"
		end

		if pipeline_config.DepthBoundsTest == nil then
			pipeline_config.DepthBoundsTest = false
		end

		if pipeline_config.StencilTest == nil then
			pipeline_config.StencilTest = false
		end

		if pipeline_config.DepthTest == nil then
			pipeline_config.DepthTest = not fullscreen
		end

		if pipeline_config.DepthWrite == nil then
			pipeline_config.DepthWrite = not fullscreen
		end

		self.pipeline = render.CreateGraphicsPipeline(pipeline_config)
		self.vertex_attributes = logical_attributes
		self.physical_vertex_attributes = attributes
		self.debug_views = debug_views
		self.attachment_index_of_name = base.get_attachment_index_of_name(debug_views)
		self.config = config
		self.actual_color_formats = actual_color_formats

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

	EasyPipelineGraphics:Register()
end

return EasyPipelineGraphics
