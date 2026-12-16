-- The look editor: the chain of post/look.lua along the bottom, the steps that can be added on the left, the settings
-- of the selected one on the right and the finished picture in the middle. It is opened from the desktop's Look button.
-- While it is open ctrl+e hides it and shows it again, hidden the game is played as usual, closed ctrl+e is the game's. Clicking the picture takes the mouse to move around, escape gives it back. In overlay mode the
-- picture fills the screen and the editor is drawn over it.
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local input = import("goluwa/input.lua")
local event = import("goluwa/event.lua")
local commands = import("goluwa/cli/commands.lua")
local grade = import("goluwa/render3d/post/grade.lua")
local filters = import("goluwa/render3d/post/filters.lua")
local look = import("goluwa/render3d/post/look.lua")
local HEADER_HEIGHT = 40
local LIBRARY_WIDTH = 210
local INSPECTOR_WIDTH = 340
local STRIP_HEIGHT = 150
local CHIP_WIDTH = 118
local CHIP_GAP = 6
local TONEMAP_WIDTH = 96
local LABEL_HEIGHT = 18
local DRAG_DISTANCE = 6
local CELL_WIDTH = 150
local CELL_HEIGHT = 24
local STAGE_NAMES = {engine = "Settings", pre = "Pre-tonemap", post = "Post-tonemap"}
local STAGE_COLORS = {
	engine = Color(0.55, 0.72, 0.42, 1),
	pre = Color(0.91, 0.64, 0.23, 1),
	post = Color(0.21, 0.72, 0.79, 1),
}
local look_editor = {}
local root
-- opened and not yet closed, only then is ctrl+e the editor's
local open = false
local was_trapped = false
-- kept while the editor is hidden
local view = {
	overlay = false,
	selected = nil,
	compare = false,
	wipe = 0.5,
	scroll = 0,
	revision = 0,
}
local drag
local picture_drag
local viewport_rect

local function touch()
	view.revision = view.revision + 1
end

local function select_step(step)
	if view.selected == step then return end

	view.selected = step
	touch()
end

-- the selected step, or nil once it is out of the chain
local function get_selected()
	for _, step in ipairs(look.GetSteps()) do
		if step == view.selected then return step end
	end
end

local function find_step(name)
	for _, step in ipairs(look.GetSteps()) do
		if step.filter == name then return step end
	end
end

local function set_overlay(overlay)
	view.overlay = overlay

	if overlay then render3d.SetPresentRect() end

	touch()
end

local function set_compare(compare)
	view.compare = compare
	look.SetWipe(compare and view.wipe or 0)
	touch()
end

local function add_filter(name, stage)
	local filter = filters.Get(name)

	-- the renderer has one of each, adding it again switches it back on
	if filter.Engine or filter.Renderer and not filter.Repeatable then
		local step = find_step(name) or look.Add(name)

		if not step.enabled then look.SetEnabled(step, true) end

		view.scroll_to = step
		select_step(step)
		touch()
		return
	end

	stage = stage or (filter.Domain == "pre" and "pre" or "post")
	local index
	local selected = get_selected()

	if selected and selected.stage == stage then
		index = look.GetIndex(selected) + 1
	end

	local step = look.Add(name, index, {stage = stage})
	view.scroll_to = step
	select_step(step)
end

local function undo()
	local selected = get_selected()
	local name = selected and selected.filter
	local index = selected and look.GetIndex(selected)
	look.Undo()

	-- undo makes the chain anew, the step at the same place is selected again
	if name then
		local step = look.GetSteps()[index]
		view.selected = step and step.filter == name and step or find_step(name)
	end

	touch()
end

-- drawing
local function set_color(color, alpha)
	render2d.SetColor(color.r, color.g, color.b, alpha or color.a)
end

local function rect(x, y, w, h, color, alpha)
	render2d.SetTexture(nil)
	set_color(color, alpha)
	render2d.DrawRect(x, y, w, h)
end

local function text(str, x, y, color, size)
	local font = theme.active:GetFont("body", size or "XS")
	set_color(color or theme.active:GetColor("text"))
	font:DrawText(str, x, y)
end

local function background(visual)
	local self = visual.Owner
	local size = self.transform:GetSize()
	rect(
		0,
		0,
		size.x,
		size.y,
		theme.active:GetColor("surface"),
		view.overlay and 0.86 or 1
	)
end

-- the viewport
local Viewport = {}

function Viewport.get_fit(width, height)
	local image = render.GetRenderImageSize()
	local scale = math.min(width / image.x, height / image.y)
	local w, h = image.x * scale, image.y * scale
	return (width - w) / 2, (height - h) / 2, w, h
end

function Viewport.draw(visual)
	local self = visual.Owner
	local size = self.transform:GetSize()
	local x, y, w, h = 0, 0, size.x, size.y

	if not view.overlay then
		x, y, w, h = Viewport.get_fit(size.x, size.y)
		local black = Color(0, 0, 0, 1)
		rect(0, 0, size.x, y, black)
		rect(0, y + h, size.x, size.y - y - h, black)
		rect(0, y, x, h, black)
		rect(x + w, y, size.x - x - w, h, black)
		local position = self.transform:LocalToGlobal(Vec2(0, 0))
		local scale = render.GetRenderImageSize().x / Panel.World.transform:GetSize().x
		render3d.SetPresentRect(
			math.floor((position.x + x) * scale + 0.5),
			math.floor((position.y + y) * scale + 0.5),
			math.floor(w * scale + 0.5),
			math.floor(h * scale + 0.5)
		)
	end

	viewport_rect = {x = x, y = y, w = w, h = h}

	if view.compare then
		-- the wipe is a fraction of the picture, which in overlay mode is the screen and not this panel
		local line = x + w * view.wipe

		if view.overlay then
			line = Panel.World.transform:GetSize().x * view.wipe - self.transform:LocalToGlobal(Vec2(0, 0)).x
		end

		rect(line - 1, y, 2, h, theme.active:GetColor("text"))
		text("without", line - 56, y + 8)
		text("with the look", line + 8, y + 8)
	end

	local window = system.GetWindow()
	text(
		window:GetMouseTrapped() and
			"escape releases the mouse" or
			"click to move around, ctrl+e hides the editor",
		x + 8,
		y + h - 20
	)
end

local function get_wipe_at(self, local_pos)
	if view.overlay then
		return (self.transform:LocalToGlobal(Vec2(0, 0)).x + local_pos.x) / Panel.World.transform:GetSize().x
	end

	return (local_pos.x - viewport_rect.x) / viewport_rect.w
end

function Viewport.input(self, button, press, local_pos)
	if button ~= "button_1" or not viewport_rect then return end

	if press then
		picture_drag = "click"

		if
			view.compare and
			math.abs(get_wipe_at(self, local_pos) - view.wipe) * viewport_rect.w < 10
		then
			picture_drag = "wipe"
		end
	elseif picture_drag == "click" then
		picture_drag = nil
		system.GetWindow():SetMouseTrapped(true)
	end

	return true
end

function Viewport.move(self, position)
	if picture_drag ~= "wipe" then return end

	view.wipe = math.clamp(get_wipe_at(self, self.transform:GlobalToLocal(position)), 0, 1)
	look.SetWipe(view.wipe)
	return true
end

function Viewport.release(_, button, press)
	if button == "button_1" and not press and picture_drag == "wipe" then
		picture_drag = nil
	end
end

-- the chain
local Strip = {}

-- where everything is, in the strip's content before scrolling: the renderer's steps in a block of cells, then the
-- chips of a stage, the tonemapper and the other stage's
function Strip.layout(height)
	local items = {}
	local top, area = Strip.chip_area(height)
	local rows = math.max(math.floor(area / CELL_HEIGHT), 1)
	local cells = 0
	local tonemap_step

	for _, step in ipairs(look.GetSteps()) do
		if step.filter == "tonemap" then
			tonemap_step = step
		elseif step.stage == "engine" then
			list.insert(
				items,
				{
					step = step,
					cell = true,
					x = CHIP_GAP + math.floor(cells / rows) * (CELL_WIDTH + CHIP_GAP),
					y = top + (cells % rows) * CELL_HEIGHT,
					width = CELL_WIDTH,
					height = CELL_HEIGHT - 2,
				}
			)
			cells = cells + 1
		end
	end

	local x = CHIP_GAP + math.ceil(cells / rows) * (CELL_WIDTH + CHIP_GAP) + CHIP_GAP * 2
	local tonemap

	for _, stage in ipairs{"pre", "post"} do
		local start = x

		for _, step in ipairs(look.GetSteps()) do
			if step.stage == stage then
				list.insert(items, {step = step, x = x, y = top, width = CHIP_WIDTH, height = area})
				x = x + CHIP_WIDTH + CHIP_GAP
			end
		end

		-- room to drop into an empty stage
		x = math.max(x, start + CHIP_WIDTH + CHIP_GAP)

		if stage == "pre" then
			tonemap = {step = tonemap_step, x = x, width = TONEMAP_WIDTH, start = start}
			x = x + TONEMAP_WIDTH + CHIP_GAP
		end
	end

	return items, tonemap, x
end

local BUTTONS = {
	{key = "view", text = "view"},
	{key = "enabled", text = "on"},
	{key = "duplicate", text = "dup"},
	{key = "remove", text = "x"},
}

function Strip.chip_area(height)
	return LABEL_HEIGHT, height - LABEL_HEIGHT - CHIP_GAP
end

-- where the chip held by the mouse would go: its stage and place in the chain without it
function Strip.drop_target(x, height)
	local items, tonemap = Strip.layout(height)
	local stage = x < tonemap.x + tonemap.width / 2 and "pre" or "post"

	if filters.Get(drag.step.filter).Domain ~= "both" then
		stage = drag.step.stage
	end

	local index = 1
	local at = stage == "pre" and tonemap.start or tonemap.x + tonemap.width + CHIP_GAP

	for _, step in ipairs(look.GetSteps()) do
		if
			step ~= drag.step and
			(
				step.stage == "engine" or
				step.stage == "pre" and
				stage == "post"
			)
		then
			index = index + 1
		end
	end

	for _, item in ipairs(items) do
		if
			item.step ~= drag.step and
			item.step.stage == stage and
			x > item.x + item.width / 2
		then
			index = index + 1
			at = item.x + item.width + CHIP_GAP
		end
	end

	return stage, index, at - CHIP_GAP / 2
end

local function draw_cell(item, x, selected)
	local step = item.step
	local text_color = theme.active:GetColor("text")
	local dim = theme.active:GetColor("text_disabled")
	local color = step.enabled and text_color or dim
	rect(x, item.y, item.width, item.height, theme.active:GetColor("surface_alt"))
	rect(x, item.y, 3, item.height, STAGE_COLORS.engine, step.enabled and 1 or 0.4)
	text(filters.Get(step.filter).Label, x + 8, item.y + 4, color)

	if not filters.Get(step.filter).Required then
		text(
			step.enabled and "on" or "off",
			x + item.width - 40,
			item.y + 4,
			step.enabled and STAGE_COLORS.engine or dim
		)
	end

	if look.CanRemove(step) then text("x", x + item.width - 14, item.y + 4, dim) end

	if selected == step then
		rect(x, item.y, item.width, 1, text_color)
		rect(x, item.y + item.height - 1, item.width, 1, text_color)
		rect(x + item.width - 1, item.y, 1, item.height, text_color)
	end
end

local function draw_chip(item, x, selected)
	local step = item.step
	local text_color = theme.active:GetColor("text")
	local dim = theme.active:GetColor("text_disabled")
	local top, height = item.y, item.height
	local alpha = step.enabled and 1 or 0.4
	local picture_height = height - 40
	rect(x, top, item.width, height, theme.active:GetColor("surface_alt"))
	rect(x, top, item.width, 3, STAGE_COLORS[step.stage], alpha)
	-- before the tonemapper it is scene light, which would draw as near black
	local texture = step.stage == "post" and look.GetStepTexture(step)

	if texture then
		-- render targets are upside down to the ui
		render2d.PushColorUV(0, 1, 1, 0)
		render2d.SetTexture(texture)
		-- the picture is already encoded for this screen, the 2d renderer would guess by the texture's format
		render2d.SetFlagBits("LINEAR_TEXTURE", not render.target:RequiresManualGamma())
		render2d.SetColor(1, 1, 1, alpha)
		render2d.DrawRect(x + 3, top + 5, item.width - 6, picture_height - 4)
		render2d.SetTexture(nil)
		render2d.PopColorUV()
	end

	if step.stage == "pre" then
		text("scene light", x + 8, top + picture_height / 2 - 4, dim)
	end

	text(filters.Get(step.filter).Label, x + 5, top + picture_height + 4, step.enabled and text_color or dim)

	for i, button in ipairs(BUTTONS) do
		local active = button.key == "view" and
			look.GetViewStep() == step or
			button.key == "enabled" and
			step.enabled
		local label = button.key == "enabled" and not step.enabled and "off" or button.text

		if
			button.key == "duplicate" and
			filters.Get(step.filter).Renderer and
			not filters.Get(step.filter).Repeatable
		then
			label = ""
		end

		text(
			label,
			x + 6 + (i - 1) * item.width / #BUTTONS,
			top + height - 17,
			active and STAGE_COLORS[step.stage] or dim
		)
	end

	if selected == step then
		rect(x, top, 1, height, text_color)
		rect(x + item.width - 1, top, 1, height, text_color)
		rect(x, top + height - 1, item.width, 1, text_color)
	end
end

function Strip.draw(visual)
	local self = visual.Owner
	background(visual)
	local size = self.transform:GetSize()
	local items, tonemap, content_width = Strip.layout(size.y)

	if view.scroll_to then
		for _, item in ipairs(items) do
			if item.step == view.scroll_to then
				view.scroll = math.clamp(view.scroll, item.x + item.width + CHIP_GAP - size.x, item.x - CHIP_GAP)
			end
		end

		view.scroll_to = nil
	end

	view.scroll = math.clamp(view.scroll, 0, math.max(content_width - size.x, 0))
	local scroll = view.scroll
	local top, height = Strip.chip_area(size.y)
	local text_color = theme.active:GetColor("text")
	local dim = theme.active:GetColor("text_disabled")
	local selected = get_selected()
	text(STAGE_NAMES.engine, CHIP_GAP - scroll, 2, STAGE_COLORS.engine)
	text(STAGE_NAMES.pre .. " (light)", tonemap.start - scroll, 2, STAGE_COLORS.pre)
	text(
		STAGE_NAMES.post .. " (picture)",
		tonemap.x + tonemap.width + CHIP_GAP - scroll,
		2,
		STAGE_COLORS.post
	)
	-- the tonemapper, locked between the two
	rect(
		tonemap.x - scroll,
		top,
		tonemap.width,
		height,
		theme.active:GetColor("surface_alt"),
		0.5
	)
	rect(tonemap.x - scroll, top, 2, height, STAGE_COLORS.pre)
	rect(tonemap.x - scroll + tonemap.width - 2, top, 2, height, STAGE_COLORS.post)

	if selected == tonemap.step then
		rect(tonemap.x - scroll, top, tonemap.width, 2, text_color)
	end

	text("Tonemap", tonemap.x - scroll + 20, top + height / 2 - 16)
	text(tonemap.step.params.curve, tonemap.x - scroll + 20, top + height / 2 + 2, dim)

	for _, item in ipairs(items) do
		local x = item.x - scroll

		if x + item.width > 0 and x < size.x then
			(item.cell and draw_cell or draw_chip)(item, x, selected)
		end
	end

	if drag and drag.moved then
		local _, _, at = Strip.drop_target(drag.x, size.y)
		rect(at - scroll - 1, top, 3, height, text_color)
		text(filters.Get(drag.step.filter).Label, drag.x - scroll + 8, top + 4)
	end
end

function Strip.input(self, button, press, local_pos)
	if button == "mwheel_up" or button == "mwheel_down" then
		if press then
			view.scroll = view.scroll + (button == "mwheel_up" and -1 or 1) * (CHIP_WIDTH + CHIP_GAP)
		end

		return true
	end

	if button ~= "button_1" or not press then return end

	local size = self.transform:GetSize()
	local top, height = Strip.chip_area(size.y)

	if local_pos.y < top or local_pos.y > top + height then return true end

	local items, tonemap = Strip.layout(size.y)
	local x = local_pos.x + view.scroll

	if x >= tonemap.x and x < tonemap.x + tonemap.width then
		select_step(tonemap.step)
		return true
	end

	for _, item in ipairs(items) do
		if
			x >= item.x and
			x < item.x + item.width and
			local_pos.y >= item.y and
			local_pos.y < item.y + item.height
		then
			local step = item.step

			if item.cell then
				if x > item.x + item.width - 20 and look.CanRemove(step) then
					look.Remove(step)
				elseif x > item.x + item.width - 48 and not filters.Get(step.filter).Required then
					look.SetEnabled(step, not step.enabled)
					touch()
				else
					select_step(step)
				end
			elseif local_pos.y > top + height - 20 then
				local key = BUTTONS[math.clamp(math.floor((x - item.x) / item.width * #BUTTONS) + 1, 1, #BUTTONS)].key

				if key == "view" then
					look.SetViewStep(look.GetViewStep() ~= step and step or nil)
				elseif key == "enabled" then
					look.SetEnabled(step, not step.enabled)
					touch()
				elseif key == "duplicate" then
					select_step(look.Duplicate(step))
				else
					look.Remove(step)
				end
			else
				select_step(step)
				drag = {step = step, start = x, x = x}
			end

			return true
		end
	end

	return true
end

function Strip.move(self, position)
	if not drag then return end

	drag.x = self.transform:GlobalToLocal(position).x + view.scroll
	drag.moved = drag.moved or math.abs(drag.x - drag.start) > DRAG_DISTANCE
	drag.height = self.transform:GetSize().y
	return true
end

function Strip.release(_, button, press)
	if button ~= "button_1" or press or not drag then return end

	if drag.moved then
		local stage, index = Strip.drop_target(drag.x, drag.height)
		look.Move(drag.step, index, stage)
	end

	drag = nil
end

local function canvas(component, key, layout)
	return ui.Panel{
		key = key,
		transform = true,
		layout = layout,
		mouse_input = {},
		visual = {OnDraw = component.draw},
		OnMouseInput = component.input,
		OnGlobalMouseInput = component.release,
		OnGlobalMouseMove = component.move,
	}
end

-- the panels around it
local function label(str, props)
	props = props or {}
	props.Text = str
	props.FontSize = props.FontSize or "S"
	props.layout = props.layout or {FitWidth = true, FitHeight = true}
	return ui.Text(props)
end

local function button(str, on_click, active)
	return ui.Button{
		Text = str,
		Mode = active and "filled" or "outline",
		FontSize = "S",
		OnClick = on_click,
	}
end

local function box(key, direction, layout, children)
	layout.Direction = direction
	layout.ChildGap = layout.ChildGap or "XS"
	return ui.Panel{
		key = key,
		transform = true,
		layout = layout,
		mouse_input = {},
		visual = {OnDraw = background},
	}(children)
end

local function row(key, children)
	return ui.Panel{
		key = key,
		transform = true,
		layout = {
			Direction = "x",
			GrowWidth = 1,
			FitHeight = true,
			ChildGap = "XS",
			AlignmentY = "center",
		},
	}(children)
end

local Header = react.Component(function()
	local name = react.UseRef("")
	local options = {}

	for _, saved in ipairs(look.GetSaved()) do
		list.insert(options, {Text = saved, Value = saved})
	end

	for _, registered in ipairs(look.GetRegistered()) do
		list.insert(options, {Text = registered .. " (built in)", Value = registered})
	end

	return box(
		"header",
		"x",
		{
			GrowWidth = 1,
			MinSize = Vec2(0, HEADER_HEIGHT),
			MaxSize = Vec2(0, HEADER_HEIGHT),
			AlignmentY = "center",
			Padding = "XS",
		},
		{
			label("Look"),
			ui.Dropdown{
				Options = options,
				Text = "load...",
				FontSize = "S",
				layout = {MinSize = Vec2(180, 0), MaxSize = Vec2(180, 0)},
				OnSelect = function(value)
					name.current = value
					look.Load(value)
					touch()
				end,
			},
			ui.TextEdit{
				Hint = "name",
				Text = name.current,
				FontSize = "S",
				layout = {MinSize = Vec2(130, 26), MaxSize = Vec2(130, 26)},
				OnTextChanged = function(_, value)
					name.current = value
				end,
			},
			button("Save", function()
				if name.current:match("%S") then
					look.Save(name.current)
					touch()
				end
			end),
			button("Delete", function()
				if table.has_value(look.GetSaved(), name.current) then
					look.Delete(name.current)
					touch()
				end
			end),
			button("Clear", function()
				look.Clear()
				touch()
			end),
			button("Undo", undo),
			ui.Panel{transform = true, layout = {GrowWidth = 1}},
			button("Compare wipe", function()
				set_compare(not view.compare)
			end, view.compare),
			ui.Button{
				Text = "Hold to bypass",
				Mode = "outline",
				FontSize = "S",
				OnMouseInput = function(_, mouse_button, press)
					if mouse_button == "button_1" then look.SetBypass(press) end
				end,
				OnGlobalMouseInput = function(_, mouse_button, press)
					if mouse_button == "button_1" and not press then look.SetBypass(false) end
				end,
			},
			button("Overlay", function()
				set_overlay(not view.overlay)
			end, view.overlay),
			button("Hide (ctrl+e)", function()
				look_editor.Hide()
			end),
			button("Close", function()
				look_editor.Close()
			end),
		}
	)
end)
local Library = react.Component(function()
	local search, set_search = react.UseState("")
	local entries = {}
	local category

	for _, filter in ipairs(filters.GetAll()) do
		if filter.Label:lower():find(search:lower(), 1, true) then
			if filter.Category ~= category then
				category = filter.Category
				list.insert(
					entries,
					label(category:upper(), {key = "category " .. category, FontSize = "XS"})
				)
			end

			local name = filter.Name
			local domain = filter.Domain
			list.insert(
				entries,
				row(
					name,
					{
						ui.Panel{
							transform = true,
							layout = {MinSize = Vec2(4, 18), MaxSize = Vec2(4, 18)},
							visual = {
								OnDraw = function(visual)
									local size = visual.Owner.transform:GetSize()
									local first = domain == "both" and "pre" or domain
									local second = domain == "both" and "post" or domain
									rect(0, 0, size.x, size.y / 2, STAGE_COLORS[first])
									rect(0, size.y / 2, size.x, size.y / 2, STAGE_COLORS[second])
								end,
							},
						},
						ui.Button{
							Text = filter.Label,
							Mode = "outline",
							FontSize = "S",
							AlignX = 0,
							layout = {GrowWidth = 1},
							OnClick = function()
								add_filter(name)
							end,
						},
						domain == "both" and
						button("+pre", function()
							add_filter(name, "pre")
						end) or
						nil,
					}
				)
			)
		end
	end

	return box(
		"library",
		"y",
		{
			GrowHeight = 1,
			MinSize = Vec2(LIBRARY_WIDTH, 0),
			MaxSize = Vec2(LIBRARY_WIDTH, 0),
			AlignmentX = "stretch",
			Padding = "XS",
		},
		{
			ui.TextEdit{
				Hint = "search",
				FontSize = "S",
				layout = {GrowWidth = 1, MinSize = Vec2(0, 26), MaxSize = Vec2(0, 26)},
				OnTextChanged = function(_, value)
					set_search(value)
				end,
			},
			ui.ScrollablePanel{ScrollX = false, ScrollY = true, layout = {GrowWidth = 1, GrowHeight = 1}}{
				ui.Panel{
					transform = true,
					layout = {
						Direction = "y",
						GrowWidth = 1,
						FitHeight = true,
						ChildGap = "XXS",
						AlignmentX = "stretch",
					},
				}(entries),
			},
		}
	)
end)

local function to_options(values, names)
	local options = {}

	for i, value in ipairs(values) do
		options[i] = {Text = names and names[i] or value, Value = value}
	end

	return options
end

-- the property editor's rows of a step, each with a function returning what it should show
local function build_items(step)
	local nodes = {}
	local filter = filters.Get(step.filter)
	local key = "step" .. step.id

	if step.stage ~= "engine" then
		list.insert(
			nodes,
			{
				Key = key .. "/mix",
				Text = "mix",
				Description = "how much of this step shows over the picture it got",
				Type = "number",
				Min = 0,
				Max = 1,
				ShowSlider = true,
				Precision = 2,
				GetValue = function()
					return step.mix
				end,
				OnChange = function(_, value)
					look.SetMix(step, value)
				end,
			}
		)
	end

	if filters.GetPresetNames(step.filter)[2] then
		local presets = {"custom"}

		for _, preset in ipairs(filters.GetPresetNames(step.filter)) do
			list.insert(presets, preset)
		end

		list.insert(
			nodes,
			{
				Key = key .. "/preset",
				Text = "preset",
				Type = "enum",
				Options = to_options(presets),
				GetValue = function()
					return look.GetPreset(step) or "custom"
				end,
				OnChange = function(_, value)
					if value ~= "custom" then look.ApplyPreset(step, value) end
				end,
			}
		)
	end

	for _, param in ipairs(filter.Params) do
		-- the tone curve's curves are drawn in a widget of their own
		if step.filter ~= "curve" or type(param.default) ~= "string" then
			local node = {
				Key = key .. "/" .. param.key,
				Text = (param.key:gsub("_", " ")),
				Description = param.help,
				Type = type(param.default),
				Default = param.default,
				GetValue = function()
					return step.params[param.key]
				end,
				OnChange = function(_, value)
					look.Set(step, param.key, value)
				end,
			}

			if param.enums then
				node.Type = "enum"
				node.Options = to_options(param.enums)
			elseif param.key == "file" or param.key == "lut" then
				local paths, names = {""}, {"none"}

				for _, path in ipairs(grade.FindLuts()) do
					list.insert(paths, path)
					list.insert(names, path:match("([^/]+)$"))
				end

				node.Type = "enum"
				node.Options = to_options(paths, names)
			elseif node.Type == "number" then
				node.Min = param.min
				node.Max = param.max
				node.ShowSlider = true
				node.Precision = 3
			end

			list.insert(nodes, node)
		end
	end

	for _, node in ipairs(nodes) do
		node.Value = node.GetValue()
	end

	return nodes, {{Key = "settings", Text = "settings", Children = nodes}}
end

local CURVE_CHANNELS = {
	{key = "all", text = "all", color = Color(0.9, 0.9, 0.9, 1)},
	{key = "red", text = "red", color = Color(0.9, 0.3, 0.3, 1)},
	{key = "green", text = "green", color = Color(0.3, 0.8, 0.35, 1)},
	{key = "blue", text = "blue", color = Color(0.35, 0.55, 1, 1)},
}

local function curve_widget(step)
	local curves = {}

	for i, channel in ipairs(CURVE_CHANNELS) do
		local value = step.params[channel.key]
		curves[i] = {
			Text = channel.text,
			Color = channel.color,
			Points = value ~= "" and grade.ParseCurve(value) or nil,
		}
	end

	return ui.ToneCurve{
		key = "curve" .. step.id,
		Curves = curves,
		OnChange = function(index, points)
			look.Set(step, CURVE_CHANNELS[index].key, points and grade.FormatCurve(points) or "")
		end,
	}
end

local Inspector = react.Component(function(props)
	local step = props.step
	local editor = react.UseRef()
	local built = react.UseMemo(
		function()
			local nodes, groups = {}, {}

			if step then nodes, groups = build_items(step) end

			return {nodes = nodes, groups = groups}
		end,
		{step, props.revision}
	)
	local nodes = built.nodes

	-- presets and undo change values behind the editor's back
	react.UseEvent("Update", function()
		for _, node in ipairs(nodes) do
			local value = node.GetValue()

			if value ~= node.Value then
				node.Value = value
				editor.current:UpdateValueForKey(node.Key, value)
			end
		end
	end)

	local title, help = "Nothing selected", "add a step on the left or pick one in the chain below"
	local stage

	if step then
		local filter = filters.Get(step.filter)
		title, help, stage = filter.Label, filter.Help, STAGE_NAMES[step.stage]
	end

	return box(
		"inspector",
		"y",
		{
			GrowHeight = 1,
			MinSize = Vec2(INSPECTOR_WIDTH, 0),
			MaxSize = Vec2(INSPECTOR_WIDTH, 0),
			AlignmentX = "stretch",
			Padding = "S",
		},
		{
			label(title, {FontSize = "M"}),
			stage and
			label(stage, {FontSize = "XS"}) or
			nil,
			label(
				help or "",
				{FontSize = "XS", Wrap = true, layout = {GrowWidth = 1, FitHeight = true}}
			),
			ui.ScrollablePanel{ScrollX = false, ScrollY = true, layout = {GrowWidth = 1, GrowHeight = 1}}{
				step and
				step.filter == "curve" and
				curve_widget(step) or
				nil,
				step and
				ui.PropertyEditor{
					key = tostring(step.id),
					Ref = editor,
					Items = built.groups,
					KeyWidth = 110,
					FontSize = "S",
					layout = {GrowWidth = 1},
				} or
				nil,
			},
		}
	)
end)
local Editor = react.Component(function()
	local state = react.UsePoll(function()
		return look.GetRevision() .. " " .. view.revision
	end)
	local entity = react.UseRef()

	-- a root takes its size from nobody
	react.UseEvent("Update", function()
		local size = Panel.World.transform:GetSize()

		if
			entity.current and
			entity.current:IsValid() and
			entity.current.transform:GetSize() ~= size
		then
			entity.current.transform:SetSize(size:Copy())
		end
	end)

	return ui.Panel{
		key = "look_editor",
		Ref = function(value)
			entity.current = value
		end,
		transform = true,
		visual = true,
		layout = {Direction = "y", AlignmentX = "stretch", ChildGap = 0},
	}{
		Header{revision = state},
		ui.Panel{
			transform = true,
			layout = {
				Direction = "x",
				GrowWidth = 1,
				GrowHeight = 1,
				AlignmentY = "stretch",
				ChildGap = 0,
			},
		}{
			Library{},
			canvas(Viewport, "viewport", {GrowWidth = 1, GrowHeight = 1}),
			Inspector{step = get_selected(), revision = look.GetRevision()},
		},
		canvas(
			Strip,
			"strip",
			{GrowWidth = 1, MinSize = Vec2(0, STRIP_HEIGHT), MaxSize = Vec2(0, STRIP_HEIGHT)}
		),
	}
end)

function look_editor.IsShown()
	return root ~= nil
end

function look_editor.Show()
	if root then return end

	open = true
	local window = system.GetWindow()
	was_trapped = not not window.MouseTrapped
	desktop.Hide()
	window:SetMouseTrapped(false)
	render2d.SetHudHidden("look_editor", true)
	root = react.Mount(Editor{}, Panel.World)
	look.SetWipe(view.compare and view.wipe or 0)
end

function look_editor.Hide()
	if not root then return end

	root:Unmount()
	root = nil
	drag, picture_drag = nil, nil
	-- the game shows the look as it is, without the editor's ways of looking at it
	look.SetWipe(0)
	look.SetBypass(false)
	look.SetViewStep(nil)
	render3d.SetPresentRect()
	render2d.SetHudHidden("look_editor", false)
	system.GetWindow():SetMouseTrapped(was_trapped)
end

function look_editor.Close()
	look_editor.Hide()
	open = false
end

function look_editor.Toggle()
	if root then look_editor.Hide() else look_editor.Show() end
end

function look_editor.SetOverlay(overlay)
	set_overlay(overlay)
end

function look_editor.Select(step)
	select_step(step)
end

-- before the game and the key binds see the key
event.AddListener("WindowKeyInput", "look_editor", function(window, key, press)
	if not press then return end

	if open and key == "e" and input.IsControlDown() then
		-- the scene editor has its own ctrl+e
		if not root and desktop.IsOpen("Editor") then return end

		look_editor.Toggle()
		return true
	end

	if key == "escape" and root and window:GetDesiredMouseTrapped() then
		window:SetMouseTrapped(false)
		return true
	end
end)

event.AddListener("DesktopEscape", "look_editor", function()
	if root then return true end
end)

desktop.RegisterProgram{
	Name = "Look",
	Icon = "eye",
	Launch = look_editor.Show,
}
commands.Add("look_editor", look_editor.Show)
return look_editor
