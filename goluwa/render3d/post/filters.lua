-- Look filters (VHS, CRT, ...) drawn over the finished picture, after tonemapping. A filter is one table given to
-- filters.Register, the built in ones are the files in post/filters/:
--   Name     unique, its settings are the pvars r_filter_<Name> and r_filter_<Name>_<key>
--   Label    shown in the UI
--   Stage    where in the life of the footage it happens (filters.stages), which is the order active filters run in
--   Params   {key, default, help, min, max} for numbers, {key, default, help} for booleans
--   Presets  {preset name = {key = value}}, the keys a preset leaves out are their defaults. "default" is always there
--   Passes   {Name, Size, History, Shader}. Shader defines float3 filter_pixel(float2 uv). The first pass reads the
--            picture, each following one the pass before it (read_previous), the last one is the filter's output.
--            Size() returns the width and height of a pass that is not the window's size, History keeps the pass's own
--            output of the last frame for read_history. Reads = {{Name, Pass, LastFrame}} gives the pass the output
--            of any other pass of the filter as load_<Name>(pixel) and <Name>_size(), with LastFrame that pass's
--            output of the last frame (it needs History), filter_data.<Name>_valid == 0 while there is none.
--   Camera   function returning exposure (stops above the engine's) and saturation, for a filter that films the scene:
--            while it is active the final pass develops the HDR picture like such a camera instead of tonemapping it
--   Block    {name, type} uniforms of the filter in filter_data, filled by Write(block) in every pass
-- Colors are in signal space: what a video signal carries, sRGB encoded with 1 as SDR (or HDR paper) white.
-- The shader has:
--   read_input(uv)     the picture as this filter got it
--   read_previous(uv)  the output of the pass before this one
--   read_history(uv)   this pass's output of the last frame, only with filter_data.has_history != 0
--   load_previous(pixel), load_history(pixel)  the same as single texels
--   params.<key>       the settings, booleans are ints
--   filter_data.time, .frame_time, .input_size (of the picture), .output_size (of this pass)
--   filter_hash(float3), filter_noise(float2), pillarbox_mask(uv), rgb_to_yiq, yiq_to_rgb
local pvars = import("goluwa/cli/pvars.lua")
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local hdr_output = import("goluwa/render/hdr_output.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local filters = {}
filters.stages = {"camera", "tape", "encode", "display"}
local registered = {}
local sorted = {}
local pipeline_configs = {}
local stage_index = {}

for i, name in ipairs(filters.stages) do
	stage_index[name] = i
end

local function get_render3d()
	return import("goluwa/render3d/render3d.lua")
end

local function enabled_key(filter)
	return "r_filter_" .. filter.Name
end

local function param_key(filter, key)
	return "r_filter_" .. filter.Name .. "_" .. key
end

local function pipeline_name(filter, pass)
	return "filter_" .. filter.Name .. "_" .. pass.Name
end

function filters.GetAll()
	return sorted
end

function filters.Get(name)
	return registered[name]
end

function filters.IsEnabled(name)
	return pvars.Get(enabled_key(registered[name]))
end

function filters.SetEnabled(name, enabled)
	pvars.Set(enabled_key(registered[name]), enabled)
end

function filters.GetEnabledKey(name)
	return enabled_key(registered[name])
end

function filters.GetParamKey(name, key)
	return param_key(registered[name], key)
end

function filters.GetPresetNames(name)
	local names = {}

	for preset in pairs(registered[name].Presets) do
		names[#names + 1] = preset
	end

	table.sort(names, function(a, b)
		if a == "default" or b == "default" then return a == "default" end

		return a < b
	end)

	return names
end

local function preset_value(filter, preset, param)
	local value = filter.Presets[preset][param.key]

	if value == nil then return param.default end

	return value
end

function filters.ApplyPreset(name, preset)
	local filter = registered[name]
	assert(filter.Presets[preset], "filter " .. name .. " has no preset " .. tostring(preset))

	for _, param in ipairs(filter.Params) do
		pvars.Set(param_key(filter, param.key), preset_value(filter, preset, param))
	end
end

-- the preset the settings are at, or nil after a setting was changed by hand
function filters.GetPreset(name)
	local filter = registered[name]

	for _, preset in ipairs(filters.GetPresetNames(name)) do
		local matches = true

		for _, param in ipairs(filter.Params) do
			if pvars.Get(param_key(filter, param.key)) ~= preset_value(filter, preset, param) then
				matches = false

				break
			end
		end

		if matches then return preset end
	end
end

local function get_active()
	local active = {}

	if not get_render3d().IsPassEnabled("filters") then return active end

	for _, filter in ipairs(sorted) do
		if filters.IsEnabled(filter.Name) then active[#active + 1] = filter end
	end

	return active
end

local function get_pass_texture(filter, pass, previous_frame)
	local pipeline = get_render3d().pipelines[pipeline_name(filter, pass)]

	if not pipeline or not pipeline.framebuffers then return nil end

	local index

	if pass.History then
		index = (system.GetFrameNumber() + (previous_frame and 1 or 0)) % 2 + 1
	end

	return pipeline:GetFramebuffer(index):GetAttachment("color")
end

local function find_pass(filter, name)
	for _, pass in ipairs(filter.Passes) do
		if pass.Name == name then return pass end
	end

	error("filter " .. filter.Name .. " has no pass " .. tostring(name), 2)
end

-- the pass's output of the last frame, if it drew one at the size it has now
local function get_last_frame_texture(filter, pass)
	local pipeline = get_render3d().pipelines[pipeline_name(filter, pass)]

	if not pipeline or not pipeline.framebuffers then return nil end

	local framebuffer = pipeline.framebuffers[1]
	local frame = system.GetFrameNumber()
	local last = pipeline.filter_history_frame

	-- a pass that already drew this frame remembers the one it drew before
	if last == frame then last = pipeline.filter_previous_frame end

	if
		last ~= frame - 1 or
		pipeline.filter_history_width ~= framebuffer.width or
		pipeline.filter_history_height ~= framebuffer.height
	then
		return nil
	end

	return get_pass_texture(filter, pass, true)
end

local function get_picture_texture()
	return get_render3d().pipelines.blit_compute:GetFramebuffer():GetAttachment("color")
end

-- the picture a filter reads: the output of the active filter before it
local function get_input_texture(filter)
	local input = get_picture_texture()

	for _, other in ipairs(get_active()) do
		if other == filter then break end

		input = get_pass_texture(other, other.Passes[#other.Passes])
	end

	return input
end

-- what the first active filter with a camera of its own asks of the final pass, nil when none is active
function filters.GetCamera()
	for _, filter in ipairs(get_active()) do
		if filter.Camera then return filter.Camera() end
	end
end

-- the filtered picture, in the encoding of blit_compute's, or nil while no filter is active
function filters.GetOutputTexture()
	local active = get_active()
	local filter = active[#active]

	if not filter then return nil end

	local pass = filter.Passes[#filter.Passes]
	local pipeline = get_render3d().pipelines[pipeline_name(filter, pass)]

	if not pipeline or pipeline.filter_frame ~= system.GetFrameNumber() then
		return nil
	end

	return get_pass_texture(filter, pass)
end

-- how blit_compute wrote the picture: whether it is sRGB encoded and what 1 in signal space is in linear terms of it
local function get_picture_encoding()
	local color_space = render.target:GetColorSpace()

	if color_space == "extended_srgb_linear_ext" or color_space == "hdr10_st2084_ext" then
		return true, pvars.Get("r_hdr_paper_white") / hdr_output.GetWhiteNits()
	end

	return render.target:RequiresManualGamma(), 1
end

local SHADER_HEADER = compute_helpers.GetColorHelpersGLSL() .. [[
	float3 picture_to_signal(float3 color) {
		if (filter_data.picture_encoded != 0) color = SRGBToLinear(color);

		return LinearToSRGB(clamp(color / filter_data.picture_white, 0.0, 1.0));
	}

	float3 signal_to_picture(float3 signal) {
		float3 color = SRGBToLinear(clamp(signal, 0.0, 1.0)) * filter_data.picture_white;

		return filter_data.picture_encoded != 0 ? LinearToSRGB(color) : color;
	}

	float2 filter_clamp_uv(float2 uv, int tex) {
		float2 half_texel = 0.5 / float2(texture_size(TEXTURE(tex), 0));

		return clamp(uv, half_texel, 1.0 - half_texel);
	}

	float3 read_input(float2 uv) {
		int tex = filter_data.input_tex;

		return picture_to_signal(TEXTURE(tex).SampleLevel(filter_clamp_uv(uv, tex), 0.0).rgb);
	}

	float3 read_previous(float2 uv) {
		int tex = filter_data.previous_tex;

		return TEXTURE(tex).SampleLevel(filter_clamp_uv(uv, tex), 0.0).rgb;
	}

	float3 read_history(float2 uv) {
		int tex = filter_data.history_tex;

		return TEXTURE(tex).SampleLevel(filter_clamp_uv(uv, tex), 0.0).rgb;
	}

	float4 filter_load(int tex, int2 pixel) {
		int2 size = texture_size(TEXTURE(tex), 0);

		return fetch_texel(TEXTURE(tex), clamp(pixel, int2(0), size - 1), 0);
	}

	float3 load_previous(int2 pixel) {
		return filter_load(filter_data.previous_tex, pixel).rgb;
	}

	float3 load_history(int2 pixel) {
		return filter_load(filter_data.history_tex, pixel).rgb;
	}

	float filter_hash(float3 p) {
		p = frac(p * float3(0.1031, 0.1030, 0.0973));
		p += dot(p, p.yxz + 33.33);

		return frac((p.x + p.y) * p.z);
	}

	float filter_noise(float2 p) {
		float2 i = floor(p);
		float2 f = frac(p);
		f = f * f * (3.0 - 2.0 * f);

		return lerp(
			lerp(filter_hash(float3(i, 1.0)), filter_hash(float3(i + float2(1.0, 0.0), 1.0)), f.x),
			lerp(filter_hash(float3(i + float2(0.0, 1.0), 1.0)), filter_hash(float3(i + float2(1.0, 1.0), 1.0)), f.x),
			f.y
		);
	}

	// 1 inside the centred 4:3 frame of the picture, 0 in the bars beside it
	float pillarbox_mask(float2 uv) {
		float aspect = filter_data.input_size.x / filter_data.input_size.y;

		return abs(uv.x - 0.5) * aspect <= 0.5 * 4.0 / 3.0 ? 1.0 : 0.0;
	}

	float3 rgb_to_yiq(float3 c) {
		return float3(
			dot(c, float3(0.299, 0.587, 0.114)),
			dot(c, float3(0.5959, -0.2746, -0.3213)),
			dot(c, float3(0.2115, -0.5227, 0.3112))
		);
	}

	float3 yiq_to_rgb(float3 c) {
		return float3(
			dot(c, float3(1.0, 0.956, 0.619)),
			dot(c, float3(1.0, -0.272, -0.647)),
			dot(c, float3(1.0, -1.106, 1.703))
		);
	}
]]

local function build_pipeline_config(filter, pass_index)
	local pass = filter.Passes[pass_index]
	local is_last = pass_index == #filter.Passes
	local name = pipeline_name(filter, pass)
	local reads = pass.Reads or {}
	local read_glsl = ""

	for _, read in ipairs(reads) do
		local other = find_pass(filter, read.Pass)
		assert(
			not read.LastFrame or other.History,
			"filter " .. filter.Name .. ": pass " .. read.Pass .. " needs History to be read from the last frame"
		)
		read_glsl = read_glsl .. (
				[[
			float3 load_NAME(int2 pixel) { return filter_load(filter_data.NAME_tex, pixel).rgb; }
			int2 NAME_size() { return texture_size(TEXTURE(filter_data.NAME_tex), 0); }
		]]
			):gsub("NAME", read.Name)
	end

	local uniform_buffers = {
		{
			Name = "filter_data",
			Block = {
				{"input_tex", "int"},
				{"previous_tex", "int"},
				{"history_tex", "int"},
				{"has_history", "int"},
				{"input_size", "vec2"},
				{"output_size", "vec2"},
				{"time", "float"},
				{"frame_time", "float"},
				{"picture_white", "float"},
				{"picture_encoded", "int"},
			},
			Write = function(self, block)
				local input = get_input_texture(filter)
				local previous = pass_index > 1 and
					get_pass_texture(filter, filter.Passes[pass_index - 1]) or
					input
				local framebuffer = self:GetFramebuffer(pass.History and system.GetFrameNumber() % 2 + 1 or nil)
				local frame = system.GetFrameNumber()
				local history = pass.History and get_last_frame_texture(filter, pass)

				for _, read in ipairs(reads) do
					local other = find_pass(filter, read.Pass)
					local texture

					if read.LastFrame then
						texture = get_last_frame_texture(filter, other)
					else
						texture = get_pass_texture(filter, other)
					end

					block[read.Name .. "_tex"] = self:GetTextureIndex(texture or input)
					block[read.Name .. "_valid"] = texture and 1 or 0
				end

				if filter.Write then filter.Write(block) end

				block.input_tex = self:GetTextureIndex(input)
				block.previous_tex = self:GetTextureIndex(previous)
				block.history_tex = history and self:GetTextureIndex(history) or block.input_tex
				block.has_history = history and 1 or 0
				local size = input:GetSize()
				block.input_size[0], block.input_size[1] = size.x, size.y
				block.output_size[0], block.output_size[1] = framebuffer.width, framebuffer.height
				-- wrapped so float precision holds in long sessions
				block.time = system.GetElapsedTime() % 3600
				block.frame_time = system.GetFrameTime()
				local encoded, white = get_picture_encoding()
				block.picture_encoded = encoded and 1 or 0
				block.picture_white = white
				self.filter_frame = frame

				if self.filter_history_frame ~= frame then
					self.filter_previous_frame = self.filter_history_frame
				end

				self.filter_history_frame = frame
				self.filter_history_width = framebuffer.width
				self.filter_history_height = framebuffer.height
				return block
			end,
		},
	}

	for _, read in ipairs(reads) do
		table.insert(uniform_buffers[1].Block, {read.Name .. "_tex", "int"})
		table.insert(uniform_buffers[1].Block, {read.Name .. "_valid", "int"})
	end

	for _, field in ipairs(filter.Block or {}) do
		table.insert(uniform_buffers[1].Block, field)
	end

	if filter.Params[1] then
		local block = {}

		for i, param in ipairs(filter.Params) do
			block[i] = {param.key, type(param.default) == "boolean" and "int" or "float"}
		end

		uniform_buffers[2] = {
			Name = "params",
			Block = block,
			Write = function(self, block)
				for _, param in ipairs(filter.Params) do
					local value = pvars.Get(param_key(filter, param.key))

					if type(value) == "boolean" then value = value and 1 or 0 end

					block[param.key] = value
				end

				return block
			end,
		}
	end

	return {
		Name = name,
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		StorageImages = {{Attachment = "color"}},
		FramebufferCount = pass.History and 2 or 1,
		FramebufferSize = pass.Size and
			function()
				local width, height = pass.Size()
				return {x = width, y = height}
			end or
			nil,
		-- a size of its own is not followed by anything else, after a window resize or a changed setting
		PreRender = pass.Size and
			function(self)
				if not self.framebuffers then return end

				local width, height = pass.Size()
				local framebuffer = self.framebuffers[1]

				if framebuffer.width ~= width or framebuffer.height ~= height then
					self:RecreateFramebuffers()
				end
			end or
			nil,
		IsEnabled = function()
			return filters.IsEnabled(filter.Name)
		end,
		PresentTexture = is_last and
			function()
				local active = get_active()

				if active[#active] ~= filter then return nil end

				return filters.GetOutputTexture()
			end or
			nil,
		UniformBuffers = uniform_buffers,
		Shader = SHADER_HEADER .. read_glsl .. pass.Shader .. [[

			void main() {
				if (!pass_init()) return;

				float3 color = filter_pixel(in_uv);
				set_color(float4(]] .. (
				is_last and
				"signal_to_picture(color)" or
				"color"
			) .. [[, 1.0));
			}
		]],
	}
end

local function setup_pvars(filter)
	pvars.StartGroup("Post", "Filter: " .. filter.Label, {prefix = "filter_" .. filter.Name .. "_"})
	pvars.Setup2{
		key = enabled_key(filter),
		default = false,
		friendly = "enabled",
		help = filter.Help,
	}

	for _, param in ipairs(filter.Params) do
		pvars.Setup2{
			key = param_key(filter, param.key),
			default = param.default,
			min = param.min,
			max = param.max,
			help = param.help,
		}
	end

	pvars.EndGroup()
end

local function rebuild_lists()
	sorted = {}

	for _, filter in pairs(registered) do
		sorted[#sorted + 1] = filter
	end

	table.sort(sorted, function(a, b)
		if a.Stage ~= b.Stage then return stage_index[a.Stage] < stage_index[b.Stage] end

		return a.Name < b.Name
	end)

	-- the same table stays, the render pass holds it
	table.clear(pipeline_configs)

	for _, filter in ipairs(sorted) do
		for i = 1, #filter.Passes do
			pipeline_configs[#pipeline_configs + 1] = build_pipeline_config(filter, i)
		end
	end
end

function filters.Register(filter)
	assert(filter.Name, "a filter needs a Name")
	assert(
		stage_index[filter.Stage],
		"filter " .. filter.Name .. ": unknown stage " .. tostring(filter.Stage)
	)
	assert(filter.Passes and filter.Passes[1], "filter " .. filter.Name .. " needs Passes")
	filter.Label = filter.Label or filter.Name
	filter.Params = filter.Params or {}
	filter.Presets = filter.Presets or {}
	filter.Presets.default = filter.Presets.default or {}
	registered[filter.Name] = filter
	setup_pvars(filter)
	rebuild_lists()
	local render3d = import.loaded["goluwa/render3d/render3d.lua"]

	-- registered or reloaded while running (an addon), the pipelines of the pass have to be built again
	if render3d and render3d.IsReady and render3d.IsReady() then
		render3d.RebuildPipelineBundleAsync(render3d.main_pipeline_bundle)
	end

	return filter
end

function filters.GetPipelineConfigs()
	return pipeline_configs
end

return filters
