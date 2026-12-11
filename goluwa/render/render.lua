local startup = import("goluwa/startup.lua")
local ffi = require("ffi")
local render = {}
import.loaded["goluwa/render/render.lua"] = render
local RENDER_NOOP = _G.RENDER_NOOP or false
render.flush_callbacks = render.flush_callbacks or {}
render.flush_callback_order = render.flush_callback_order or {}
render.is_flushing_callbacks = false
render.stats = false
local render_stats = import("goluwa/render/stats.lua")

local function run_flush_callbacks(reason)
	if render.is_flushing_callbacks then return end

	render.is_flushing_callbacks = true

	for _, id in ipairs(render.flush_callback_order) do
		local callback = render.flush_callbacks[id]

		if callback then callback(reason) end
	end

	render.is_flushing_callbacks = false
end

function render.RegisterFlushCallback(id, callback)
	if not id then error("flush callback id is required", 2) end

	if callback == nil then
		render.UnregisterFlushCallback(id)
		return
	end

	if render.flush_callbacks[id] == nil then
		table.insert(render.flush_callback_order, id)
	end

	render.flush_callbacks[id] = callback
end

function render.UnregisterFlushCallback(id)
	if render.flush_callbacks[id] == nil then return end

	render.flush_callbacks[id] = nil

	for i, existing in ipairs(render.flush_callback_order) do
		if existing == id then
			table.remove(render.flush_callback_order, i)

			break
		end
	end
end

function render.FlushCallbacks(reason)
	run_flush_callbacks(reason)
end

render.default_bindless_descriptor_capacities = {
	textures = 1048576,
	cubemaps = 256,
	views = 256,
	samplers = 32,
}
render.bindless_descriptor_capacities = {
	textures = render.default_bindless_descriptor_capacities.textures,
	cubemaps = render.default_bindless_descriptor_capacities.cubemaps,
	views = render.default_bindless_descriptor_capacities.views,
	samplers = render.default_bindless_descriptor_capacities.samplers,
}

function render.GetBindlessDescriptorCapacities()
	return {
		textures = render.bindless_descriptor_capacities.textures,
		cubemaps = render.bindless_descriptor_capacities.cubemaps,
		views = render.bindless_descriptor_capacities.views,
		samplers = render.bindless_descriptor_capacities.samplers,
	}
end

local slang = import("goluwa/bindings/slang.lua")
render.available = true
local VulkanInstance = import("goluwa/render/vulkan/vulkan_instance.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local objects = import("goluwa/objects/objects.lua")
local vfs = import("goluwa/vfs.lua")
local fs = import("goluwa/filesystem/fs.lua")
local pipeline_manifest = import("goluwa/render/pipeline_manifest.lua")
local Image = import("goluwa/render/vulkan/internal/image.lua")
local Sampler = import("goluwa/render/vulkan/internal/sampler.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Texture = import("goluwa/render/texture.lua")
local Framebuffer = import("goluwa/render/framebuffer.lua")
local Fence = import("goluwa/render/vulkan/internal/fence.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local VkPhysicalDeviceDescriptorIndexingPropertiesArray = ffi.typeof("$[?]", vulkan.vk.VkPhysicalDeviceDescriptorIndexingProperties)
local VkPhysicalDeviceProperties2Array = ffi.typeof("$[?]", vulkan.vk.VkPhysicalDeviceProperties2)
local vulkan_instance
local sync_fence = NULL
render.command_buffer_stack = render.command_buffer_stack or {}
render.target = render.target or NULL
render.initializing = false

local function query_bindless_descriptor_limits()
	if
		not vulkan_instance or
		vulkan_instance == NULL or
		not vulkan_instance.physical_device
	then
		return nil, nil
	end

	local properties = vulkan_instance.physical_device:GetProperties()
	local limits = properties.limits
	local descriptor_indexing_properties = VkPhysicalDeviceDescriptorIndexingPropertiesArray(1)
	descriptor_indexing_properties[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_INDEXING_PROPERTIES
	descriptor_indexing_properties[0].pNext = nil
	local properties2 = VkPhysicalDeviceProperties2Array(1)
	properties2[0].sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2
	properties2[0].pNext = descriptor_indexing_properties
	vulkan.lib.vkGetPhysicalDeviceProperties2(vulkan_instance.physical_device.ptr[0], properties2)
	local descriptor_limits = descriptor_indexing_properties[0]

	local function resolve(update_after_bind_set, update_after_bind_stage, fallback_set, fallback_stage)
		local set_limit = tonumber(update_after_bind_set)
		local stage_limit = tonumber(update_after_bind_stage)

		if set_limit == 0 then set_limit = tonumber(fallback_set) end

		if stage_limit == 0 then stage_limit = tonumber(fallback_stage) end

		return math.min(set_limit, stage_limit)
	end

	local sampled_image_limit = resolve(
		descriptor_limits.maxDescriptorSetUpdateAfterBindSampledImages,
		descriptor_limits.maxPerStageDescriptorUpdateAfterBindSampledImages,
		limits.maxDescriptorSetSampledImages,
		limits.maxPerStageDescriptorSampledImages
	)
	local sampler_limit = resolve(
		descriptor_limits.maxDescriptorSetUpdateAfterBindSamplers,
		descriptor_limits.maxPerStageDescriptorUpdateAfterBindSamplers,
		limits.maxDescriptorSetSamplers,
		limits.maxPerStageDescriptorSamplers
	)
	return sampled_image_limit, sampler_limit
end

local RESERVED_DESCRIPTOR_MARGIN = 64

local function refresh_bindless_descriptor_capacities()
	local defaults = render.default_bindless_descriptor_capacities
	local sampled_image_limit, sampler_limit = query_bindless_descriptor_limits()
	local textures, cubemaps, views, samplers = defaults.textures, defaults.cubemaps, defaults.views, defaults.samplers

	if sampled_image_limit and sampled_image_limit > 0 then
		sampled_image_limit = math.max(1, sampled_image_limit - RESERVED_DESCRIPTOR_MARGIN)
		textures = math.max(1, math.min(textures, sampled_image_limit - cubemaps - views))
	end

	if sampler_limit and sampler_limit > 0 then
		sampler_limit = math.max(1, sampler_limit - RESERVED_DESCRIPTOR_MARGIN)
		textures = math.max(1, math.min(textures, sampler_limit - cubemaps - samplers))
	end

	render.bindless_descriptor_capacities = {
		textures = math.min(textures, defaults.textures),
		cubemaps = math.min(cubemaps, defaults.cubemaps),
		views = math.min(views, defaults.views),
		samplers = math.min(samplers, defaults.samplers),
	}
end

function render.IsInitialized()
	return render.available and
		render.target ~= nil and
		render.target ~= NULL and
		render.target:IsValid() and
		vulkan_instance ~= nil and
		vulkan_instance ~= NULL and
		vulkan_instance.device ~= nil
end

function render.CanCreateResources()
	return render.IsInitialized() or render.initializing
end

local instance_owned_types = {
	vulkan_instance = true,
	vulkan_device = true,
	vulkan_physical_device = true,
	vulkan_surface = true,
	vulkan_pipeline_cache = true,
	vulkan_command_pool = true,
	vulkan_queue = true,
}

function render.Shutdown()
	if render.shutting_down then return end

	render.shutting_down = true
	-- a frame that is still recording is never submitted, and pending releases must run before the objects they write to are removed below
	render.GetDevice():EndRecordingFrame()
	render.GetDevice():WaitIdle()
	event.Call("RenderShutdown")
	event.RemoveListener("WindowFramebufferResized", "window_resized")
	event.RemoveListener("Update", "save_pipeline_cache")
	event.RemoveListener("PipelineCompiled", "save_pipeline_cache")
	pipeline_manifest.Save()
	event.RemoveListener("Render", "window_update")

	if render.target:IsValid() then render.target:Remove() end

	collectgarbage("collect")
	local leftover = {}

	for obj in pairs(objects.GetCreated()) do
		local type_name = obj.Type

		if
			type_name:find("^vulkan_", 1) and
			not instance_owned_types[type_name] and
			not obj.__removed
		then
			leftover[#leftover + 1] = obj
		end
	end

	for i = 1, #leftover do
		leftover[i]:Remove()
	end

	if vulkan_instance:IsValid() then vulkan_instance:Remove() end

	render.command_buffer_stack = {}
	render.cmd = NULL
	render.target = NULL
	vulkan_instance = NULL
	render.cached_samplers = {}
	render.bindless_descriptor_capacities = {
		textures = render.default_bindless_descriptor_capacities.textures,
		cubemaps = render.default_bindless_descriptor_capacities.cubemaps,
		views = render.default_bindless_descriptor_capacities.views,
		samplers = render.default_bindless_descriptor_capacities.samplers,
	}
	sync_fence = NULL
	render.shutting_down = false
end

-- drivers match cached pipelines without fully hashing descriptor set layouts, so bump this when layout semantics change
local PIPELINE_CACHE_HEADER = "goluwa pipeline cache 2\n"
local MAX_PIPELINE_CACHE_BYTES = 768 * 1024 * 1024

local function start_saving_pipeline_cache(path, saved_size)
	local saved_generation = vulkan_instance:GetPipelineCacheGeneration()
	local saved_time = -math.huge

	local function save()
		local generation = vulkan_instance:GetPipelineCacheGeneration()

		if generation == saved_generation then return end

		local time = system.GetTime()

		if time - saved_time < 2 and vulkan_instance:HasPipelineJobsInFlight() then
			return
		end

		saved_generation = generation
		saved_time = time
		pipeline_manifest.Save()
		local size = vulkan_instance:GetPipelineCacheDataSize()

		if size == saved_size then return end

		saved_size = size

		if jit.os == "Windows" then
			assert(
				fs.write_file(path, PIPELINE_CACHE_HEADER .. vulkan_instance:GetPipelineCacheData())
			)
		else
			local temp_path = path .. "." .. tostring(system.GetTimeNS()):strip_suffix("ULL") .. ".tmp"
			assert(
				fs.write_file(temp_path, PIPELINE_CACHE_HEADER .. vulkan_instance:GetPipelineCacheData())
			)
			assert(os.rename(temp_path, path))
		end
	end

	event.AddListener("Update", "save_pipeline_cache", save)
	event.AddListener("PipelineCompiled", "save_pipeline_cache", save)
end

function render.Initialize(config)
	config = config or {}
	local is_headless = config.headless
	startup.Begin("locate slang")

	if not slang.initialized then
		import("goluwa/render/slang_locator.lua").Locate()
	end

	startup.End("locate slang")
	render.initializing = true
	local pipeline_cache_path = vfs.GetStorageDirectory("cache") .. (
			config.pipeline_cache_name or
			"vulkan_pipeline_cache"
		) .. ".bin"
	pipeline_manifest.Load(
		vfs.GetStorageDirectory("cache") .. (
				config.pipeline_cache_name or
				"vulkan_pipeline_cache"
			) .. "_manifest.lua"
	)
	local pipeline_cache_attributes = fs.get_attributes(pipeline_cache_path)
	local pipeline_cache_data

	if
		pipeline_cache_attributes and
		pipeline_cache_attributes.size > MAX_PIPELINE_CACHE_BYTES
	then
		logf(
			"[vulkan] the pipeline cache %s is %d MB, over the %d MB that can be read into memory, starting with an empty one\n",
			pipeline_cache_path,
			pipeline_cache_attributes.size / 1024 / 1024,
			MAX_PIPELINE_CACHE_BYTES / 1024 / 1024
		)
	else
		pipeline_cache_data = fs.read_file(pipeline_cache_path)
	end

	if
		pipeline_cache_data and
		pipeline_cache_data:sub(1, #PIPELINE_CACHE_HEADER) == PIPELINE_CACHE_HEADER
	then
		pipeline_cache_data = pipeline_cache_data:sub(#PIPELINE_CACHE_HEADER + 1)
	else
		pipeline_cache_data = nil
	end

	if not is_headless then
		local wnd = assert(
			system.GetWindow(),
			"render.Initialize() requires a window; open one with Window.New() first"
		)
		local surface_handle, display_handle = assert(wnd:GetSurfaceHandle())
		startup.Begin("vulkan instance and device")
		vulkan_instance = VulkanInstance.New(surface_handle, display_handle, pipeline_cache_data)
		startup.End("vulkan instance and device")
		startup.Begin("window render target")
		local size = wnd:GetSize()
		render.target = vulkan_instance:CreateWindowRenderTarget{
			present_mode = "immediate_khr",
			enable_hdr = _G.HDR and
				(
					jit.os ~= "OSX" or
					import("goluwa/render/hdr_output.lua").GetEdrHeadroom() > 1
				),
			image_count = nil,
			width = size.x,
			height = size.y,
			samples = config.samples,
		}
		startup.End("window render target")
	else
		vulkan_instance = VulkanInstance.New(nil, nil, pipeline_cache_data)
		local width = config.width or 512
		local height = config.height or 512
		render.target = vulkan_instance:CreateWindowRenderTarget{
			offscreen = true,
			width = width,
			height = height,
			format = "r8g8b8a8_srgb",
			usage = {"color_attachment", "transfer_src"},
			samples = "1",
			final_layout = "transfer_src_optimal",
		}
	end

	refresh_bindless_descriptor_capacities()
	start_saving_pipeline_cache(pipeline_cache_path, pipeline_cache_data and #pipeline_cache_data)
	startup.Begin("RendererReady listeners")
	event.Call("RendererReady")
	startup.End("RendererReady listeners")
	render.initializing = false

	event.AddListener("WindowFramebufferResized", "window_resized", function(wnd, size)
		if is_headless then return end

		render.target.config.width = size.x
		render.target.config.height = size.y
		render.target:RebuildFramebuffers()
	end)

	event.AddListener("ShutDown", "render_shutdown", function()
		render.Shutdown()
	end)

	function render.Draw(dt)
		event.Call("PreFrame", dt)
		local begin_started = startup.Start()
		local began = render.BeginFrame()

		if not startup.ready_time then
			startup.Add("render.Draw: BeginFrame and passes", begin_started)
		end

		if began then
			local draw_started = startup.Start()
			event.Call("Draw", dt)
			event.Call("PostDraw", dt)
			local end_started = startup.Start()

			if not startup.ready_time then
				startup.Add("render.Draw: Draw events", draw_started)
			end

			render.EndFrame()

			if not startup.ready_time then
				startup.Add("render.Draw: EndFrame, present", end_started)
			end
		end
	end

	event.AddListener("Render", "window_update", render.Draw)
	render.ready = true
end

function render.IsReady()
	return render.ready == true
end

function render.BeginFrame()
	if render.cmd then return false end

	run_flush_callbacks("begin_frame")
	render.RetireDetached()
	render.frame_serial = (render.frame_serial or 0) + 1
	render.GetDevice():BeginRecordingFrame()
	render.cmd = assert(render.target:BeginFrame())
	return true
end

function render.PushCommandBuffer(cmd)
	render.command_buffer_stack[#render.command_buffer_stack + 1] = cmd
	run_flush_callbacks("push_command_buffer")
	return cmd
end

function render.PopCommandBuffer()
	local stack = render.command_buffer_stack

	if #stack == 0 then error("render command buffer stack underflow", 2) end

	run_flush_callbacks("pop_command_buffer")
	return table.remove(stack)
end

local function get_active_recording_command_buffer()
	local stack = render.command_buffer_stack

	for i = #stack, 1, -1 do
		local cmd = stack[i]

		if cmd and cmd.is_recording then return cmd end
	end

	if render.cmd and render.cmd.is_recording then return render.cmd end

	return nil
end

function render.GetCommandBuffer()
	return get_active_recording_command_buffer()
end

function render.KeepCommandBufferResource(resource, cmd)
	cmd = cmd or render.GetCommandBuffer()

	if not cmd then return resource end

	cmd.keepalive_resources = cmd.keepalive_resources or {}
	table.insert(cmd.keepalive_resources, resource)
	return resource
end

function render.ExecuteCommand(command_fn)
	local cmd_pool = render.GetCommandPool()
	local cmd = cmd_pool:AllocateCommandBuffer()
	cmd.gpu_timing_disabled = true
	cmd:Begin()
	render.PushCommandBuffer(cmd)
	local results = {command_fn(cmd)}
	render.PopCommandBuffer()
	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
	return unpack(results)
end

function render.EndFrame()
	assert(render.cmd)

	if render.stats then render_stats.RecordFrame(system.GetUnscaledFrameTime()) end

	run_flush_callbacks("end_frame")
	render.target:EndFrame()
	render.GetDevice():EndRecordingFrame()
	render.command_buffer_stack = {}
	render.cmd = nil
end

function render.GetStats()
	return render_stats.Get()
end

function render.GetRenderImageSize()
	return Vec2(render.target.config.width, render.target.config.height)
end

function render.CreateBuffer(config)
	return vulkan_instance:CreateBuffer(config)
end

function render.GetErrorTexture()
	if not vulkan_instance or vulkan_instance == NULL or not vulkan_instance.device then
		return nil
	end

	return Texture.GetFallback()
end

function render.CreateFrameBuffer(size, config)
	config = config or {}

	if size then
		config.width = config.width or size.x or size.w
		config.height = config.height or size.y or size.h
	end

	config.width = math.floor(tonumber(config.width) or 0)
	config.height = math.floor(tonumber(config.height) or 0)

	if config.width <= 0 or config.height <= 0 then
		error(
			(
				"render.CreateFrameBuffer: invalid size %sx%s"
			):format(tostring(config.width), tostring(config.height)),
			2
		)
	end

	if config.min_filter == nil and config.mag_filter ~= nil then
		config.min_filter = config.mag_filter
	end

	if config.mag_filter == nil and config.min_filter ~= nil then
		config.mag_filter = config.min_filter
	end

	return Framebuffer.New(config)
end

function render.CreateOcclusionQuery()
	return vulkan_instance:CreateOcclusionQuery()
end

function render.CreateImage(config)
	if
		not config or
		type(config.format) ~= "string" or
		config.format == "" or
		config.format == "undefined"
	then
		error("render.CreateImage: invalid format " .. tostring(config and config.format), 2)
	end

	config.device = vulkan_instance.device
	local image = Image.New(config)

	if config.name or config.label then
		image:SetDebugName(config.name or config.label)
	end

	if config.object_tags then
		for key, value in pairs(config.object_tags) do
			image:SetObjectTag(key, value)
		end
	end

	return image
end

do
	render.cached_samplers = {}
	local sampler_config_keys = {
		"min_filter",
		"mag_filter",
		"mipmap_mode",
		"wrap_s",
		"wrap_t",
		"wrap_r",
		"max_lod",
		"min_lod",
		"mip_lod_bias",
		"anisotropy",
		"border_color",
		"unnormalized_coordinates",
		"compare_enable",
		"compare_op",
		"flags",
	}
	local sampler_config_key_cache = setmetatable({}, {__mode = "k"})
	local sampler_cache_by_config = setmetatable({}, {__mode = "k"})
	local NIL_SAMPLER_CONFIG_VALUE = {}
	local sampler_config_key_ids = {next_id = 1}

	local function intern_sampler_config_key(config)
		local node = sampler_config_key_ids

		for _, key in ipairs(sampler_config_keys) do
			local value = config[key]

			if value == nil then value = NIL_SAMPLER_CONFIG_VALUE end

			local next_node = node[value]

			if not next_node then
				next_node = {}
				node[value] = next_node
			end

			node = next_node
		end

		local id = node.id

		if not id then
			id = sampler_config_key_ids.next_id
			sampler_config_key_ids.next_id = id + 1
			node.id = id
		end

		return id
	end

	local function copy_sampler_config(config)
		if config == false then return false end

		if type(config) ~= "table" then return nil end

		local out = {}

		for _, key in ipairs(sampler_config_keys) do
			local value = config[key]

			if value ~= nil then out[key] = value end
		end

		return out
	end

	local function get_sampler_config_key(config)
		if config == false then return false end

		if type(config) ~= "table" then return nil end

		local cached = sampler_config_key_cache[config]

		if cached ~= nil then return cached end

		cached = intern_sampler_config_key(config)
		sampler_config_key_cache[config] = cached
		return cached
	end

	function render.CreateSampler(config)
		local cached_sampler = sampler_cache_by_config[config]

		if cached_sampler ~= nil then return cached_sampler end

		local normalized = assert(copy_sampler_config(config), "render.CreateSampler: invalid sampler config")
		local hash = get_sampler_config_key(config)
		cached_sampler = render.cached_samplers[hash]

		if cached_sampler then
			sampler_cache_by_config[config] = cached_sampler
			return cached_sampler
		end

		normalized.device = vulkan_instance.device
		local sampler = Sampler.New(normalized)
		render.cached_samplers[hash] = sampler
		sampler_cache_by_config[config] = sampler
		return sampler
	end
end

do
	local layout_access = {
		["undefined"] = {srcStage = "top_of_pipe", srcAccess = "none"},
		["general"] = {srcStage = "compute", srcAccess = "shader_read"},
		["shader_read_only_optimal"] = {srcStage = "fragment", srcAccess = "shader_read"},
		["color_attachment_optimal"] = {srcStage = "color_attachment_output", srcAccess = "color_attachment_write"},
		["transfer_src_optimal"] = {srcStage = "transfer", srcAccess = "transfer_read"},
		["transfer_dst_optimal"] = {srcStage = "transfer", srcAccess = "transfer_write"},
		["depth_attachment_optimal"] = {srcStage = "color_attachment_output", srcAccess = "color_attachment_write"},
		["depth_read_only_optimal"] = {srcStage = "fragment", srcAccess = "shader_read"},
		["depth_stencil_attachment_optimal"] = {srcStage = "color_attachment_output", srcAccess = "color_attachment_write"},
		["depth_stencil_read_only_optimal"] = {srcStage = "fragment", srcAccess = "shader_read"},
		["present_src_khr"] = {srcStage = "color_attachment_output", srcAccess = "color_attachment_write"},
	}
	local layout_dst_access = {
		["general"] = {dstStage = "compute", dstAccess = "shader_write"},
		["shader_read_only_optimal"] = {dstStage = "fragment", dstAccess = "shader_read"},
		["color_attachment_optimal"] = {dstStage = "color_attachment_output", dstAccess = "color_attachment_write"},
		["transfer_src_optimal"] = {dstStage = "transfer", dstAccess = "transfer_read"},
		["transfer_dst_optimal"] = {dstStage = "transfer", dstAccess = "transfer_write"},
		["depth_attachment_optimal"] = {dstStage = "color_attachment_output", dstAccess = "color_attachment_write"},
		["depth_read_only_optimal"] = {dstStage = "fragment", dstAccess = "shader_read"},
		["depth_stencil_attachment_optimal"] = {dstStage = "color_attachment_output", dstAccess = "color_attachment_write"},
		["depth_stencil_read_only_optimal"] = {dstStage = "fragment", dstAccess = "shader_read"},
		["present_src_khr"] = {dstStage = "color_attachment_output", dstAccess = "none"},
	}

	local function resolve_resource(resource)
		local image = resource
		local get_image = resource.GetImage

		if get_image then image = get_image(resource) end

		local old_layout = image.layout or "undefined"
		return image, old_layout
	end

	local NO_CONFIG = {}
	local image_barrier = {}
	-- reused by every transition: issue it before building the next one
	local barrier = {imageBarriers = {image_barrier}}

	local function build_barrier(image, old_layout, new_layout, config, srcStage, srcAccess, dstStage, dstAccess)
		local src = layout_access[old_layout]
		local dst = layout_dst_access[new_layout]

		if not src then
			error("render.TransitionImage: unknown old layout '" .. old_layout .. "'", 3)
		end

		if not dst then
			error("render.TransitionImage: unknown new layout '" .. new_layout .. "'", 3)
		end

		local level_count = config.level_count

		if not level_count then
			local get_mip_levels = image.GetMipLevels

			if get_mip_levels then
				level_count = get_mip_levels(image)
			else
				level_count = 1
			end
		end

		local layer_count = config.layer_count

		if not layer_count then
			local get_array_layers = image.GetArrayLayers

			if get_array_layers then
				layer_count = get_array_layers(image)
			else
				layer_count = 1
			end
		end

		barrier.srcStage = srcStage or config.srcStage or src.srcStage
		barrier.dstStage = dstStage or config.dstStage or dst.dstStage
		image_barrier.image = image
		image_barrier.srcAccessMask = srcAccess or config.srcAccess or src.srcAccess
		image_barrier.dstAccessMask = dstAccess or config.dstAccess or dst.dstAccess
		image_barrier.oldLayout = old_layout
		image_barrier.newLayout = new_layout
		image_barrier.base_mip_level = config.base_mip_level or 0
		image_barrier.level_count = level_count
		image_barrier.base_array_layer = config.base_array_layer or 0
		image_barrier.layer_count = layer_count
		return barrier
	end

	local function get_command_buffer(config, name)
		local cmd = config.cmd or render.GetCommandBuffer()

		if not cmd then error(name .. ": no command buffer available", 3) end

		return cmd
	end

	function render.TransitionImage(image, old_layout, new_layout, config)
		if old_layout == new_layout then return nil end

		return build_barrier(image, old_layout, new_layout, config or NO_CONFIG)
	end

	local function transition(resource, new_layout, config, srcStage, srcAccess, dstStage, dstAccess)
		local image, old_layout = resolve_resource(resource)

		if old_layout == new_layout then return old_layout end

		get_command_buffer(config, "render.TransitionResource"):PipelineBarrier(
			build_barrier(image, old_layout, new_layout, config, srcStage, srcAccess, dstStage, dstAccess)
		)
		image.layout = new_layout
		return old_layout
	end

	function render.TransitionResource(resource, new_layout, config)
		transition(resource, new_layout, config or NO_CONFIG)
	end

	function render.TransitionResourceTo(resource, new_layout, config)
		return transition(resource, new_layout, config or NO_CONFIG)
	end

	function render.TransitionResourceFrom(resource, new_layout, config)
		config = config or NO_CONFIG
		local image = resource
		local get_image = resource.GetImage

		if get_image then image = get_image(resource) end

		local actual_old_layout = image.layout or "undefined"

		if actual_old_layout == new_layout then return end

		get_command_buffer(config, "render.TransitionResourceFrom"):PipelineBarrier(build_barrier(image, actual_old_layout, new_layout, config))
		image.layout = new_layout
	end

	function render.TransitionResources(src, dst, new_src_layout, new_dst_layout, config)
		config = config or NO_CONFIG
		local src_image, src_old = resolve_resource(src)
		local dst_image, dst_old = resolve_resource(dst)
		local cmd = get_command_buffer(config, "render.TransitionResources")

		if src_old ~= new_src_layout then
			cmd:PipelineBarrier(build_barrier(src_image, src_old, new_src_layout, config))
			src_image.layout = new_src_layout
		end

		if dst_old ~= new_dst_layout then
			cmd:PipelineBarrier(build_barrier(dst_image, dst_old, new_dst_layout, config))
			dst_image.layout = new_dst_layout
		end

		return src_old, dst_old
	end

	function render.RestoreResources(src, dst, src_old_layout, dst_old_layout, config)
		config = config or NO_CONFIG
		local src_image = src
		local src_get_image = src.GetImage

		if src_get_image then src_image = src_get_image(src) end

		local dst_image = dst
		local dst_get_image = dst.GetImage

		if dst_get_image then dst_image = dst_get_image(dst) end

		local src_actual_layout = src_image.layout or "undefined"
		local dst_actual_layout = dst_image.layout or "undefined"
		local cmd = get_command_buffer(config, "render.RestoreResources")

		if src_actual_layout ~= src_old_layout then
			cmd:PipelineBarrier(build_barrier(src_image, src_actual_layout, src_old_layout, config))
			src_image.layout = src_old_layout
		end

		if dst_actual_layout ~= dst_old_layout then
			cmd:PipelineBarrier(build_barrier(dst_image, dst_actual_layout, dst_old_layout, config))
			dst_image.layout = dst_old_layout
		end
	end

	function render.TransitionResourceToComputeStorage(resource, config)
		config = config or NO_CONFIG
		local _, old_layout = resolve_resource(resource)
		local srcStage = config.srcStage or "top_of_pipe"
		local srcAccess = config.srcAccess or "none"

		if old_layout == "shader_read_only_optimal" then
			srcStage = config.srcStage or "fragment"
			srcAccess = config.srcAccess or "shader_read"
		elseif old_layout == "general" then
			srcStage = config.srcStage or "compute"
			srcAccess = config.srcAccess or "shader_read"
		elseif old_layout == "color_attachment_optimal" then
			srcStage = config.srcStage or "color_attachment_output"
			srcAccess = config.srcAccess or "color_attachment_write"
		end

		transition(resource, "general", config, srcStage, srcAccess, "compute", "shader_write")
	end

	function render.TransitionResourceToShaderRead(resource, config)
		config = config or NO_CONFIG
		local _, old_layout = resolve_resource(resource)
		local srcStage = config.srcStage or "transfer"
		local srcAccess = config.srcAccess or "transfer_write"

		if old_layout == "color_attachment_optimal" then
			srcStage = config.srcStage or "color_attachment_output"
			srcAccess = config.srcAccess or "color_attachment_write"
		elseif old_layout == "general" then
			srcStage = config.srcStage or "compute"
			srcAccess = config.srcAccess or "shader_write"
		end

		transition(
			resource,
			"shader_read_only_optimal",
			config,
			srcStage,
			srcAccess,
			"fragment",
			"shader_read"
		)
	end

	function render.TransitionResourceToTransferSrc(resource, config)
		config = config or NO_CONFIG
		local _, old_layout = resolve_resource(resource)
		local srcStage = config.srcStage or "transfer"
		local srcAccess = config.srcAccess or "transfer_write"

		if old_layout == "shader_read_only_optimal" then
			srcStage = config.srcStage or "fragment"
			srcAccess = config.srcAccess or "shader_read"
		elseif old_layout == "color_attachment_optimal" then
			srcStage = config.srcStage or "color_attachment_output"
			srcAccess = config.srcAccess or "color_attachment_write"
		end

		transition(
			resource,
			"transfer_src_optimal",
			config,
			srcStage,
			srcAccess,
			"transfer",
			"transfer_read"
		)
	end

	function render.TransitionResourceToTransferDst(resource, config)
		config = config or NO_CONFIG
		local _, old_layout = resolve_resource(resource)
		local srcStage = config.srcStage or "top_of_pipe"
		local srcAccess = config.srcAccess or "none"

		if old_layout == "shader_read_only_optimal" then
			srcStage = config.srcStage or "fragment"
			srcAccess = config.srcAccess or "shader_read"
		elseif old_layout == "color_attachment_optimal" then
			srcStage = config.srcStage or "color_attachment_output"
			srcAccess = config.srcAccess or "color_attachment_write"
		end

		transition(
			resource,
			"transfer_dst_optimal",
			config,
			srcStage,
			srcAccess,
			"transfer",
			"transfer_write"
		)
	end

	function render.TransitionResourceToColorAttachment(resource, config)
		transition(
			resource,
			"color_attachment_optimal",
			config or NO_CONFIG,
			"top_of_pipe",
			"none",
			"color_attachment_output",
			"color_attachment_write"
		)
	end
end

local function assert_no_legacy_graphics_pipeline_fields(config)
	for _, field_name in ipairs{
		"color_format",
		"depth_format",
		"samples",
		"rasterization_samples",
		"descriptor_set_count",
		"static",
	} do
		if config[field_name] ~= nil then
			error(
				string.format(
					"render.CreateGraphicsPipeline: use PascalCase %s instead of snake_case %s",
					(
						{
							color_format = "ColorFormat",
							depth_format = "DepthFormat",
							samples = "RasterizationSamples",
							rasterization_samples = "RasterizationSamples",
							descriptor_set_count = "DescriptorSetCount",
							static = "Static",
						}
					)[field_name],
					field_name
				),
				2
			)
		end
	end

	if config.Samples ~= nil then
		error("render.CreateGraphicsPipeline: use RasterizationSamples instead of Samples", 2)
	end

	if
		config.dynamic_state ~= nil or
		config.dynamic_states ~= nil or
		config.DynamicStates ~= nil
	then
		error("render.CreateGraphicsPipeline: dynamic state is handled internally", 2)
	end
end

function render.CreateGraphicsPipeline(config)
	assert_no_legacy_graphics_pipeline_fields(config)

	if config.ColorFormat == nil and config.ColorFormat ~= false then
		config.ColorFormat = {render.target:GetColorFormat()}
	elseif config.ColorFormat == false then
		config.ColorFormat = nil
	elseif type(config.ColorFormat) == "table" then
		local flattened

		for i, entry in ipairs(config.ColorFormat) do
			if type(entry) == "table" then
				flattened = flattened or table.copy(config.ColorFormat)
				flattened[i] = entry[1] or false
			end
		end

		config.ColorFormat = flattened or config.ColorFormat
	end

	if config.DepthFormat == nil and config.DepthFormat ~= false then
		config.DepthFormat = render.target:GetDepthFormat()
	elseif config.DepthFormat == false then
		config.DepthFormat = nil
	end

	config.RasterizationSamples = config.RasterizationSamples or render.target:GetSamples()
	config.DescriptorSetCount = config.DescriptorSetCount or render.target:GetSwapchainImageCount()
	return vulkan_instance:CreateGraphicsPipeline(config)
end

function render.CreateComputePipeline(config)
	return vulkan_instance:CreateComputePipeline(config)
end

function render.GetDevice()
	return vulkan_instance.device
end

function render.GetVulkanInstance()
	return vulkan_instance.instance
end

function render.GetQueue()
	return vulkan_instance.queue
end

do
	local vulkan_memory = import("goluwa/render/vulkan/internal/memory.lua")

	function render.GetVRAMUsage()
		local bytes = 0

		for _, memory in pairs(vulkan_memory.Instances) do
			if memory:IsValid() then bytes = bytes + tonumber(memory.size) end
		end

		return bytes
	end
end

function render.GetPhysicalDevice()
	return vulkan_instance.physical_device
end

function render.GetGraphicsQueueFamilyIndex()
	return vulkan_instance.graphics_queue_family
end

function render.GetRenderDocDevicePointer()
	if not vulkan_instance or vulkan_instance == NULL or not vulkan_instance.instance then
		return nil
	end

	local instance = vulkan_instance.instance.ptr[0]
	return ffi.cast("void**", instance)[0]
end

function render.GetQueue()
	return vulkan_instance.queue
end

function render.GetSyncFence()
	if not sync_fence:IsValid() then sync_fence = Fence.New(render.GetDevice()) end

	return sync_fence
end

do
	local waited = 0

	function render.AddWaitTime(started)
		waited = waited + system.GetTime() - started
	end

	function render.GetWaitTime()
		return waited
	end
end

function render.SubmitAndWait(cmd)
	local fence = render.GetSyncFence()
	local queue = render.GetQueue()

	if not RENDER_NOOP then fence:Reset() end

	queue:SubmitNoWait(cmd, fence)

	if RENDER_NOOP then return end

	local started = system.GetTime()
	fence:Wait()
	render.AddWaitTime(started)
	startup.Add("gpu: SubmitAndWait", started)
	queue:RetireFence(fence)
end

do
	local detached = {}
	local free_fences = {}

	-- submits cmd without waiting for it: it runs before anything submitted later, and is removed (and keep, what it
	-- uses, let go) once it ran (render.RetireDetached, every frame)
	function render.SubmitDetached(cmd, keep)
		local fence = table.remove(free_fences) or Fence.New(render.GetDevice())

		if not RENDER_NOOP then fence:Reset() end

		render.GetQueue():SubmitNoWait(cmd, fence)
		detached[#detached + 1] = {cmd = cmd, fence = fence, keep = keep}
	end

	function render.RetireDetached()
		while detached[1] and (RENDER_NOOP or detached[1].fence:IsSignaled()) do
			local entry = table.remove(detached, 1)
			render.GetQueue():RetireFence(entry.fence)
			entry.cmd:Remove()
			free_fences[#free_fences + 1] = entry.fence
		end
	end
end

function render.Submit(cmd, fence)
	fence = fence or render.GetSyncFence()

	if not RENDER_NOOP then fence:Reset() end

	return render.GetQueue():SubmitNoWait(cmd, fence)
end

function render.GetCommandPool()
	return vulkan_instance.command_pool
end

function render.HasComputeQueue()
	return vulkan_instance.compute_queue ~= nil
end

function render.BeginCompute()
	return render.target:BeginCompute()
end

function render.IsComputing()
	return render.target:IsComputing()
end

function render.JoinCompute()
	render.target:JoinCompute()
end

function render.GetCurrentFrame()
	return render.target:GetCurrentFrame()
end

function render.GetSwapchainImageCount()
	return render.target:GetSwapchainImageCount()
end

function render.CreateCommandBuffer()
	return vulkan_instance.command_pool:AllocateCommandBuffer()
end

function render.GetScreenTexture()
	return render.target:GetTexture()
end

do
	local cache = {}

	local function find_size(format)
		local size = cache[format]

		if size then return size end

		local packed = format:match("_pack(%d+)$")

		if packed then
			size = tonumber(packed) / 8
		elseif
			not format:find("_block$") and
			not format:find("plane")
			and
			not format:find("_422_")
			and
			not format:find("s8")
		then
			local channels = format:match("^([rgbad%d]+)_")
			local bits = 0

			for _, channel_bits in (channels or ""):gmatch("([rgbad])(%d+)") do
				bits = bits + tonumber(channel_bits)
			end

			if bits > 0 and bits % 8 == 0 then size = bits / 8 end
		end

		cache[format] = size
		return size
	end

	function render.HasVulkanFormatSize(format)
		return find_size(format) ~= nil
	end

	function render.GetVulkanFormatSize(format)
		return find_size(format) or error("no texel size for format: " .. tostring(format), 2)
	end
end

function render.CreateBlankTexture(size, format, filtering)
	return Texture.New{
		width = size.x,
		height = size.y,
		format = format or "r8g8b8a8_unorm",
		sampler = {
			min_filter = filtering or "linear",
			mag_filter = filtering or "linear",
		},
	}
end

function render.GetWidth()
	return render.target:GetExtent().width
end

function render.GetHeight()
	return render.target:GetExtent().height
end

function render.GetAspectRatio()
	return render.GetWidth() / render.GetHeight()
end

function render.TriggerValidationError()
	local create_info = vulkan.vk.VkBufferCreateInfo{
		sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO + 10,
		pNext = nil,
		flags = 1110,
		size = 0,
		usage = vulkan.vk.VkBufferUsageFlagBits.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT,
		sharingMode = vulkan.vk.VkSharingMode.VK_SHARING_MODE_EXCLUSIVE,
		queueFamilyIndexCount = 0,
		pQueueFamilyIndices = nil,
	}
	local buffer = ffi.new("void*[1]")
	assert(
		vulkan.lib.vkCreateBuffer(assert(vulkan_instance.device.ptr[0]), create_info, nil, buffer) ~= 0
	)
end

function render.CreateOffscreenRenderTarget(config)
	config = config or {}
	config.offscreen = true

	if not config.width then config.width = 512 end

	if not config.height then config.height = 512 end

	local ImageRenderTarget = import("goluwa/render/vulkan/image_rendertarget.lua")
	return ImageRenderTarget.New(vulkan_instance, config)
end

function render.Capture()
	if not render.target then return nil end

	return render.target:Capture()
end

return render
