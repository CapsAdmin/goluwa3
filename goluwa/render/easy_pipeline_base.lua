local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local memcmp = import("goluwa/bindings/memory.lua").memcmp
local render = import("goluwa/render/render.lua")
local upload_probe = import("goluwa/render/upload_probe.lua")
local GraphicsPipeline = import("goluwa/render/vulkan/graphics_pipeline.lua")
local UniformBuffer = import("goluwa/render/uniform_buffer.lua")
local Framebuffer = import("goluwa/render/framebuffer.lua")
local system = import("goluwa/system.lua")
local timer = import("goluwa/timer.lua")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")

local function get_compute_sampled_descriptor(texture)
	texture = texture or render.GetErrorTexture()
	assert(texture, "missing texture for compute sampled descriptor")
	return texture:GetView(),
	texture.sampler or render.CreateSampler(texture:GetSamplerConfig())
end

local get_constant_stage_config = glsl_meta.get_constant_stage_config

local function resolve_draw_frame_index(self, frame_index)
	if self.lazy_framebuffers and not self.framebuffers then
		self:RecreateFramebuffers()
	end

	if frame_index then return frame_index end

	if self.framebuffers and self.framebuffers[2] then
		return system.GetFrameNumber() % #self.framebuffers + 1
	end

	return render.GetCurrentFrame()
end

local function resolve_draw_framebuffer(self, framebuffer, frame_index)
	local fb = framebuffer

	if not fb then
		local resolved_frame_index = resolve_draw_frame_index(self, frame_index)

		if resolved_frame_index then
			fb = self:GetFramebuffer(resolved_frame_index)
		elseif self.framebuffers then
			fb = self:GetFramebuffer(system.GetFrameNumber() % #self.framebuffers + 1)
		end
	end

	return fb
end

local check_config_keys

do
	local stage_names = {
		"Vertex",
		"Fragment",
		"TessellationControl",
		"TessellationEvaluation",
		"Mesh",
		"Task",
	}
	local stage_keys = list.to_set{
		"Shader",
		"CustomDeclarations",
		"Depth",
		"UniformBuffers",
		"PushConstants",
		"Constants",
		"DescriptorSets",
		"Adapters",
		"Attributes",
		"Bindings",
		"BindingIndex",
		"InputRate",
		"Outputs",
		"Passthrough",
		"BatchLocation",
	}
	local entry_keys = list.to_set{
		"Name",
		"Block",
		"Write",
		"Source",
		"Prefer",
		"Priority",
		"Storage",
		"UploadScope",
		"MemoKey",
		"UploadKey",
		"Aliases",
		"InitialSlots",
		"binding_index",
		"debug_name",
		"field_descriptors",
	}
	local block_keys = list.to_set{"Write", "Source", "Name", "Block", "debug_name", "field_descriptors"}

	local function check_keys(tbl, allowed, what, constructor, pipeline_name)
		for key in pairs(tbl) do
			if
				not allowed[key] and
				type(key) ~= "number" and
				not (
					type(key) == "string" and
					key:sub(1, 1) == "_"
				)
			then
				error(
					constructor .. ": unknown " .. what .. " key " .. tostring(key) .. " in pipeline " .. tostring(pipeline_name),
					4
				)
			end
		end
	end

	local function check_entries(entries, constructor, pipeline_name)
		for _, entry in ipairs(entries) do
			check_keys(entry, entry_keys, "uniform buffer or constant", constructor, pipeline_name)

			if type(entry.Block) == "table" then
				check_keys(entry.Block, block_keys, "block", constructor, pipeline_name)
			end
		end
	end

	function check_config_keys(config, allowed, constructor)
		for key in pairs(config) do
			if not allowed[key] then
				error(
					constructor .. ": unknown config key " .. tostring(key) .. " in pipeline " .. tostring(config.Name),
					3
				)
			end
		end

		if config.UniformBuffers then
			check_entries(config.UniformBuffers, constructor, config.Name)
		end

		if type(config.Block) == "table" then
			check_keys(config.Block, block_keys, "block", constructor, config.Name)
		end

		for _, stage_name in ipairs(stage_names) do
			local stage = config[stage_name]

			if stage then
				check_keys(stage, stage_keys, stage_name .. " stage", constructor, config.Name)

				for _, key in ipairs({"UniformBuffers", "PushConstants", "Constants"}) do
					if stage[key] then check_entries(stage[key], constructor, config.Name) end
				end
			end
		end
	end
end

local function get_attachment_index_of_name(debug_views)
	local out = {}

	for _, view in ipairs(debug_views) do
		out[view.name] = out[view.name] or view.attachment_index
	end

	return out
end

-- vulkan promises 8 dynamic uniform buffers to a pipeline, and nvidia has no more than 15. Without the validation layers
-- nothing says that there are too many
local PORTABLE_DYNAMIC_UNIFORM_BUFFERS = 8
local warned_uniform_buffers = {}

local function check_dynamic_uniform_buffers(pipeline_name, names, limit)
	local count = #names
	pipeline_name = tostring(pipeline_name or "pipeline")
	limit = limit or
		tonumber(render.GetDevice().physical_device:GetProperties().limits.maxDescriptorSetUniformBuffersDynamic)

	if count > limit then
		error(
			string.format(
				"pipeline %s has %d uniform buffers and the device allows %d, put some of them in one block: %s",
				pipeline_name,
				count,
				limit,
				table.concat(names, ", ")
			),
			2
		)
	end

	if
		count > PORTABLE_DYNAMIC_UNIFORM_BUFFERS and
		not warned_uniform_buffers[pipeline_name]
	then
		warned_uniform_buffers[pipeline_name] = true
		logf(
			"[pipeline] %s has %d uniform buffers, not every device allows more than %d: %s\n",
			pipeline_name,
			count,
			PORTABLE_DYNAMIC_UNIFORM_BUFFERS,
			table.concat(names, ", ")
		)
	end
end

-- other names the shader can use for a uniform buffer
local function get_alias_glsl(block)
	local lines = {}

	for i, alias in ipairs(block.Aliases or {}) do
		lines[i] = "\n#define " .. alias .. " " .. block.Name
	end

	return table.concat(lines)
end

local struct_names = {}

local function get_struct_name(block_name)
	local name = struct_names[block_name]

	if not name then
		name = block_name:sub(1, 1):upper() .. block_name:sub(2) .. "Constants"
		struct_names[block_name] = name
	end

	return name
end

local function upload_block(self, block, data, name)
	if block.Source then
		local source_data = block.Source.get(self, block)

		if source_data == nil then
			error("block source returned nil for " .. tostring(name), 2)
		end

		ffi.copy(data, ffi.cast("uint8_t *", source_data) + block.Source.offset, ffi.sizeof(data))
	end

	local writers = block._writers

	for i = 1, #writers do
		writers[i](self, data)
	end

	if block.Write then block.Write(self, data, block) end
end

local function upload_ubo(
	self,
	info,
	frame_index,
	frame_number,
	probe_enabled,
	probe_record_upload,
	probe_record_cache_access,
	persistent_bytes_equal
)
	local offset = nil
	local cache_key = nil
	local cache_hit = false
	local persistent_entry = nil
	local persistent_entries = nil
	local upload_scope = info.block.UploadScope

	if upload_scope == "frame" then
		cache_key = true
	elseif
		(
			upload_scope == "frame_keyed" or
			upload_scope == "persistent_keyed"
		)
		and
		info.block.UploadKey
	then
		cache_key = info.block.UploadKey(self, info.block)
	end

	if cache_key ~= nil then
		local cache = info.offsets

		if upload_scope == "frame" then
			if
				cache.frame_number == frame_number and
				cache.key == cache_key and
				cache.sys_frame_number == system.GetFrameNumber()
			then
				offset = cache.offset
			end

			cache_hit = offset ~= nil
		elseif upload_scope == "frame_keyed" then
			if
				cache.frame_number ~= frame_number and
				cache.sys_frame_number ~= system.GetFrameNumber()
			then
				cache.frame_number = frame_number
				cache.strong_entries = {}
				cache.weak_entries = setmetatable({}, {__mode = "k"})
			end

			local key_type = type(cache_key)
			local entries = (
					key_type == "table" or
					key_type == "userdata"
				)
				and
				cache.weak_entries or
				cache.strong_entries
			offset = entries[cache_key]
			cache_hit = offset ~= nil
		elseif upload_scope == "persistent_keyed" then
			cache.strong_entries = cache.strong_entries or {}
			cache.weak_entries = cache.weak_entries or setmetatable({}, {__mode = "k"})
			local key_type = type(cache_key)
			persistent_entries = (
					key_type == "table" or
					key_type == "userdata"
				)
				and
				cache.weak_entries or
				cache.strong_entries
			persistent_entry = persistent_entries[cache_key]

			if persistent_entry then
				offset = info.ubo:GetOffset(frame_index, persistent_entry.slot)
			end
		end
	end

	if persistent_entry and persistent_entry.frame == frame_number then
		cache_hit = true
	elseif upload_scope == "persistent_keyed" and cache_key ~= nil then
		local ubo_data = info.ubo:GetData()

		if info.block.Source then
			local source_data = info.block.Source.get(self, info.block)

			if source_data == nil then
				error("uniform buffer block source returned nil for " .. tostring(info.block.Name), 2)
			end

			ffi.copy(
				ubo_data,
				ffi.cast("uint8_t *", source_data) + info.block.Source.offset,
				ffi.sizeof(ubo_data)
			)
		end

		local writers = info.block._writers

		for i = 1, #writers do
			writers[i](self, ubo_data)
		end

		if info.block.Write then info.block.Write(self, ubo_data, info.block) end

		if
			persistent_entry and
			persistent_entry.snapshot and
			persistent_bytes_equal(persistent_entry.snapshot, ubo_data, info.ubo.size)
		then
			cache_hit = true
			offset = info.ubo:GetOffset(frame_index, persistent_entry.slot)
		else
			cache_hit = false

			if probe_enabled then
				probe_record_upload(info.debug_name, info.field_descriptors, ubo_data, info.ubo.size, cache_key)
			end

			if persistent_entry == nil then
				persistent_entry = {
					slot = info.ubo:AllocatePersistentSlot(),
					snapshot = ffi.new("uint8_t[?]", info.ubo.size),
				}
				persistent_entries[cache_key] = persistent_entry
			end

			info.ubo:UploadPersistent(persistent_entry.slot)
			ffi.copy(persistent_entry.snapshot, ubo_data, info.ubo.size)
			offset = info.ubo:GetOffset(frame_index, persistent_entry.slot)
		end

		persistent_entry.frame = frame_number
	elseif offset == nil then
		local ubo_data = info.ubo:GetData()

		if info.block.Source then
			local source_data = info.block.Source.get(self, info.block)

			if source_data == nil then
				error("uniform buffer block source returned nil for " .. tostring(info.block.Name), 2)
			end

			ffi.copy(
				ubo_data,
				ffi.cast("uint8_t *", source_data) + info.block.Source.offset,
				ffi.sizeof(ubo_data)
			)
		end

		local writers = info.block._writers

		for i = 1, #writers do
			writers[i](self, ubo_data)
		end

		if info.block.Write then info.block.Write(self, ubo_data, info.block) end

		if probe_enabled then
			probe_record_upload(info.debug_name, info.field_descriptors, ubo_data, info.ubo.size, cache_key)
		end

		offset = info.ubo:Upload(frame_index)

		if upload_scope == "frame" then
			local cache = info.offsets
			cache.frame_number = frame_number
			cache.sys_frame_number = system.GetFrameNumber()
			cache.key = true
			cache.offset = offset
		elseif upload_scope == "frame_keyed" and cache_key ~= nil then
			local cache = info.offsets

			if cache.frame_number ~= frame_number then
				cache.frame_number = frame_number
				cache.sys_frame_number = system.GetFrameNumber()
				cache.strong_entries = {}
				cache.weak_entries = setmetatable({}, {__mode = "k"})
			end

			local key_type = type(cache_key)
			local entries = (
					key_type == "table" or
					key_type == "userdata"
				)
				and
				cache.weak_entries or
				cache.strong_entries
			entries[cache_key] = offset
		end
	end

	if probe_enabled then
		probe_record_cache_access(info.debug_name, cache_key, cache_hit)
	end

	return offset
end

local function resolve_constant_placement(config, possible_stages)
	local placement = config.ConstantPlacement or {}
	local push_budget = placement.push_budget

	if push_budget == nil or push_budget == "device" then
		push_budget = render.GetDevice().physical_device:GetProperties().limits.maxPushConstantsSize
	end

	push_budget = assert(
		tonumber(push_budget),
		"EasyPipeline.New: ConstantPlacement.push_budget must be a number or 'device'"
	)
	push_budget = push_budget - math.max(0, tonumber(placement.reserve_push_bytes) or 0)

	if push_budget < 0 then push_budget = 0 end

	local fallback_storage = placement.fallback or "uniform_buffer"
	local default_mode = placement.mode or "auto"
	local constant_blocks = {}
	local auto_blocks = {}
	local explicit_push_span = 0
	local hard_push_size = 0
	local constant_order = 0
	local seen_explicit_push_blocks = {}

	for _, stage_name in ipairs(possible_stages) do
		local stage_config = get_constant_stage_config(config, stage_name)

		if type(stage_config) == "table" and stage_config.PushConstants then
			for _, block in ipairs(stage_config.PushConstants) do
				if block.Name == nil then
					block.Name = "_u_" .. stage_name
					block._is_unnamed = true
				end

				if not seen_explicit_push_blocks[block.Name] then
					seen_explicit_push_blocks[block.Name] = true
					local flat_block = glsl_meta.flatten_fields(block.Block)
					local alignment = glsl_meta.get_scalar_block_alignment(flat_block)
					local ctype = glsl_meta.typeof(glsl_meta.build_ffi_struct("scalar", flat_block))
					explicit_push_span = glsl_meta.align_offset(explicit_push_span, alignment) + ffi.sizeof(ctype)
				end
			end
		end
	end

	for _, stage_name in ipairs(possible_stages) do
		local stage_config = get_constant_stage_config(config, stage_name)

		if type(stage_config) == "table" and stage_config.Constants then
			for _, block in ipairs(stage_config.Constants) do
				if block.Name == nil then
					block.Name = "_c_" .. stage_name
					block._is_unnamed = true
				end

				local resolved = constant_blocks[block.Name]

				if not resolved then
					constant_order = constant_order + 1
					resolved = glsl_meta.clone_constant_block(block)
					resolved._writers = resolved._writers or glsl_meta.collect_block_writers(resolved.Block)
					resolved.Block = glsl_meta.flatten_fields(resolved.Block)
					resolved._constant_order = constant_order
					resolved._requested_storage = resolved.Storage or default_mode
					resolved._preferred_storage = resolved.Prefer or "push"
					resolved._priority = tonumber(resolved.Priority) or 0
					local struct_name = get_struct_name(resolved.Name)
					local ctype = glsl_meta.typeof(glsl_meta.build_ffi_struct("scalar", resolved.Block))
					glsl_meta.verify_layout("scalar", struct_name, resolved.Block, ctype)
					resolved._size = ffi.sizeof(ctype)
					resolved._alignment = glsl_meta.get_scalar_block_alignment(resolved.Block)
					resolved.Source = glsl_meta.normalize_block_source(resolved, resolved._size, resolved._alignment, "constant block")
					constant_blocks[resolved.Name] = resolved

					if resolved._requested_storage == "push" then
						resolved._resolved_storage = "push"
						hard_push_size = hard_push_size + resolved._size
					elseif resolved._requested_storage == "uniform_buffer" then
						resolved._resolved_storage = "uniform_buffer"
					elseif resolved._requested_storage == "auto" then
						table.insert(auto_blocks, resolved)
					else
						error(
							"EasyPipeline.New: invalid constants storage '" .. tostring(resolved._requested_storage) .. "'",
							3
						)
					end
				end
			end
		end
	end

	if explicit_push_span + hard_push_size > push_budget then
		error(
			string.format(
				"EasyPipeline.New: explicit and forced push constant blocks require %d bytes but the configured budget is %d",
				explicit_push_span + hard_push_size,
				push_budget
			),
			3
		)
	end

	table.sort(auto_blocks, function(a, b)
		local a_push = a._preferred_storage == "push" and 1 or 0
		local b_push = b._preferred_storage == "push" and 1 or 0

		if a_push ~= b_push then return a_push > b_push end

		if a._priority ~= b._priority then return a._priority > b._priority end

		if a._size ~= b._size then return a._size < b._size end

		return a._constant_order < b._constant_order
	end)

	local remaining_push_budget = push_budget - explicit_push_span - hard_push_size

	for _, block in ipairs(auto_blocks) do
		if block._size <= remaining_push_budget then
			block._resolved_storage = "push"
			remaining_push_budget = remaining_push_budget - block._size
		elseif fallback_storage == "uniform_buffer" then
			block._resolved_storage = "uniform_buffer"
		else
			error(
				string.format(
					"EasyPipeline.New: constant block '%s' (%d bytes) does not fit in the remaining push constant budget (%d bytes)",
					block.Name,
					block._size,
					remaining_push_budget
				),
				3
			)
		end
	end

	for _, stage_name in ipairs(possible_stages) do
		local stage_config = get_constant_stage_config(config, stage_name)

		if type(stage_config) == "table" and stage_config.Constants then
			for _, block in ipairs(stage_config.Constants) do
				local resolved = assert(constant_blocks[block.Name], "missing resolved constant block")
				local target_key = resolved._resolved_storage == "push" and "PushConstants" or "UniformBuffers"
				stage_config[target_key] = stage_config[target_key] or {}
				table.insert(stage_config[target_key], resolved)
			end
		end
	end

	return {
		push_budget = push_budget,
		fallback = fallback_storage,
		blocks = constant_blocks,
	}
end

local function build_push_constant_block(name, block)
	glsl_meta.hoist_inline_block_metadata(block)
	local raw_block = block.Block or block

	if type(raw_block) ~= "table" or #raw_block == 0 then return nil, nil end

	block._writers = block._writers or glsl_meta.collect_block_writers(raw_block)
	local flat_block = glsl_meta.flatten_fields(raw_block)

	if not flat_block[1] then
		error("Push constant block " .. tostring(name) .. " has no fields")
	end

	local struct_name = get_struct_name(name)
	local ffi_code = glsl_meta.build_ffi_struct("scalar", flat_block)
	local ctype = glsl_meta.typeof(ffi_code)
	glsl_meta.verify_layout("scalar", struct_name, flat_block, ctype)
	block.debug_name = "pipeline.pc." .. name
	block.field_descriptors = glsl_meta.build_field_descriptors(ctype, flat_block)
	block.Source = glsl_meta.normalize_block_source(
		block,
		ffi.sizeof(ctype),
		glsl_meta.get_scalar_block_alignment(flat_block),
		"push constant block"
	)
	block.Block = flat_block
	return struct_name, ctype
end

local EasyPipeline = objects.CreateTemplate("render_easy_pipeline")

do
	EasyPipeline.BuildFFIType = glsl_meta.build_ffi_type
	EasyPipeline.BuildPushConstantBlock = build_push_constant_block

	for _, info in ipairs(objects.GetStorableVariables(GraphicsPipeline)) do
		EasyPipeline[info.set_name] = function(self, ...)
			return self.pipeline[info.set_name](self.pipeline, ...)
		end
		EasyPipeline[info.get_name] = function(self, ...)
			return self.pipeline[info.get_name](self.pipeline, ...)
		end
	end

	function EasyPipeline:OnRemove()
		if self.framebuffers then
			for _, fb in ipairs(self.framebuffers) do
				if fb then fb:Remove() end
			end

			self.framebuffers = nil
		end

		if self.owned_textures then
			for _, texture in ipairs(self.owned_textures) do
				texture:Remove()
			end

			self.owned_textures = nil
		end

		if self.pipeline then
			self.pipeline:Remove()
			self.pipeline = nil
		end

		if self.uniform_buffers then
			for _, ubo in pairs(self.uniform_buffers) do
				if ubo then ubo:Remove() end
			end

			self.uniform_buffers = nil
		end
	end

	function EasyPipeline:_BytesEqual(lhs, rhs, size)
		if not size or size <= 0 then return false end

		return memcmp(lhs, rhs, size) == 0
	end

	function EasyPipeline:ShouldPushConstants(cmd, pipeline_key, stage_key, offset, data, size)
		local cache = self.push_constant_cache_by_cmd[cmd]
		local serial = cmd and cmd.recording_serial or 0

		if not cache then
			cache = {serial = serial, entries = {}, count = 0}
			self.push_constant_cache_by_cmd[cmd] = cache
		elseif cache.serial ~= serial then
			cache.serial = serial
			cache.count = 0
		end

		-- another pipeline that pushed since wrote over what this one pushed
		local push_serial = cmd.push_serial or 0

		if cache.push_serial ~= push_serial then cache.count = 0 end

		-- the caller pushes right after a true
		cache.push_serial = push_serial + 1
		local entries = cache.entries

		for i = 1, cache.count do
			local entry = entries[i]

			if
				entry.pipeline_key == pipeline_key and
				entry.stage_key == stage_key and
				entry.offset == offset and
				entry.size == size
			then
				if memcmp(entry.snapshot, data, size) == 0 then
					cache.push_serial = push_serial
					return false
				end

				ffi.copy(entry.snapshot, data, size)
				return true
			end
		end

		local count = cache.count + 1
		local entry = entries[count]

		if not entry or entry.capacity < size then
			entry = {capacity = size, snapshot = ffi.new("uint8_t[?]", size)}
			entries[count] = entry
		end

		entry.pipeline_key = pipeline_key
		entry.stage_key = stage_key
		entry.offset = offset
		entry.size = size
		cache.count = count
		ffi.copy(entry.snapshot, data, size)
		return true
	end

	function EasyPipeline:UploadPushConstants()
		if not self.push_constant_block_order or #self.push_constant_block_order == 0 then
			return
		end

		local cmd = render.GetCommandBuffer()
		local pipeline_key = self.pipeline
		local stages = self._push_constant_stages or {"compute"}

		for _, name in ipairs(self.push_constant_block_order) do
			local block = self.push_constant_blocks[name]
			local constants = self.push_constant_structs[get_struct_name(name)]
			local offset = self.push_constant_block_offsets[name]
			local constants_size = ffi.sizeof(constants)
			upload_block(self, block, constants, name)

			if
				self:ShouldPushConstants(cmd, pipeline_key, name, offset, constants, constants_size)
			then
				self.pipeline:PushConstants(cmd, stages, offset, constants, constants_size)
			end
		end
	end

	function EasyPipeline:ResetFrameUploads()
		for _, info in pairs(self.uniform_buffer_types) do
			local scope = info.block.UploadScope

			if scope == "frame" or scope == "frame_keyed" then table.clear(info.offsets) end
		end
	end

	function EasyPipeline:Bind(cmd, frame_index, dynamic_offsets)
		cmd = cmd or render.GetCommandBuffer()
		frame_index = frame_index or render.GetCurrentFrame()
		self.pipeline:Bind(cmd, frame_index, dynamic_offsets or self.dynamic_offsets)
	end

	function EasyPipeline:Wait()
		if self.pipeline then self.pipeline:Wait() end
	end

	function EasyPipeline:ApplyProperties(...)
		return self.pipeline:ApplyProperties(...)
	end

	function EasyPipeline:UpdateDescriptorSetArray(...)
		return self.pipeline:UpdateDescriptorSetArray(...)
	end

	function EasyPipeline:UpdateDescriptorSet(...)
		return self.pipeline:UpdateDescriptorSet(...)
	end

	function EasyPipeline:UpdateStorageBufferArray(...)
		return self.pipeline:UpdateStorageBufferArray(...)
	end

	function EasyPipeline:ResetToBase(...)
		return self.pipeline:ResetToBase(...)
	end

	function EasyPipeline:GetUniformBuffer(...)
		return self.pipeline:GetUniformBuffer(...)
	end

	function EasyPipeline:GetColorFormat(...)
		return self.pipeline:GetColorFormat(...)
	end

	function EasyPipeline:GetDepthFormat(...)
		return self.pipeline:GetDepthFormat(...)
	end

	function EasyPipeline:GetRasterizationSamples(...)
		return self.pipeline:GetRasterizationSamples(...)
	end

	function EasyPipeline:GetDescriptorSetCount(...)
		return self.pipeline:GetDescriptorSetCount(...)
	end

	function EasyPipeline:GetDebugViews()
		return self.debug_views
	end

	function EasyPipeline:GetVertexAttributes()
		return self.vertex_attributes
	end

	function EasyPipeline:GetTextureIndex(texture)
		return self.pipeline:GetTextureIndex(texture, 1)
	end

	function EasyPipeline:GetTextureIndexReleases()
		return self.pipeline:GetTextureIndexReleases()
	end

	function EasyPipeline:GetReleasedTexture(serial)
		return self.pipeline:GetReleasedTexture(serial)
	end

	function EasyPipeline:GetCubeMapTextureIndex(texture)
		return self.pipeline:GetCubeMapTextureIndex(texture, 1)
	end

	function EasyPipeline:ReleaseTextureIndex(texture)
		return self.pipeline:ReleaseTextureIndex(texture, 1)
	end

	function EasyPipeline:GetViewIndex(texture)
		return self.pipeline:GetViewIndex(texture)
	end

	function EasyPipeline:GetSamplerIndex(config)
		return self.pipeline:GetSamplerIndex(config)
	end

	function EasyPipeline:GetPushConstantBlockOffset(name)
		local offset = self.push_constant_block_offsets and self.push_constant_block_offsets[name]

		if offset == nil then
			error("Invalid push constant block: " .. tostring(name), 2)
		end

		return offset
	end

	function EasyPipeline:GetPushConstantBlockType(name)
		if not (self.push_constant_blocks and self.push_constant_blocks[name]) then
			error("Invalid push constant block: " .. tostring(name), 2)
		end

		local struct_name = get_struct_name(name)
		local ctype = self.push_constant_types and self.push_constant_types[struct_name]

		if not ctype then error("Missing push constant type: " .. tostring(name), 2) end

		return ctype
	end

	function EasyPipeline:GetPushConstantBlockSize(name)
		return ffi.sizeof(self:GetPushConstantBlockType(name))
	end

	function EasyPipeline:GetConstantBlockInfo(name)
		local block = self.constant_blocks and self.constant_blocks[name]

		if not block then error("Invalid constant block: " .. tostring(name), 2) end

		return {
			name = block.Name,
			storage = block._resolved_storage,
			size = block._size,
			binding_index = block._resolved_storage ~= "push" and
				self.uniform_buffer_types[block.Name].binding_index or
				nil,
			offset = block._resolved_storage == "push" and
				self:GetPushConstantBlockOffset(name) or
				nil,
		}
	end

	function EasyPipeline:GetConstantBlockStorage(name)
		return self:GetConstantBlockInfo(name).storage
	end

	function EasyPipeline:BuildConstantBlockData(name)
		local info = self:GetConstantBlockInfo(name)
		local block = assert(
			self.constant_blocks and self.constant_blocks[name],
			"Invalid constant block: " .. tostring(name)
		)
		local data

		if info.storage == "push" then
			data = self:GetPushConstantBlockType(name)()
		else
			local ubo_data = assert(
				self.uniform_buffers and self.uniform_buffers[name],
				"Missing uniform buffer for constant block: " .. tostring(name)
			):GetData()
			data = ffi.typeof(ubo_data)()
		end

		upload_block(self, block, data, name)
		return data
	end

	function EasyPipeline:GetDrawFramebuffer()
		return resolve_draw_framebuffer(self)
	end

	function EasyPipeline:GetFramebuffer(index)
		if self.lazy_framebuffers and not self.framebuffers then
			self:RecreateFramebuffers()
		end

		return self.framebuffers and (self.framebuffers[index] or self.framebuffers[1])
	end

	function EasyPipeline:RecreateFramebuffers()
		self:CreateOwnedFramebuffers()
	end

	do
		local function resolve_framebuffer_size(config)
			local size = config.FramebufferSize or render.GetRenderImageSize()
			local scale = config.Scale

			if type(size) == "function" then size = size() end

			if type(scale) == "function" then scale = scale() end

			local width = tonumber(size.x or size.width or size.w or 0) or 0
			local height = tonumber(size.y or size.height or size.h or 0) or 0

			if scale ~= nil then
				width = math.max(1, math.floor(width * scale + 0.5))
				height = math.max(1, math.floor(height * scale + 0.5))
			end

			return {x = width, y = height}
		end

		function EasyPipeline:CreateOwnedFramebuffers(extra_config)
			local framebuffer_count = self.config.FramebufferCount or 1
			local size = resolve_framebuffer_size(self.config)

			if self.framebuffers then
				for _, fb in ipairs(self.framebuffers) do
					fb:Remove()
				end

				self.framebuffers = nil
			end

			local function build_framebuffer_config()
				local config = {
					name = (self.config.Name or "pipeline") .. " framebuffer",
					width = size.x,
					height = size.y,
					formats = #self.actual_color_formats > 0 and self.actual_color_formats or nil,
					depth = self.config.DepthFormat ~= nil and not self.config.ReadOnlyDepth,
					depth_format = self.config.DepthFormat,
					depth_clear = self.config.DepthClear,
					read_only_depth = self.config.ReadOnlyDepth,
					clear_colors = self.config.ClearColors,
					mip_map_levels = self.config.MipMapLevels,
					color_image_usage = self.config.ColorImageUsage,
					attachment_names = self.attachment_index_of_name,
				}

				if extra_config then
					for key, value in pairs(extra_config) do
						config[key] = value
					end
				end

				return config
			end

			self.framebuffers = {}

			for i = 1, framebuffer_count do
				self.framebuffers[i] = Framebuffer.New(build_framebuffer_config())
			end
		end
	end

	function EasyPipeline:OnWindowFramebufferResized()
		if render.target:IsValid() and render.target.config.offscreen then return end

		if self.lazy_framebuffers and not self.framebuffers then return end

		self:RecreateFramebuffers()
	end
end

EasyPipeline:Register()
return {
	EasyPipeline = EasyPipeline,
	resolve_constant_placement = resolve_constant_placement,
	get_constant_stage_config = get_constant_stage_config,
	resolve_draw_frame_index = resolve_draw_frame_index,
	resolve_draw_framebuffer = resolve_draw_framebuffer,
	check_config_keys = check_config_keys,
	get_struct_name = get_struct_name,
	upload_block = upload_block,
	get_attachment_index_of_name = get_attachment_index_of_name,
	upload_ubo = upload_ubo,
	check_dynamic_uniform_buffers = check_dynamic_uniform_buffers,
	get_alias_glsl = get_alias_glsl,
	get_compute_sampled_descriptor = get_compute_sampled_descriptor,
}
