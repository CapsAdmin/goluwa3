-- The look of the picture, everything between the rendered scene and the screen that is a matter of taste: a chain of
-- steps with settings of their own. Three kinds, in this order:
--   engine  what is not a step of the picture: how exposure and the tonemapper behave and what shapes other steps
--   pre     filters of the scene's light, drawn one after the other, what blit_compute tonemaps is their output. The
--           renderer's effects (bloom, motion blur, lens, night vision, ...) are among them, one of each
--   post    filters of the tonemapped picture
--
-- From Lua a look is a list of steps, each the name of a filter (post/filters.lua) followed by what differs from its
-- defaults. stage = "pre" puts a filter that works on both sides before the tonemapper, mix and enabled are the step's.
--
--   look.Apply{
--       {"tonemap", curve = "aces"},
--       {"exposure", middle_grey_lightness = 60},
--       {"grain", stage = "pre", amount = 0.4},
--       {"interlace", lines = 480},
--   }
--
-- look.Register(name, config) adds one to be loaded by name, as the r_look pvar does. look.Override changes a step
-- while a scene is running without it being part of the chain that is edited and kept.
--
-- The chain is kept between runs and can be saved under a name.
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local vfs = import("goluwa/vfs.lua")
local codec = import("goluwa/codec.lua")
local timer = import("goluwa/timer.lua")
local pvars = import("goluwa/cli/pvars.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local filters = import("goluwa/render3d/post/filters.lua")
import("goluwa/render3d/post/filters/engine.lua")
import("goluwa/render3d/post/filters/grade.lua")
import("goluwa/render3d/post/filters/light.lua")
import("goluwa/render3d/post/filters/signal.lua")
import("goluwa/render3d/post/filters/video.lua")
import("goluwa/render3d/post/filters/mpeg.lua")
import("goluwa/render3d/post/filters/tape.lua")
import("goluwa/render3d/post/filters/screen.lua")
local look = {}
local CURRENT_PATH = "data/look.txt"
local SAVED_DIRECTORY = "data/looks/"
local HISTORY_LENGTH = 64
-- what a step of a config has besides the filter's settings
local STEP_KEYS = {[1] = true, stage = true, mix = true, enabled = true}
local steps
local last_id = 0
local revision = 0
local autosave = true
local removed_pipelines = {}
local history = {}
local last_change_key, last_change_time
local overrides = {}
local registered = {}
local bypass = false
local wipe = 0
local view_step
look.stages = {"engine", "pre", "post"}
-- what together makes the picture what a person would see, each also works on its own
look.eye_steps = {
	"eye_adaptation",
	"viewer_adaptation",
	"eye_glare",
	"chromatic_defocus",
	"star_rays",
	"night_vision",
	"retina_noise",
}
-- what those of them that do more than the eye's things need to be the eye's
look.eye_settings = {star_rays = {shape = "eye"}}

local function get_render3d()
	return import("goluwa/render3d/render3d.lua")
end

local function write(path, data)
	vfs.CreateDirectory("os:" .. vfs.GetStorageDirectory("userdata") .. "looks/")
	codec.WriteFile("luadata", path, data)
end

local function read(path)
	if not vfs.IsFile(path) then return nil end

	return codec.ReadFile("luadata", path)
end

local function get_stage(filter, stage)
	if filter.Domain ~= "both" then return filter.Domain end

	-- the renderer's effects are of the scene's light unless said otherwise
	stage = stage or (filter.Renderer and "pre" or "post")
	return stage == "pre" and "pre" or "post"
end

local function get_param(filter, key)
	for _, param in ipairs(filter.Params) do
		if param.key == key then return param end
	end
end

local function check_value(filter, key, value)
	local param = get_param(filter, key)

	if not param then
		error("look: " .. filter.Name .. " has no setting " .. tostring(key), 3)
	end

	if type(value) ~= type(param.default) then
		error(
			"look: " .. filter.Name .. "." .. key .. " expects a " .. type(param.default) .. ", got " .. type(value),
			3
		)
	end

	if param.enums and not table.has_value(param.enums, value) then
		error(
			"look: " .. filter.Name .. "." .. key .. " expects one of " .. table.concat(param.enums, ", "),
			3
		)
	end
end

-- the chain in the form of a config
function look.GetConfig()
	local config = {}

	for i, step in ipairs(look.GetSteps()) do
		local filter = filters.Get(step.filter)
		local entry = {step.filter}

		for _, param in ipairs(filter.Params) do
			local value = step.params[param.key]

			if value ~= param.default then entry[param.key] = value end
		end

		if filter.Domain == "both" then entry.stage = step.stage end

		if step.mix ~= 1 then entry.mix = step.mix end

		if not step.enabled then entry.enabled = false end

		config[i] = entry
	end

	return config
end

-- a filter that can be there more than once has its main copy before the tonemapper, the ones after it are extra
local function is_extra(step)
	return filters.Get(step.filter).Repeatable and step.stage == "post"
end

-- the step of a filter that can be there more than once which the renderer is bound to
local function get_bound_step(name)
	local first

	for _, step in ipairs(steps or {}) do
		if step.filter == name and not is_extra(step) then
			if step.enabled then return step end

			first = first or step
		end
	end

	return first
end

-- the settings the renderer gets from the chain and what is overridden on top of it
-- what r_look_effects leaves out, by the cost of it
local LEFT_OUT = {
	all = {},
	cheap = {
		motion_blur = true,
		dof = true,
		lens_flare = true,
		star_rays = true,
		chromatic_defocus = true,
		afterimage = true,
	},
	none = {
		motion_blur = true,
		dof = true,
		lens_flare = true,
		star_rays = true,
		chromatic_defocus = true,
		afterimage = true,
		bloom = true,
		local_adaptation = true,
		lens = true,
		night_vision = true,
		retina_noise = true,
	},
}
local effects
local apply_engine
pvars.StartGroup("Post", "Look", {store = false})
effects = pvars.Setup2{
	key = "r_look_effects",
	default = "all",
	enums = {"all", "cheap", "none"},
	help = "which of the renderer's own steps of the look are drawn. cheap leaves out motion blur, depth of field, flares, star rays and the slow parts of the eye, none also bloom, local adaptation, the lens and night vision. exposure, colors and the filters added to the look stay",
	callback = function(_, init)
		if steps and not init then apply_engine() end
	end,
}
pvars.EndGroup()

function apply_engine()
	local left_out = LEFT_OUT[effects:Get()]

	for _, filter in ipairs(filters.GetEngine()) do
		local params
		local bound = get_bound_step(filter.Name)

		if bound and bound.enabled then params = bound.params end

		if not params and filter.Required then
			params = filters.GetDefaults(filter.Name)
		end

		local override = overrides[filter.Name]

		if override == false or left_out[filter.Name] then
			params = nil
		elseif override then
			params = params and table.shallow_copy(params) or filters.GetDefaults(filter.Name)

			for key, value in pairs(override) do
				params[key] = value
			end
		end

		filter:Apply(params)
	end
end

local function is_unique(filter)
	return filter.Engine or filter.Renderer and not filter.Repeatable
end

-- where in the list the renderer's filter goes when it was not given a place: before the first that comes later
local function insert_by_order(list_of_steps, step, order)
	local index = #list_of_steps + 1

	for i, other in ipairs(list_of_steps) do
		local filter = filters.Get(other.filter)

		if
			other.stage == "post" or
			other.stage == "pre" and
			(
				filter.Order or
				math.huge
			) > order
		then
			index = i

			break
		end
	end

	table.insert(list_of_steps, index, step)
end

local function save_current()
	if autosave then
		timer.Delay(
			0,
			function()
				write(CURRENT_PATH, {steps = look.GetConfig()})
			end,
			"save_look"
		)
	end
end

-- called before the chain changes. Changes of one thing in quick succession, a slider being dragged, are one undo
local function remember(key)
	local time = system.GetElapsedTime()

	if not key or key ~= last_change_key or time - last_change_time > 0.7 then
		list.insert(history, look.GetConfig())

		if #history > HISTORY_LENGTH then table.remove(history, 1) end
	end

	last_change_key, last_change_time = key, time
end

local function changed(structure)
	if structure then revision = revision + 1 end

	apply_engine()
	save_current()
end

local function new_step(entry)
	local filter = filters.Get(entry[1])

	if not filter then error("look: there is no step " .. tostring(entry[1]), 3) end

	local params = filters.GetDefaults(filter.Name)

	for key, value in pairs(entry) do
		if not STEP_KEYS[key] then
			check_value(filter, key, value)
			params[key] = value
		end
	end

	last_id = last_id + 1
	return {
		id = last_id,
		filter = filter.Name,
		stage = get_stage(filter, entry.stage),
		enabled = entry.enabled ~= false,
		mix = entry.mix or 1,
		params = params,
		state = {},
		pipelines = {},
	}
end

local function release(step)
	for _, pipeline in pairs(step.pipelines) do
		removed_pipelines[#removed_pipelines + 1] = pipeline
	end

	step.pipelines = {}
	step.slot = nil
end

local function get_engine_order(name)
	for i, filter in ipairs(filters.GetEngine()) do
		if filter.Name == name then return i end
	end
end

-- engine steps in their fixed order, then the pre steps and the post steps in theirs
local function sort_stages()
	local sorted = {}

	for _, stage in ipairs(look.stages) do
		local group = {}

		for _, step in ipairs(steps) do
			if step.stage == stage then list.insert(group, step) end
		end

		if stage == "engine" then
			table.sort(group, function(a, b)
				return get_engine_order(a.filter) < get_engine_order(b.filter)
			end)
		end

		for _, step in ipairs(group) do
			list.insert(sorted, step)
		end
	end

	table.clear(steps)

	for i, step in ipairs(sorted) do
		steps[i] = step
	end
end

local function find_step(name)
	for _, step in ipairs(steps) do
		if step.filter == name then return step end
	end
end

local function replace_steps(config)
	-- built first, a config with a mistake leaves the chain as it was
	local new = {}
	local seen = {}

	for _, entry in ipairs(config) do
		local step = new_step(entry)

		if not is_unique(filters.Get(step.filter)) or not seen[step.filter] then
			-- an extra copy does not stand in for the default one
			if not is_extra(step) then seen[step.filter] = true end

			list.insert(new, step)
		end
	end

	for _, filter in ipairs(filters.GetEngine()) do
		if filter.DefaultOn and not seen[filter.Name] then
			local step = new_step{filter.Name}

			if filter.Renderer then
				insert_by_order(new, step, filter.Order)
			else
				list.insert(new, step)
			end
		end
	end

	for _, step in ipairs(steps) do
		release(step)
	end

	table.clear(steps)
	view_step = nil

	for i, step in ipairs(new) do
		steps[i] = step
	end

	sort_stages()
end

function look.GetSteps()
	if not steps then
		steps = {}
		local data = read(CURRENT_PATH)
		local ok, err = pcall(replace_steps, data and data.steps or {})

		if not ok then
			logn("look: the kept look could not be loaded: ", err)
			replace_steps({})
		end

		revision = revision + 1
		apply_engine()
	end

	return steps
end

-- replaces the chain with the config's steps
function look.Apply(config)
	look.GetSteps()
	remember()
	replace_steps(config)
	changed(true)
end

-- settings on top of the chain's for a step of the renderer, false switches it off, nil gives it back to the chain
function look.Override(name, settings)
	local filter = filters.Get(name)
	assert(
		filter and (filter.Engine or filter.Renderer),
		"look: only the renderer's steps can be overridden, not " .. tostring(name)
	)

	for key, value in pairs(settings or {}) do
		check_value(filter, key, value)
	end

	look.GetSteps()
	overrides[name] = settings
	apply_engine()
end

-- off, nothing that changes the chain is written to disk, for tests and scripts
function look.SetAutosave(enabled)
	autosave = enabled
end

-- goes up when steps are added, removed or moved
function look.GetRevision()
	return revision
end

local function index_of(step)
	for i, other in ipairs(look.GetSteps()) do
		if other == step then return i end
	end

	error("the step is not in the chain", 3)
end

-- the first and last index a step of the stage can have
function look.GetStageRange(stage)
	local before, count = 0, 0

	for _, other in ipairs(look.stages) do
		for _, step in ipairs(look.GetSteps()) do
			if step.stage == other then
				if other == stage then count = count + 1 end
			end
		end

		if other == stage then break end

		for _, step in ipairs(look.GetSteps()) do
			if step.stage == other then before = before + 1 end
		end
	end

	return before + 1, before + count
end

-- the step goes at index, moved into its stage's part of the chain, without one at the end of that part
local function insert_step(step, index)
	local first, last = look.GetStageRange(step.stage)
	table.insert(steps, math.clamp(index or last + 1, first, last + 1), step)

	if step.stage == "engine" then sort_stages() end
end

-- data: {stage, enabled, mix, params}. A step of the renderer that is already in the chain is returned as it is
function look.Add(name, index, data)
	look.GetSteps()
	local filter = assert(filters.Get(name), "unknown step " .. tostring(name))

	if is_unique(filter) and find_step(name) then return find_step(name) end

	data = data or {}
	local entry = {name, stage = data.stage, enabled = data.enabled, mix = data.mix}

	for key, value in pairs(data.params or {}) do
		entry[key] = value
	end

	local step = new_step(entry)
	remember()

	if filter.Renderer and not index and step.stage == "pre" then
		insert_by_order(steps, step, filter.Order)
	else
		insert_step(step, index)
	end

	changed(true)
	return step
end

-- the renderer's steps that every look has can only be switched off
function look.CanRemove(step)
	local filter = filters.Get(step.filter)

	if not filter.DefaultOn or is_extra(step) then return true end

	if not filter.Repeatable then return false end

	for _, other in ipairs(look.GetSteps()) do
		if other ~= step and other.filter == step.filter and not is_extra(other) then
			return true
		end
	end

	return false
end

function look.Remove(step)
	local index = index_of(step)

	if not look.CanRemove(step) then return false end

	remember()
	table.remove(steps, index)
	release(step)

	if view_step == step then view_step = nil end

	changed(true)
	return true
end

function look.Duplicate(step)
	return look.Add(step.filter, index_of(step) + 1, step)
end

-- index counts in the chain without the step, stage moves a filter that works on both to the other side
function look.Move(step, index, stage)
	local from = index_of(step)

	if step.stage == "engine" then return end

	local filter = filters.Get(step.filter)

	-- the default one stays on its side of the tonemapper
	if filter.DefaultOn and filter.Repeatable and not look.CanRemove(step) then
		stage = step.stage
	end

	remember()
	table.remove(steps, from)
	step.stage = get_stage(filter, stage or step.stage)
	insert_step(step, index)
	changed(true)
end

function look.GetIndex(step)
	return index_of(step)
end

-- the look as it is without any choices made
function look.Clear()
	look.Apply({})
end

function look.SetEnabled(step, enabled)
	if filters.Get(step.filter).Required then return end

	remember()
	step.enabled = enabled
	changed()
end

-- how much of the step's picture shows over the one it got
function look.SetMix(step, amount)
	amount = math.clamp(amount, 0, 1)

	if amount == step.mix then return end

	remember("mix" .. step.id)
	step.mix = amount
	changed()
end

function look.Set(step, key, value)
	local filter = filters.Get(step.filter)
	check_value(filter, key, value)

	if value == step.params[key] then return end

	remember(key .. step.id)
	step.params[key] = value
	changed()
end

function look.ApplyPreset(step, preset)
	remember()
	step.params = filters.GetPresetValues(step.filter, preset)
	changed()
end

function look.CanUndo()
	return history[1] ~= nil
end

function look.Undo()
	local config = table.remove(history)

	if not config then return end

	last_change_key = nil
	replace_steps(config)
	changed(true)
end

-- the chain's filters left out, to compare with
function look.SetBypass(enabled)
	bypass = enabled
end

-- the picture left of this fraction of the width is shown without the chain's filters
function look.SetWipe(x)
	wipe = math.clamp(x, 0, 1)
end

function look.GetWipe()
	return wipe
end

-- the filters after this one are left out, to see the picture as it is at this point of the chain. nil shows all of it
function look.SetViewStep(step)
	view_step = step
end

function look.GetViewStep()
	return view_step
end

-- the preset the step's settings are at, or nil after a setting was changed by hand
function look.GetPreset(step)
	for _, preset in ipairs(filters.GetPresetNames(step.filter)) do
		local matches = true

		for key, value in pairs(filters.GetPresetValues(step.filter, preset)) do
			if step.params[key] ~= value then
				matches = false

				break
			end
		end

		if matches then return preset end
	end
end

local function saved_path(name)
	name = name:gsub("[/\\%c]", ""):gsub("^[%s%.]+", ""):gsub("%s+$", "")
	assert(name ~= "", "a look needs a name")
	return SAVED_DIRECTORY .. name .. ".txt"
end

function look.GetSaved()
	local names = {}

	for _, file in ipairs(vfs.Find(SAVED_DIRECTORY) or {}) do
		list.insert(names, (file:match("^(.*)%.txt$")))
	end

	table.sort(names)
	return names
end

-- a look that can be loaded by name
function look.Register(name, config)
	registered[name] = config
	revision = revision + 1
end

function look.GetRegistered()
	local names = {}

	for name in pairs(registered) do
		list.insert(names, name)
	end

	table.sort(names)
	return names
end

function look.Save(name)
	look.GetSteps()
	write(saved_path(name), {steps = look.GetConfig()})
	revision = revision + 1
end

-- a saved look of the name, or else a registered one
function look.Load(name)
	local data = read(saved_path(name))
	local config = data and data.steps or registered[name]
	assert(config, "there is no look " .. name)
	look.Apply(config)
end

function look.Delete(name)
	assert(vfs.Delete(saved_path(name)))
	-- deleting leaves the listing cached
	vfs.ClearCallCache()
	revision = revision + 1
end

local virtual = {}

-- the chain, with the renderer's effects an override switched on that are not in it
local function get_drawn_steps()
	local chain = look.GetSteps()
	local result

	for _, filter in ipairs(filters.GetEngine()) do
		if filter.Renderer and overrides[filter.Name] and not find_step(filter.Name) then
			result = result or table.shallow_copy(chain)
			local step = virtual[filter.Name]

			if not step then
				step = new_step{filter.Name}
				virtual[filter.Name] = step
			end

			insert_by_order(result, step, filter.Order)
		end
	end

	return result or chain
end

-- the renderer's effects are on when what they were bound to is, so overrides reach them
local function is_drawn(step)
	local filter = filters.Get(step.filter)

	if filter.Repeatable then
		if overrides[step.filter] == false then return false end

		local bound = step == (get_bound_step(step.filter) or virtual[step.filter])

		if bound then return filter:IsOn() end

		return step.enabled and not bypass
	end

	if filter.Renderer then return filter:IsOn() end

	return step.enabled and not bypass
end

local function is_on(stage)
	return get_render3d().IsPassEnabled(stage == "pre" and "blit" or "filters")
end

-- the scene's light as the passes before the pre steps left it
local function get_scene_texture()
	return get_render3d().GetSceneColor("blit")
end

local function is_ready(step)
	local filter = filters.Get(step.filter)

	for _, pass in ipairs(filter.Passes) do
		local pipeline = step.pipelines[pass.Name]

		if not pipeline or not get_render3d().IsPipelineReady(pipeline) then
			return false
		end
	end

	return true
end

-- the lowest number no other step of the filter has pipelines under
local function get_free_slot(step, drawn)
	local taken = {}

	for _, other in ipairs(drawn) do
		if other ~= step and other.filter == step.filter and other.slot then
			taken[other.slot] = true
		end
	end

	local slot = 1

	while taken[slot] do
		slot = slot + 1
	end

	return slot
end

-- makes the pipelines of the steps that need them and keeps their pictures at the right size, before anything draws
function look.Update()
	if removed_pipelines[1] then
		render.GetDevice():WaitIdle()

		for _, pipeline in ipairs(removed_pipelines) do
			pipeline:Remove()
		end

		table.clear(removed_pipelines)
	end

	local drawn = get_drawn_steps()

	for _, step in ipairs(drawn) do
		local filter = filters.Get(step.filter)

		-- registered again, an addon that was reloaded
		if step.built ~= filter then
			release(step)
			step.built = filter
		end

		if step.stage ~= "engine" then
			local size = step.stage == "pre" and get_scene_texture()
			size = size and size:GetSize() or render.GetRenderImageSize()
			step.width, step.height = size.x, size.y
		end

		if step.enabled or filter.Renderer then
			for i, pass in ipairs(filter.Passes) do
				local pipeline = step.pipelines[pass.Name]

				if not pipeline then
					step.slot = step.slot or get_free_slot(step, drawn)
					local config = filters.BuildPipelineConfig(step, i)
					config.ComputePass = nil
					config.TimingGroup = "post processing"
					pipeline = EasyPipelineCompute.New(config)
					pipeline.name = config.Name
					step.pipelines[pass.Name] = pipeline
				elseif pipeline.framebuffers then
					local width, height = filters.GetPassSize(step, pass)
					local framebuffer = pipeline.framebuffers[1]

					if framebuffer.width ~= width or framebuffer.height ~= height then
						pipeline:RecreateFramebuffers()
					end
				end
			end
		end
	end
end

function look.Draw(cmd, stage)
	if not steps then return end

	-- a debug view of an earlier pass is shown as it is
	if
		stage == "pre" and
		import("goluwa/render3d/core/post_source.lua").GetDebugTexture()
	then
		return
	end

	local input = stage == "pre" and get_scene_texture() or filters.GetPictureTexture()

	if not input then return end

	for _, step in ipairs(get_drawn_steps()) do
		-- a step whose shaders are still compiling is left out until they are done
		if step.stage == stage and is_drawn(step) and is_ready(step) then
			local filter = filters.Get(step.filter)
			step.input = input
			step.wipe = filter.Renderer and 0 or wipe
			step.values = nil

			if filter.Repeatable then
				step.values = step.params

				-- with what an override or the module has it at
				if step == (get_bound_step(step.filter) or virtual[step.filter]) then
					step.values = {}

					for _, param in ipairs(filter.Params) do
						step.values[param.key] = filter:Get(param.key)
					end
				end
			end

			if filter.Prepare then
				filters.SetPassInput(input)
				filter.Prepare(cmd, step, input)
				filters.SetPassInput(nil)
			end

			for _, pass in ipairs(filter.Passes) do
				if pass.Prepare then pass.Prepare(cmd, step) end

				step.pipelines[pass.Name]:Draw(cmd)
			end

			filters.SetPassInput(nil)
			step.drawn_frame = system.GetFrameNumber()
			input = filters.GetOutput(step)
		end

		if step == view_step then break end
	end
end

-- waits for the shaders of every step in the chain
function look.Wait()
	look.Update()

	for _, step in ipairs(get_drawn_steps()) do
		for _, pipeline in pairs(step.pipelines) do
			pipeline:Wait()
		end
	end
end

local function get_last_drawn(stage)
	if not is_on(stage) then return nil end

	local chain = get_drawn_steps()

	for i = #chain, 1, -1 do
		local step = chain[i]

		if step.stage == stage and step.drawn_frame == system.GetFrameNumber() then
			return step
		end
	end
end

-- the scene's light after the pre steps, nil while none has drawn this frame
function look.GetPreFramebuffer()
	local step = get_last_drawn("pre")
	return step and filters.GetOutputFramebuffer(step)
end

-- the picture after the post steps, in the encoding of blit_compute's, or nil while none has drawn this frame
function look.GetOutputTexture()
	local step = get_last_drawn("post")
	return step and filters.GetOutput(step)
end

-- the step's own picture, nil unless it drew this frame
function look.GetStepTexture(step)
	if step.drawn_frame ~= system.GetFrameNumber() then return nil end

	return filters.GetOutput(step)
end

look.Register("Clean", {})

do
	local config = {}

	for i, name in ipairs(look.eye_steps) do
		config[i] = table.merge({name}, look.eye_settings[name] or {})
	end

	look.Register("Human eye", config)
end

look.Register(
	"MiniDV 2004",
	{
		{"star_rays", amount = 0.4},
		{"interlace", lines = 540},
		{"softness", horizontal = 1.5},
		{"sharpen", amount = 0.6},
		{"bleed", distance = 6, lag = false},
		{"grain", amount = 0.2},
		{"mpeg", compression = 0.12, lines = 480, fps = 30, keyframe = 15, starve = 0.2},
	}
)
look.Register(
	"Worn VHS dub",
	{
		{"softness", horizontal = 4.5, vertical = 1},
		{"bleed", distance = 26},
		{"jitter", amount = 0.6},
		{"tracking", amount = 0.7},
		{"grain", amount = 0.5, size = 2, color = true},
		{"saturation", amount = -0.21},
		{
			"curve",
			red = "0 0.054, 1 0.97",
			green = "0 0.051, 1 0.967",
			blue = "0 0.06, 1 0.976",
		},
		{"bars"},
		{"scanlines", amount = 0.45},
		{"bloom", stage = "post", radius = 13, strength = 1.15},
		{"curvature", amount = 0.6},
	}
)
look.Register(
	"Early web upload",
	{
		{"interlace", lines = 360, blend = 1},
		{"resolution", lines = 240},
		{"mpeg", compression = 0.65, lines = 240, fps = 15, keyframe = 75, starve = 0.7},
		{"sharpen", amount = 1},
		{"mpeg", compression = 0.4, lines = 240, fps = 15, keyframe = 45},
	}
)
look.Register(
	"Silent film",
	{
		{"softness", horizontal = 1.2, vertical = 1},
		{"saturation", amount = -1},
		{
			"curve",
			contrast = 0.35,
			red = "0 0.04, 0.5 0.54, 1 0.97",
			green = "0 0.03, 0.5 0.5, 1 0.94",
			blue = "0 0.02, 0.5 0.43, 1 0.86",
		},
		{"grain", amount = 0.5, size = 2},
		{"vignette", amount = 0.7},
		{"film_damage"},
		{"frame_hold", fps = 16},
		{"bars"},
	}
)
look.Register(
	"Night porter",
	{
		{"gain", stops = 0.7},
		{"softness", horizontal = 1},
		{"sharpen", amount = 0.7},
		{"saturation", amount = -0.85},
		{
			"curve",
			contrast = 0.2,
			red = "0 0.03, 1 0.93",
			green = "0 0.05, 1 0.98",
			blue = "0 0.045, 1 0.93",
		},
		{"grain", amount = 0.35},
		{"vignette", amount = 0.5},
		{"curvature", amount = 0.35},
		{"mpeg", compression = 0.55, lines = 360, fps = 10, keyframe = 40, starve = 0.6},
	}
)
look.Register(
	"2005 webcam",
	{
		{"gain", stops = 0.6},
		{"softness", horizontal = 1.5, vertical = 1},
		{"persistence", amount = 0.45},
		{"saturation", amount = -0.2},
		{
			"curve",
			contrast = -0.1,
			red = "0 0.05, 0.5 0.47, 1 0.95",
			green = "0 0.06, 0.5 0.52, 1 0.98",
			blue = "0 0.09, 0.5 0.57, 1 1",
		},
		{"grain", amount = 0.45, size = 2, color = true},
		{"bleed", distance = 9, lag = false},
		{"sharpen", amount = 0.8},
		{"mpeg", compression = 0.45, lines = 240, fps = 15, keyframe = 60, starve = 0.5},
		{"bars"},
	}
)
look.Register(
	"Model village",
	{
		{"dof", scale = 100, aperture = 1.4, max = 48},
		{"saturation", amount = 0.35},
		{"curve", contrast = 0.25, brightness = 0.05},
	}
)
look.Register(
	"2004 camera phone",
	{
		{"gain", stops = 0.9},
		{"softness", horizontal = 1.5, vertical = 1.5},
		{"saturation", amount = -0.2},
		{
			"curve",
			contrast = 0.15,
			red = "0 0.02, 0.5 0.48, 0.92 1",
			green = "0 0.06, 0.5 0.53, 0.92 1",
			blue = "0 0.05, 0.5 0.47, 1 0.97",
		},
		{"grain", amount = 0.45, size = 2, color = true},
		{"resolution", lines = 240},
		{"sharpen", amount = 0.5},
		{"mpeg", compression = 0.55, lines = 240, fps = 12, keyframe = 45},
	}
)
look.Register(
	"2009 smartphone",
	{
		{"gain", stops = 0.45},
		{"softness", horizontal = 1.2, vertical = 1.2},
		{"persistence", amount = 0.25},
		{"saturation", amount = -0.15},
		{"curve", contrast = -0.05, warmth = -0.3, all = "0 0.05, 0.5 0.52, 0.9 1"},
		{"vignette", amount = 0.25},
		{"grain", amount = 3, size = 2, color = true, follows_iso = true},
		{"resolution", lines = 720},
		{"sharpen", amount = 0.4},
	}
)
look.Register(
	"2015 smartphone",
	{
		{"local_adaptation", shadows = 0.5, highlights = 0.45, detail = 1.3},
		{"saturation", amount = 0.3},
		{"curve", contrast = 0.2},
		{"vignette", amount = 0.15},
		{"grain", amount = 2.5, color = true, follows_iso = true},
		{"noise_reduction", amount = 0.4, size = 1, follows_iso = true},
		{"sharpen", amount = 1.4, width = 2.5},
		{"mpeg", compression = 0.15, lines = 1080, fps = 30, keyframe = 30},
	}
)
look.Register(
	"2024 smartphone",
	{
		{"local_adaptation", shadows = 0.55, highlights = 0.4, detail = 1.3},
		{"grain", amount = 2, color = true, follows_iso = true},
		{"noise_reduction", amount = 0.72, size = 1, follows_iso = true},
		{"saturation", amount = 0.2},
		{"curve", contrast = 0.08, brightness = 0.12},
		{"sharpen", amount = 0.9, width = 1.5},
	}
)
look.Register(
	"1960s television",
	{
		{"saturation", amount = -1},
		{"softness", horizontal = 2.5},
		{"curve", contrast = 0.25, all = "0 0.04, 0.5 0.52, 1 0.95"},
		{"reception", signal = 0.75, ghost = 0.35, interference = 0.05, hum = 0.3},
		{"sync", roll = 0.12, tear = 0.1, bend = 0.3},
		{"scanlines", lines = 480},
		{"persistence", amount = 0.3},
		{"curvature", amount = 0.8},
		{"vignette", amount = 0.6},
		{"bars"},
	}
)
look.Register(
	"NTSC antenna",
	{
		{"composite", system = "ntsc", drift = 0.5},
		{"reception", signal = 0.85, ghost = 0.2, hum = 0.15, interference = 0.05},
		{"sync", tear = 0.05, bend = 0.2},
		{"scanlines", lines = 480},
		{"mask"},
		{"curvature", amount = 0.45},
		{"bars"},
	}
)
look.Register(
	"PAL antenna",
	{
		{"composite", system = "pal", drift = 0.5},
		{"reception", signal = 0.9, ghost = 0.15, hum = 0.1, interference = 0.03},
		{"sync", tear = 0, bend = 0.15},
		{"scanlines", lines = 576},
		{"mask"},
		{"curvature", amount = 0.4},
		{"bars"},
	}
)
look.Register(
	"Weak signal",
	{
		{"composite", drift = 0.8, bandwidth = 0.2},
		{
			"reception",
			signal = 0.38,
			ghost = 0.55,
			ghost_distance = 0.035,
			interference = 0.4,
			hum = 0.5,
		},
		{"sync", roll = 0.25, tear = 0.7, bend = 0.7},
		{"scanlines", lines = 480},
		{"curvature", amount = 0.45},
		{"bars"},
	}
)
pvars.StartGroup("Post", "Look", {store = false})
pvars.Setup2{
	key = "r_look",
	default = "",
	store = false,
	help = "loads a saved or registered look by name (look.lua)",
	callback = function(name)
		if name ~= "" then
			local ok, err = pcall(look.Load, name)

			if not ok then logn(err) end
		end
	end,
}
pvars.EndGroup()
return look
