local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local media = import("goluwa/render3d/media/media.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local pvars = import("goluwa/cli/pvars.lua")
local quality = import("goluwa/render3d/core/quality.lua")
local clouds = {}
pvars.StartGroup("Environment", "Clouds", {store = false, prefix = "cloud_"})
local detail_min_mip = pvars.Setup2{
	key = "cloud_detail_min_mip",
	default = 0,
	min = 0,
	max = 4,
	integer = true,
	help = "the finest mip level the cloud detail noise is read at, 1 is half the resolution and a little faster, 2 a quarter and about 15% faster in a view of many clouds, at the cost of the fine detail of the nearest clouds",
}
local layer_steps = pvars.Setup2{
	key = "cloud_layer_steps",
	default = 100,
	min = 20,
	max = 400,
	integer = true,
	help = "the fine ray steps through a cloud layer's thickness, the step is that thickness over this many, between 8 and 30 meters. fewer is faster and loses thin wisps, 120 is the old default",
}
pvars.EndGroup()
clouds.MAX_LAYERS = 4
clouds.RADIANCE_SCALE = atmosphere.CLOUD_RADIANCE_SCALE
clouds.SHADOW_SIZE = 512
clouds.SHADOW_EXTENT = 32000
clouds.RAIN_SIZE = 256
clouds.RAIN_EXTENT = 32000
-- the vertical optical depth of a column of cloud where rain starts falling from it and where the full rain rate falls
clouds.RAIN_DEPTH_MIN = 8
clouds.RAIN_DEPTH_FULL = 40
clouds.RAIN_FALL_SPEED = 6.5
clouds.SKY_WIDTH = 512
clouds.SKY_HEIGHT = 256
clouds.BASE_NOISE_SIZE = 128
clouds.VIEW_DIVISOR = 1
clouds.DETAIL_NOISE_SIZE = 128
clouds.WEATHER_SIZE = 512
clouds.SKY_REFRESH_INTERVAL = 2
clouds.SKY_CHANGE_INTERVAL = 0.5
-- the region map (the shape noise's slice, cloud size, coverage and depth over large areas) repeats every SHAPE_PERIOD
-- tiles of the shape noise, so the offsets that move it must wrap at that
clouds.SHAPE_PERIOD = 192
clouds.REGION_SIZE = 512
clouds.enabled = true
clouds.layers = {}
clouds.cover = 0
clouds.sky_version = 0
clouds.layers_changed = false
clouds.light_direction = Vec3(0, 1, 0)
clouds.light_illuminance = Vec3(0, 0, 0)
clouds.shadow_direction = Vec3(0, 1, 0)
clouds.textures = clouds.textures or {}
clouds.LAYER_DEFAULTS = {
	name = false,
	bottom = 1500,
	thickness = 1500,
	coverage = 0.4,
	density = 0.06,
	type = 1,
	erosion = 0.4,
	anvil = 0,
	flat = false,
	weather_scale = 40000,
	shape_scale = 5000,
	detail_scale = 300,
	variation = 0.5,
	base_variation = 0,
	wind_scale = 2.5,
	evolution = 0.6,
	system_scale = 0,
	system_amount = 0,
	map_channel = 0,
	regional_coverage = 0.4,
	regional_size = 0.7,
	regional_depth = 0.5,
	shear = 0.3,
	warp = 0.12,
}

local function create_layer(params)
	local layer = table.copy(clouds.LAYER_DEFAULTS)

	for k, v in pairs(params) do
		if clouds.LAYER_DEFAULTS[k] == nil then
			error("unknown cloud layer field " .. tostring(k), 3)
		end

		layer[k] = v
	end

	layer.weather_offset = Vec2(0, 0)
	layer.shape_offset = Vec3(0, 0, 0)
	layer.detail_offset = Vec3(0, 0, 0)
	return layer
end

local function sort_layers(a, b)
	return a.bottom < b.bottom
end

function clouds.SetLayers(list)
	if #list > clouds.MAX_LAYERS then
		error("at most " .. clouds.MAX_LAYERS .. " cloud layers", 2)
	end

	local previous = {}

	for _, layer in ipairs(clouds.layers) do
		if layer.name then previous[layer.name] = layer end
	end

	local layers = {}

	for i, params in ipairs(list) do
		local layer = create_layer(params)
		local old = layer.name and previous[layer.name]

		if old then
			layer.weather_offset = old.weather_offset
			layer.shape_offset = old.shape_offset
			layer.detail_offset = old.detail_offset
			previous[layer.name] = nil
		else
			layer.weather_offset = Vec2(i * 7919, i * 3571)
			layer.shape_offset = Vec3(i * 4271, i * 1523, i * 2963)
			layer.detail_offset = Vec3(i * 613, i * 331, i * 877)
		end

		layers[i] = layer
	end

	table.sort(layers, sort_layers)
	clouds.layers = layers
	clouds.cover = clouds.EstimateCover()
	clouds.layers_changed = true
end

function clouds.GetLayers()
	return clouds.layers
end

-- a coverage map: an rgba texture over the square of size from min_x, min_z in world xz; a layer with map_channel 1..4
-- takes its large scale coverage from that channel inside it (fading to its own coverage at the edges), and its weather
-- map's variation still adds the smaller shapes. nil clears it
function clouds.SetCoverageMap(texture, min_x, min_z, size)
	clouds.coverage_map = texture and {texture = texture, min_x = min_x, min_z = min_z, size = size} or nil
	clouds.layers_changed = true
end

function clouds.GetCoverageMap()
	return clouds.coverage_map
end

function clouds.GetCover()
	return clouds.cover
end

local MEAN_SHAPE_DENSITY = 0.35

local function get_optical_depth(layer)
	if layer.flat then return layer.density end

	return layer.density * layer.thickness * MEAN_SHAPE_DENSITY
end

-- the density of a layer thickness meters deep whose vertical optical depth is optical_depth
function clouds.GetDensity(optical_depth, thickness)
	return optical_depth / (thickness * MEAN_SHAPE_DENSITY)
end

function clouds.EstimateCover()
	local clear = 1

	for _, layer in ipairs(clouds.layers) do
		clear = clear * (1 - layer.coverage * (1 - math.exp(-get_optical_depth(layer))))
	end

	return 1 - clear
end

function clouds.GetMeanTransmittance(dir)
	local mu = math.max(dir.y, 0.05)
	local t = 1

	for _, layer in ipairs(clouds.layers) do
		t = t * (1 - layer.coverage * (1 - math.exp(-get_optical_depth(layer) / mu)))
	end

	return t
end

-- the depth of the unresolved cloud medium as a share of -ln(1 - coverage), see CLOUD_UNRESOLVED_DEPTH in the glsl
clouds.UNRESOLVED_DEPTH = 0.084

-- the mean transmittance of the layers along dir as far clouds are drawn, the same model as the unresolved medium in the glsl
function clouds.GetUnresolvedTransmittance(dir)
	local mu = math.max(dir.y, 0.05)
	local t = 1

	for _, layer in ipairs(clouds.layers) do
		local coverage = math.min(layer.coverage, 0.99)

		if layer.flat then
			t = t * (1 - coverage * (1 - math.exp(-layer.density))) ^ (1 / mu)
		else
			t = t * (1 - coverage) ^ (clouds.UNRESOLVED_DEPTH / mu)
		end
	end

	return t
end

function clouds.IsRaining(layer)
	return get_optical_depth(layer) >= clouds.RAIN_DEPTH_MIN
end

-- the share of the ground it rains on, for the rain outside the rain map
function clouds.GetRainCover()
	local dry = 1

	for _, layer in ipairs(clouds.layers) do
		if clouds.IsRaining(layer) then dry = dry * (1 - layer.coverage) end
	end

	return 1 - dry
end

function clouds.GetMaxTransmittance(dir)
	local mu = math.max(dir.y, 0.05)
	local t = 1

	for _, layer in ipairs(clouds.layers) do
		if layer.coverage >= 1 then
			t = t * math.exp(-get_optical_depth(layer) / mu)
		end
	end

	return t
end

function clouds.SetEnabled(enabled)
	clouds.enabled = enabled
	clouds.sky_version = clouds.sky_version + 1
end

function clouds.IsEnabled()
	return clouds.enabled
end

function clouds.IsActive()
	return clouds.enabled and atmosphere.IsEnabled() and #clouds.layers > 0
end

function clouds.SetLight(direction, illuminance)
	clouds.light_direction = direction
	clouds.light_illuminance = illuminance
end

function clouds.SetShadowDirection(direction)
	clouds.shadow_direction = direction
end

function clouds.GetSkyVersion()
	return clouds.sky_version
end

do
	local sky_time = 0
	local time = 0

	local function wrap(v, size)
		return v - math.floor(v / size) * size
	end

	function clouds.Update(dt)
		time = time + dt
		clouds.time = time
		local wind = atmosphere.GetWind()
		local moving = false
		sky_time = sky_time + dt

		for _, layer in ipairs(clouds.layers) do
			local vx = -wind.x * layer.wind_scale * dt
			local vz = -wind.z * layer.wind_scale * dt
			local rise = -layer.evolution * dt
			layer.weather_offset.x = wrap(layer.weather_offset.x + vx, layer.weather_scale)
			layer.weather_offset.y = wrap(layer.weather_offset.y + vz, layer.weather_scale)
			layer.shape_offset.x = wrap(layer.shape_offset.x + vx * 0.9, layer.shape_scale * clouds.SHAPE_PERIOD)
			layer.shape_offset.y = wrap(layer.shape_offset.y + rise, layer.shape_scale)
			layer.shape_offset.z = wrap(layer.shape_offset.z + vz * 0.9, layer.shape_scale * clouds.SHAPE_PERIOD)
			layer.detail_offset.x = wrap(layer.detail_offset.x + vx, layer.detail_scale)
			layer.detail_offset.y = wrap(layer.detail_offset.y + rise * 3, layer.detail_scale)
			layer.detail_offset.z = wrap(layer.detail_offset.z + vz, layer.detail_scale)
			moving = moving or vx ~= 0 or vz ~= 0 or rise ~= 0
		end

		if
			clouds.layers_changed and
			sky_time > clouds.SKY_CHANGE_INTERVAL or
			moving and
			sky_time > clouds.SKY_REFRESH_INTERVAL
		then
			sky_time = 0
			clouds.layers_changed = false
			clouds.sky_version = clouds.sky_version + 1
		end

		atmosphere.SetCloudSky(clouds.GetSkyTexture(), clouds.GetMeanTransmittance(clouds.shadow_direction))
		local rain = clouds.GetRainTexture()

		if rain then
			local frame = clouds.GetRainFrame()
			atmosphere.SetRainMap(
				rain,
				frame.min_x,
				frame.min_z,
				clouds.RAIN_EXTENT,
				clouds.GetRainCover(),
				frame.top
			)
		else
			atmosphere.SetRainMap(nil)
		end
	end
end

local function create_volume(size, name)
	local tex = Texture.New{
		width = size,
		height = size,
		format = "r8g8b8a8_unorm",
		mip_map_levels = math.floor(math.log(size, 2)) + 1,
		image = {
			image_type = "3d",
			depth = size,
			usage = {"storage", "sampled", "transfer_src", "transfer_dst"},
		},
		view = {view_type = "3d"},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			mipmap_mode = "linear",
			wrap_s = "repeat",
			wrap_t = "repeat",
			wrap_r = "repeat",
		},
	}
	tex:SetDebugName("clouds " .. name)
	local image = tex:GetImage()
	local level0 = image:CreateView{
		view_type = "3d",
		format = tex.format,
		base_mip_level = 0,
		level_count = 1,
	}
	local storage = {
		GetImage = function()
			return image
		end,
		GetView = function()
			return level0
		end,
	}
	return tex, render.CreateSampler(tex:GetSamplerConfig()), storage
end

local function create_target(width, height, format, name, wrap_s, wrap_t)
	local tex = Texture.New{
		width = width,
		height = height,
		format = format,
		image = {usage = {"storage", "sampled"}},
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = wrap_s or "clamp_to_edge",
			wrap_t = wrap_t or "clamp_to_edge",
		},
	}
	tex:SetDebugName("clouds " .. name)
	return tex
end

function clouds.EnsureResources()
	local t = clouds.textures

	if t.base_noise then return t end

	t.base_noise, t.base_noise_sampler, t.base_noise_storage = create_volume(clouds.BASE_NOISE_SIZE, "base noise")
	t.detail_noise, t.detail_noise_sampler, t.detail_noise_storage = create_volume(clouds.DETAIL_NOISE_SIZE, "detail noise")
	t.weather = create_target(
		clouds.WEATHER_SIZE,
		clouds.WEATHER_SIZE,
		"r8g8b8a8_unorm",
		"weather",
		"repeat",
		"repeat"
	)
	t.region = create_target(
		clouds.REGION_SIZE,
		clouds.REGION_SIZE,
		"r8g8b8a8_unorm",
		"region",
		"repeat",
		"repeat"
	)
	t.shadow = create_target(clouds.SHADOW_SIZE, clouds.SHADOW_SIZE, "r16g16b16a16_sfloat", "shadow")
	t.rain = create_target(clouds.RAIN_SIZE, clouds.RAIN_SIZE, "r16g16b16a16_sfloat", "rain")
	t.sky = create_target(
		clouds.SKY_WIDTH,
		clouds.SKY_HEIGHT,
		"r16g16b16a16_sfloat",
		"sky",
		"repeat",
		"clamp_to_edge"
	)
	t.noise_ready = false
	t.noise_mipped = false
	t.shadow_ready = false
	t.rain_ready = false
	t.sky_ready = false
	return t
end

function clouds.GenerateNoiseMips(cmd)
	local t = clouds.textures

	if not t.noise_ready or t.noise_mipped then return end

	t.base_noise:GenerateMipmaps(
		"shader_read_only_optimal",
		{cmd = cmd, src_stage = "compute", dst_stage = "compute"}
	)
	t.detail_noise:GenerateMipmaps(
		"shader_read_only_optimal",
		{cmd = cmd, src_stage = "compute", dst_stage = "compute"}
	)
	t.noise_mipped = true
end

function clouds.EnsureViewResources(size)
	local t = clouds.textures
	local width = math.ceil(size.x / clouds.VIEW_DIVISOR)
	local height = math.ceil(size.y / clouds.VIEW_DIVISOR)

	if t.view_width == width and t.view_height == height then return t end

	for _, key in ipairs{"trace", "trace_depth", "view1", "view2", "view_depth1", "view_depth2"} do
		if t[key] then t[key]:Remove() end
	end

	local trace_width = math.ceil(width / 2)
	local trace_height = math.ceil(height / 2)
	t.trace = create_target(trace_width, trace_height, "r16g16b16a16_sfloat", "trace")
	t.trace_depth = create_target(trace_width, trace_height, "r32g32_sfloat", "trace depth")

	for i = 1, 2 do
		t["view" .. i] = create_target(width, height, "r16g16b16a16_sfloat", "view " .. i)
		t["view_depth" .. i] = create_target(width, height, "r32g32_sfloat", "view depth " .. i)
	end

	t.view_width = width
	t.view_height = height
	t.trace_width = trace_width
	t.trace_height = trace_height
	t.view_current = 1
	t.view_valid = false
	return t
end

function clouds.GetViewTextures()
	local t = clouds.textures

	if not t.view_valid or not clouds.IsActive() then return nil end

	return t["view" .. t.view_current], t["view_depth" .. t.view_current]
end

function clouds.GetShadowTexture()
	local t = clouds.textures

	if not t.shadow_ready or not clouds.IsActive() then return nil end

	return t.shadow
end

function clouds.IsRainActive()
	return clouds.IsActive() and atmosphere.precipitation_extinction > 0
end

function clouds.GetRainTexture()
	local t = clouds.textures

	if not t.rain_ready or not clouds.IsRainActive() then return nil end

	return t.rain
end

function clouds.GetSkyTexture()
	local t = clouds.textures

	if not t.sky_ready or not clouds.IsActive() then return nil end

	return t.sky
end

do
	local shadow_frame = {
		right = Vec3(1, 0, 0),
		up = Vec3(0, 0, 1),
		dir = Vec3(0, 1, 0),
		center = Vec3(0, 0, 0),
		distance = 0,
	}

	function clouds.UpdateShadowFrame(camera_position)
		local dir = clouds.shadow_direction:GetNormalized()
		local ref = math.abs(dir.y) < 0.99 and Vec3(0, 1, 0) or Vec3(1, 0, 0)
		local right = dir:GetCross(ref):GetNormalized()
		local up = right:GetCross(dir):GetNormalized()
		local texel = clouds.SHADOW_EXTENT / clouds.SHADOW_SIZE
		local top = 0

		for _, layer in ipairs(clouds.layers) do
			top = math.max(top, layer.bottom + layer.thickness + layer.base_variation)
		end

		-- a camera above the clouds looks at the ground below it, which the sun's ray through the camera misses by its height times the sun's slant
		local center = Vec3(camera_position.x, math.min(camera_position.y, top), camera_position.z)
		local x = math.floor(center:GetDot(right) / texel + 0.5) * texel
		local y = math.floor(center:GetDot(up) / texel + 0.5) * texel
		local z = center:GetDot(dir)
		shadow_frame.right = right
		shadow_frame.up = up
		shadow_frame.dir = dir
		shadow_frame.center = right * x + up * y + dir * z
		shadow_frame.distance = (top + 500 - math.min(camera_position.y, 0)) / math.max(dir.y, 0.03)
		return shadow_frame
	end

	function clouds.GetShadowFrame()
		return shadow_frame
	end
end

do
	local rain_frame = {
		min_x = 0,
		min_z = 0,
		ground = 0,
		top = 0,
		dir = Vec3(0, 1, 0),
		length = 0,
	}

	-- the columns rain falls through, followed up from the ground to the clouds: a drop falls with the wind while the
	-- cloud it left moves on at its layer's wind_scale, so the column leans toward where the cloud went
	function clouds.UpdateRainFrame(camera_position)
		local texel = clouds.RAIN_EXTENT / clouds.RAIN_SIZE
		local top = 0
		local rain_top = 0
		local wind_scale

		for _, layer in ipairs(clouds.layers) do
			top = math.max(top, layer.bottom + layer.thickness + layer.base_variation)

			if clouds.IsRaining(layer) then
				rain_top = math.max(rain_top, layer.bottom + layer.base_variation)
				wind_scale = wind_scale or layer.wind_scale
			end
		end

		local lean = atmosphere.GetWind() * ((wind_scale or 1) - 1) / clouds.RAIN_FALL_SPEED
		rain_frame.dir = Vec3(lean.x, 1, lean.z):GetNormalized()
		rain_frame.min_x = math.floor(camera_position.x / texel + 0.5) * texel - clouds.RAIN_EXTENT / 2
		rain_frame.min_z = math.floor(camera_position.z / texel + 0.5) * texel - clouds.RAIN_EXTENT / 2
		rain_frame.ground = math.min(camera_position.y, 0) - 100
		rain_frame.top = rain_top
		rain_frame.length = (top + 500 - rain_frame.ground) / rain_frame.dir.y
		return rain_frame
	end

	function clouds.GetRainFrame()
		return rain_frame
	end
end

function clouds.GetShadowBlockLayout()
	return {
		{"cloud_shadow_axes", "vec4", 3},
		{"cloud_shadow_tex", "int"},
		{"cloud_shadow_fallback", "float"},
	}
end

function clouds.WriteShadowBlock(self, block)
	local tex = clouds.GetShadowTexture()

	if not tex then
		block.cloud_shadow_tex = -1
		block.cloud_shadow_fallback = 1
		return
	end

	local frame = clouds.GetShadowFrame()
	local scale = 1 / clouds.SHADOW_EXTENT
	local right = frame.right * scale
	local up = frame.up * scale
	local axes = block.cloud_shadow_axes
	axes[0][0] = right.x
	axes[0][1] = right.y
	axes[0][2] = right.z
	axes[0][3] = 0.5 - frame.center:GetDot(right)
	axes[1][0] = up.x
	axes[1][1] = up.y
	axes[1][2] = up.z
	axes[1][3] = 0.5 - frame.center:GetDot(up)
	axes[2][0] = -frame.dir.x * 0.001
	axes[2][1] = -frame.dir.y * 0.001
	axes[2][2] = -frame.dir.z * 0.001
	axes[2][3] = (frame.distance + frame.center:GetDot(frame.dir)) * 0.001
	block.cloud_shadow_tex = self:GetTextureIndex(tex)
	block.cloud_shadow_fallback = clouds.GetUnresolvedTransmittance(frame.dir)
end

function clouds.GetShadowGLSL(prefix)
	return [[
		#ifndef CLOUD_SHADOW_GLSL
		#define CLOUD_SHADOW_GLSL
		float get_cloud_shadow(float3 world_pos) {
			if (]] .. prefix .. [[.cloud_shadow_tex < 0) return ]] .. prefix .. [[.cloud_shadow_fallback;

			float3 s = float3(
				dot(]] .. prefix .. [[.cloud_shadow_axes[0].xyz, world_pos) + ]] .. prefix .. [[.cloud_shadow_axes[0].w,
				dot(]] .. prefix .. [[.cloud_shadow_axes[1].xyz, world_pos) + ]] .. prefix .. [[.cloud_shadow_axes[1].w,
				dot(]] .. prefix .. [[.cloud_shadow_axes[2].xyz, world_pos) + ]] .. prefix .. [[.cloud_shadow_axes[2].w
			);
			float2 edge = abs(s.xy - 0.5) * 2.0;
			float outside = smoothstep(0.85, 1.0, max(edge.x, edge.y));
			float4 bsm = TEXTURE(]] .. prefix .. [[.cloud_shadow_tex).SampleLevel(s.xy, 0.0);
			float od = min(max(s.z - bsm.x, 0.0) * 1000.0 * bsm.y, bsm.z);
			return lerp(exp(-od), ]] .. prefix .. [[.cloud_shadow_fallback, outside);
		}
		#endif
	]]
end

function clouds.GetBlockLayout()
	return {
		{"cloud_layer_count", "int"},
		{"cloud_weather_tex", "int"},
		{"cloud_region_tex", "int"},
		{"cloud_frame", "int"},
		{"cloud_detail_min_mip", "int"},
		{"cloud_layer_steps", "int"},
		{"cloud_mean_transmittance", "float"},
		{"cloud_layer_shape", "vec4", clouds.MAX_LAYERS},
		{"cloud_layer_style", "vec4", clouds.MAX_LAYERS},
		{"cloud_layer_scale", "vec4", clouds.MAX_LAYERS},
		{"cloud_layer_offset", "vec4", clouds.MAX_LAYERS},
		{"cloud_layer_offset2", "vec4", clouds.MAX_LAYERS},
		{"cloud_layer_vary", "vec4", clouds.MAX_LAYERS},
		{"cloud_layer_region", "vec4", clouds.MAX_LAYERS},
		{"cloud_layer_motion", "vec4", clouds.MAX_LAYERS},
		{"cloud_coverage_map_tex", "int"},
		{"cloud_coverage_map_rect", "vec4"},
		{"cloud_light_direction", "vec4"},
		{"cloud_light_illuminance", "vec4"},
	}
end

function clouds.WriteBlock(self, block)
	local layers = clouds.layers
	block.cloud_layer_count = #layers
	block.cloud_weather_tex = self:GetTextureIndex(clouds.EnsureResources().weather)
	block.cloud_region_tex = self:GetTextureIndex(clouds.textures.region)
	block.cloud_frame = clouds.frame or 0
	block.cloud_detail_min_mip = detail_min_mip:Get()
	block.cloud_layer_steps = math.max(math.floor(layer_steps:Get() * quality.Get().cloud_step_scale), 1)
	block.cloud_mean_transmittance = clouds.GetMeanTransmittance(clouds.light_direction)

	local wind = atmosphere.GetWind()
	local wind_speed = math.sqrt(wind.x * wind.x + wind.z * wind.z)
	local lean = wind_speed > 0 and math.min(atmosphere.GetWindStrength(), 1) / wind_speed or 0

	for i, layer in ipairs(layers) do
		local k = i - 1
		local shape = block.cloud_layer_shape[k]
		shape[0] = layer.bottom
		shape[1] = layer.thickness
		shape[2] = layer.coverage
		shape[3] = layer.density
		local style = block.cloud_layer_style[k]
		style[0] = layer.type
		style[1] = layer.erosion
		style[2] = layer.anvil
		style[3] = layer.flat and 1 or 0
		local scale = block.cloud_layer_scale[k]
		scale[0] = layer.weather_scale
		scale[1] = layer.shape_scale
		scale[2] = layer.detail_scale
		scale[3] = layer.variation
		local offset = block.cloud_layer_offset[k]
		offset[0] = layer.weather_offset.x
		offset[1] = layer.weather_offset.y
		offset[2] = layer.shape_offset.x
		offset[3] = layer.shape_offset.z
		local offset2 = block.cloud_layer_offset2[k]
		offset2[0] = layer.shape_offset.y
		offset2[1] = layer.detail_offset.x
		offset2[2] = layer.detail_offset.y
		offset2[3] = layer.detail_offset.z
		local vary = block.cloud_layer_vary[k]
		vary[0] = layer.map_channel - 1
		vary[1] = layer.flat and 0 or layer.base_variation
		vary[2] = layer.system_scale
		vary[3] = layer.system_amount
		local region = block.cloud_layer_region[k]
		region[0] = layer.regional_coverage
		region[1] = layer.flat and 0 or layer.regional_size
		region[2] = layer.flat and 0 or layer.regional_depth
		local motion = block.cloud_layer_motion[k]
		local shear = layer.flat and 0 or layer.shear * lean
		motion[0] = wind.x * shear
		motion[1] = wind.z * shear
		motion[2] = layer.flat and 0 or layer.warp
	end

	local map = clouds.coverage_map
	block.cloud_coverage_map_tex = map and self:GetTextureIndex(map.texture) or -1

	if map then
		local rect = block.cloud_coverage_map_rect
		rect[0] = map.min_x
		rect[1] = map.min_z
		rect[2] = 1 / map.size
		rect[3] = 0
	end

	local dir = clouds.light_direction
	block.cloud_light_direction[0] = dir.x
	block.cloud_light_direction[1] = dir.y
	block.cloud_light_direction[2] = dir.z
	block.cloud_light_direction[3] = 0
	local illuminance = clouds.light_illuminance
	block.cloud_light_illuminance[0] = illuminance.x
	block.cloud_light_illuminance[1] = illuminance.y
	block.cloud_light_illuminance[2] = illuminance.z
	block.cloud_light_illuminance[3] = 0
end

clouds.NOISE_GLSL = glsl_common.GetHashGLSL() .. glsl_common.GetRemapGLSL() .. [[

	float3 cloud_random3(int3 c, int3 period, uint seed) {
		uint3 w = uint3((c + period * 64) % period);
		return float3(pcg3d(w + uint3(seed, seed * 7u, seed * 13u)) & 0xffffu) / 65535.0;
	}

	float cloud_gradient(int3 c, float3 f, int3 o, int3 period, uint seed) {
		return dot(cloud_random3(c + o, period, seed) * 2.0 - 1.0, f - float3(o));
	}

	float cloud_perlin(float3 p, int3 period, uint seed) {
		int3 c = int3(floor(p));
		float3 f = p - float3(c);
		float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
		return lerp(
			lerp(
				lerp(cloud_gradient(c, f, int3(0, 0, 0), period, seed), cloud_gradient(c, f, int3(1, 0, 0), period, seed), u.x),
				lerp(cloud_gradient(c, f, int3(0, 1, 0), period, seed), cloud_gradient(c, f, int3(1, 1, 0), period, seed), u.x),
				u.y
			),
			lerp(
				lerp(cloud_gradient(c, f, int3(0, 0, 1), period, seed), cloud_gradient(c, f, int3(1, 0, 1), period, seed), u.x),
				lerp(cloud_gradient(c, f, int3(0, 1, 1), period, seed), cloud_gradient(c, f, int3(1, 1, 1), period, seed), u.x),
				u.y
			),
			u.z
		);
	}

	float cloud_worley(float3 p, int3 period, uint seed) {
		int3 c = int3(floor(p));
		float3 f = p - float3(c);
		float d = 1e9;

		for (int z = -1; z <= 1; z++) {
			for (int y = -1; y <= 1; y++) {
				for (int x = -1; x <= 1; x++) {
					int3 o = int3(x, y, z);
					float3 r = float3(o) + cloud_random3(c + o, period, seed) - f;
					d = min(d, dot(r, r));
				}
			}
		}

		return 1.0 - clamp(sqrt(d), 0.0, 1.0);
	}

	float cloud_perlin_fbm(float3 p, int3 freq, int octaves, uint seed) {
		float sum = 0.0;
		float amplitude = 1.0;
		float total = 0.0;

		for (int i = 0; i < octaves; i++) {
			sum += cloud_perlin(p * float3(freq), freq, seed + uint(i)) * amplitude;
			total += amplitude;
			amplitude *= 0.5;
			freq *= 2;
		}

		return sum / total;
	}

	// gradient noise over p 0..1 with this many cells per side, repeating over it, about -1..1
	float cloud_region_noise(float2 p, float cells, uint seed) {
		float2 q = p * cells;
		float2 c = floor(q);
		float2 f = q - c;
		float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
		float4 n;

		for (int k = 0; k < 4; k++) {
			float2 o = float2(k & 1, k >> 1);
			uint h = pcg3d(uint3(uint2(floored_mod(c + o, cells)), seed)).x;
			n[k] = dot(float2(h & 0xffffu, h >> 16u) / 32767.5 - 1.0, f - o);
		}

		return lerp(lerp(n.x, n.y, u.x), lerp(n.z, n.w, u.x), u.y);
	}

	float cloud_worley_fbm(float3 p, int3 freq, uint seed) {
		return cloud_worley(p * float3(freq), freq, seed) * 0.625 +
			cloud_worley(p * float3(freq * 2), freq * 2, seed + 1u) * 0.25 +
			cloud_worley(p * float3(freq * 4), freq * 4, seed + 2u) * 0.125;
	}

]]

function clouds.GetGLSL(block)
	return medium_common.GetGLSL() .. glsl_common.GetRemapGLSL() .. [[
		#define CLOUD_BLOCK ]] .. block .. [[

		static const float CLOUD_PLANET_RADIUS = 6371000.0;
		static const float CLOUD_EYE_HEIGHT = ]] .. string.format("%.4f", atmosphere.SEA_LEVEL_HEIGHT / atmosphere.METERS_TO_UNITS) .. [[;
		static const int CLOUD_MAX_LAYERS = ]] .. clouds.MAX_LAYERS .. [[;
		static const int CLOUD_MAX_SEGMENTS = ]] .. (
			clouds.MAX_LAYERS * 2
		) .. [[;
		static const float CLOUD_COARSE_STEPS = 4.0;
		static const int CLOUD_EMPTY_STEPS = 6;
		static const float CLOUD_PROBE_MARGIN = 0.08;
		static const float CLOUD_GROUND_PROBE_SCALE = 0.35;
		static const float CLOUD_LIT_TRANSMITTANCE = 0.003;
		static const float CLOUD_HIDDEN_TRANSMITTANCE = 1e-4;
		static const float CLOUD_SHAPE_PERIOD = ]] .. clouds.SHAPE_PERIOD .. [[.0;
		static const float CLOUD_FORWARD_G = ]] .. media.presets.cloud.PhaseG .. [[;
		static const float CLOUD_BACK_G = ]] .. media.presets.cloud.PhaseBackG .. [[;
		static const float CLOUD_BACK_SHARE = ]] .. media.presets.cloud.PhaseBackShare .. [[;
		static const float CLOUD_AMBIENT_SCALE = 0.85;
		static const float CLOUD_SUN_SCALE = 2.2;
		static const float CLOUD_DIFFUSION = 0.15 / (4.0 * PI);
		static const float CLOUD_SKY_PROBE_NEAR = 125.0;
		static const float CLOUD_SKY_PROBE_FAR = 600.0;
		static const int CLOUD_LIGHT_REUSE = 3;
		static const float CLOUD_FINE_DETAIL = 2.7;
		static const float CLOUD_MID_DETAIL = 1.6;
		static const float CLOUD_COARSE_WEIGHT = 1.0;
		static const float CLOUD_FINE_WARP_AMOUNT = 0.8;
		static const float CLOUD_FINE_WARP_FREQUENCY = 1.3;
		static const float CLOUD_FINE_DETAIL_AMOUNT = 1.0;
		static const float CLOUD_DETAIL_WARP_AMOUNT = 0.5;
		static const float CLOUD_DETAIL_WARP_FREQUENCY = 0.7;
		static const float CLOUD_DETAIL_WARP_LOD = 2.0;
		static const float CLOUD_SHAPE_WARP_FREQUENCY = 0.5;
		static const float CLOUD_SHAPE_WARP_SPEED = 2.0;
		static const float CLOUD_BODY_SCALE = 2.2;
		static const float CLOUD_BODY_DEPTH = 0.9;
		static const float CLOUD_BODY_SHELL = 0.8;
		static const float CLOUD_BODY_LUMP_LOW = 0.35;
		static const float CLOUD_BODY_LUMP_HIGH = 0.6;
		static const float CLOUD_TOP_CELL_LOD = 3.0;
		static const float CLOUD_UNRESOLVED_DEPTH = ]] .. clouds.UNRESOLVED_DEPTH .. [[;

		struct cloud_ray_t {
			float3 origin;
			float3 dir;
			float h0;
			float b;
		};

		cloud_ray_t cloud_ray(float3 origin, float3 dir) {
			cloud_ray_t r;
			r.origin = origin;
			r.dir = dir;
			float3 q = float3(origin.x, origin.y + CLOUD_EYE_HEIGHT, origin.z);
			r.h0 = (dot(q, q) + 2.0 * CLOUD_PLANET_RADIUS * q.y) / (length(float3(q.x, q.y + CLOUD_PLANET_RADIUS, q.z)) + CLOUD_PLANET_RADIUS);
			r.b = dot(q, dir) + CLOUD_PLANET_RADIUS * dir.y;
			return r;
		}

		float cloud_altitude(cloud_ray_t r, float t) {
			float k = t * (2.0 * r.b + t);
			float rh = CLOUD_PLANET_RADIUS + r.h0;
			return (r.h0 * (2.0 * CLOUD_PLANET_RADIUS + r.h0) + k) / (sqrt(max(rh * rh + k, 0.0)) + CLOUD_PLANET_RADIUS);
		}

		float2 cloud_sphere(cloud_ray_t r, float a) {
			float c = (r.h0 - a) * (2.0 * CLOUD_PLANET_RADIUS + r.h0 + a);
			float disc = r.b * r.b - c;

			if (disc < 0.0) return float2(1e30, -1e30);

			float s = sqrt(disc);
			float q = r.b >= 0.0 ? -r.b - s : -r.b + s;

			if (abs(q) < 1e-6) return float2(0.0);

			float t0 = q;
			float t1 = c / q;
			return float2(min(t0, t1), max(t0, t1));
		}

		int cloud_shell(cloud_ray_t r, float a0, float a1, float t_max, out float4 seg) {
			seg = float4(0.0);
			float2 outer = cloud_sphere(r, a1);
			float s0 = max(outer.x, 0.0);
			float e0 = min(outer.y, t_max);

			if (e0 <= s0) return 0;

			float2 inner = cloud_sphere(r, a0);

			if (inner.x > inner.y) {
				seg.xy = float2(s0, e0);
				return 1;
			}

			int n = 0;
			float2 a = float2(s0, min(e0, inner.x));
			float2 b = float2(max(s0, inner.y), e0);

			if (a.y > a.x) {
				seg.xy = a;
				n = 1;
			}

			if (b.y > b.x) {
				if (n == 0) seg.xy = b; else seg.zw = b;
				n++;
			}

			return n;
		}

		float3 cloud_up(float3 p) {
			return normalize(float3(p.x, p.y + CLOUD_EYE_HEIGHT + CLOUD_PLANET_RADIUS, p.z));
		}

		float cloud_height_profile(float hf, float type) {
			float bottom = smoothstep(0.0, lerp(0.08, 0.15, type), hf);
			float top = 1.0 - smoothstep(lerp(0.7, 0.25, type), 1.0, hf);
			return bottom * top;
		}

		// the region map at a point of the shape noise (xz in its tiles): r the slice of the shape noise to read, g the share of small clouds, b a coverage offset about -1..1, a how much shallower the clouds are
		float4 cloud_region(float2 xz) {
			return TEXTURE(CLOUD_BLOCK.cloud_region_tex).SampleLevel(xz / CLOUD_SHAPE_PERIOD, 0.0) * float4(4.0, 1.0, 4.0, 1.0) - float4(2.0, 0.0, 2.0, 0.0);
		}

		// a layer's coverage: its weather map and the region map, plus with system_scale the same map read twice at incommensurate rotated scales, so cloud systems far larger than the map do not repeat; inside the coverage map its channel replaces both large scale terms
		float cloud_coverage(int i, float2 xz, float4 weather, float4 region) {
			float4 shape = CLOUD_BLOCK.cloud_layer_shape[i];
			float4 scale = CLOUD_BLOCK.cloud_layer_scale[i];
			float4 vary = CLOUD_BLOCK.cloud_layer_vary[i];
			float coverage = shape.z + region.b * CLOUD_BLOCK.cloud_layer_region[i].x;

			if (vary.z > 0.0) {
				float2 a = float2(xz.x * 0.8 - xz.y * 0.6, xz.x * 0.6 + xz.y * 0.8) / vary.z + float2(0.37, 0.71);
				float2 b = float2(xz.x * 0.28 + xz.y * 0.96, xz.y * 0.28 - xz.x * 0.96) / (vary.z * 0.37) + float2(0.13, 0.52);
				float system = TEXTURE(CLOUD_BLOCK.cloud_weather_tex).SampleLevel(a, 0.0).r * 0.6 + TEXTURE(CLOUD_BLOCK.cloud_weather_tex).SampleLevel(b, 0.0).r * 0.4;
				coverage += (system - 0.5) * vary.w;
			}

			int channel = int(vary.x);

			if (channel >= 0 && CLOUD_BLOCK.cloud_coverage_map_tex >= 0) {
				float4 rect = CLOUD_BLOCK.cloud_coverage_map_rect;
				float2 uv = (xz - rect.xy) * rect.z;
				float2 edge = abs(uv - 0.5) * 2.0;
				float inside = 1.0 - smoothstep(0.9, 1.0, max(edge.x, edge.y));
				coverage = lerp(coverage, TEXTURE(CLOUD_BLOCK.cloud_coverage_map_tex).SampleLevel(uv, 0.0)[channel], inside);
			}

			return saturate(coverage + (weather.r - 0.5) * scale.w);
		}

		// a resolved cloud is about a hundred times denser than the unresolved average, so blending the two densities keeps the resolved speckle until the weight is 1; a march picks one of them for its whole ray instead, with the weight as the chance, so the frames average their transmittances
		static float cloud_unresolved_pick = 0.5;
		static float cloud_probe_margin = 0.0;

		// 1 where a footprint is past the noise mips that hold the cloud shapes (for this march's pick), else 0
		float cloud_unresolved(int i, float footprint) {
			return step(cloud_unresolved_pick, smoothstep(2.5, 3.5, log2(max(footprint * ]] .. clouds.BASE_NOISE_SIZE .. [[.0 / CLOUD_BLOCK.cloud_layer_scale[i].y, 1.0))));
		}

		float cloud_density_shaded(int i, float3 p, float alt, bool detail, float footprint, out float shade) {
			shade = 0.0;
			float4 shape = CLOUD_BLOCK.cloud_layer_shape[i];
			float4 vary = CLOUD_BLOCK.cloud_layer_vary[i];

			if (alt <= shape.x - vary.y || alt >= shape.x + shape.y + vary.y) return 0.0;

			float4 style = CLOUD_BLOCK.cloud_layer_style[i];
			float4 scale = CLOUD_BLOCK.cloud_layer_scale[i];
			float4 offset = CLOUD_BLOCK.cloud_layer_offset[i];
			float4 offset2 = CLOUD_BLOCK.cloud_layer_offset2[i];
			float4 weather = TEXTURE(CLOUD_BLOCK.cloud_weather_tex).SampleLevel((p.xz + offset.xy) / scale.x, 0.0);
			float hf = (alt - shape.x - (weather.a * 2.0 - 1.0) * vary.y) / shape.y;

			if (hf <= 0.0 || hf >= 1.0) return 0.0;

			float4 motion = CLOUD_BLOCK.cloud_layer_motion[i];
			float2 shape_xz = (p.xz + offset.zw - motion.xy * (alt - shape.x)) / scale.y;
			float4 region = cloud_region(shape_xz);
			float4 regional = CLOUD_BLOCK.cloud_layer_region[i];
			float coverage = cloud_coverage(i, p.xz, weather, region);
			coverage = lerp(coverage, saturate(coverage * 1.4 + 0.25), style.z * smoothstep(0.65, 0.9, hf)) + cloud_probe_margin;

			if (coverage <= 0.0) return 0.0;

			// coarse mips average the noise toward its middle, which the coverage threshold then removes, so far clouds would thin out and vanish; past the mips that hold the shapes a pixel sees a fraction of cloudy columns, so the density becomes a homogeneous one spread evenly over the layer (a thin band would be hit or missed by the march steps), scaled from -ln(1 - coverage) by CLOUD_UNRESOLVED_DEPTH so its mean brightness matches the resolved field's
			float far = cloud_unresolved(i, footprint);
			float unresolved = CLOUD_UNRESOLVED_DEPTH * -log(1.0 - min(coverage, 0.99)) / shape.y;

			if (far >= 1.0) {
				shade = hf;
				return unresolved;
			}

			float far_density = far * unresolved;
			float3 uvw = float3(shape_xz.x, (alt + offset2.x) / scale.y + region.r, shape_xz.y);
			float lod = log2(max(footprint * ]] .. clouds.BASE_NOISE_SIZE .. [[.0 / scale.y, 1.0));

			if (motion.z > 0.0) {
				float3 warp_uvw = float3(shape_xz.x, alt / scale.y, shape_xz.y) * CLOUD_SHAPE_WARP_FREQUENCY + float3(0.0, offset2.x / scale.y * CLOUD_SHAPE_WARP_SPEED, 0.0);
				uvw += (cloud_base_noise.SampleLevel(warp_uvw, max(lod, CLOUD_DETAIL_WARP_LOD) + 1.0).rgb - 0.5) * motion.z;
			}
			float heaps = style.x * (1.0 - style.z);
			float top = 1.0 - regional.z * region.a;

			if (heaps > 0.0) {
				float cell = saturate((cloud_base_noise.SampleLevel(float3(uvw.x, offset2.x / scale.y + region.r, uvw.z), max(lod, CLOUD_TOP_CELL_LOD)).g - 0.3) / 0.4);
				top *= lerp(1.0, lerp(0.3, 1.0, lerp(weather.g, cell, 0.6)), heaps);
			}

			float h = hf / top;

			if (h >= 1.0) return far_density;

			shade = h;

			float profile = cloud_height_profile(h, style.x);
			profile = max(profile, style.z * smoothstep(0.6, 0.8, hf) * (1.0 - smoothstep(0.92, 1.0, hf)));
			float4 n = cloud_base_noise.SampleLevel(uvw, lod);

			float base = saturate(remap(lerp(n.r, n.a, region.g * regional.y), (1.0 - n.b) * 0.3, 1.0, 0.0, 1.0));
			float d = pow(saturate(remap(base * profile, 1.0 - coverage, 1.0, 0.0, 1.0)), 0.7);
			d *= lerp(1.0, lerp(0.6, 1.0, smoothstep(0.0, 0.5, hf)), style.x);
			d = lerp(d, profile * (0.55 + 0.45 * base), smoothstep(0.9, 1.0, coverage));

			if (d <= 0.0) return far_density;

			float inside = d;

			if (detail) {
				float3 duvw = (float3(p.x, alt, p.z) + offset2.yzw) / scale.z;
				float3 swirl = cloud_base_noise.SampleLevel(float3(uvw.x, uvw.y * 0.5, uvw.z) * CLOUD_DETAIL_WARP_FREQUENCY + 0.31, CLOUD_DETAIL_WARP_LOD).rgb - 0.5;
				duvw += swirl * CLOUD_DETAIL_WARP_AMOUNT;
				float detail_lod = log2(max(footprint * ]] .. clouds.DETAIL_NOISE_SIZE .. [[.0 / scale.z, 1.0));
				float3 dn = cloud_detail_noise.SampleLevel(duvw, max(detail_lod, float(CLOUD_BLOCK.cloud_detail_min_mip))).rgb;
				float dfbm = dot(dn, float3(0.625, 0.25, 0.125));
				float fine_lod = detail_lod + log2(CLOUD_FINE_DETAIL);
				float fine_fade = 1.0 - smoothstep(1.5, 3.5, fine_lod);

				if (fine_fade > 0.0) {
					float3 region = cloud_base_noise.SampleLevel(float3(uvw.z, uvw.y * 0.5, uvw.x) * CLOUD_FINE_WARP_FREQUENCY + 0.67, CLOUD_DETAIL_WARP_LOD).rgb - 0.5;
					float3 turned_uvw = float3(duvw.x * 0.6 - duvw.z * 0.8, duvw.y, duvw.x * 0.8 + duvw.z * 0.6);
					float3 fine_uvw = (turned_uvw + region * CLOUD_FINE_WARP_AMOUNT) * CLOUD_FINE_DETAIL + 0.37;
					float3 mid_uvw = (float3(duvw.z * 0.8 + duvw.y * 0.6, duvw.x, duvw.y * 0.8 - duvw.z * 0.6) + region.gbr * CLOUD_FINE_WARP_AMOUNT) * CLOUD_MID_DETAIL + 0.71;
					float mid_lod = max(detail_lod + log2(CLOUD_MID_DETAIL), 0.0);
					float fine = dot(cloud_detail_noise.SampleLevel(fine_uvw, max(fine_lod, float(CLOUD_BLOCK.cloud_detail_min_mip))).rgb, float3(0.625, 0.25, 0.125));
					float mid = dot(cloud_detail_noise.SampleLevel(mid_uvw, max(mid_lod, float(CLOUD_BLOCK.cloud_detail_min_mip))).rgb, float3(0.625, 0.25, 0.125));
					float3 weights = lerp(float3(0.15), float3(1.0), smoothstep(0.3, 0.7, float3(region.r, region.g, region.b) + 0.5));
					weights.x *= CLOUD_COARSE_WEIGHT;
					weights /= weights.x + weights.y + weights.z;
					float multi = dfbm * weights.x + mid * weights.y + fine * weights.z;
					dfbm = lerp(dfbm, lerp(dfbm, multi, CLOUD_FINE_DETAIL_AMOUNT), fine_fade);
				}

				float erode = lerp(dfbm, 1.0 - dfbm, saturate(hf * 5.0));
				d = saturate(remap(d, erode * style.y * (1.0 - smoothstep(2.0, 4.0, detail_lod) * (1.0 - fine_fade)), 1.0, 0.0, 1.0));
			}

			float body_lod = log2(max(footprint * ]] .. clouds.DETAIL_NOISE_SIZE .. [[.0 / (scale.z * CLOUD_BODY_SCALE), 1.0));

			if (detail && body_lod < 5.0 && inside < 1.0) {
				float3 body_uvw = (float3(p.x, alt, p.z) + offset2.yzw) / (scale.z * CLOUD_BODY_SCALE);
				body_uvw = float3(body_uvw.x * 0.8 + body_uvw.z * 0.6, body_uvw.y, body_uvw.z * 0.8 - body_uvw.x * 0.6) + 0.53;
				float billow = dot(cloud_detail_noise.SampleLevel(body_uvw, max(body_lod, float(CLOUD_BLOCK.cloud_detail_min_mip))).rgb, float3(0.7, 0.3, 0.0));
				float dent = 1.0 - smoothstep(CLOUD_BODY_LUMP_LOW, CLOUD_BODY_LUMP_HIGH, billow);
				d *= 1.0 - CLOUD_BODY_DEPTH * dent * (1.0 - smoothstep(CLOUD_BODY_SHELL, 1.0, inside)) * (1.0 - smoothstep(2.0, 5.0, body_lod));
			}

			return lerp(d * shape.w, unresolved, far);
		}

		float cloud_density(int i, float3 p, float alt, bool detail, float footprint) {
			float shade;
			return cloud_density_shaded(i, p, alt, detail, footprint, shade);
		}

		float cloud_flat_optical_depth(int i, float3 p) {
			float4 shape = CLOUD_BLOCK.cloud_layer_shape[i];
			float4 scale = CLOUD_BLOCK.cloud_layer_scale[i];
			float4 offset = CLOUD_BLOCK.cloud_layer_offset[i];
			float4 offset2 = CLOUD_BLOCK.cloud_layer_offset2[i];
			float4 weather = TEXTURE(CLOUD_BLOCK.cloud_weather_tex).SampleLevel((p.xz + offset.xy) / scale.x, 0.0);
			float2 shape_uv = (p.xz + offset.zw) / scale.y;
			float4 region = cloud_region(shape_uv);
			float coverage = cloud_coverage(i, p.xz, weather, region);
			float streaks = saturate((weather.b - 0.1) / 0.6);
			float field = streaks * lerp(0.55, 1.0, cloud_base_noise.SampleLevel(float3(shape_uv.x, offset2.x / scale.y + region.r, shape_uv.y), 1.0).b);
			field = saturate(remap(field, 1.0 - coverage, 1.0, 0.0, 1.0));
			field = lerp(field, 0.6 + 0.4 * field, smoothstep(0.9, 1.0, coverage));
			// unresolved from far away: the optical depth with the mean transmittance of the cloudy fraction, as for the volumetric layers
			float footprint = distance(p, CLOUD_BLOCK.camera_position.xyz) * 2.0 / (abs(CLOUD_BLOCK.projection[1][1]) * CLOUD_BLOCK.render_size.y);
			float lod = log2(max(footprint * ]] .. clouds.BASE_NOISE_SIZE .. [[.0 / scale.y, 1.0));
			float cloudy = saturate(1.0 - (1.0 - coverage) / max(streaks, 1e-3));
			float unresolved = -log(1.0 - cloudy * (1.0 - exp(-shape.w)));
			return lerp(field * shape.w, unresolved, smoothstep(2.5, 3.5, lod));
		}

		float cloud_light_optical_depth(int i, float3 p, float alt, float3 L, float L_up, int steps, float jitter, float footprint) {
			float4 shape = CLOUD_BLOCK.cloud_layer_shape[i];
			float step_size = shape.y * 0.025;
			float t = 0.0;
			float od = 0.0;

			for (int k = 0; k < steps; k++) {
				float ds = step_size * (k < 2 ? 1.0 : pow(1.7, float(k - 1))) * (0.8 + 0.4 * jitter);
				float s = t + ds * 0.5;
				float a = alt + L_up * s;

				if (a > shape.x + shape.y + CLOUD_BLOCK.cloud_layer_vary[i].y) break;

				od += cloud_density(i, p + L * s, a, k < 2, max(ds, footprint)) * ds;
				t += ds;
			}

			return od;
		}

		float cloud_upper_transmittance(int i, float3 p, float alt, float3 L, float L_up) {
			const float COLUMN_FOOTPRINT = 400.0;
			float top = CLOUD_BLOCK.cloud_layer_shape[i].x + CLOUD_BLOCK.cloud_layer_shape[i].y + CLOUD_BLOCK.cloud_layer_vary[i].y;
			float od = 0.0;

			for (int j = 0; j < CLOUD_BLOCK.cloud_layer_count; j++) {
				float4 shape = CLOUD_BLOCK.cloud_layer_shape[j];

				if (j == i || shape.x - CLOUD_BLOCK.cloud_layer_vary[j].y < top) continue;

				float mid = shape.x + shape.y * 0.5;
				float s = (mid - alt) / L_up;
				float3 q = p + L * s;

				if (CLOUD_BLOCK.cloud_layer_style[j].w > 0.5) {
					od += cloud_flat_optical_depth(j, q) / L_up;
				} else {
					od += cloud_density(j, q, mid, false, COLUMN_FOOTPRINT) * shape.y * 0.6 / L_up;
				}
			}

			return exp(-od);
		}

		float4 cloud_march(float3 origin, float3 dir, float t_max, float jitter, float quality, out float depth) {
			cloud_unresolved_pick = frac(jitter * 13.71 + 0.21);
			cloud_ray_t r = cloud_ray(origin, dir);
			float2 ground = cloud_sphere(r, 0.0);

			if (ground.x > 0.0 && ground.x <= ground.y) t_max = min(t_max, ground.x);
			int count = 0;
			float2 segs[CLOUD_MAX_SEGMENTS];
			int seg_layer[CLOUD_MAX_SEGMENTS];

			for (int i = 0; i < CLOUD_BLOCK.cloud_layer_count; i++) {
				float4 shape = CLOUD_BLOCK.cloud_layer_shape[i];
				float4 seg;
				float vary = CLOUD_BLOCK.cloud_layer_vary[i].y;
				int n = cloud_shell(r, shape.x - vary, shape.x + shape.y + vary, t_max, seg);

				for (int k = 0; k < n; k++) {
					float2 s = k == 0 ? seg.xy : seg.zw;
					int j = count;

					while (j > 0 && segs[j - 1].x > s.x) {
						segs[j] = segs[j - 1];
						seg_layer[j] = seg_layer[j - 1];
						j--;
					}

					segs[j] = s;
					seg_layer[j] = i;
					count++;
				}
			}

			depth = count > 0 ? segs[count - 1].y : t_max;

			if (count == 0) return float4(0.0, 0.0, 0.0, 1.0);

			float3 L = normalize(CLOUD_BLOCK.cloud_light_direction.xyz);
			float mu = dot(dir, L);
			float3 first_point = origin + dir * segs[0].x;
			float3 light = CLOUD_BLOCK.cloud_light_illuminance.rgb * sample_transmittance_lut(get_atmosphere_camera_origin(first_point), L);
			float3 sky_origin = get_atmosphere_camera_origin(first_point);
			float3 sky_irradiance = get_sky_irradiance_clear(sky_origin);
			float3 ambient_top = sky_irradiance / PI;
			float light_up = max(dot(normalize(sky_origin), L), 0.0);
			float3 ambient_bottom = 0.15 / PI * (light * light_up * CLOUD_BLOCK.cloud_mean_transmittance + sky_irradiance);
			float3 radiance = float3(0.0);
			float transmittance = 1.0;
			float depth_sum = 0.0;
			float depth_weight = 0.0;
			int light_steps = quality >= 1.0 ? 6 : 4;
			float pixel_angle = 2.0 / (abs(CLOUD_BLOCK.projection[1][1]) * CLOUD_BLOCK.render_size.y);

			for (int s = 0; s < count && transmittance > CLOUD_HIDDEN_TRANSMITTANCE; s++) {
				int i = seg_layer[s];
				float4 shape = CLOUD_BLOCK.cloud_layer_shape[i];
				float t0 = segs[s].x;
				float t1 = segs[s].y;
				float length_ = t1 - t0;

				if (CLOUD_BLOCK.cloud_layer_style[i].w > 0.5) {
					float t = 0.5 * (t0 + t1);
					float3 p = origin + dir * t;
					float3 up = cloud_up(p);
					float slant = clamp(length_ / shape.y, 1.0, 40.0);
					float od = cloud_flat_optical_depth(i, p) * slant;

					if (od > 1e-4) {
						float L_up = dot(up, L);
						float T = exp(-od);
						float phase = lerp(phase_henyey_greenstein(mu, 0.75), phase_henyey_greenstein(mu, -0.1), 0.3);
						float upper = L_up > 0.01 ? cloud_upper_transmittance(i, p, shape.x + shape.y * 0.5, L, L_up) : 0.0;
						float3 S = light * phase * upper * smoothstep(-0.05, 0.05, L_up) + ambient_top;
						radiance += transmittance * (1.0 - T) * S;
						depth_sum += t * transmittance * (1.0 - T);
						depth_weight += transmittance * (1.0 - T);
						transmittance *= T;
					}

					continue;
				}

				float fine_size = clamp(shape.y / float(CLOUD_BLOCK.cloud_layer_steps), 8.0, 30.0) / quality;
				float t = t0 + jitter * fine_size * CLOUD_COARSE_STEPS;
				int empty = CLOUD_EMPTY_STEPS;
				int budget = int(256.0 * quality);
				int light_reuse = 0;
				float light_od = 0.0;
				float ground_probe_od = 0.0;

				for (int k = 0; k < budget && t < t1; k++) {
					// from far above a layer is crossed in a few km, so steps that grow with distance would test it at one height and skip it where that height is empty; the footprint stays the uncapped step
					float footprint_dt = max(fine_size, t * 0.002 / quality);
					float dt = min(footprint_dt, length_ * 0.125);

					if (empty >= CLOUD_EMPTY_STEPS) {
						dt = min(dt * CLOUD_COARSE_STEPS, min(length_ * 0.25, t1 - t));
						float tc = t + dt * 0.5;

						cloud_probe_margin = CLOUD_PROBE_MARGIN;
						float probe = cloud_density(i, origin + dir * tc, cloud_altitude(r, tc), false, footprint_dt * CLOUD_COARSE_STEPS);
						cloud_probe_margin = 0.0;

						if (probe <= 0.0) {
							t += dt;
							continue;
						}

						empty = 0;
						light_reuse = 0;
						dt /= CLOUD_COARSE_STEPS;
					}

					dt = min(dt, t1 - t);
					float ts = t + dt * 0.5;
					t += dt;
					float3 p = origin + dir * ts;
					float alt = cloud_altitude(r, ts);
					float shade;
					float view_footprint = quality >= 1.0 ? min(footprint_dt, max(ts * pixel_angle, 0.5)) : footprint_dt;
					float density = cloud_density_shaded(i, p, alt, true, view_footprint, shade);

					if (density <= 0.0) {
						empty++;
						continue;
					}

					empty = 0;

					if (transmittance < CLOUD_LIT_TRANSMITTANCE) {
						transmittance *= exp(-density * dt);

						if (transmittance < CLOUD_HIDDEN_TRANSMITTANCE) break;

						continue;
					}

					float3 up = cloud_up(p);
					float L_up = dot(up, L);
					if (light_reuse <= 0) {
						light_od = cloud_light_optical_depth(i, p, alt, L, max(L_up, 0.02), light_steps, frac(jitter * 7.31 + 0.37), view_footprint);
						float3 sun_side = normalize(L - up * L_up + float3(1e-4, 0.0, 0.0));
						ground_probe_od = cloud_density(i, p - up * CLOUD_SKY_PROBE_NEAR, alt - CLOUD_SKY_PROBE_NEAR, false, max(CLOUD_SKY_PROBE_NEAR, view_footprint)) * (CLOUD_SKY_PROBE_NEAR * 2.0)
							+ cloud_density(i, p + (sun_side - up * 0.5) * CLOUD_SKY_PROBE_FAR, alt - CLOUD_SKY_PROBE_FAR * 0.5, false, max(CLOUD_SKY_PROBE_FAR, view_footprint)) * (CLOUD_SKY_PROBE_FAR * 1.17);
						light_reuse = CLOUD_LIGHT_REUSE;
					}

					light_reuse--;
					float upper = L_up > 0.01 ? cloud_upper_transmittance(i, p, alt, L, L_up) : 1.0;
					float hf = saturate((alt - shape.x) / shape.y);
					float depth_powder = pow(density / shape.w, lerp(0.5, 1.6, shade)) * 0.95 + 0.05;
					float height_powder = pow(smoothstep(0.02, 0.2, shade), 0.8) * 0.85 + 0.15;
					// unresolved clouds are a thin average medium, but they are lit as the cloud tops they stand for, not as a thin wisp's edge
					float unresolved = cloud_unresolved(i, view_footprint);
					float powder = lerp(lerp(1.0, depth_powder * height_powder, saturate(mu * -0.5 + 0.6)), 1.0, unresolved);
					float base_shadow = lerp(lerp(0.55, 1.0, smoothstep(-0.1, 0.45, shade)), 1.0, unresolved);
					float diffusion = CLOUD_DIFFUSION * exp(-light_od * 0.03) * lerp(0.35, 1.0, smoothstep(0.0, 0.45, shade));
					float3 sun = light * CLOUD_SUN_SCALE * ((medium_multiple_scattering(float3(light_od), mu, CLOUD_FORWARD_G, CLOUD_BACK_G, CLOUD_BACK_SHARE, 1.0).x + diffusion) * upper * powder * base_shadow * smoothstep(-0.1, 0.02, L_up));
					float column = shape.w * shape.y * ]] .. string.format("%.3f", MEAN_SHAPE_DENSITY * 0.05) .. [[;
					float sky_od = cloud_density(i, p + up * CLOUD_SKY_PROBE_NEAR, alt + CLOUD_SKY_PROBE_NEAR, false, max(CLOUD_SKY_PROBE_NEAR, view_footprint)) * (CLOUD_SKY_PROBE_NEAR * 2.0)
						+ cloud_density(i, p + up * CLOUD_SKY_PROBE_FAR, alt + CLOUD_SKY_PROBE_FAR, false, max(CLOUD_SKY_PROBE_FAR, view_footprint)) * (CLOUD_SKY_PROBE_FAR * 1.17)
						+ density * 25.0;
					float sky_visibility = 0.3 + 0.7 / (sky_od * 0.35 + 1.0);
					float ground_od = ground_probe_od + density * 25.0;
					float ground_visibility = max(exp(-column * hf), 1.0 / (ground_od * CLOUD_GROUND_PROBE_SCALE + 1.0));
					float3 ambient = (ambient_top * exp(-column * (1.0 - hf)) * sky_visibility + ambient_bottom * ground_visibility) * CLOUD_AMBIENT_SCALE;
					float3 S = density * (sun + ambient);
					float T = exp(-density * dt);
					radiance += transmittance * (S - S * T) / density;
					depth_sum += ts * transmittance * (1.0 - T);
					depth_weight += transmittance * (1.0 - T);
					transmittance *= T;
				}
			}

			if (depth_weight > 1e-3) depth = depth_sum / depth_weight;

			transmittance *= smoothstep(CLOUD_HIDDEN_TRANSMITTANCE, CLOUD_HIDDEN_TRANSMITTANCE * 10.0, transmittance);

			return float4(radiance, transmittance);
		}

		float cloud_march_optical_depth(float3 origin, float3 dir, float t_max, float jitter, out float front, out float back) {
			cloud_ray_t r = cloud_ray(origin, dir);
			float od = 0.0;
			front = 1e30;
			back = 0.0;

			for (int i = 0; i < CLOUD_BLOCK.cloud_layer_count; i++) {
				float4 shape = CLOUD_BLOCK.cloud_layer_shape[i];
				float4 seg;
				float vary = CLOUD_BLOCK.cloud_layer_vary[i].y;
				int n = cloud_shell(r, shape.x - vary, shape.x + shape.y + vary, t_max, seg);

				for (int k = 0; k < n; k++) {
					float2 s = k == 0 ? seg.xy : seg.zw;

					if (CLOUD_BLOCK.cloud_layer_style[i].w > 0.5) {
						float t = 0.5 * (s.x + s.y);
						float layer_od = cloud_flat_optical_depth(i, origin + dir * t) * clamp((s.y - s.x) / shape.y, 1.0, 40.0);

						if (layer_od > 1e-4) {
							od += layer_od;
							front = min(front, s.x);
							back = max(back, s.y);
						}

						continue;
					}

					int steps = int(clamp(ceil((s.y - s.x) / (shape.y / 24.0)), 4.0, 48.0));
					float dt = (s.y - s.x) / float(steps);

					for (int j = 0; j < steps; j++) {
						float t = s.x + (float(j) + jitter) * dt;
						float density = cloud_density(i, origin + dir * t, cloud_altitude(r, t), false, dt);

						if (density > 0.0) {
							od += density * dt;
							front = min(front, t - dt * 0.5);
							back = max(back, t + dt * 0.5);
						}
					}
				}
			}

			return od;
		}
	]]
end

if HOTRELOAD then
	for _, tex in pairs(clouds.textures) do
		if type(tex) == "table" and tex.Remove then tex:Remove() end
	end

	clouds.textures = {}
end

return clouds
