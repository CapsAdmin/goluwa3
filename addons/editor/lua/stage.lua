local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local input = import("goluwa/input.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local react = import("goluwa/render2d/ui/react.lua")
local Visual = import("goluwa/entities/components/visual.lua")
local Eyes = import("goluwa/entities/components/eyes.lua")
local Color = import("goluwa/structs/color.lua")
local players = import("goluwa/network/players.lua")
local stage_set = import("lua/stage_set.lua")
local camera = import("lua/camera.lua")
local drag_tool = import("lua/drag_tool.lua")
local pose_target = import("lua/pose_target.lua")
local stage_measure = import("lua/stage_measure.lua")
local name_prompt = import("lua/name_prompt.lua")
local objects = import("goluwa/objects/objects.lua")
local character_scale = import("lua/character_scale.lua")
local luadata = import("goluwa/codecs/luadata.lua")
local fs = import("goluwa/filesystem/fs.lua")
local vfs = import("goluwa/vfs.lua")
local Window = react.Element(import("goluwa/render2d/ui/widgets/window.lua"))
local ScrollablePanel = react.Element(import("goluwa/render2d/ui/elements/scrollable_panel.lua"))
local PropertyEditor = react.Element(import("goluwa/render2d/ui/widgets/property_editor.lua"))
-- what the character that is edited does and what is seen around it. All of it is only for whoever has the editor open: it is not saved, sent or a
-- step to undo, and gone when the editor is closed. How the character is held is in stage_pose.lua of the game addon
local stage = {}
local LISTENER = "stage"
local WINDOW = "StageWindow"
local DEFAULTS = {
	-- "live", "still", "rest" or "clip:" and the name of an animation
	Pose = "live",
	Playing = true,
	Speed = 1,
	-- "game", "ahead", "camera" or "point"
	Look = "game",
	Solo = false,
	-- "world", "empty", "backdrop", "fitting" or "window"
	Place = "world",
	Color = Color(0.18, 0.18, 0.18, 1),
	-- "world" or a name of stage_set.Lights
	Light = "world",
	-- in degrees
	Turn = 0,
	Power = 1,
	-- how many degrees a second the character is seen to turn
	Turntable = 0,
	-- things next to the character
	Balls = false,
	Chart = false,
	Ruler = false,
	-- how large the character is
	Measure = false,
	-- how its bones are turned on top of the pose, see stage_pose.lua
	Adjust = false,
	-- "world" or one of stage_set.Winds, and from how many degrees to the side of the front it comes
	Wind = "world",
	WindFrom = 0,
}
-- those that come with the editor, with only what is not as in DEFAULTS. View is what the camera is put in front of when one is chosen, and from
-- how many degrees to the side
local PRESETS = {
	{Name = "World"},
	{
		Name = "Fitting room",
		View = "body",
		Pose = "clip:idle_all_01",
		Look = "ahead",
		Place = "fitting",
		Color = Color(0.45, 0.42, 0.38, 1),
		Light = "front",
	},
	{
		Name = "Portrait",
		View = "face",
		Pose = "clip:idle_all_01",
		Playing = false,
		Look = "camera",
		Place = "backdrop",
		Light = "studio",
	},
	{
		Name = "Turntable",
		View = "body",
		Pose = "clip:idle_all_01",
		Look = "ahead",
		Place = "backdrop",
		Light = "studio",
		Turntable = 30,
	},
	{
		Name = "Running",
		View = "body",
		Side = 40,
		Pose = "clip:run_all_01",
		Place = "backdrop",
		Light = "studio",
	},
}
-- in place of the name of a preset when something was changed
local WINDS = {
	{Text = "The world's", Value = "world"},
	{Text = "None", Value = "still"},
	{Text = "Breeze", Value = "breeze"},
	{Text = "Strong", Value = "strong"},
	{Text = "Storm", Value = "storm"},
}
local CUSTOM = "custom"
-- shows how the character was for as long as it is held
local BEFORE_KEY = "b"
-- not the one of camera.lua for what is dragged, which goes away with that
local FACE_FOV = math.rad(25)
-- the ones that are wanted the most, if the model has them
local CLIPS = {
	{"Standing", "idle_all_01"},
	{"Walking", "walk_all"},
	{"Running", "run_all_01"},
	{"Sprinting", "run_all_02"},
	{"Crouching", "cidle_all"},
	{"Crouch walking", "cwalk_all"},
	{"Sitting", "sit_zen"},
	{"Swimming", "swimming_all"},
	{"Jumping", "jump_slam"},
}
-- how near to the point the mouse has to be, in pixels, and how much further away the wheel puts it each time
local NEAR, FURTHER = 14, 1.1
local state = table.copy(DEFAULTS)
local preset_name, own_presets, presets_version = "World", nil, 0
-- how the bodies that were edited were before, by their component
local before = table.weak("k")
local is_before, is_open = false, false
-- what the character is given
local given = {}
local held, given_to, is_editing, is_playing, point, point_grab, selection

local function get_pose()
	local player = players.GetLocal()
	return player and player:IsValid() and player.character_pose or nil
end

local function get_animator()
	local pose = get_pose()
	local driver = pose and pose.driver
	return driver and driver:IsValid() and driver.Owner.animator or nil
end

local function get_clip()
	return state.Pose:match("^clip:(.*)$")
end

local function get_camera_position()
	return render3d.GetMainCamera():GetPosition()
end

local function get_point()
	return point
end

local function changed()
	event.Call("StageChanged")
end

function stage.IsAvailable()
	return get_pose() ~= nil
end

function stage.Get(key)
	return state[key]
end

function stage.Set(key, value)
	if state[key] == value then return end

	assert(DEFAULTS[key] ~= nil, key)
	state[key] = value
	preset_name = CUSTOM

	if key == "Pose" then
		given.Cycle = 0
		-- it was for the one before
		state.Adjust = false
	end

	if key == "Look" and value == "point" then
		local animator = get_animator()
		local at = animator and Eyes.GetTargetPosition(animator.Owner)

		-- in front of the face, a bit to the side so that it is seen to turn
		if at then
			local rotation = animator.Owner.transform:GetWorldMatrix():GetRotation()
			point = at + rotation:GetForward() * 0.7 + rotation:GetRight() * 0.25
		else
			point = get_camera_position():Copy()
		end
	end

	stage.Update()
	changed()
end

local function get_presets_path()
	return vfs.GetStorageDirectory("userdata") .. "stage_presets.lua"
end

local function get_own_presets()
	if own_presets then return own_presets end

	local text = fs.read_file(get_presets_path())
	local data = text and luadata.Decode(text)
	own_presets = {}

	for _, preset in ipairs(type(data) == "table" and data or {}) do
		if type(preset.Color) == "table" then
			preset.Color = Color(preset.Color[1], preset.Color[2], preset.Color[3], 1)
		end

		if type(preset.Adjust) == "table" then
			for name, turn in pairs(preset.Adjust) do
				preset.Adjust[name] = Quat(turn[1], turn[2], turn[3], turn[4])
			end
		end

		own_presets[#own_presets + 1] = preset
	end

	return own_presets
end

local function write_own_presets()
	local data = {}

	for i, preset in ipairs(own_presets) do
		data[i] = table.shallow_copy(preset)

		if preset.Color then
			data[i].Color = {preset.Color.r, preset.Color.g, preset.Color.b}
		end

		if preset.Adjust then
			data[i].Adjust = {}

			for name, turn in pairs(preset.Adjust) do
				data[i].Adjust[name] = {turn.x, turn.y, turn.z, turn.w}
			end
		end
	end

	assert(fs.write_file(get_presets_path(), luadata.Encode(data, true)))
	presets_version = presets_version + 1
	changed()
end

local function find_preset(name)
	for _, list in ipairs{PRESETS, get_own_presets()} do
		for i, preset in ipairs(list) do
			if preset.Name == name then return preset, list, i end
		end
	end
end

function stage.GetPreset()
	return preset_name
end

function stage.IsOwnPreset(name)
	local _, list = find_preset(name)
	return list ~= nil and list == own_presets
end

-- puts the camera in front of the "face" or the whole "body", that many degrees to the side
function stage.View(what, side)
	local animator = get_animator()

	if not animator then return end

	local transform = animator.Owner.transform
	local scale = character_scale.Get(players.GetLocal()) * transform:GetScale().y * 0.75
	local center = what == "face" and Eyes.GetTargetPosition(animator.Owner) or nil
	local radius = 0.24 * scale

	if center then
		camera.fov = FACE_FOV
	else
		camera.ResetZoom()
		center, radius = transform:GetWorldPosition() + Vec3(0, 0.95 * scale, 0), 1.1 * scale
	end

	local forward = transform:GetWorldMatrix():GetRotation():GetForward()
	local yaw = math.deg(math.atan2(-forward.x, -forward.z)) + (side or 0)
	camera.ViewFromFront(center, camera.GetFramingDistance(radius), QuatDeg3(0, yaw, 0))
end

function stage.IsAdjusting()
	return drag_tool.IsActive(nil, "pose")
end

function stage.StopAdjusting()
	if stage.IsAdjusting() then drag_tool.Stop() end
end

-- the joints can be dragged from then on, on top of the pose it has
function stage.StartAdjusting()
	local pose = get_pose()
	local driver = pose and pose.driver

	if is_playing or not (driver and driver:IsValid()) then return end

	-- the game goes on moving it otherwise
	if state.Pose == "live" then stage.Set("Pose", "still") end

	drag_tool.Start(
		pose_target.New(
			driver,
			{
				Get = function()
					return state.Adjust or {}
				end,
				Set = function(turns)
					stage.Set("Adjust", next(turns) and turns or false)
				end,
			}
		),
		{NoHistory = true}
	)
	changed()
end

function stage.ApplyPreset(name)
	local preset = find_preset(name)

	if not preset then return end

	stage.StopAdjusting()
	given.Spin = nil
	-- what is adjusted goes with it
	stage.Set("Pose", preset.Pose or DEFAULTS.Pose)

	for key, default in pairs(DEFAULTS) do
		local value = preset[key]

		if value == nil then value = default end

		stage.Set(key, value)
	end

	preset_name = name

	if preset.View then stage.View(preset.View, preset.Side) end

	changed()
end

-- as it is now, under a name that takes the place of an own one that is there
function stage.SavePreset(name)
	local preset = {Name = name}

	for key, default in pairs(DEFAULTS) do
		if state[key] ~= default then preset[key] = state[key] end
	end

	local _, list, i = find_preset(name)
	assert(list ~= PRESETS, "that is one of the editor's")
	list = get_own_presets()
	list[i or #list + 1] = preset
	preset_name = name
	write_own_presets()
end

function stage.DeletePreset(name)
	if not stage.IsOwnPreset(name) then return end

	local _, list, i = find_preset(name)
	table.remove(list, i)
	preset_name = CUSTOM
	write_own_presets()
end

local function get_body()
	local animator = get_animator()
	return animator and animator.Owner.dressed_body or nil
end

-- what the character is compared with is how it is now
function stage.RememberBefore()
	local body = get_body()

	if body then before[body] = body:GetParts() end
end

function stage.IsBefore()
	return is_before
end

function stage.ShowBefore(show)
	local body = get_body()

	if show and (not body or drag_tool.GetGrab()) then return end

	if is_before == show then return end

	is_before = show

	for other in pairs(before) do
		if other:IsValid() then
			other:SetCompared(show and other == body and before[other] or nil)
		end
	end

	changed()
end

function stage.GetCycle()
	return given.Cycle or 0
end

function stage.SetCycle(cycle)
	given.Cycle = cycle
	changed()
end

function stage.GetPoint()
	return point
end

function stage.SetPoint(position)
	point = position
end

-- while something of the character is dragged it does not move
function stage.SetEditing(editing)
	is_editing = editing
	stage.Update()
end

-- while the game has the controls the character is the game's
function stage.SetPlaying(playing)
	if playing then stage.StopAdjusting() end

	is_playing = playing
	stage.Update()
end

function stage.SetSelection(entity)
	selection = entity
	stage.Update()
end

function stage.Reset()
	stage.StopAdjusting()
	stage.ShowBefore(false)
	state = table.copy(DEFAULTS)
	given = {}
	preset_name = "World"
	point, point_grab = nil, nil
	stage.Update()
	changed()
end

function stage.Update()
	local clip = get_clip()
	given.Pose = clip and "clip" or state.Pose
	given.Clip = clip

	if is_editing and given.Pose == "live" then given.Pose = "still" end

	given.Playing = state.Playing and not is_editing
	given.Speed = state.Speed
	given.Adjust = state.Adjust or nil
	given.Look = state.Look == "camera" and
		get_camera_position or
		state.Look == "point" and
		get_point or
		state.Look == "ahead" and
		"ahead" or
		nil
	local pose = get_pose()
	local wanted = not is_playing and
		(
			given.Pose ~= "live" or
			given.Look ~= nil
		)
		and
		given or
		nil

	if given_to and given_to ~= pose and given_to:IsValid() then
		given_to:SetStage(nil)
		held = nil
	end

	-- not one that something else has at rest
	if pose and (wanted ~= held or wanted or given_to ~= pose) then
		if wanted or held then pose:SetStage(wanted) end
	end

	given_to, held = pose, wanted
	local driver = pose and pose.driver
	local body = is_open and get_body()

	if body and not before[body] then before[body] = body:GetParts() end

	if is_playing and is_before then stage.ShowBefore(false) end

	state.Spin = given.Spin
	stage_set.Update(
		not is_playing and
			(
				state.Place ~= "world" or
				state.Light ~= "world" or
				state.Turn ~= 0 or
				state.Balls or
				state.Chart or
				state.Ruler or
				state.Wind ~= "world"
			)
			and
			state or
			nil,
		players.GetLocal(),
		driver and driver:IsValid() and driver.Owner or nil
	)
	Visual.SetSolo(
		state.Solo and not is_playing and selection and selection:IsValid() and selection or nil,
		stage_set.GetRoot()
	)
end

-- what it can be, for the list of poses
function stage.GetPoses()
	local out = {
		{Text = "Live", Value = "live"},
		{Text = "Still", Value = "still"},
		{Text = "T-pose", Value = "rest"},
	}
	local animator = get_animator()
	local skeleton = animator and animator.skeleton

	if not skeleton then return out end

	local seen = {}

	for _, clip in ipairs(CLIPS) do
		if skeleton.ClipsByName[clip[2]] then
			seen[clip[2]] = true
			out[#out + 1] = {Text = clip[1], Value = "clip:" .. clip[2]}
		end
	end

	local names = {}

	for _, clip in ipairs(skeleton.Clips) do
		if not seen[clip.Name] then
			seen[clip.Name] = true
			names[#names + 1] = clip.Name
		end
	end

	table.sort(names)

	for _, name in ipairs(names) do
		out[#out + 1] = {Text = name, Value = "clip:" .. name}
	end

	return out
end

local LOOKS = {
	{Text = "As in the game", Value = "game"},
	{Text = "Straight ahead", Value = "ahead"},
	{Text = "The camera", Value = "camera"},
	{Text = "A point", Value = "point"},
}

local PLACES = {
	{Text = "The world", Value = "world"},
	{Text = "Empty", Value = "empty"},
	{Text = "Backdrop", Value = "backdrop"},
	{Text = "Fitting room", Value = "fitting"},
	{Text = "Room with a window", Value = "window"},
}
local LIGHTS = {
	{Text = "The world's", Value = "world"},
	{Text = "Studio", Value = "studio"},
	{Text = "From the front", Value = "front"},
	{Text = "From the side", Value = "side"},
	{Text = "From above", Value = "above"},
	{Text = "From behind", Value = "behind"},
}

local function get_items()
	local function row(key, text, kind, extra)
		local node = {
			Key = key,
			Text = text,
			Type = kind,
			Value = stage.Get(key),
			GetValue = ||->stage.Get(key),
			OnChange = |_,value|->stage.Set(key, value),
		}

		for name, value in pairs(extra or {}) do
			node[name] = value
		end

		return node
	end

	local items = {row("Pose", "pose", "enum", {Options = stage.GetPoses()})}

	if get_clip() then
		items[#items + 1] = row("Playing", "playing", "boolean")
		items[#items + 1] = row(
			"Speed",
			"speed",
			"number",
			{Min = 0.05, Max = 2, Step = 0.05, Precision = 2, ShowSlider = true}
		)
		items[#items + 1] = row(
			"Cycle",
			"time",
			"number",
			{
				Min = 0,
				Max = 1,
				Step = 0.01,
				Precision = 2,
				ShowSlider = true,
				Value = stage.GetCycle(),
				GetValue = stage.GetCycle,
				-- whoever looks for a moment wants it to stay there
				OnChange = |_,value|-> do
					stage.Set("Playing", false)
					stage.SetCycle(value)
				end,
			}
		)
	end

	local is_adjusting = stage.IsAdjusting()
	items[#items + 1] = {
		Key = "Adjusting",
		Text = "drag the joints",
		Type = "action",
		ButtonText = is_adjusting and "Stop adjusting" or "Adjust this pose",
		OnAction = is_adjusting and stage.StopAdjusting or stage.StartAdjusting,
	}

	if state.Adjust then
		items[#items + 1] = {
			Key = "Unadjust",
			Text = "without that",
			Type = "action",
			ButtonText = "Reset",
			OnAction = ||->stage.Set("Adjust", false),
		}
	end

	items[#items + 1] = row("Look", "looks at", "enum", {Options = LOOKS, Searchable = false})
	local view = {row("Place", "place", "enum", {Options = PLACES, Searchable = false})}

	if state.Place ~= "world" then
		view[#view + 1] = row("Color", "color", "color")
	end

	view[#view + 1] = row("Light", "light", "enum", {Options = LIGHTS, Searchable = false})
	view[#view + 1] = row(
		"Turn",
		"turn the light",
		"number",
		{Min = -180, Max = 180, Step = 1, Precision = 0, ShowSlider = true}
	)

	if state.Light ~= "world" then
		view[#view + 1] = row(
			"Power",
			"brightness",
			"number",
			{Min = 0, Max = 4, Step = 0.05, Precision = 2, ShowSlider = true}
		)
	end

	view[#view + 1] = row("Wind", "wind", "enum", {Options = WINDS, Searchable = false})

	if state.Wind ~= "world" and state.Wind ~= "still" then
		view[#view + 1] = row(
			"WindFrom",
			"wind from",
			"number",
			{Min = -180, Max = 180, Step = 1, Precision = 0, ShowSlider = true}
		)
	end

	view[#view + 1] = row("Solo", "only the selected", "boolean")
	view[#view + 1] = row(
		"Turntable",
		"turntable",
		"number",
		{Min = -90, Max = 90, Step = 1, Precision = 0, ShowSlider = true}
	)
	local next_to = {
		row("Balls", "gray and mirror ball", "boolean"),
		row("Chart", "color chart", "boolean"),
		row("Ruler", "ruler", "boolean"),
		row("Measure", "measures", "boolean"),
	}
	local presets = {{Text = "Own settings", Value = CUSTOM}}

	for _, list in ipairs{PRESETS, get_own_presets()} do
		for _, preset in ipairs(list) do
			presets[#presets + 1] = {Text = preset.Name, Value = preset.Name}
		end
	end

	local general = {
		{
			Key = "Preset",
			Text = "preset",
			Type = "enum",
			Options = presets,
			Searchable = false,
			Value = preset_name,
			GetValue = stage.GetPreset,
			OnChange = |_,value|->stage.ApplyPreset(value),
		},
		{
			Key = "Save",
			Text = "as it is now",
			Type = "action",
			ButtonText = "Save as preset",
			OnAction = ||->name_prompt{
				Title = "SAVE STAGE AS PRESET",
				Text = stage.IsOwnPreset(preset_name) and preset_name or "",
				Validate = |text|-> do
					if text == "" or text == CUSTOM then return "a name" end

					if find_preset(text) and not stage.IsOwnPreset(text) then
						return "that is one of the editor's"
					end
				end,
				OnSubmit = |text|->stage.SavePreset(text),
			},
		},
	}

	if stage.IsOwnPreset(preset_name) then
		general[#general + 1] = {
			Key = "Delete",
			Text = "this preset",
			Type = "action",
			ButtonText = "Delete",
			OnAction = ||->stage.DeletePreset(preset_name),
		}
	end

	general[#general + 1] = {
		Key = "Reset",
		Text = "as it was",
		Type = "action",
		ButtonText = "Reset",
		OnAction = ||->stage.Reset(),
	}
	local groups = {
		{Key = "stage", Text = "stage", Children = general},
		{Key = "character", Text = "character", Children = items},
		{Key = "view", Text = "what is seen", Children = view},
		{Key = "next_to", Text = "next to the character", Children = next_to},
	}

	if get_body() then
		groups[#groups + 1] = {
			Key = "compare",
			Text = "before and after",
			Children = {
				{
					Key = "Before",
					Text = "before (hold B)",
					Type = "boolean",
					Value = is_before,
					GetValue = stage.IsBefore,
					OnChange = |_,value|->stage.ShowBefore(value),
				},
				{
					Key = "Remember",
					Text = "before is",
					Type = "action",
					ButtonText = "How it is now",
					OnAction = stage.RememberBefore,
				},
			},
		}
	end

	return groups
end

local StageWindow = react.Component(
	|props|-> do
		local editor = react.UseRef(nil)
		-- there are other rows for another pose, and other poses for another model
		local rows = react.UsePoll(
			||-> do
				local animator = get_animator()
				local skeleton = animator and animator.skeleton
				return tostring(get_clip() ~= nil) .. tostring(stage.IsAdjusting()) .. tostring(state.Adjust ~= false) .. state.Wind .. tostring(state.Place ~= "world") .. tostring(state.Light ~= "world") .. tostring(get_body() ~= nil) .. tostring(stage.IsOwnPreset(preset_name)) .. presets_version .. "/" .. (skeleton and #skeleton.Clips or 0)
			end,
			0.2
		)

		react.UseEvent(
			"StageChanged",
			||-> do
				if not editor.current then return end

				for _, key in ipairs{
					"Pose",
					"Playing",
					"Speed",
					"Cycle",
					"Look",
					"Place",
					"Color",
					"Light",
					"Turn",
					"Power",
					"Solo",
					"Turntable",
					"Balls",
					"Chart",
					"Ruler",
					"Measure",
					"Wind",
					"WindFrom",
					"Preset",
					"Before",
				} do
					editor.current:RefreshValueForKey(key)
				end
			end
		)

		react.UseEvent(
			"Update",
			||-> do
				if editor.current and get_clip() and state.Playing then
					editor.current:RefreshValueForKey("Cycle")
				end
			end
		)

		return Window{
			Title = "STAGE",
			Name = "stage",
			Size = Vec2(330, 500),
			Position = Vec2(Panel.World.transform:GetSize().x - 350, 60),
			Padding = "none",
			OnClose = |self|->self:Remove(),
		}{
			ScrollablePanel{ScrollX = false, ScrollY = true, layout = {GrowWidth = 1, GrowHeight = 1}}{
				PropertyEditor{
					Key = rows,
					Ref = editor,
					Items = get_items(),
					KeyWidth = 140,
					layout = {GrowWidth = 1, FitWidth = false},
				},
			},
		}
	end
)
local window

function stage.Open()
	window = react.OpenWindow(WINDOW, StageWindow, {})
	return window
end

function stage.IsOpen()
	return window ~= nil and window:IsValid()
end

-- an editor is opened, with the window of the stage or without
function stage.Begin(with_window)
	is_open = true

	if with_window then stage.Open() end
end

-- whether an editor is open
function stage.IsEditing()
	return is_open
end

-- the editor is closed
function stage.Close()
	if stage.IsOpen() then window:Remove() end

	window, selection, is_editing, is_playing = nil, nil, nil, nil
	stage.Reset()
	before = table.weak("k")
	is_open = false
end

local is_key_before = false

local function to_screen(position)
	local width, height = render2d.GetSize()
	return render3d.GetMainCamera():WorldPositionToScreenUnjittered(position, width, height, true)
end

local function is_in_front(position)
	local cam = render3d.GetMainCamera()
	return (position - cam:GetPosition()):Dot(cam:GetRotation():GetForward()) > 0.05
end

local function has_point()
	return state.Look == "point" and point ~= nil and not is_playing
end

local function is_over_point(position)
	if not has_point() or not is_in_front(point) then return false end

	local below = MouseInput.GetHoveredObject()

	if below and below:IsValid() and not desktop.IsBackdrop(below) then return false end

	return (to_screen(point) - position):GetLength() <= NEAR
end

-- to where the mouse is, as far away as it was
function stage.MovePoint(position)
	local width, height = render2d.GetSize()
	local cam = render3d.GetMainCamera()
	local way, ahead = cam:ScreenToWorldDirection(position, width, height), cam:GetRotation():GetForward()
	point = cam:GetPosition() + way * (point_grab.depth / way:Dot(ahead))
end

-- the camera goes around the character and all that is around it goes along, so the character is what seems to turn
local function update_turntable(dt)
	local animator = get_animator()

	if state.Turntable == 0 or is_playing or is_editing or not animator then return end

	local degrees = state.Turntable * dt
	local rotation, center = QuatDeg3(0, degrees, 0), animator.Owner.transform:GetWorldPosition()
	camera.position = center + rotation:VecMul(camera.position - center)
	camera.rotation = (rotation * camera.rotation):GetNormalized()
	given.Spin = ((given.Spin or 0) + degrees) % 360
end

event.AddListener("Update", LISTENER, function(dt)
	update_turntable(dt)

	-- it is let go where nothing hears of it, as in another window
	if is_key_before and not input.IsKeyDown(BEFORE_KEY) then
		is_key_before = false
		stage.ShowBefore(false)
	end

	if
		not is_open and
		not stage.IsOpen() and
		not held and
		not state.Solo and
		not stage_set.GetRoot() and
		state.Turn == 0
	then
		return
	end

	stage.Update()

	if not point_grab then return end

	if not has_point() then
		point_grab = nil
		return
	end

	stage.MovePoint(system.GetWindow():GetMousePosition() + point_grab.offset)
end)

event.AddListener(
	"WindowMouseInput",
	LISTENER,
	function(win, button, press)
		if not has_point() then return end

		if point_grab then
			if button == "button_1" then
				if not press then point_grab = nil end

				return true
			elseif button == "mwheel_up" or button == "mwheel_down" then
				if press then
					point_grab.depth = math.clamp(point_grab.depth * (button == "mwheel_up" and FURTHER or 1 / FURTHER), 0.1, 100)
				end

				return true
			end

			return
		end

		local position = system.GetWindow():GetMousePosition()

		if button == "button_1" and press and is_over_point(position) then
			local cam = render3d.GetMainCamera()
			point_grab = {
				depth = (point - cam:GetPosition()):Dot(cam:GetRotation():GetForward()),
				offset = to_screen(point) - position,
			}
			return true
		end
	end,
	{priority = 110}
)

event.AddListener("KeyInput", LISTENER, function(key, press)
	if key ~= BEFORE_KEY or not press or not is_open or is_playing then return end

	if input.IsControlDown() or input.IsAltDown() then return end

	local focused = objects:GetFocusedObject()

	if focused:IsValid() and (focused.text ~= nil or focused.Name == "TextEdit") then
		return
	end

	if not get_body() then return end

	if not is_before then
		is_key_before = true
		stage.ShowBefore(true)
	end

	return true
end)

local function draw_measures(measures)
	local font = theme.active:GetFont("body", "M")

	local used = {}

	for _, entry in ipairs(measures) do
		local last, right, is_seen = nil, nil, true

		for _, point in ipairs(entry.points) do
			if not is_in_front(point) then
				is_seen = false

				break
			end
		end

		if is_seen then
			render2d.SetTexture(nil)

			for _, point in ipairs(entry.points) do
				local at = to_screen(point)

				if last then
					render2d.SetColor(0, 0, 0, 0.5)
					render2d.DrawLine(last.x, last.y, at.x, at.y, 4)
					render2d.SetColor(entry.is_tape and 1 or 0.4, 0.8, entry.is_tape and 0.3 or 1, 1)
					render2d.DrawLine(last.x, last.y, at.x, at.y, 2)
				end

				last = at

				if not right or at.x > right.x then right = at end
			end

			local text = ("%s %.0f cm"):format(entry.text, entry.centimeters)
			local x, y = right.x + 8, right.y - 8
			local width, height = font:GetTextSize(text)
			local is_free

			-- under those that are there already
			repeat
				is_free = true

				for _, box in ipairs(used) do
					if
						x < box[1] + box[3] and
						box[1] < x + width and
						math.abs(y - box[2]) < height
					then
						y, is_free = box[2] + height + 1, false
					end
				end
			until is_free

			used[#used + 1] = {x, y, width}
			render2d.SetColor(0, 0, 0, 0.8)
			font:DrawText(text, x + 1, y + 1)
			render2d.SetColor(1, 1, 1, 1)
			font:DrawText(text, x, y)
		end
	end
end

event.AddListener("Draw2D", LISTENER, function()
	if is_open and (is_before or state.Ruler) then
		local small, large = theme.active:GetFont("body", "M"), theme.active:GetFont("body", "XL")

		local function write(text, x, y, font)
			render2d.SetTexture(nil)
			render2d.SetColor(0, 0, 0, 0.8)
			font:DrawText(text, x + 1, y + 1)
			render2d.SetColor(1, 1, 1, 1)
			font:DrawText(text, x, y)
		end

		if not is_playing then
			stage_set.EachMark(function(text, position)
				if is_in_front(position) then
					local at = to_screen(position)
					write(text, at.x + 6, at.y - 8, small)
				end
			end)
		end

		if is_before then write("before", render2d.GetSize() / 2, 40, large) end
	end

	if is_open and state.Measure and not is_playing then
		local animator = get_animator()

		if animator then
			draw_measures(stage_measure.Get(animator.Owner, stage_set.GetScale(players.GetLocal(), animator.Owner)))
		end
	end

	if stage.IsAdjusting() then
		local under = drag_tool.GetGrab() or drag_tool.GetHovered()

		drag_tool.GetTarget():EachJoint(function(joint, position)
			if is_in_front(position) then
				local at = to_screen(position)
				local is_lit = under and under.joint == joint
				local size = is_lit and 6 or 4
				render2d.SetTexture(nil)
				render2d.SetColor(0, 0, 0, 0.7)
				render2d.DrawRect(at.x - size - 1, at.y - size - 1, size * 2 + 2, size * 2 + 2)
				render2d.SetColor(1, is_lit and 0.75 or 0.9, is_lit and 0.3 or 1, 1)
				render2d.DrawRect(at.x - size, at.y - size, size * 2, size * 2)
			end
		end)
	end

	if not has_point() or not is_in_front(point) then return end

	local at = to_screen(point)
	local lit = point_grab or is_over_point(system.GetWindow():GetMousePosition())
	local size = lit and 9 or 7
	render2d.SetTexture(nil)

	for _, line in ipairs{{4, 0, 0, 0, 0.5}, {2, 1, lit and 0.75 or 0.9, lit and 0.3 or 1, 1}} do
		render2d.SetColor(line[2], line[3], line[4], line[5])
		render2d.DrawLine(at.x - size, at.y, at.x, at.y - size, line[1])
		render2d.DrawLine(at.x, at.y - size, at.x + size, at.y, line[1])
		render2d.DrawLine(at.x + size, at.y, at.x, at.y + size, line[1])
		render2d.DrawLine(at.x, at.y + size, at.x - size, at.y, line[1])
	end

	if lit then
		local font = theme.active:GetFont("body", "M")
		local text = point_grab and "the wheel moves it away and closer" or "looks here"
		render2d.SetColor(0, 0, 0, 0.8)
		font:DrawText(text, at.x + 15, at.y + 13)
		render2d.SetColor(1, 1, 1, 1)
		font:DrawText(text, at.x + 14, at.y + 12)
	end
end)

return stage
