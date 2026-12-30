-- drags places of a model in the view to change what a component has: the shape of a face, or its expression. What is dragged and what that changes is
-- up to a target (flex_target.lua, lua/body/shape_target.lua), here is the mouse, what is drawn, and that each drag can be undone.
-- Drag: moves what is held, the wheel turns it. Shift and control are for the target. Right click: resets that place.
--
-- A target has component, and
--	IsValid(), GetFocus() where to look at in the world, Update() each frame. It can have Radius, how much around that is to be seen, that of a
--		face without it. AnySelection for one that goes on when another entity is selected
--	Press(ray, options) a grab or nil, options are {Split, Single}
--	Hover(ray, last) nil or {at, text} or {at, ways = {{text, way}}}, last is what it returned before. It can have
--		Update() and Cancel() if it takes a while to know
--	ResetAt(ray, options, done) calls done with a name once a place is reset
--	Snapshot() what there is to undo, Restore(snapshot), IsSame(a, b)
-- and a grab has at, where it is in the world, and
--	IsValid(), Move(goal, ray), Release(), GetName() of what it changed, GetTexts()
--	Turn(radians, origin) and ring, a list of {from, to} in the world, if it can be turned
-- A ray is {origin, direction}, in the world
local Vec2 = import("goluwa/structs/vec2.lua")
local event = import("goluwa/event.lua")
local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local objects = import("goluwa/objects/objects.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local drag_tool = {}
local LISTENER = "drag_tool"
-- how far the wheel turns what is held each time, and at most, in degrees
local TURN, MOST_TURN = 3, 60
local LINE, MOST_TEXTS = 18, 8
local target, config, grab, hovered, start, reset_press

local function get_ray(position)
	local width, height = render2d.GetSize()
	local cam = render3d.GetMainCamera()
	return {
		origin = cam:GetPosition(),
		direction = cam:ScreenToWorldDirection(position, width, height),
	}
end

local function get_options()
	return {Split = input.IsKeyDown("left_shift"), Single = input.IsKeyDown("left_control")}
end

local function is_over_panel()
	local below = MouseInput.GetHoveredObject()
	return below and below:IsValid() and not desktop.IsBackdrop(below)
end

-- the rows of the component have a button that says whether it is on
local function changed(component)
	if component and component:IsValid() then
		objects.NotifyPropertyListeners(component, {var_name = "DynamicProperties"})
	end

	event.Call("DragToolChanged", target ~= nil)
end

local function record(name, before)
	if config.NoHistory then return end

	local after = target:Snapshot()

	if target:IsSame(before, after) then return end

	local editor_history = import("lua/editor_history.lua")
	local what = target
	editor_history.Begin(name)

	editor_history.RecordProperty(
		target.component,
		{var_name = target.Property},
		before,
		after,
		function(component, _, value)
			what:Restore(value, component)
		end
	)

	editor_history.End()
end

local function forget_hovered()
	if hovered and hovered.Cancel then hovered:Cancel() end

	hovered = nil
end

-- no_record is for when what it was changed from is gone
local function let_go(no_record)
	local held = grab
	grab = nil

	if not held then return end

	held:Release()

	if target:IsValid() and not no_record then
		record(held:GetName(), held.before)
	end
end

-- config can have NoHistory, for what is no editor
function drag_tool.Start(new_target, new_config)
	drag_tool.Stop()
	target, config = new_target, new_config or {}
	start = target:Snapshot()
	import("lua/gizmo.lua").SetHidden(true)
	changed(target.component)
end

-- returns whether there was something to stop
function drag_tool.Stop()
	if not target then return false end

	let_go()
	forget_hovered()
	local component = target.component
	target, config, start = nil, nil, nil
	import("lua/gizmo.lua").SetHidden(false)
	changed(component)
	return true
end

-- goes back to how it was when it was started
function drag_tool.Reset()
	if not target then return end

	let_go()
	local before = target:Snapshot()
	target:Restore(start, target.component)
	record("reset " .. target.Name, before)
end

-- for a button of the component: starts with what new returns, or stops if it is on for it. name is that of the target, for a component that has more
-- than one
function drag_tool.Toggle(component, new, name)
	if drag_tool.IsActive(component, name) then return drag_tool.Stop() end

	-- as if it was selected, whatever was going on with another
	drag_tool.Start(new(component))
end

-- the rows of a component with the buttons for it. info has the text of the row, that of the button when it is off, the key that both rows
-- have the end of, and new and name, see Toggle
function drag_tool.AddRows(out, component, info)
	local is_active = drag_tool.IsActive(component, info.name)
	out[#out + 1] = {
		var_name = info.text,
		key = "Edit" .. info.key,
		type = "action",
		button_text = is_active and "Stop editing" or info.button,
		is_active = function(component)
			return drag_tool.IsActive(component, info.name)
		end,
		action = function(component)
			drag_tool.Toggle(component, info.new, info.name)
		end,
	}

	if is_active then
		out[#out + 1] = {
			var_name = "as it was before",
			key = "Reset" .. info.key,
			type = "action",
			button_text = "Reset",
			action = function()
				drag_tool.Reset()
			end,
		}
	end
end

function drag_tool.IsActive(component, name)
	return target ~= nil and
		(
			component == nil or
			target.component == component
		)
		and
		(
			name == nil or
			target.Name == name
		)
end

function drag_tool.GetTarget()
	return target
end

function drag_tool.GetGrab()
	return grab
end

function drag_tool.GetHovered()
	return hovered
end

-- whether a click or the wheel is for this
function drag_tool.IsBusy()
	return grab ~= nil or hovered ~= nil
end

-- where the camera goes around, nil if it is not on
function drag_tool.GetFocus()
	return target and target:IsValid() and target:GetFocus() or nil
end

-- another entity is edited
function drag_tool.SetEntity(entity)
	if
		target and
		(
			not target.component:IsValid() or
			not target.AnySelection and
			target.component.Owner ~= entity
		)
	then
		drag_tool.Stop()
	end
end

function drag_tool.Press(position, options)
	forget_hovered()
	local ray = get_ray(position)
	local before = target:Snapshot()
	grab = target:Press(ray, options or get_options())

	if not grab then return false end

	local cam = render3d.GetMainCamera()
	grab.before, grab.turned = before, 0
	-- it is moved along with the mouse at the depth it was taken, from where it was taken
	grab.normal = cam:GetRotation():GetForward()
	grab.depth = (grab.at - ray.origin):Dot(grab.normal)
	grab.grip = grab.at - (
			ray.origin + ray.direction * (
				grab.depth / ray.direction:Dot(grab.normal)
			)
		)
	return true
end

function drag_tool.Move(position)
	if not grab then return end

	-- the model was made again
	if not grab:IsValid() then return let_go() end

	local ray = get_ray(position)
	grab.goal = ray.origin + ray.direction * (
			grab.depth / ray.direction:Dot(grab.normal)
		) + grab.grip
	grab:Move(grab.goal, ray)
end

-- turns what is held by some degrees, clockwise as it is seen
function drag_tool.Turn(degrees)
	if not (grab and grab.Turn) then return end

	local turned = math.clamp(grab.turned + degrees, -MOST_TURN, MOST_TURN)

	if grab:Turn(math.rad(turned), render3d.GetMainCamera():GetPosition()) then
		grab.turned = turned
	end
end

function drag_tool.Release()
	let_go()
end

function drag_tool.ResetAt(position, options)
	forget_hovered()
	local before, what = target:Snapshot(), target

	target:ResetAt(get_ray(position), options or get_options(), function(name)
		if target == what then record("reset " .. name, before) end
	end)
end

function drag_tool.Hover(position)
	local new = target:Hover(get_ray(position), hovered)

	if new ~= hovered then
		forget_hovered()
		hovered = new
	end
end

event.AddListener("Update", LISTENER, function()
	if not target then return end

	if not target:IsValid() then
		drag_tool.Stop()
		return
	end

	target:Update()

	if hovered and hovered.Update then hovered:Update() end

	-- whoever tests it says where the mouse is
	if drag_tool.held then return end

	local position = system.GetWindow():GetMousePosition()

	if grab then
		drag_tool.Move(position)
	elseif
		is_over_panel() or
		system.GetWindow():GetMouseTrapped() or
		input.IsMouseDown("button_1") or
		input.IsMouseDown("button_2") or
		input.IsMouseDown("button_3")
	then
		forget_hovered()
	else
		local eye = render3d.GetMainCamera():GetPosition()

		-- it takes a while, and nothing changes as long as the mouse and the camera are still
		if
			not hovered or
			hovered.mouse ~= position or
			(
				hovered.eye - eye
			):GetLength() > 0
		then
			drag_tool.Hover(position)

			if hovered then hovered.mouse, hovered.eye = position:Copy(), eye:Copy() end
		end
	end
end)

event.AddListener(
	"WindowMouseInput",
	LISTENER,
	function(_, button, press)
		if not target then return end

		if grab then
			if button == "button_1" then
				if not press then let_go() end

				return true
			elseif button == "mwheel_up" or button == "mwheel_down" then
				if press then drag_tool.Turn(button == "mwheel_up" and TURN or -TURN) end

				return true
			end

			return
		end

		if is_over_panel() or system.GetWindow():GetMouseTrapped() then return end

		local position = system.GetWindow():GetMousePosition()

		if button == "button_1" and press then
			if drag_tool.Press(position) then return true end
		elseif button == "button_2" then
			-- one that moves is the zoom of the camera
			if press then
				reset_press = hovered and position:Copy() or nil
			else
				local pressed_at = reset_press
				reset_press = nil

				if pressed_at and (position - pressed_at):GetLength() <= 4 then
					drag_tool.ResetAt(position)
					return true
				end
			end
		end
	end,
	{priority = 100}
)

-- what is held was changed under it
event.AddListener("HistoryApplied", LISTENER, function()
	if target then let_go(true) end
end)

local function to_screen(position)
	local width, height = render2d.GetSize()
	return render3d.GetMainCamera():WorldPositionToScreenUnjittered(position, width, height, true)
end

local function draw_line(a, b, width, r, g, b_, alpha)
	render2d.SetTexture(nil)
	render2d.SetColor(0, 0, 0, alpha * 0.5)
	render2d.DrawLine(a.x, a.y, b.x, b.y, width + 2)
	render2d.SetColor(r, g, b_, alpha)
	render2d.DrawLine(a.x, a.y, b.x, b.y, width)
end

local function draw_cross(at, size)
	draw_line(at - Vec2(size, 0), at + Vec2(size, 0), 2, 1, 1, 1, 1)
	draw_line(at - Vec2(0, size), at + Vec2(0, size), 2, 1, 1, 1, 1)
end

local function draw_text(text, at, line, bright)
	local font = theme.active:GetFont("body", "M")
	local x, y = at.x + 16, at.y + 14 + line * LINE
	render2d.SetColor(0, 0, 0, 0.8)
	font:DrawText(text, x + 1, y + 1)
	render2d.SetColor(1, 1, 1, bright and 1 or 0.75)
	font:DrawText(text, x, y)
end

event.AddListener("Draw2D", LISTENER, function()
	if grab then
		local at = to_screen(grab.at)

		-- how far it is from where it is pulled
		if grab.goal then
			draw_line(at, to_screen(grab.goal), 1, 1, 0.6, 0.2, 0.9)
		end

		draw_cross(at, 5)

		-- those around it, and where they would be if it was turned as it should be
		for _, pair in ipairs(grab.ring or {}) do
			local a = to_screen(pair[1])
			draw_line(a, to_screen(pair[2]), 1, 1, 0.6, 0.2, 0.9)
			draw_line(a - Vec2(1, 0), a + Vec2(1, 0), 2, 0.4, 0.8, 1, 0.8)
		end

		local line = 0

		if grab.turned ~= 0 then
			draw_text(("turn %d degrees"):format(grab.turned), at, 0, true)
			line = 1
		end

		for i, text in ipairs(grab:GetTexts()) do
			if i > MOST_TEXTS then break end

			draw_text(text, at, line, true)
			line = line + 1
		end
	elseif hovered then
		local at = to_screen(hovered.at)
		draw_cross(at, 3)

		if hovered.text then draw_text(hovered.text, at, 0, true) end

		for i, entry in ipairs(hovered.ways or {}) do
			-- which way it goes there
			draw_line(at, to_screen(hovered.at + entry.way), 1, 0.4, 0.8, 1, i == 1 and 1 or 0.6)
			draw_text(entry.text, at, i - 1, i == 1)
		end
	end
end)

return drag_tool
