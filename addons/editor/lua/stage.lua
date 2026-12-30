local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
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
local Window = react.Element(import("goluwa/render2d/ui/widgets/window.lua"))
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
	-- "world", "empty" or "backdrop"
	Place = "world",
	Color = Color(0.18, 0.18, 0.18, 1),
	-- "world" or a name of stage_set.Lights
	Light = "world",
	-- in degrees
	Turn = 0,
	Power = 1,
}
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

	if key == "Pose" then given.Cycle = 0 end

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
	is_playing = playing
	stage.Update()
end

function stage.SetSelection(entity)
	selection = entity
	stage.Update()
end

function stage.Reset()
	state = table.copy(DEFAULTS)
	given = {}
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
	stage_set.Update(
		not is_playing and
			(
				state.Place ~= "world" or
				state.Light ~= "world" or
				state.Turn ~= 0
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

	view[#view + 1] = row("Solo", "only the selected", "boolean")
	view[#view + 1] = {
		Key = "Reset",
		Text = "as it was",
		Type = "action",
		ButtonText = "Reset",
		OnAction = ||->stage.Reset(),
	}
	return {
		{Key = "character", Text = "character", Children = items},
		{Key = "view", Text = "what is seen", Children = view},
	}
end

local StageWindow = react.Component(
	|props|-> do
		local editor = react.UseRef(nil)
		-- there are other rows for another pose, and other poses for another model
		local rows = react.UsePoll(
			||-> do
				local animator = get_animator()
				local skeleton = animator and animator.skeleton
				return tostring(get_clip() ~= nil) .. tostring(state.Place ~= "world") .. tostring(state.Light ~= "world") .. (skeleton and #skeleton.Clips or 0)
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
			Size = Vec2(330, 330),
			Position = Vec2(Panel.World.transform:GetSize().x - 350, 60),
			Padding = "none",
			OnClose = |self|->self:Remove(),
		}{
			PropertyEditor{
				Key = rows,
				Ref = editor,
				Items = get_items(),
				KeyWidth = 120,
				layout = {GrowWidth = 1, FitWidth = false},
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

-- the editor is closed
function stage.Close()
	if stage.IsOpen() then window:Remove() end

	window, selection, is_editing, is_playing = nil, nil, nil, nil
	stage.Reset()
end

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

event.AddListener("Update", LISTENER, function()
	if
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

event.AddListener("Draw2D", LISTENER, function()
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
