-- Look steps (grain, interlace, scanlines, ...), effects small enough to be composed. This is what a step's filter is
-- and how its pipelines are made; which run, in what order and with what settings is the chain in post/look.lua.
-- A filter is one table given to filters.Register, the built in ones are the files in post/filters/:
--   Name     unique, what a saved look calls it
--   Label    shown in the UI
--   Category where the editor lists it (filters.categories)
--   Domain   "pre" works on the scene's light before tonemapping, "post" on the tonemapped picture, "both" on either
--   Params   {key, default, help, min, max} for numbers, {key, default, help} for booleans, {key, default, enums,
--            help} for a choice (an int in the shader, the index into enums) and {key, default = "", help} for text,
--            which the shader does not get
--   Presets  {preset name = {key = value}}, the keys a preset leaves out are their defaults. "default" is always there
--   Passes   {Name, Size, History, Shader}. Shader defines float3 filter_pixel(float2 uv). The first pass reads the
--            picture, each following one the pass before it (read_previous), the last one is the filter's output.
--            Size(params, width, height) returns the size of a pass that is not that of the picture it gets, History
--            keeps the pass's own output of the last frame for read_history. Reads = {{Name, Pass, LastFrame}} gives
--            the pass the output of any other pass of the filter as load_<Name>(pixel) and <Name>_size(), with
--            LastFrame that pass's output of the last frame (it needs History), filter_data.<Name>_valid == 0 while
--            there is none.
--   Block    {name, type} uniforms of the filter in filter_data, filled by Write(block, params, state) in every
--            pass. state is a table of the step's own, two steps of one filter keep theirs apart
--   Textures {Name, Get(params, state)} textures the passes read as TEXTURE(filter_data.<Name>_tex)
--   Extended a filter that keeps what is brighter than white on HDR outputs, the signal it gets and returns goes past 1
--
-- A filter with Renderer = true is a pre filter the renderer's own effects are: there is one of each, it is bound like an
-- engine filter (below) so their passes can read its settings, and it takes its place in the chain by Order when it is
-- not given one. Prepare(cmd, step, input) runs what the effect computes from the picture before its Passes read it.
-- A pass's Shader and the filter's Block may be functions, called when the pipeline is made. A pass may have its own
-- Prepare(cmd, step), run right before it. A renderer filter with Domain "both" also works after the tonemapper, and
-- with Repeatable there can be more than one: the first is the one bound like an engine filter, step.values is what
-- the step being drawn runs with.
-- A pre filter also has scene_exposure(), scene_pre_exposure() and scene_adapted_ev(), and it can set filter_alpha to
-- move the alpha channel, which says how much of the glare a pixel takes, with the picture.
-- A filter with Engine = true has no passes: the renderer runs it at a place of its own, post/filters/engine.lua has
-- them. DefaultOn: it is in every look, Required: it cannot be switched off, Off: the settings it has while it is not
-- on, Get(self, key) and Set(self, key, value): where its settings are kept, OnToggle(on)
-- After tonemapping colors are in signal space: what a video signal carries, sRGB encoded with 1 as SDR (or HDR
-- paper) white. Before it they are linear light without an upper bound and filter_data.hdr != 0.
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
filters.categories = {
	"Camera",
	"Lens",
	"Eye",
	"Grade",
	"Signal",
	"Tape",
	"Film",
	"Video",
	"Broadcast",
	"Screen",
}
local registered = {}
local sorted = {}
local category_index = {}

for i, name in ipairs(filters.categories) do
	category_index[name] = i
end

local function get_render3d()
	return import("goluwa/render3d/render3d.lua")
end

local function get_post_source()
	return import("goluwa/render3d/core/post_source.lua")
end

-- the picture the step that is being drawn got, for the passes of a renderer effect
function filters.SetPassInput(texture)
	filters.pass_input = texture
end

function filters.GetPassInput()
	return filters.pass_input
end

function filters.GetAll()
	return sorted
end

function filters.Get(name)
	return registered[name]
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

function filters.GetDefaults(name)
	local values = {}

	for _, param in ipairs(registered[name].Params) do
		values[param.key] = param.default
	end

	return values
end

-- every setting of the preset
function filters.GetPresetValues(name, preset)
	local filter = registered[name]
	local overrides = assert(filter.Presets[preset], "filter " .. name .. " has no preset " .. tostring(preset))
	local values = filters.GetDefaults(name)

	for key, value in pairs(overrides) do
		values[key] = value
	end

	return values
end

local function get_pass_framebuffer(step, pass, previous_frame)
	local pipeline = step.pipelines[pass.Name]

	if not pipeline or not pipeline.framebuffers then return nil end

	local index

	if pass.History then
		index = (system.GetFrameNumber() + (previous_frame and 1 or 0)) % 2 + 1
	end

	return pipeline:GetFramebuffer(index)
end

local function get_pass_texture(step, pass, previous_frame)
	local framebuffer = get_pass_framebuffer(step, pass, previous_frame)
	return framebuffer and framebuffer:GetAttachment("color")
end

function filters.GetPassTexture(step, name)
	for _, pass in ipairs(registered[step.filter].Passes) do
		if pass.Name == name then return get_pass_texture(step, pass) end
	end
end

function filters.GetOutputFramebuffer(step)
	local filter = registered[step.filter]
	return get_pass_framebuffer(step, filter.Passes[#filter.Passes])
end

function filters.GetOutput(step)
	local framebuffer = filters.GetOutputFramebuffer(step)
	return framebuffer and framebuffer:GetAttachment("color")
end

local function find_pass(filter, name)
	for _, pass in ipairs(filter.Passes) do
		if pass.Name == name then return pass end
	end

	error("filter " .. filter.Name .. " has no pass " .. tostring(name), 2)
end

-- the pass's output of the last frame, if it drew one at the size it has now
local function get_last_frame_texture(step, pass)
	local pipeline = step.pipelines[pass.Name]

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

	return get_pass_texture(step, pass, true)
end

function filters.GetPictureTexture()
	return get_render3d().pipelines.blit_compute:GetFramebuffer():GetAttachment("color")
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

		if (filter_data.extended != 0) return LinearToSRGB(max(color / filter_data.picture_white, float3(0.0)));

		return LinearToSRGB(clamp(color / filter_data.picture_white, 0.0, 1.0));
	}

	float3 signal_to_picture(float3 signal) {
		if (filter_data.hdr != 0) return max(signal, float3(0.0));

		float3 color = SRGBToLinear(filter_data.extended != 0 ? max(signal, float3(0.0)) : saturate(signal)) * filter_data.picture_white;

		return filter_data.picture_encoded != 0 ? LinearToSRGB(color) : color;
	}

	float2 filter_clamp_uv(float2 uv, int tex) {
		float2 half_texel = 0.5 / float2(texture_size(TEXTURE(tex), 0));

		return clamp(uv, half_texel, 1.0 - half_texel);
	}

	float3 read_input(float2 uv) {
		int tex = filter_data.input_tex;

		if (filter_data.hdr != 0) return TEXTURE(tex).SampleLevel(filter_clamp_uv(uv, tex), 0.0).rgb;

		return picture_to_signal(TEXTURE(tex).SampleLevel(filter_clamp_uv(uv, tex), 0.0).rgb);
	}

	static float filter_alpha = -1.0;

	// pre_exposure is what the scene was rendered with, exposure what is left to multiply it by
	float scene_pre_exposure() {
		return filter_data.prev_exposure_tex == -1 ? 1.0 : pre_exposure_from_exposure(sample_texture(TEXTURE(filter_data.prev_exposure_tex), float2(0.5)).r);
	}

	float scene_exposure() {
		return filter_data.exposure_tex == -1 ? 1.0 : sample_texture(TEXTURE(filter_data.exposure_tex), float2(0.5)).r / scene_pre_exposure();
	}

	// what a viewer's eye is adapted to
	float scene_adapted_ev() {
		return filter_data.exposure_tex == -1 ? 10.0 : sample_texture(TEXTURE(filter_data.exposure_tex), float2(0.5)).b;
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

-- the config of one pass of a step: {slot, filter, params, mix, state, pipelines, input}
function filters.BuildPipelineConfig(step, pass_index)
	local filter = registered[step.filter]
	local pass = filter.Passes[pass_index]
	local is_last = pass_index == #filter.Passes
	-- the name is what the pipeline is timed by and every name is kept for good, so it says which copy of the filter this
	-- is, not which step
	local name = "look_" .. filter.Name .. (step.slot > 1 and step.slot or "") .. "_" .. pass.Name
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
				{"exposure_tex", "int"},
				{"prev_exposure_tex", "int"},
				{"previous_tex", "int"},
				{"history_tex", "int"},
				{"has_history", "int"},
				{"input_size", "vec2"},
				{"output_size", "vec2"},
				{"time", "float"},
				{"frame_time", "float"},
				{"picture_white", "float"},
				{"picture_encoded", "int"},
				{"mix_amount", "float"},
				{"hdr", "int"},
				{"wipe", "float"},
				{"extended", "int"},
			},
			Write = function(self, block)
				local input = step.input
				local previous = pass_index > 1 and
					get_pass_texture(step, filter.Passes[pass_index - 1]) or
					input
				local framebuffer = self:GetFramebuffer(pass.History and system.GetFrameNumber() % 2 + 1 or nil)
				local frame = system.GetFrameNumber()
				local history = pass.History and get_last_frame_texture(step, pass)

				for _, read in ipairs(reads) do
					local other = find_pass(filter, read.Pass)
					local texture

					if read.LastFrame then
						texture = get_last_frame_texture(step, other)
					else
						texture = get_pass_texture(step, other)
					end

					block[read.Name .. "_tex"] = self:GetTextureIndex(texture or input)
					block[read.Name .. "_valid"] = texture and 1 or 0
				end

				for _, extra in ipairs(filter.Textures or {}) do
					local texture = extra.Get(step.values or step.params, step.state)
					block[extra.Name .. "_tex"] = texture and self:GetTextureIndex(texture) or -1
				end

				local exposure = get_post_source().GetExposureTexture()
				local previous_exposure = get_post_source().GetExposureTexture(true)
				block.exposure_tex = exposure and self:GetTextureIndex(exposure) or -1
				block.prev_exposure_tex = previous_exposure and self:GetTextureIndex(previous_exposure) or -1

				if filter.Write then
					filter.Write(block, step.values or step.params, step.state, self)
				end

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
				block.mix_amount = step.mix
				block.hdr = step.stage == "pre" and 1 or 0
				block.wipe = step.wipe or 0
				block.extended = filter.Extended and 1 or 0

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

	for _, extra in ipairs(filter.Textures or {}) do
		table.insert(uniform_buffers[1].Block, {extra.Name .. "_tex", "int"})
	end

	local fields = filter.Block

	if type(fields) == "function" then fields = fields() end

	for _, field in ipairs(fields or {}) do
		table.insert(uniform_buffers[1].Block, field)
	end

	local numbers = {}

	for _, param in ipairs(filter.Params) do
		if type(param.default) ~= "string" or param.enums then
			table.insert(numbers, param)
		end
	end

	if numbers[1] then
		local block = {}

		for i, param in ipairs(numbers) do
			local integer = param.enums or type(param.default) == "boolean"
			block[i] = {param.key, integer and "int" or "float"}
		end

		uniform_buffers[2] = {
			Name = "params",
			Block = block,
			Write = function(self, block)
				for _, param in ipairs(numbers) do
					local value

					-- what an override or the module has it at
					if step.values then
						value = step.values[param.key]
					elseif filter.Renderer then
						value = filter:Get(param.key)
					else
						value = step.params[param.key]
					end

					if param.enums then
						value = table.has_value(param.enums, value) - 1
					elseif type(value) == "boolean" then
						value = value and 1 or 0
					end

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
		FramebufferSize = function()
			local width, height = filters.GetPassSize(step, pass)
			return {x = width, y = height}
		end,
		UniformBuffers = uniform_buffers,
		Shader = get_post_source().GetPreExposureFromExposureGLSL() .. SHADER_HEADER .. read_glsl .. (
				type(pass.Shader) == "function" and
				pass.Shader() or
				pass.Shader
			) .. [[

			void main() {
				if (!pass_init()) return;

				float3 color = filter_pixel(in_uv);
				]] .. (
				is_last and
				"if (in_uv.x < filter_data.wipe) color = read_input(in_uv); else if (filter_data.mix_amount < 1.0) color = lerp(read_input(in_uv), color, filter_data.mix_amount);" or
				""
			) .. [[

				float alpha = 1.0;

				// after the tonemapper nothing reads it
				if (filter_data.hdr != 0) alpha = filter_alpha >= 0.0 ? filter_alpha : TEXTURE(filter_data.input_tex).SampleLevel(in_uv, 0.0).a;

				set_color(float4(]] .. (
				is_last and
				"signal_to_picture(color)" or
				"color"
			) .. [[, alpha));
			}
		]],
	}
end

function filters.GetPassSize(step, pass)
	local width, height = step.width, step.height

	if not width then
		local size = render.GetRenderImageSize()
		width, height = size.x, size.y
	end

	if pass.Size then return pass.Size(step.params, width, height) end

	return width, height
end

local function rebuild_list()
	table.clear(sorted)

	for _, filter in pairs(registered) do
		sorted[#sorted + 1] = filter
	end

	table.sort(sorted, function(a, b)
		if a.Category ~= b.Category then
			return category_index[a.Category] < category_index[b.Category]
		end

		return a.Label < b.Label
	end)
end

local engine_kinds = {}

-- the engine and renderer filters in the order they were registered
function filters.GetEngine()
	return engine_kinds
end

local function setup_engine(filter)
	if not filter.Get then
		local values = {}

		for _, param in ipairs(filter.Params) do
			values[param.key] = param.default
		end

		filter.Get = function(_, key)
			return values[key]
		end
		filter.Set = function(_, key, value)
			values[key] = value
		end
	end

	local on = filter.DefaultOn == true
	filter.IsOn = function()
		return on
	end
	-- what the renderer runs it with: the settings of the step that is on, or with nil what off is
	local applied = {}

	for _, param in ipairs(filter.Params) do
		local value = param.default

		if not on and filter.Off and filter.Off[param.key] ~= nil then
			value = filter.Off[param.key]
		end

		applied[param.key] = value

		if filter:Get(param.key) ~= value then filter:Set(param.key, value) end
	end

	-- only what the look changes is written, a setting set directly by code stays until then
	filter.Apply = function(_, params)
		local enabled = params ~= nil

		for _, param in ipairs(filter.Params) do
			local value

			if enabled then
				value = params[param.key]
			elseif filter.Off and filter.Off[param.key] ~= nil then
				value = filter.Off[param.key]
			else
				value = param.default
			end

			if value ~= applied[param.key] then
				applied[param.key] = value
				filter:Set(param.key, value)
			end
		end

		if enabled ~= on then
			on = enabled

			if filter.OnToggle then filter.OnToggle(on) end
		end
	end

	for i, other in ipairs(engine_kinds) do
		if other.Name == filter.Name then
			engine_kinds[i] = filter
			return
		end
	end

	table.insert(engine_kinds, filter)
end

function filters.Register(filter)
	assert(filter.Name, "a filter needs a Name")
	filter.Category = filter.Category or "Signal"
	filter.Domain = filter.Engine and
		"engine" or
		filter.Domain or
		filter.Renderer and
		"pre" or
		"post"
	assert(
		category_index[filter.Category],
		"filter " .. filter.Name .. ": unknown category " .. tostring(filter.Category)
	)
	assert(
		filter.Engine or filter.Passes and filter.Passes[1],
		"filter " .. filter.Name .. " needs Passes"
	)
	filter.Passes = filter.Passes or {}
	filter.Label = filter.Label or filter.Name
	filter.Params = filter.Params or {}
	filter.Presets = filter.Presets or {}
	filter.Presets.default = filter.Presets.default or {}

	if filter.Engine or filter.Renderer then setup_engine(filter) end

	local other = registered[filter.Name]
	assert(
		not other or other.Engine == filter.Engine,
		"filter " .. filter.Name .. ": the name is taken by a step of the renderer"
	)
	registered[filter.Name] = filter
	rebuild_list()
	return filter
end

return filters
