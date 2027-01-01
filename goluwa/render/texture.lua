local startup = import("goluwa/startup.lua")
local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local Texture = objects.CreateTemplate("render_texture")
import.loaded["goluwa/render/texture.lua"] = Texture
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local render = import("goluwa/render/render.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Buffer = import("goluwa/render/vulkan/internal/buffer.lua")
local CommandPool = import("goluwa/render/vulkan/internal/command_pool.lua")
local Image = import("goluwa/render/vulkan/internal/image.lua")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local codec = import("goluwa/codec.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local render_stats = import("goluwa/render/stats.lua")
local resource = import("goluwa/resource.lua")
local pvars = import("goluwa/cli/pvars.lua")
local system = import("goluwa/system.lua")
pvars.StartGroup("Engine", "Textures", {prefix = "texture_"})
local max_texture_size = pvars.Setup2{
	key = "r_max_texture_size",
	default = 0,
	min = 0,
	integer = true,
	help = "largest width or height a compressed texture file is uploaded with, bigger mips are dropped (0 is no limit)",
}
local stream_base_size = pvars.Setup2{
	key = "r_texture_stream_base_size",
	default = 256,
	min = 1,
	integer = true,
	help = "largest width or height of the mips a streamed texture keeps resident before something needs it",
}
local streaming_enabled = pvars.Setup2{
	key = "r_texture_streaming",
	default = true,
	help = "textures that ask for it (source 2 materials) keep only small mips resident and load bigger ones as they get close",
}
pvars.EndGroup()
local texture_cache = {}
local DEFAULT_SAMPLER_ANISOTROPY = 16
-- larger than any texture
local MAX_SIZE = 2 ^ 20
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
Texture:StartStorable({callback = "RefreshSampler"})
Texture:GetSet("SamplerEnabled", true)
Texture:GetSet("MinFilter", "linear", {enums = {"nearest", "linear"}})
Texture:GetSet("MagFilter", "linear", {enums = {"nearest", "linear"}})
Texture:GetSet("MipmapMode", "linear", {enums = {"nearest", "linear"}})
Texture:GetSet(
	"WrapS",
	"repeat",
	{enums = {"repeat", "mirrored_repeat", "clamp_to_edge", "clamp_to_border"}}
)
Texture:GetSet(
	"WrapT",
	"repeat",
	{enums = {"repeat", "mirrored_repeat", "clamp_to_edge", "clamp_to_border"}}
)
Texture:GetSet(
	"WrapR",
	"repeat",
	{enums = {"repeat", "mirrored_repeat", "clamp_to_edge", "clamp_to_border"}}
)
Texture:GetSet("MaxLod", 1000)
Texture:GetSet("MinLod", 0)
Texture:GetSet("MipLodBias", 0)
Texture:GetSet("Anisotropy", DEFAULT_SAMPLER_ANISOTROPY)
Texture:GetSet(
	"BorderColor",
	"int_opaque_black",
	{
		enums = {
			"int_opaque_black",
			"int_opaque_white",
			"int_transparent_black",
			"float_opaque_black",
			"float_opaque_white",
			"float_transparent_black",
		},
	}
)
Texture:GetSet("UnnormalizedCoordinates", false)
Texture:GetSet("CompareEnable", false)
Texture:GetSet(
	"CompareOp",
	"always",
	{
		enums = {
			"never",
			"less",
			"equal",
			"less_or_equal",
			"greater",
			"not_equal",
			"greater_or_equal",
			"always",
		},
	}
)
Texture:GetSet("SamplerFlags", nil)
Texture:EndStorable()

local function copy_sampler_config(self)
	return {
		min_filter = self:GetMinFilter(),
		mag_filter = self:GetMagFilter(),
		mipmap_mode = self:GetMipmapMode(),
		wrap_s = self:GetWrapS(),
		wrap_t = self:GetWrapT(),
		wrap_r = self:GetWrapR(),
		max_lod = self:GetMaxLod(),
		min_lod = self:GetMinLod(),
		mip_lod_bias = self:GetMipLodBias(),
		anisotropy = self:GetAnisotropy(),
		border_color = self:GetBorderColor(),
		unnormalized_coordinates = self:GetUnnormalizedCoordinates(),
		compare_enable = self:GetCompareEnable(),
		compare_op = self:GetCompareOp(),
		flags = self:GetSamplerFlags(),
	}
end

local function hash_key_value(value)
	local value_type = type(value)

	if value_type == "table" then return ("table-%p"):format(value) end

	if value == nil then return "nil" end

	return value_type .. ":" .. tostring(value)
end

local function build_sampler_config_key(config)
	if config == false or config == nil then return config end

	local parts = {}

	for i, key in ipairs(sampler_config_keys) do
		parts[i] = key .. "=" .. hash_key_value(config[key])
	end

	return table.concat(parts, "|")
end

local function sync_sampler_config(self)
	self.config = self.config or {}
	self.config.sampler = copy_sampler_config(self)
	return self.config.sampler
end

local function validate_anisotropy(value)
	if value == nil then return end

	assert(type(value) == "number", "anisotropy must be a number or nil")
	assert(value >= 1 and value <= 16, "anisotropy must be between 1 and 16")
end

function Texture:SetAnisotropy(value)
	validate_anisotropy(value)

	if self.Anisotropy == value then return self:GetSamplerConfig() end

	self.Anisotropy = value
	return self:RefreshSampler()
end

local function apply_sampler_state(self, sampler_config)
	sampler_config = sampler_config or {}

	if sampler_config.min_filter ~= nil then
		self.MinFilter = sampler_config.min_filter
	end

	if sampler_config.mag_filter ~= nil then
		self.MagFilter = sampler_config.mag_filter
	end

	if sampler_config.mipmap_mode ~= nil then
		self.MipmapMode = sampler_config.mipmap_mode
	end

	if sampler_config.wrap_s ~= nil then self.WrapS = sampler_config.wrap_s end

	if sampler_config.wrap_t ~= nil then self.WrapT = sampler_config.wrap_t end

	if sampler_config.wrap_r ~= nil then self.WrapR = sampler_config.wrap_r end

	if sampler_config.max_lod ~= nil then self.MaxLod = sampler_config.max_lod end

	if sampler_config.min_lod ~= nil then self.MinLod = sampler_config.min_lod end

	if sampler_config.mip_lod_bias ~= nil then
		self.MipLodBias = sampler_config.mip_lod_bias
	end

	if sampler_config.anisotropy ~= nil then
		validate_anisotropy(sampler_config.anisotropy)
		self.Anisotropy = sampler_config.anisotropy
	end

	if sampler_config.border_color ~= nil then
		self.BorderColor = sampler_config.border_color
	end

	if sampler_config.unnormalized_coordinates ~= nil then
		self.UnnormalizedCoordinates = sampler_config.unnormalized_coordinates
	end

	if sampler_config.compare_enable ~= nil then
		self.CompareEnable = sampler_config.compare_enable
	end

	if sampler_config.compare_op ~= nil then
		self.CompareOp = sampler_config.compare_op
	end

	if sampler_config.flags ~= nil then self.SamplerFlags = sampler_config.flags end
end

local function is_valid_vulkan_format(format)
	return type(format) == "string" and format ~= "" and format ~= "undefined"
end

local fallback_texture = NULL
local fallback_cubemap = NULL

local function build_texture_debug_name(base, suffix)
	if not base or base == "" then return nil end

	if not suffix or suffix == "" then return base end

	return base .. " " .. suffix
end

local function build_texture_cache_key(config)
	if config.cache_key ~= nil then return config.cache_key end

	if not config.path then return nil end

	return table.concat(
		{
			"path=" .. hash_key_value(config.path),
			"srgb=" .. hash_key_value(config.srgb),
			"format=" .. hash_key_value(config.format),
			"mip_map_levels=" .. hash_key_value(config.mip_map_levels),
			"stream=" .. hash_key_value(config.stream),
			"sampler=" .. hash_key_value(build_sampler_config_key(config.sampler)),
			"image=" .. hash_key_value(config.image),
			"view=" .. hash_key_value(config.view),
		},
		"|"
	)
end

local function enqueue_on_ready(self, callback)
	if not callback then return end

	if self:IsReady() then
		callback(self)
		return
	end

	self.pending_on_ready = self.pending_on_ready or {}
	list.insert(self.pending_on_ready, callback)
end

local function evict_texture_cache_entry(self)
	local cache_key = self.cache_key

	if cache_key and texture_cache[cache_key] == self then
		texture_cache[cache_key] = nil
	end
end

local function create_fallback_texture()
	if fallback_texture:IsValid() then return fallback_texture end

	fallback_texture = NULL
	local size = 8
	local buffer = ffi.new("uint8_t[?]", size * size * 4)
	local pink = {255, 0, 255, 255}
	local black = {0, 0, 0, 255}

	for y = 0, size - 1 do
		for x = 0, size - 1 do
			local is_pink = ((x + y) % 2) == 0
			local color = is_pink and pink or black
			local idx = (y * size + x) * 4
			buffer[idx + 0] = color[1]
			buffer[idx + 1] = color[2]
			buffer[idx + 2] = color[3]
			buffer[idx + 3] = color[4]
		end
	end

	fallback_texture = Texture.New{
		width = size,
		height = size,
		format = "r8g8b8a8_unorm",
		buffer = buffer,
		sampler = {
			min_filter = "nearest",
			mag_filter = "nearest",
			wrap_s = "repeat",
			wrap_t = "repeat",
		},
	}
	fallback_texture.config.path = "textures/error.png"
	return fallback_texture
end

local function create_fallback_cubemap()
	if fallback_cubemap:IsValid() then return fallback_cubemap end

	local size = 8
	local face = create_fallback_texture().config.buffer
	local buffer = ffi.new("uint8_t[?]", size * size * 4 * 6)

	for i = 0, 5 do
		ffi.copy(buffer + i * size * size * 4, face, size * size * 4)
	end

	fallback_cubemap = Texture.New{
		width = size,
		height = size,
		format = "r8g8b8a8_unorm",
		sampler = {
			min_filter = "nearest",
			mag_filter = "nearest",
		},
		image = {
			array_layers = 6,
			flags = {"cube_compatible"},
			usage = {"sampled", "transfer_dst"},
		},
		view = {
			view_type = "cube",
			layer_count = 6,
		},
	}
	fallback_cubemap.config.path = "textures/error_cubemap.png"
	fallback_cubemap:Upload{width = size, height = size, buffer = buffer, layer_count = 6}
	return fallback_cubemap
end

function Texture.GetFallbackCubemap()
	return create_fallback_cubemap()
end

function Texture:GetFrameCount()
	return self.animated_image and self.animated_image.frames or 1
end

function Texture:GetFrameTexture(index)
	if index == 0 then return self end

	self.frame_textures = self.frame_textures or {}
	local texture = self.frame_textures[index]

	if not texture then
		local img = self.animated_image
		texture = Texture.New{
			decoded = setmetatable(
				{data = ffi.cast("uint8_t *", img.data) + img.frame_stride * index, source = img},
				{__index = img}
			),
			srgb = self.config.srgb,
			mip_map_levels = self.config.mip_map_levels,
		}
		self.frame_textures[index] = texture
	end

	return texture
end

function Texture.GetFallback()
	return create_fallback_texture()
end

do
	local white_texture = NULL

	function Texture.GetWhite()
		if white_texture:IsValid() then return white_texture end

		local buffer = ffi.new("uint8_t[4]", 255, 255, 255, 255)
		white_texture = Texture.New{
			width = 1,
			height = 1,
			format = "r8g8b8a8_unorm",
			buffer = buffer,
			sampler = {min_filter = "nearest", mag_filter = "nearest"},
		}
		return white_texture
	end
end

function Texture.ClearCache()
	texture_cache = {}
end

function Texture:__tostring2()
	return "[" .. tostring(self.config.path) .. "]"
end

function Texture:IsFallback()
	return fallback_texture:IsValid() and self.image == fallback_texture.image
end

function Texture:Load()
	local start_loading = self.deferred_load
	self.deferred_load = nil
	start_loading()
end

local streamed_textures = setmetatable({}, {__mode = "k"})

local function can_crop(info, is_compressed)
	return info and
		is_compressed and
		info.mip_count > 1 and
		info.depth == 1 and
		(
			info.array_size or
			1
		) == 1 and
		not info.attached_image and
		not (
			info.frames and
			info.frames > 1
		)
end

local function crop_mips(info, data, drop)
	local mip_info = info.mip_info
	local base = mip_info[drop + 1]
	local first_offset = mip_info[(info.first_mip or 0) + 1].offset
	local kept = setmetatable({first_mip = 0}, {__index = info})
	kept.width = base.width
	kept.height = base.height
	kept.mip_count = info.mip_count - drop
	kept.mip_info = {}

	for i = 1, kept.mip_count do
		local source = mip_info[drop + i]
		kept.mip_info[i] = {
			width = source.width,
			height = source.height,
			depth = source.depth,
			size = source.size,
			offset = source.offset - base.offset,
		}
	end

	kept.data_size = info.data_size - base.offset
	return kept, ffi.cast("uint8_t *", data) + (base.offset - first_offset)
end

function Texture.New(config)
	assert(render.CanCreateResources(), "Texture.New requires render.Initialize() first")
	config = config or {}
	local cache_key = build_texture_cache_key(config)

	if cache_key and texture_cache[cache_key] then
		local cached = texture_cache[cache_key]

		if cached.deferred_load and not config.defer then cached:Load() end

		enqueue_on_ready(cached, config.on_ready)
		return cached
	end

	local self = Texture:CreateObject{
		config = config,
		cache_key = cache_key,
		debug_name = nil,
		is_ready = false,
		sampled_layout = config.sampled_layout or "shader_read_only_optimal",
	}

	if config.sampler == false then
		self.SamplerEnabled = false
	elseif config.sampler and config.sampler.ptr then
		if type(config.sampler.config) ~= "table" then
			error("Texture.New: sampler objects must provide sampler config", 2)
		end

		apply_sampler_state(self, config.sampler.config)
		sync_sampler_config(self)
	else
		apply_sampler_state(self, config.sampler)
		sync_sampler_config(self)
	end

	local size_limit = max_texture_size:Get()

	if size_limit == 0 then size_limit = math.huge end

	local base_size = config.stream and streaming_enabled:Get() and stream_base_size:Get()

	local function load(img_or_err)
		local reflectivity = nil
		local buffer_data = nil
		local is_compressed = false
		local vulkan_info = nil

		if img_or_err then
			-- the vtf reflectivity belongs to the vmt, the texture carries it until the material reads it
			reflectivity = img_or_err.reflectivity
			local img = img_or_err
			config.width = config.width or img.width
			config.height = config.height or img.height

			if img.vulkan_format then
				config.format = config.format or img.vulkan_format
				is_compressed = img.is_compressed
				vulkan_info = img
				buffer_data = img.data

				if img.frames and img.frames > 1 then self.animated_image = img end
			else
				config.format = config.format or "r8g8b8a8_unorm"
				buffer_data = img.buffer:GetBuffer()
			end
		end

		local stream

		if (config.path or config.decoded) and can_crop(vulkan_info, is_compressed) then
			local mip_info = vulkan_info.mip_info
			local last = vulkan_info.mip_count - 1
			local drop = 0

			while
				drop < last and
				math.max(mip_info[drop + 1].width, mip_info[drop + 1].height) > size_limit
			do
				drop = drop + 1
			end

			local cap_drop = drop

			if base_size then
				while
					drop < last and
					math.max(mip_info[drop + 1].width, mip_info[drop + 1].height) > base_size
				do
					drop = drop + 1
				end

				if drop > cap_drop then
					stream = {
						file_mips = mip_info,
						min_drop = cap_drop,
						base_drop = drop,
						drop = drop,
						wanted = drop,
						need = 0,
						need_next = 0,
						needed_pass = 0,
						full_size = math.max(mip_info[cap_drop + 1].width, mip_info[cap_drop + 1].height),
						bytes_from = {},
					}
					local bytes = 0

					for i = #mip_info, 1, -1 do
						bytes = bytes + mip_info[i].size
						stream.bytes_from[i] = bytes
					end

					stream.bytes = stream.bytes_from[drop + 1]
				end
			end

			if drop > 0 then
				vulkan_info, buffer_data = crop_mips(vulkan_info, buffer_data, drop)
				config.width = vulkan_info.width
				config.height = vulkan_info.height
			end
		end

		buffer_data = config.buffer or buffer_data
		local mip_levels = config.mip_map_levels or 1

		if mip_levels == "auto" then mip_levels = 999 end

		if vulkan_info and vulkan_info.mip_count and vulkan_info.mip_count > 1 then
			mip_levels = vulkan_info.mip_count
		elseif mip_levels > 1 then
			assert(config.width and config.height, "width and height required for mipmap generation")
			mip_levels = math.floor(math.log(math.max(config.width, config.height), 2)) + 1
		end

		local width = config.width
		local height = config.height
		local format = config.format or "r8g8b8a8_unorm"

		if config.srgb and not format:ends_with("_srgb") then
			local test = format:replace("_unorm", "_srgb")

			if pcall(import("goluwa/bindings/vk.lua").e.VkFormat, test) then
				format = test
			elseif not format:starts_with("bc4") and not format:starts_with("bc5") then
				print("Warning: sRGB format requested but not available for", format)
			end
		end

		if not is_valid_vulkan_format(format) then
			if img_or_err and img_or_err.vulkan_format ~= nil then
				wlog(
					"render texture fallback: unsupported decoded Vulkan format %s for %s",
					tostring(img_or_err.vulkan_format),
					tostring(config.path or config.cache_key or "<decoded>")
				)
			end

			evict_texture_cache_entry(self)
			self.reflectivity = reflectivity
			self:MakeReady()
			return
		end

		local image
		local sampled_view_usage
		local file_cubemap = vulkan_info and vulkan_info.is_cubemap or nil

		if config.image == false then
			image = nil
		elseif config.image and config.image.ptr then
			image = config.image
		else
			local image_config = config.image or {}
			local default_usage = {"sampled", "transfer_dst", "transfer_src", "color_attachment"}

			if is_compressed then
				default_usage = {"sampled", "transfer_dst", stream and "transfer_src" or nil}
			elseif not buffer_data and Texture.SupportsShade(format) then
				default_usage[5] = "storage"
			end

			local image_format = image_config.format or format

			if not is_valid_vulkan_format(image_format) then
				wlog(
					"render texture fallback: refusing to create image with invalid format %s for %s",
					tostring(image_format),
					tostring(config.path or config.cache_key or "<decoded>")
				)
				evict_texture_cache_entry(self)
				self.reflectivity = reflectivity
				self:MakeReady()
				return
			end

			local usage = image_config.usage or default_usage
			local flags = image_config.flags or file_cubemap and {"cube_compatible"}

			if image_format:ends_with("_srgb") and table.has_value(usage, "storage") then
				flags = type(flags) == "table" and table.copy(flags) or {flags}
				table.insert(flags, "mutable_format")
				table.insert(flags, "extended_usage")
				sampled_view_usage = {}

				for _, v in ipairs(usage) do
					if v ~= "storage" then table.insert(sampled_view_usage, v) end
				end
			end

			image = render.CreateImage{
				width = image_config.width or width,
				height = image_config.height or height,
				format = image_format,
				usage = usage,
				properties = image_config.properties or "device_local",
				samples = image_config.samples,
				mip_levels = image_config.mip_levels or mip_levels,
				tiling = image_config.tiling,
				image_type = image_config.image_type,
				depth = image_config.depth,
				array_layers = image_config.array_layers or file_cubemap and 6,
				initial_layout = image_config.initial_layout,
				flags = flags,
				-- shared memory is not zeroed, so only for what is written as a whole
				pooled = image_config.pooled or buffer_data ~= nil and not config.image,
			}
		end

		local view

		if config.view == false then
			view = nil
		elseif config.view and config.view.ptr then
			view = config.view
		elseif image then
			local view_config = config.view or {}
			view = image:CreateView{
				view_type = view_config.view_type or file_cubemap and "cube",
				format = view_config.format or format,
				aspect = view_config.aspect,
				base_mip_level = view_config.base_mip_level,
				level_count = view_config.level_count,
				base_array_layer = view_config.base_array_layer,
				layer_count = view_config.layer_count or file_cubemap and 6,
				component_r = view_config.component_r,
				component_g = view_config.component_g,
				component_b = view_config.component_b,
				component_a = view_config.component_a,
				flags = view_config.flags,
				usage = sampled_view_usage,
			}
		end

		self.mip_map_levels = mip_levels
		self.image = image
		self.view = view
		self.format = format
		self.is_compressed = is_compressed

		if stream then
			self.stream = stream
			-- shrinking copies from an image that frames on any queue may be reading, so its layout can't change for it
			self.sampled_layout = "general"
			streamed_textures[self] = true
		end

		if self.debug_name then
			self:SetDebugName(self.debug_name)
		elseif image and not image.debug_name then
			image:SetDebugName(
				(
						config.path or
						string.format("texture %sx%s %s", image.width, image.height, format)
					) .. " image"
			)
		end

		if self.object_tags then
			for key, value in pairs(self.object_tags) do
				self:SetObjectTag(key, value)
			end
		end

		if buffer_data and image then
			if vulkan_info and (is_compressed or vulkan_info.is_cubemap) then
				self:UploadCompressed(buffer_data, vulkan_info)
			else
				self:Upload(buffer_data, mip_levels > 1)

				if mip_levels > 1 then self:GenerateMipmaps() end
			end
		elseif image then
			local has_sampled = false

			if type(image.usage) == "table" then
				for _, usage in ipairs(image.usage) do
					if usage == "sampled" then
						has_sampled = true

						break
					end
				end
			end

			if has_sampled then
				image:TransitionLayout("undefined", "shader_read_only_optimal", config.cmd)
			end
		end

		self.reflectivity = reflectivity
		self:MakeReady()
	end

	if cache_key then texture_cache[cache_key] = self end

	if config.path then
		local fallback = create_fallback_texture()
		self.image = fallback.image
		self.view = fallback.view

		local function start_loading()
			resource.Download(config.path):Then(function(p)
				codec.DecodeFileAsync(
					p,
					function(img, err)
						if not self:IsValid() then return end

						if img then
							local started = startup.Start()
							self.resolved_path = p
							load(img)

							if not self.animated_image then codec.ReleaseBlob(img) end

							startup.Add("texture upload", started)
							import("goluwa/event.lua").Call("TextureViewChanged", self)
						else
							print("Warning: Failed to load texture:", config.path, err)
							evict_texture_cache_entry(self)
							self:MakeReady()
						end
					end,
					math.min(size_limit, base_size or math.huge, MAX_SIZE)
				)
			end):Catch(function(err)
				print("Warning: Failed to download texture:", config.path, err)
				evict_texture_cache_entry(self)
				self:MakeReady()
			end)
		end

		if config.defer then
			self.deferred_load = start_loading
		else
			start_loading()
		end
	elseif config.decoded then
		load(config.decoded)
	else
		load()
	end

	return self
end

local cache = {}

function Texture.FromColor(color, config)
	if not config then
		if cache[tostring(color)] then return cache[tostring(color)] end
	end

	local has_config = config ~= nil
	config = config or {}
	local tex = Texture.New{
		buffer = ffi.new("uint8_t[4]", color:Get255():Unpack()),
		width = config.width or 1,
		height = config.height or 1,
		format = config.format or "r8g8b8a8_unorm",
	}

	if not has_config then cache[tostring(color)] = tex end

	return tex
end

function Texture.LoadNinePatch(path, on_ready)
	return Texture.New{
		path = path,
		on_ready = function(self)
			local data = self:Download()
			local w, h = data:GetWidth(), data:GetHeight()

			local function is_black(x, y)
				local r, g, b, a = data:GetPixel(x, y)
				return a == 255 and r == 0 and g == 0 and b == 0
			end

			local function find_regions(start_x, start_y, dx, dy, count)
				local regions = {}
				local s = -1

				for i = 0, count - 1 do
					if is_black(start_x + i * dx, start_y + i * dy) then
						if s == -1 then s = i end
					else
						if s ~= -1 then
							table.insert(regions, {s, i})
							s = -1
						end
					end
				end

				if s ~= -1 then table.insert(regions, {s, count}) end

				return regions
			end

			local x_stretch_raw = find_regions(1, h - 1, 1, 0, w - 2)
			local y_stretch_raw = find_regions(0, 1, 0, 1, h - 2)
			local x_content_raw = find_regions(1, 0, 1, 0, w - 2)
			local y_content_raw = find_regions(w - 1, 1, 0, 1, h - 2)
			local clean_tex = self:Crop(1, 1, w - 2, h - 2)
			local cw, ch = w - 2, h - 2
			local x_stretch = {}

			for _, r in ipairs(x_stretch_raw) do
				table.insert(x_stretch, {r[1], r[2]})
			end

			local y_stretch = {}

			for _, r in ipairs(y_stretch_raw) do
				table.insert(y_stretch, {r[1], r[2]})
			end

			clean_tex.nine_patch = {
				x_stretch = x_stretch,
				y_stretch = y_stretch,
				x_content = x_content_raw,
				y_content = y_content_raw,
			}

			if on_ready then on_ready(clean_tex) end
		end,
	}
end

function Texture:CopyFrom(other, width, height, srcX, srcY, dstX, dstY)
	local cmd_pool = render.GetCommandPool()
	local cmd = render.GetCommandBuffer()
	local own_cmd = false

	if not cmd then
		cmd = cmd_pool:AllocateCommandBuffer()
		cmd:Begin()
		own_cmd = true
	end

	local src_old_layout, dst_old_layout = render.TransitionResources(
		other,
		self,
		"transfer_src_optimal",
		"transfer_dst_optimal",
		{
			cmd = cmd,
			srcStage = "all_commands",
			dstStage = "transfer",
		}
	)
	cmd:CopyImageToImage(other:GetImage(), self:GetImage(), width, height, srcX, srcY, dstX, dstY)
	render.RestoreResources(
		other,
		self,
		src_old_layout,
		dst_old_layout,
		{
			cmd = cmd,
			src_new_layout = "transfer_src_optimal",
			dst_new_layout = "transfer_dst_optimal",
			srcStage = "transfer",
			dstStage = "all_commands",
		}
	)

	if own_cmd then
		cmd:End()
		render.SubmitAndWait(cmd)
		cmd:Remove()
	end
end

function Texture:Crop(x, y, w, h)
	x = math.floor(x)
	y = math.floor(y)
	w = math.floor(w)
	h = math.floor(h)
	local new_tex = Texture.New{
		width = w,
		height = h,
		format = self.format,
		sampler = self.config.sampler,
	}
	new_tex:CopyFrom(self, w, h, x, y, 0, 0)
	return new_tex
end

function Texture.CreateStagingBuffer(size, name)
	return Buffer.New{
		device = render.GetDevice(),
		size = size,
		usage = "transfer_src",
		properties = {"host_visible", "host_coherent"},
		name = name,
	}
end

-- records copying data (as Upload takes it) into the texture into cmd; the returned staging buffer must live until cmd has run
function Texture:RecordUpload(cmd, data, keep_in_transfer_dst, staging_buffer)
	if not self.image then error("Cannot upload: texture has no image") end

	local width, height, x, y, buffer
	local layer_count = type(data) == "table" and data.layer_count or 1

	if type(data) == "table" then
		width = data.width
		height = data.height
		x = data.x
		y = data.y
		buffer = data.buffer
	else
		width = self.image:GetWidth()
		height = self.image:GetHeight()
		x = 0
		y = 0
		buffer = data
	end

	if type(buffer) == "table" and buffer.pixels then buffer = buffer.pixels end

	local pixel_count = width * height * layer_count
	local bytes_per_pixel = render.GetVulkanFormatSize(self.format)

	if not staging_buffer then
		staging_buffer = Texture.CreateStagingBuffer(
			pixel_count * bytes_per_pixel,
			build_texture_debug_name(self.debug_name or self.config.path or "texture", "upload staging")
		)
		render.KeepCommandBufferResource(staging_buffer, cmd)
	end

	staging_buffer:CopyData(buffer, pixel_count * bytes_per_pixel)
	render.TransitionResourceTo(
		self,
		"transfer_dst_optimal",
		{
			cmd = cmd,
			srcStage = "compute",
			srcAccess = "none",
			dstStage = "transfer",
			dstAccess = "transfer_write",
			base_mip_level = 0,
			level_count = 1,
		}
	)
	cmd:CopyBufferToImage(staging_buffer, self.image, width, height, x, y, nil, layer_count)

	if not keep_in_transfer_dst then
		local final_layout = "general"
		local dst_stage = "compute"

		if type(self.image.usage) == "table" then
			for _, usage in ipairs(self.image.usage) do
				if usage == "sampled" then
					final_layout = "shader_read_only_optimal"
					dst_stage = "fragment"

					break
				end
			end
		end

		render.TransitionResourceFrom(
			self,
			final_layout,
			{
				cmd = cmd,
				srcStage = "transfer",
				srcAccess = "transfer_write",
				dstStage = dst_stage,
				dstAccess = "shader_read",
				base_mip_level = 0,
				level_count = 1,
			}
		)
	end

	return staging_buffer
end

function Texture:Upload(data, keep_in_transfer_dst)
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local staging_buffer = self:RecordUpload(cmd, data, keep_in_transfer_dst)
	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
	staging_buffer:Remove()
end

do
	local Fence = import("goluwa/render/vulkan/internal/fence.lua")
	local pending = {}

	-- uploads the whole first mip without waiting. The caller must not let a frame read the texture until IsUploadDone
	-- returns true: the copy lands some time after this returns, so write into a texture no frame in flight samples
	function Texture:UploadAsync(buffer)
		local device = render.GetDevice()
		local size = self.image:GetWidth() * self.image:GetHeight() * render.GetVulkanFormatSize(self.format)
		local staging = Buffer.New{
			device = device,
			size = size,
			usage = "transfer_src",
			properties = {"host_visible", "host_coherent"},
			name = build_texture_debug_name(self.debug_name or "texture", "async upload staging"),
		}
		staging:CopyData(buffer, size)
		local cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin()
		render.TransitionResourceTo(
			self,
			"transfer_dst_optimal",
			{
				cmd = cmd,
				srcStage = "all_commands",
				srcAccess = "none",
				dstStage = "transfer",
				dstAccess = "transfer_write",
				base_mip_level = 0,
				level_count = 1,
			}
		)
		cmd:CopyBufferToImage(staging, self.image, self.image:GetWidth(), self.image:GetHeight(), 0, 0)
		render.TransitionResourceFrom(
			self,
			"shader_read_only_optimal",
			{
				cmd = cmd,
				srcStage = "transfer",
				srcAccess = "transfer_write",
				dstStage = "all_commands",
				dstAccess = "shader_read",
				base_mip_level = 0,
				level_count = 1,
			}
		)
		cmd:End()
		local fence = Fence.New(device)
		fence:Reset()
		render.GetQueue():SubmitNoWait(cmd, fence)
		pending[self] = {fence = fence, cmd = cmd, staging = staging}
	end

	function Texture:IsUploadDone()
		local upload = pending[self]

		if not upload then return true end

		if not upload.fence:IsSignaled() then return false end

		render.GetQueue():RetireFence(upload.fence)
		upload.cmd:Remove()
		upload.staging:Remove()
		upload.fence:Remove()
		pending[self] = nil
		return true
	end
end

function Texture:UploadCompressed(data, vulkan_info)
	if not self.image then error("Cannot upload: texture has no image") end

	local device = render.GetDevice()
	local queue = render.GetQueue()
	local mip_count = vulkan_info.mip_count
	local total_size = vulkan_info.data_size
	local staging_buffer = Buffer.New{
		device = device,
		size = total_size,
		usage = "transfer_src",
		properties = {"host_visible", "host_coherent"},
		name = build_texture_debug_name(self.debug_name or self.config.path or "texture", "compressed upload staging"),
	}
	staging_buffer:CopyData(data, total_size)
	local cmd_pool = render.GetCommandPool()
	local cmd = cmd_pool:AllocateCommandBuffer()
	cmd:Begin()
	render.KeepCommandBufferResource(staging_buffer, cmd)
	render.TransitionResourceTo(
		self,
		"transfer_dst_optimal",
		{
			cmd = cmd,
			srcStage = "top_of_pipe",
			srcAccess = "none",
			dstStage = "transfer",
			dstAccess = "transfer_write",
			base_mip_level = 0,
			level_count = mip_count,
		}
	)

	for mip = 1, mip_count do
		local mip_info = vulkan_info.mip_info[mip]

		if mip_info then
			cmd:CopyBufferToImageMip(
				staging_buffer,
				self.image,
				mip_info.width,
				mip_info.height,
				mip - 1,
				mip_info.offset,
				mip_info.size,
				vulkan_info.is_cubemap and 6 or 1
			)
		end
	end

	render.TransitionResourceFrom(
		self,
		self.sampled_layout,
		{
			cmd = cmd,
			srcStage = "transfer",
			srcAccess = "transfer_write",
			dstStage = "all_commands",
			dstAccess = "memory_read",
			base_mip_level = 0,
			level_count = mip_count,
		}
	)
	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
	staging_buffer:Remove()
end

do
	local inflight = {}
	local retired = {}
	local free_fences = {}
	local RETIRE_FRAMES = 16
	-- buffers of past uploads, kept mapped for the next ones: getting new memory costs more than the copy into it
	local free_staging = {}
	local free_staging_bytes = 0
	local MIN_STAGING_SIZE = 2 ^ 20
	local MAX_FREE_STAGING_BYTES = 96 * 2 ^ 20
	-- the pixels are copied by a worker, for a big texture that takes milliseconds
	local COPY_JOB = [[
		local ffi = require("ffi")
		local target, source, size = (...):match("^(%d+) (%d+) (%d+)$")
		ffi.copy(
			ffi.cast("uint8_t *", tonumber(target)),
			ffi.cast("const uint8_t *", tonumber(source)),
			tonumber(size)
		)
		return true
	]]

	local function format_copy(target, source, size)
		return string.format(
			"%.0f %.0f %.0f",
			tonumber(ffi.cast("uintptr_t", target)),
			tonumber(ffi.cast("uintptr_t", source)),
			tonumber(size)
		)
	end

	local function take_staging(size)
		local best

		for i, staging in ipairs(free_staging) do
			if staging.size >= size and (not best or staging.size < free_staging[best].size) then
				best = i
			end
		end

		if best then
			local staging = table.remove(free_staging, best)
			free_staging_bytes = free_staging_bytes - staging.size
			return staging
		end

		-- textures with their mips are a third over a power of two, which these steps are just above
		local step = math.max(2 ^ math.floor(math.log(size, 2)) / 4, MIN_STAGING_SIZE)
		return Buffer.New{
			device = render.GetDevice(),
			size = math.ceil(size / step) * step,
			usage = "transfer_src",
			properties = {"host_visible", "host_coherent"},
			label = "texture stream staging",
			keep_mapped = true,
		}
	end

	local function give_staging_back(staging)
		if free_staging_bytes + staging.size > MAX_FREE_STAGING_BYTES then
			staging:Remove()
			return
		end

		free_staging[#free_staging + 1] = staging
		free_staging_bytes = free_staging_bytes + staging.size
	end

	function Texture.GetStreamed()
		return streamed_textures
	end

	table.insert(import("goluwa/render/vulkan/internal/checkpoints.lua").state_reporters, function()
		local streamed = 0

		for _ in pairs(streamed_textures) do
			streamed = streamed + 1
		end

		return string.format(
			"texture streaming: %d streamed textures, %d uploads in flight, %d images waiting to retire",
			streamed,
			#inflight,
			#retired
		)
	end)

	function Texture.PollStreamUploads()
		if not inflight[1] and not retired[1] then return end

		local queue = render.GetQueue()
		local frame = system.GetFrameNumber()

		for i = #inflight, 1, -1 do
			local upload = inflight[i]

			if upload.fence:IsSignaled() then
				queue:RetireFence(upload.fence)
				upload.cmd:Remove()

				if upload.staging then give_staging_back(upload.staging) end

				free_fences[#free_fences + 1] = upload.fence
				table.remove(inflight, i)
				local texture = upload.texture
				local stream = upload.stream
				stream.target = nil
				stream.uploading = false
				stream.shrinking = false

				if texture:IsValid() then
					retired[#retired + 1] = {image = texture.image, view = texture.view, frame = frame}
					texture.image = upload.image
					texture.view = upload.view
					texture.mip_map_levels = upload.mip_levels
					stream.drop = upload.drop
					stream.bytes = stream.bytes_from[upload.drop + 1]
					import("goluwa/event.lua").Call("TextureViewChanged", texture)
				else
					retired[#retired + 1] = {image = upload.image, view = upload.view, frame = frame}
				end
			end
		end

		-- frames recorded before the swap, on any queue, may still read the old image
		while retired[1] and frame - retired[1].frame >= RETIRE_FRAMES do
			local item = table.remove(retired, 1)
			item.view:Remove()
			item.image:Remove()
		end
	end

	function Texture:RequestStreamLevel(drop)
		local stream = self.stream

		if stream.loading then return end

		stream.loading = true
		stream.target = drop

		codec.DecodeFileAsync(
			self.resolved_path,
			function(img, err)
				stream.loading = false

				if not self:IsValid() then return end

				if not img then
					wlog("texture stream %s: %s", tostring(self.config.path), tostring(err))
					stream.target = nil
					return
				end

				-- the decoded file has every mip, the new image gets the ones from `drop` on
				local kept, data = crop_mips(img, img.data, drop)
				local size = kept.data_size
				local staging = take_staging(size)
				stream.loading = true

				-- ahead of the files waiting to be decoded, this one is nearly done
				thread_pool.Run(COPY_JOB, format_copy(staging:Map(), data, size), size, true):OnDone(function(job)
					stream.loading = false
					codec.ReleaseBlob(img)

					if job.err or not self:IsValid() then
						if job.err then
							wlog("texture stream %s: %s", tostring(self.config.path), tostring(job.err))
						end

						give_staging_back(staging)
						stream.target = nil
						return
					end

					if render.stats then render_stats.AddUploadedBytes(size) end

					stream.pending = {info = kept, staging = staging}
				end)
			end,
			math.max(stream.file_mips[drop + 1].width, stream.file_mips[drop + 1].height)
		)
	end

	function Texture:DropPendingStreamLevel()
		local stream = self.stream

		if not stream or not stream.pending then return end

		give_staging_back(stream.pending.staging)
		stream.pending = nil
	end

	-- the new image has the mips from `drop` on and replaces the resident one only once it is written (PollStreamUploads):
	-- a frame recorded earlier must never sample it before that
	local function submit_stream_image(self, drop, copy_mip, staging)
		local stream = self.stream
		local mips = stream.file_mips
		local mip_count = #mips - drop
		local image = render.CreateImage{
			width = mips[drop + 1].width,
			height = mips[drop + 1].height,
			format = self.format,
			usage = {"sampled", "transfer_dst", "transfer_src"},
			properties = "device_local",
			mip_levels = mip_count,
			pooled = true,
		}
		image:SetDebugName(tostring(self.config.path) .. " image")
		local view_config = self.config.view or {}
		local view = image:CreateView{
			format = self.format,
			component_r = view_config.component_r,
			component_g = view_config.component_g,
			component_b = view_config.component_b,
			component_a = view_config.component_a,
		}
		local cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin()
		render.TransitionResourceTo(
			image,
			"transfer_dst_optimal",
			{
				cmd = cmd,
				srcStage = "top_of_pipe",
				srcAccess = "none",
				dstStage = "transfer",
				dstAccess = "transfer_write",
				base_mip_level = 0,
				level_count = mip_count,
			}
		)

		for mip = 0, mip_count - 1 do
			copy_mip(cmd, image, mip, mips[drop + mip + 1])
		end

		render.TransitionResourceFrom(
			image,
			self.sampled_layout,
			{
				cmd = cmd,
				srcStage = "transfer",
				srcAccess = "transfer_write",
				dstStage = "all_commands",
				dstAccess = "memory_read",
				base_mip_level = 0,
				level_count = mip_count,
			}
		)
		cmd:End()
		local fence = table.remove(free_fences) or
			import("goluwa/render/vulkan/internal/fence.lua").New(render.GetDevice())
		fence:Reset()
		render.GetQueue():SubmitNoWait(cmd, fence)
		stream.target = drop
		stream.uploading = true
		inflight[#inflight + 1] = {
			fence = fence,
			cmd = cmd,
			staging = staging,
			texture = self,
			stream = stream,
			image = image,
			view = view,
			drop = drop,
			mip_levels = mip_count,
		}
	end

	function Texture:UploadStreamLevel(pending, drop)
		local staging, mip_info = pending.staging, pending.info.mip_info
		self.stream.pending = nil

		submit_stream_image(
			self,
			drop,
			function(cmd, image, mip, size)
				local info = mip_info[mip + 1]
				cmd:CopyBufferToImageMip(staging, image, size.width, size.height, mip, info.offset, info.size)
			end,
			staging
		)
	end

	-- the smaller mips are in the resident image already, no need to read the file
	function Texture:ShrinkStreamLevel(drop)
		local stream = self.stream
		local source = self.image
		local skipped = drop - stream.drop
		assert(skipped > 0, "can only shrink to a smaller mip")
		stream.shrinking = true

		submit_stream_image(self, drop, function(cmd, image, mip, size)
			cmd:CopyImageToImage{
				src_image = source,
				dst_image = image,
				src_layout = "general",
				src_mip_level = mip + skipped,
				dst_mip_level = mip,
				width = size.width,
				height = size.height,
			}
		end)
	end
end

function Texture:GetImage()
	return self.image
end

function Texture:GetView()
	return self.view
end

function Texture:SetDebugName(name)
	self.debug_name = name

	if self.image and self.image.SetDebugName then
		self.image:SetDebugName(build_texture_debug_name(name, "image"))
	end

	if self.view and self.view.SetDebugName then
		self.view:SetDebugName(build_texture_debug_name(name, "view"))
	end

	return self
end

function Texture:SetObjectTag(key, value)
	self.object_tags = self.object_tags or {}
	self.object_tags[key] = value

	if self.image and self.image.SetObjectTag then
		self.image:SetObjectTag(key, value)
	end

	return self
end

function Texture:GetSamplerConfig()
	if not self:GetSamplerEnabled() then return false end

	return self.config and self.config.sampler or nil
end

function Texture:GetSamplerConfigHash()
	local config = self:GetSamplerConfig()

	if config == false or config == nil then return config end

	return build_sampler_config_key(config)
end

function Texture:RefreshSampler()
	if not self:GetSamplerEnabled() then
		self.config = self.config or {}
		self.config.sampler = false
		return false
	end

	return sync_sampler_config(self)
end

function Texture:GetMipMapLevels()
	return self.mip_map_levels or 1
end

function Texture:GetWidth()
	return self.image and self.image:GetWidth() or 0
end

function Texture:GetHeight()
	return self.image and self.image:GetHeight() or 0
end

function Texture:GetFormat()
	return self.format
end

function Texture:GetSize()
	return self.image and Vec2(self.image:GetWidth(), self.image:GetHeight()) or Vec2(0, 0)
end

function Texture:IsReady()
	return self.is_ready
end

function Texture:IsSRGB()
	return self.format ~= nil and self.format:find("_srgb", 1, true) ~= nil
end

function Texture:AddOnReady(callback)
	enqueue_on_ready(self, callback)
end

function Texture:MakeReady()
	self.is_ready = true

	if self.OnReady then self:OnReady() end

	if self.config.on_ready then self.config.on_ready(self) end

	if self.pending_on_ready then
		for _, callback in ipairs(self.pending_on_ready) do
			callback(self)
		end

		self.pending_on_ready = nil
	end
end

function Texture:OnRemove()
	local event = import("goluwa/event.lua")
	event.Call("TextureRemoved", self)
	local cache_key = self.cache_key

	if cache_key and texture_cache[cache_key] == self then
		texture_cache[cache_key] = nil
	end

	if fallback_texture == self then fallback_texture = NULL end

	if fallback_cubemap == self then fallback_cubemap = NULL end

	streamed_textures[self] = nil
	self:DropPendingStreamLevel()
	self:ReleaseShadeTarget()

	if self.image and not self:IsFallback() then self.image:Remove() end

	self.view = nil
	self.image = nil
	self.reflectivity = nil
	self.image_data_cache = nil
end

function Texture:GenerateMipmaps(initial_layout, config)
	if not self.image or self.mip_map_levels <= 1 then return end

	config = config or {}
	local command_pool = render.GetCommandPool()
	local cmd = config.cmd or render.GetCommandBuffer()
	local own_cmd = false
	local dst_stage = config.dst_stage or "fragment"

	if not cmd or cmd.is_rendering then
		cmd = command_pool:AllocateCommandBuffer()
		cmd:Begin()
		own_cmd = true
	end

	local is_cube = self:IsCubemap()
	local layers = is_cube and 6 or 1
	local old_layout = initial_layout or "transfer_dst_optimal"
	local src_access = "transfer_read"
	local src_stage = "transfer"

	if old_layout == "transfer_dst_optimal" then
		src_access = "transfer_write"
		src_stage = "transfer"
	elseif old_layout == "shader_read_only_optimal" then
		src_access = "shader_read"
		src_stage = config.src_stage or "fragment"
	elseif old_layout == "color_attachment_optimal" then
		src_access = "color_attachment_write"
		src_stage = "color_attachment_output"
	elseif old_layout == "general" then
		src_access = "shader_write"
		src_stage = "compute"
	end

	local props = self.image.device.physical_device:GetFormatProperties(self.config.format)
	local features = tonumber(props.optimalTilingFeatures)
	local blit_dst_supported = bit.band(
			features,
			tonumber(vulkan.vk.VkFormatFeatureFlagBits.VK_FORMAT_FEATURE_BLIT_DST_BIT)
		) ~= 0
	local blit_src_supported = bit.band(
			features,
			tonumber(vulkan.vk.VkFormatFeatureFlagBits.VK_FORMAT_FEATURE_BLIT_SRC_BIT)
		) ~= 0

	if not blit_dst_supported or not blit_src_supported then
		cmd:PipelineBarrier{
			srcStage = src_stage,
			dstStage = dst_stage,
			imageBarriers = {
				{
					image = self.image,
					srcAccessMask = src_access,
					dstAccessMask = "shader_read",
					oldLayout = old_layout,
					newLayout = "shader_read_only_optimal",
					base_mip_level = 0,
					level_count = self.mip_map_levels,
					layer_count = layers,
				},
			},
		}

		if own_cmd then
			cmd:End()
			render.SubmitAndWait(cmd)
			cmd:Remove()
		end

		return
	end

	cmd:PipelineBarrier{
		srcStage = src_stage,
		dstStage = "transfer",
		imageBarriers = {
			{
				image = self.image,
				srcAccessMask = src_access,
				dstAccessMask = "transfer_read",
				oldLayout = old_layout,
				newLayout = "transfer_src_optimal",
				base_mip_level = 0,
				level_count = 1,
				layer_count = layers,
			},
		},
	}
	local mip_width = self.image:GetWidth()
	local mip_height = self.image:GetHeight()
	local mip_depth = self.image:GetDepth()

	for i = 1, self.mip_map_levels - 1 do
		local next_mip_width = math.max(1, math.floor(mip_width / 2))
		local next_mip_height = math.max(1, math.floor(mip_height / 2))
		local next_mip_depth = math.max(1, math.floor(mip_depth / 2))
		cmd:PipelineBarrier{
			srcStage = "transfer",
			dstStage = "transfer",
			imageBarriers = {
				{
					image = self.image,
					srcAccessMask = "none",
					dstAccessMask = "transfer_write",
					oldLayout = "undefined",
					newLayout = "transfer_dst_optimal",
					base_mip_level = i,
					level_count = 1,
					layer_count = layers,
				},
			},
		}
		cmd:BlitImage{
			src_image = self.image,
			dst_image = self.image,
			src_mip_level = i - 1,
			dst_mip_level = i,
			src_width = mip_width,
			src_height = mip_height,
			dst_width = next_mip_width,
			dst_height = next_mip_height,
			src_depth = mip_depth,
			dst_depth = next_mip_depth,
			src_layout = "transfer_src_optimal",
			dst_layout = "transfer_dst_optimal",
			filter = "linear",
			src_layer_count = layers,
			dst_layer_count = layers,
		}
		cmd:PipelineBarrier{
			srcStage = "transfer",
			dstStage = "transfer",
			imageBarriers = {
				{
					image = self.image,
					srcAccessMask = "transfer_write",
					dstAccessMask = "transfer_read",
					oldLayout = "transfer_dst_optimal",
					newLayout = "transfer_src_optimal",
					base_mip_level = i,
					level_count = 1,
					layer_count = layers,
				},
			},
		}
		mip_width = next_mip_width
		mip_height = next_mip_height
		mip_depth = next_mip_depth
	end

	cmd:PipelineBarrier{
		srcStage = "transfer",
		dstStage = dst_stage,
		imageBarriers = {
			{
				image = self.image,
				srcAccessMask = "transfer_read",
				dstAccessMask = "shader_read",
				oldLayout = "transfer_src_optimal",
				newLayout = "shader_read_only_optimal",
				base_mip_level = 0,
				level_count = self.mip_map_levels,
				layer_count = layers,
			},
		},
	}

	if own_cmd then
		cmd:End()
		render.SubmitAndWait(cmd)
		cmd:Remove()
	end
end

function Texture:IsCubemap()
	return (
			self.config.view and
			self.config.view.view_type == "cube"
		)
		or
		(
			self.view and
			self.view.view_type == "cube"
		)
end

do
	local DescriptorSetLayout = import("goluwa/render/vulkan/internal/descriptor_set_layout.lua")
	local DescriptorPool = import("goluwa/render/vulkan/internal/descriptor_pool.lua")
	local supported = {}

	local function get_storage_format(format)
		return format:ends_with("_srgb") and format:sub(1, -6) .. "_unorm" or format
	end

	function Texture.SupportsShade(format)
		if supported[format] == nil then
			supported[format] = glsl_meta.STORAGE_IMAGE_FORMATS[format] ~= nil and
				bit.band(
					tonumber(render.GetDevice().physical_device:GetFormatProperties(get_storage_format(format)).optimalTilingFeatures),
					tonumber(vulkan.vk.VkFormatFeatureFlagBits.VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT)
				) ~= 0
		end

		return supported[format]
	end

	local TARGET_BINDING = {
		{binding_index = 0, type = "storage_image", stageFlags = "compute", count = 1},
	}
	local SETS_PER_POOL = 256
	local target_layout
	local pools = {}

	local function get_target_descriptor_set(self)
		if self.shade_target_set then return self.shade_target_set end

		local device = render.GetDevice()
		target_layout = target_layout or DescriptorSetLayout.New(device, TARGET_BINDING)
		local pool

		for _, p in ipairs(pools) do
			if p.available_sets > 0 then
				pool = p

				break
			end
		end

		if not pool then
			pool = DescriptorPool.New(device, {{type = "storage_image", count = SETS_PER_POOL}}, SETS_PER_POOL)
			list.insert(pools, pool)
		end

		local set = pool:AllocateDescriptorSet(target_layout)
		set.pool = pool
		local view = self.image:CreateView{
			view_type = "2d_array",
			format = get_storage_format(self.format),
			base_mip_level = 0,
			level_count = 1,
			layer_count = self:IsCubemap() and 6 or 1,
			usage = "storage",
		}
		set.view = view
		device:UpdateDescriptorSet("storage_image", set, 0, view)
		self.shade_target_set = set
		return set
	end

	function Texture:ReleaseShadeTarget()
		local set = self.shade_target_set

		if not set then return end

		set.pool:FreeDescriptorSet(set)
		set.view:Remove()
		self.shade_target_set = nil
	end

	local pipeline_cache = {}
	local bindless_capacities

	local function build_shader(self, glsl, config)
		local declarations = config.custom_declarations or ""
		bindless_capacities = bindless_capacities or render.GetBindlessDescriptorCapacities()

		if not glsl:find("float4 shade") then
			glsl = "float4 shade(float2 uv, float3 _cube_dir) {\n" .. glsl .. "\n}\n"
		end

		return table.concat{
			glsl_meta.PRELUDE,
			glsl_meta.build_storage_image_declaration(
				0,
				0,
				glsl_meta.STORAGE_IMAGE_FORMATS[self.format],
				"writeonly",
				"image2DArray",
				"shade_target"
			),
			string.format(
				"[vk::binding(0, 1)] Sampler2D textures[%d];\n[vk::binding(1, 1)] SamplerCube cubemaps[%d];\n",
				bindless_capacities.textures,
				bindless_capacities.cubemaps
			),
			[[
#define TEXTURE(idx) textures[NonUniformResourceIndex(max(idx, 0))]
#define CUBEMAP(idx) cubemaps[NonUniformResourceIndex(max(idx, 0))]
#define SHADE_PIXEL (float2(thread_id.xy) + 0.5)
static bool shade_skipped = false;
#define SHADE_SKIP { shade_skipped = true; return float4(0.0); }
]],
			declarations,
			"\n",
			config.header or
			"",
			"\n",
			glsl,
			"\n",
			[[
float3 shade_cube_dir(float2 p, uint face) {
	if (face == 0u) return float3(1.0, -p.y, -p.x);
	if (face == 1u) return float3(-1.0, -p.y, p.x);
	if (face == 2u) return float3(p.x, 1.0, p.y);
	if (face == 3u) return float3(p.x, -1.0, -p.y);
	if (face == 4u) return float3(p.x, -p.y, 1.0);
	return float3(-p.x, -p.y, -1.0);
}

void main() {
	int3 size = image_size(shade_target);
	int3 id = int3(thread_id);
	if (id.x >= size.x || id.y >= size.y) return;
	float2 uv = SHADE_PIXEL / float2(size.xy);
	float4 color = shade(uv, normalize(shade_cube_dir(uv * 2.0 - 1.0, thread_id.z)));
]],
			config.load_op == "load" and
			"\tif (shade_skipped) return;\n" or
			"\tif (shade_skipped) color = float4(0.0);\n",
			self.format:ends_with("_srgb") and
			[[
	float3 c = clamp(color.rgb, 0.0, 1.0);
	color.rgb = lerp(c * 12.92, 1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
]] or
			"",
			"\tshade_target[id] = color;\n}\n",
		}
	end

	function Texture:Shade(glsl, config)
		config = config or {}
		local push_constants = config.push_constants
		local push_constant_size = push_constants and push_constants.size or 0
		local code = build_shader(self, glsl, config)
		local key = push_constant_size .. "\30" .. code
		local pipeline = pipeline_cache[key]

		if not pipeline then
			local bindless_set = {
				type = "combined_image_sampler",
				binding_index = 0,
				count = bindless_capacities.textures,
				set_index = 1,
			}
			pipeline = render.CreateComputePipeline{
				name = config.name or "shade_" .. debug.getinfo(2, "S").short_src:match("([^/]+)%.lua$"),
				shader_stages = {
					{
						type = "compute",
						code = code,
						descriptor_sets = {
							{type = "storage_image", binding_index = 0, count = 1, set_index = 0},
							bindless_set,
							{
								type = "combined_image_sampler",
								binding_index = 1,
								count = bindless_capacities.cubemaps,
								set_index = 1,
							},
						},
						push_constants = push_constant_size > 0 and {size = push_constant_size, offset = 0} or nil,
					},
				},
			}
			local compiled, err = pcall(pipeline.Wait, pipeline)

			if not compiled then
				pipeline:Remove()
				error(err, 0)
			end

			pipeline_cache[key] = pipeline
		end

		if config.textures then
			for _, tex in ipairs(config.textures) do
				if tex:IsCubemap() then
					pipeline:GetCubeMapTextureIndex(tex)
				else
					pipeline:GetTextureIndex(tex)
				end
			end
		end

		local target_set = get_target_descriptor_set(self)
		local owns_cmd = not config.cmd
		local cmd = config.cmd or render.GetCommandPool():AllocateCommandBuffer()

		if owns_cmd then cmd:Begin() end

		local layers = self:IsCubemap() and 6 or 1
		render.TransitionResourceTo(
			self,
			"general",
			{
				cmd = cmd,
				srcStage = "all_commands",
				srcAccess = "none",
				dstStage = "compute",
				dstAccess = "shader_write",
				oldLayout = config.load_op == "load" and self.image.layout or "undefined",
				level_count = 1,
				layer_count = layers,
			}
		)
		pipeline:Bind(cmd)
		cmd:BindDescriptorSets("compute", pipeline.pipeline_layout, {target_set}, nil, 0)

		if push_constants then
			pipeline:PushConstants(
				cmd,
				"compute",
				0,
				push_constants.get_data and
					push_constants.get_data(pipeline) or
					push_constants.data
			)
		end

		local width = self.image:GetWidth()
		local height = self.image:GetHeight()
		cmd:Dispatch(math.ceil(width / 8), math.ceil(height / 8), layers)

		if self.mip_map_levels > 1 then
			self:GenerateMipmaps("general", {cmd = cmd, dst_stage = "all_commands"})
		else
			render.TransitionResourceFrom(
				self,
				"shader_read_only_optimal",
				{
					cmd = cmd,
					srcStage = "compute",
					srcAccess = "shader_write",
					dstStage = "all_commands",
					dstAccess = "shader_read",
					level_count = 1,
					layer_count = layers,
				}
			)
		end

		if owns_cmd then
			cmd:End()
			render.SubmitAndWait(cmd)
			cmd:Remove()
		end
	end
end

do
	local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
	local TextureDownloaded = objects.CreateTemplate("texture_downloaded")

	function TextureDownloaded:GetWidth()
		return self.width
	end

	function TextureDownloaded:Resolve()
		if not self.deferred then return self end

		render.GetDevice():WaitIdle()
		local pixel_data = assert(self.staging_buffer:Map(), "Cannot download: failed to map staging buffer")
		self.pixels = ffi.new("uint8_t[?]", self.size)
		ffi.copy(self.pixels, pixel_data, self.size)
		self.staging_buffer:Unmap()
		self.deferred = false
		self.staging_buffer = nil
		return self
	end

	function TextureDownloaded:GetHeight()
		return self.height
	end

	function TextureDownloaded:GetSize()
		return Vec2(self.width, self.height)
	end

	function TextureDownloaded:GetPixel(x, y)
		local width = self.width
		local height = self.height
		local bytes_per_pixel = self.bytes_per_pixel

		if x < 0 or x >= width or y < 0 or y >= height then return 0, 0, 0, 0 end

		local offset = (y * width + x) * bytes_per_pixel
		local format = self.format
		local is_bgra = format == "b8g8r8a8_unorm" or format == "b8g8r8a8_srgb"
		local r = self.pixels[offset + (is_bgra and 2 or 0)]
		local g = self.pixels[offset + 1]
		local b = self.pixels[offset + (is_bgra and 0 or 2)]
		local a = self.pixels[offset + 3]
		return r, g, b, a
	end

	do
		local HalfPointer = ffi.typeof("uint16_t*")
		local FloatPointer = ffi.typeof("float*")
		local Uint32Pointer = ffi.typeof("uint32_t*")

		local function ufloat(bits, mantissa_bits)
			local mantissa = bits % 2 ^ mantissa_bits
			local exponent = math.floor(bits / 2 ^ mantissa_bits)

			if exponent == 0 then return mantissa / 2 ^ mantissa_bits * 2 ^ -14 end

			if exponent == 31 then return mantissa == 0 and math.huge or 0 / 0 end

			return 2 ^ (exponent - 15) * (1 + mantissa / 2 ^ mantissa_bits)
		end

		function TextureDownloaded:GetPixelFloat(x, y)
			local index = (y * self.width + x) * 4

			if self.format == "r32g32b32a32_sfloat" then
				local p = ffi.cast(FloatPointer, self.pixels)
				return p[index], p[index + 1], p[index + 2], p[index + 3]
			end

			if self.format == "r32g32_sfloat" then
				local p = ffi.cast(FloatPointer, self.pixels)
				index = (y * self.width + x) * 2
				return p[index], p[index + 1], 0, 1
			end

			if self.format == "r32_sfloat" then
				return ffi.cast(FloatPointer, self.pixels)[y * self.width + x], 0, 0, 1
			end

			if self.format == "r16_sfloat" then
				return math.half2float(ffi.cast(HalfPointer, self.pixels)[y * self.width + x]),
				0,
				0,
				1
			end

			if self.format == "r16g16_sfloat" then
				local p = ffi.cast(HalfPointer, self.pixels)
				index = (y * self.width + x) * 2
				return math.half2float(p[index]), math.half2float(p[index + 1]), 0, 1
			end

			if self.format == "r16g16b16a16_sfloat" then
				local p = ffi.cast(HalfPointer, self.pixels)
				return math.half2float(p[index]),
				math.half2float(p[index + 1]),
				math.half2float(p[index + 2]),
				math.half2float(p[index + 3])
			end

			if self.format == "b10g11r11_ufloat_pack32" then
				local v = tonumber(ffi.cast(Uint32Pointer, self.pixels)[y * self.width + x])
				return ufloat(bit.band(v, 0x7FF), 6),
				ufloat(bit.band(bit.rshift(v, 11), 0x7FF), 6),
				ufloat(bit.rshift(v, 22), 5),
				1
			end

			error("GetPixelFloat: unsupported format " .. tostring(self.format), 2)
		end
	end

	function TextureDownloaded:ForEachPixel(func)
		local width = self.width
		local height = self.height
		local bytes_per_pixel = self.bytes_per_pixel
		local format = self.format
		local is_bgra = format == "b8g8r8a8_unorm" or format == "b8g8r8a8_srgb"
		local r_offset = is_bgra and 2 or 0
		local b_offset = is_bgra and 0 or 2

		for y = 0, height - 1 do
			for x = 0, width - 1 do
				local offset = (y * width + x) * bytes_per_pixel
				local r = self.pixels[offset + r_offset]
				local g = self.pixels[offset + 1]
				local b = self.pixels[offset + b_offset]
				local a = bytes_per_pixel == 4 and self.pixels[offset + 3] or 255
				func(x, y, r, g, b, a)
			end
		end
	end

	function TextureDownloaded:GetMeanDifference(other)
		if self.bytes_per_pixel ~= 4 or self.format ~= other.format then
			error(
				"GetMeanDifference needs two downloads of the same 8 bit rgba/bgra format, got " .. self.format .. " and " .. other.format,
				2
			)
		end

		if self.width ~= other.width or self.height ~= other.height then
			error("GetMeanDifference needs two downloads of the same size", 2)
		end

		local a = self.pixels
		local b = other.pixels
		local sum = 0

		for i = 0, self.width * self.height * 4 - 1, 4 do
			sum = sum + math.abs(a[i] - b[i]) + math.abs(a[i + 1] - b[i + 1]) + math.abs(a[i + 2] - b[i + 2])
		end

		return sum / (self.width * self.height * 3)
	end

	function TextureDownloaded:GetTop5UniqueColors()
		local top = {}
		local color_count = {}

		self:ForEachPixel(function(x, y, r, g, b, a)
			local key = string.format("%03d%03d%03d%03d", r, g, b, a)

			if not color_count[key] then
				color_count[key] = {r = r, g = g, b = b, a = a, count = 0}
			end

			color_count[key].count = color_count[key].count + 1
		end)

		for _, color_info in pairs(color_count) do
			table.insert(top, color_info)
		end

		table.sort(top, function(a, b)
			return a.count > b.count
		end)

		return {top[1], top[2], top[3], top[4], top[5]}
	end

	function TextureDownloaded:GetRawPixelColor(x, y)
		local width = self.width
		local height = self.height
		local bytes_per_pixel = self.bytes_per_pixel
		x = math.clamp(math.floor(x), 0, width - 1)
		y = math.clamp(math.floor(y), 0, height - 1)
		local offset = (y * width + x) * bytes_per_pixel
		local format = self.format
		local is_bgra = format == "b8g8r8a8_unorm" or format == "b8g8r8a8_srgb"
		local r = self.pixels[offset + (is_bgra and 2 or 0)]
		local g = self.pixels[offset + 1]
		local b = self.pixels[offset + (is_bgra and 0 or 2)]
		local a = bytes_per_pixel == 4 and self.pixels[offset + 3] or 255
		return r, g, b, a
	end

	local fs = import("goluwa/filesystem/fs.lua")
	local vfs = import("goluwa/vfs.lua")
	local file_path = import("goluwa/filesystem/path.lua")
	local system = import("goluwa/system.lua")
	local png = import("goluwa/codecs/png.lua")

	function TextureDownloaded:ToRGBA8()
		self:Resolve()
		local w, h = self.width, self.height
		local pixel_buffer = ffi.new("uint8_t[?]", w * h * 4)
		local format = self.format

		if format == "r8g8b8a8_unorm" or format == "r8g8b8a8_srgb" then
			ffi.copy(pixel_buffer, self.pixels, w * h * 4)
		elseif format == "b8g8r8a8_unorm" or format == "b8g8r8a8_srgb" then
			for i = 0, w * h - 1 do
				pixel_buffer[i * 4 + 0] = self.pixels[i * 4 + 2]
				pixel_buffer[i * 4 + 1] = self.pixels[i * 4 + 1]
				pixel_buffer[i * 4 + 2] = self.pixels[i * 4 + 0]
				pixel_buffer[i * 4 + 3] = self.pixels[i * 4 + 3]
			end
		elseif format == "r8_unorm" then
			for i = 0, w * h - 1 do
				local r = self.pixels[i]
				pixel_buffer[i * 4 + 0] = r
				pixel_buffer[i * 4 + 1] = r
				pixel_buffer[i * 4 + 2] = r
				pixel_buffer[i * 4 + 3] = 255
			end
		elseif format == "r32_sfloat" then
			local fpixels = ffi.cast("float*", self.pixels)

			for i = 0, w * h - 1 do
				local val = math.clamp(math.floor(fpixels[i] * 255), 0, 255)
				pixel_buffer[i * 4 + 0] = val
				pixel_buffer[i * 4 + 1] = val
				pixel_buffer[i * 4 + 2] = val
				pixel_buffer[i * 4 + 3] = 255
			end
		elseif format == "r32g32_sfloat" then
			local fpixels = ffi.cast("float*", self.pixels)

			for i = 0, w * h - 1 do
				pixel_buffer[i * 4 + 0] = math.clamp(math.floor(fpixels[i * 2 + 0] * 255), 0, 255)
				pixel_buffer[i * 4 + 1] = math.clamp(math.floor(fpixels[i * 2 + 1] * 255), 0, 255)
				pixel_buffer[i * 4 + 2] = 0
				pixel_buffer[i * 4 + 3] = 255
			end
		elseif format == "r32g32b32a32_sfloat" or format == "r16g16b16a16_sfloat" then
			local half = format == "r16g16b16a16_sfloat"
			local fpixels = ffi.cast(half and "uint16_t*" or "float*", self.pixels)

			for i = 0, w * h - 1 do
				for c = 0, 3 do
					local v = fpixels[i * 4 + c]

					if half then v = math.half2float(v) end

					v = math.clamp(v, 0, 1)

					if c < 3 and not self.gamma_encoded then
						v = v <= 0.0031308 and v * 12.92 or 1.055 * v ^ (1 / 2.4) - 0.055
					end

					pixel_buffer[i * 4 + c] = math.floor(v * 255 + 0.5)
				end
			end
		elseif format == "r16g16b16a16_unorm" then
			local upixels = ffi.cast("uint16_t*", self.pixels)

			for i = 0, w * h * 4 - 1 do
				pixel_buffer[i] = math.clamp(math.floor(upixels[i] / 65535 * 255), 0, 255)
			end
		else
			error(string.format("TextureDownloaded:ToRGBA8: unsupported format '%s'", tostring(format)))
		end

		return pixel_buffer
	end

	function TextureDownloaded:ToPNG(without_alpha)
		local w, h = self.width, self.height
		local pixel_buffer = self:ToRGBA8()

		if without_alpha then
			local rgb = ffi.new("uint8_t[?]", w * h * 3)

			for i = 0, w * h - 1 do
				rgb[i * 3 + 0] = pixel_buffer[i * 4 + 0]
				rgb[i * 3 + 1] = pixel_buffer[i * 4 + 1]
				rgb[i * 3 + 2] = pixel_buffer[i * 4 + 2]
			end

			pixel_buffer = rgb
		end

		return png.Encode(w, h, without_alpha and "rgb" or "rgba", pixel_buffer)
	end

	function TextureDownloaded:Save(path, without_alpha)
		if path and not path:ends_with(".png") then
			error("Can only save as PNG format", 2)
		end

		if not path then
			local w, h = self.width, self.height
			local prefix = vfs.GetStorageDirectory("storage") .. "logs/screenshots/" .. tostring(system.GetTimeNS()):strip_suffix("ULL")
			path = prefix .. "_" .. self.format .. "_" .. w .. "x" .. h .. ".png"
		end

		local data = self:ToPNG(without_alpha)
		assert(fs.create_directory_recursive(file_path.GetFolderFromPath(path)))
		assert(fs.write_file(path, data))
		return path
	end

	function TextureDownloaded:SaveWithoutAlpha(path)
		return self:Save(path, true)
	end

	TextureDownloaded:Register()
	Texture.TextureDownloaded = TextureDownloaded

	function Texture:CanDownload()
		return render.HasVulkanFormatSize(self.format)
	end

	function Texture:Download(config)
		config = config or {}
		local image = assert(self:GetImage(), "Cannot download: texture has no image")
		local mip_level = config.mip_level or 0
		local width = math.max(
			math.floor(assert(image:GetWidth(), "Cannot download: texture has no width") / 2 ^ mip_level),
			1
		)
		local height = math.max(
			math.floor(
				assert(image:GetHeight(), "Cannot download: texture has no height") / 2 ^ mip_level
			),
			1
		)
		local format = self.format
		local bytes_per_pixel = render.GetVulkanFormatSize(format)
		local base_array_layer = math.max(math.floor(config.base_array_layer or 0), 0)

		if width == 0 or height == 0 then
			error(
				string.format("Texture:Download failed: invalid size %sx%s", tostring(width), tostring(height))
			)
		end

		local device = render.GetDevice()
		local staging_buffer = Buffer.New{
			device = device,
			size = width * height * bytes_per_pixel,
			usage = "transfer_dst",
			properties = {"host_visible", "host_coherent", "host_cached"},
			name = build_texture_debug_name(self.debug_name or self.config.path or "texture", "download staging"),
		}
		local use_current_cmd = image.frame_target and render.GetCommandBuffer() ~= nil
		local copy_cmd = use_current_cmd and
			render.GetCommandBuffer() or
			render.GetCommandPool():AllocateCommandBuffer()
		local owns_cmd = not use_current_cmd

		if owns_cmd then copy_cmd:Begin() end

		local old_layout = render.TransitionResourceTo(
			self,
			"transfer_src_optimal",
			{
				cmd = copy_cmd,
				srcStage = "all_commands",
				dstStage = "transfer",
			}
		)
		copy_cmd:CopyImageToBuffer{
			image = image,
			image_layout = "transfer_src_optimal",
			buffer = staging_buffer,
			aspect_mask = (image.format and image.format:match("^d")) and "depth" or "color",
			mip_level = mip_level,
			base_array_layer = base_array_layer,
			layer_count = 1,
			width = width,
			height = height,
			depth = 1,
		}

		if old_layout ~= "transfer_src_optimal" then
			render.TransitionResourceFrom(
				self,
				old_layout,
				{
					cmd = copy_cmd,
					srcStage = "transfer",
					dstStage = "all_commands",
				}
			)
		end

		if owns_cmd then
			copy_cmd:End()
			render.SubmitAndWait(copy_cmd)
			copy_cmd:Remove()
			local pixel_data = assert(staging_buffer:Map(), "Cannot download: failed to map staging buffer")
			local pixels = ffi.new("uint8_t[?]", width * height * bytes_per_pixel)
			ffi.copy(pixels, pixel_data, width * height * bytes_per_pixel)
			staging_buffer:Unmap()
			return TextureDownloaded:CreateObject{
				pixels = pixels,
				width = width,
				height = height,
				format = format,
				gamma_encoded = self.gamma_encoded,
				base_array_layer = base_array_layer,
				bytes_per_pixel = bytes_per_pixel,
				size = width * height * bytes_per_pixel,
			}
		else
			return TextureDownloaded:CreateObject{
				staging_buffer = staging_buffer,
				width = width,
				height = height,
				format = format,
				gamma_encoded = self.gamma_encoded,
				base_array_layer = base_array_layer,
				bytes_per_pixel = bytes_per_pixel,
				size = width * height * bytes_per_pixel,
				deferred = true,
			}
		end
	end

	function Texture:Save(path, without_alpha)
		return self:Download():Save(path, without_alpha)
	end

	function Texture:SaveWithoutAlpha(path)
		return self:Save(path, true)
	end

	function Texture:GetPixel(x, y)
		return self:Download():GetPixel(x, y)
	end

	function Texture:GetRawPixelColor(x, y)
		if not self.image_data_cache then self.image_data_cache = self:Download() end

		return self.image_data_cache:GetRawPixelColor(x, y)
	end

	function Texture:ClearImageDataCache()
		self.image_data_cache = nil
	end

	function Texture:GetChannelStatistics()
		local downloaded = self:Download()
		local r_min, r_max, r_sum = 255, 0, 0
		local g_min, g_max, g_sum = 255, 0, 0
		local b_min, b_max, b_sum = 255, 0, 0
		local a_min, a_max, a_sum = 255, 0, 0

		downloaded:ForEachPixel(function(x, y, r, g, b, a)
			if r < r_min then r_min = r end

			if r > r_max then r_max = r end

			r_sum = r_sum + r

			if g < g_min then g_min = g end

			if g > g_max then g_max = g end

			g_sum = g_sum + g

			if b < b_min then b_min = b end

			if b > b_max then b_max = b end

			b_sum = b_sum + b

			if a < a_min then a_min = a end

			if a > a_max then a_max = a end

			a_sum = a_sum + a
		end)

		local pixel_count = self:GetWidth() * self:GetHeight()
		return {
			{label = "R", min = r_min, max = r_max, avg = r_sum / pixel_count},
			{label = "G", min = g_min, max = g_max, avg = g_sum / pixel_count},
			{label = "B", min = b_min, max = b_max, avg = b_sum / pixel_count},
			{label = "A", min = a_min, max = a_max, avg = a_sum / pixel_count},
		}
	end
end

return Texture:Register()
