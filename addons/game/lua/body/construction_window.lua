local Vec2 = import("goluwa/structs/vec2.lua")
local Rect = import("goluwa/structs/rect.lua")
local event = import("goluwa/event.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local react = import("goluwa/render2d/ui/react.lua")
local Window = react.Element(import("goluwa/render2d/ui/widgets/window.lua"))
local Splitter = react.Element(import("goluwa/render2d/ui/elements/splitter.lua"))
local Column = react.Element(import("goluwa/render2d/ui/elements/column.lua"))
local Row = react.Element(import("goluwa/render2d/ui/elements/row.lua"))
local Text = react.Element(import("goluwa/render2d/ui/elements/text.lua"))
local Button = react.Element(import("goluwa/render2d/ui/widgets/button.lua"))
local ScrollablePanel = react.Element(import("goluwa/render2d/ui/elements/scrollable_panel.lua"))
local PropertyEditor = react.Element(import("goluwa/render2d/ui/widgets/property_editor.lua"))
local construction_tree = import("lua/body/construction_tree.lua")
local name_prompt = import("lua/name_prompt.lua")
local drag_tool = import("lua/drag_tool.lua")
local stage = import("lua/stage.lua")
local garment_construction = import("lua/body/garment_construction.lua")
local construction_target = import("lua/body/construction_target.lua")
-- the window of the character editor with what the clothes of a dressed_body are made of: the pieces and steps as a tree, and the numbers of the
-- one that is selected, which are on the character as well (construction_target.lua)
local construction_window = {}
local WINDOW, NAME = "ClothesConstruction", "construction"
local WIDTH, STAGE_WIDTH, MARGIN = 420, 350, 60
local HELP = "drag an arrow on the character to change a number, right click it to put that back"
local ConstructionWindow = react.Component(function(props)
	local component = props.Component
	local construction = react.UseMemo(function()
		return garment_construction.New(component)
	end, {})
	local revision, set_revision = react.UseState(0)
	local selected, set_selected = react.UseState(construction:GetKey(props.Slot))
	-- the slot whose file is written over with another click
	local is_sure, set_sure = react.UseState(false)
	local editor, tree = react.UseRef(), react.UseRef()
	local state = react.UseMemo(function()
		return {construction = construction, revision = 0}
	end, {})

	function state.refresh(select)
		state.revision = state.revision + 1
		set_revision(state.revision)

		if select then set_selected(select) end
	end

	local function start()
		if drag_tool.IsActive(component, NAME) or not construction:IsValid() then
			return
		end

		drag_tool.Start(construction_target.New(component, state))
	end

	function state.select(key)
		set_sure(false)
		set_selected(key)
		start()
	end

	function state.get_editor()
		return editor.current
	end

	construction.OnRows = state.refresh
	local items = react.UseMemo(function()
		return construction.outline:GetItems()
	end, {revision})
	local node = construction_tree.Find(items, selected) or
		items[1].Children and
		items[1].Children[1] or
		items[1]
	local settings = react.UseMemo(
		function()
			local title, help, rows = construction.outline:GetSettings(node)
			return {title = title, help = help, rows = rows}
		end,
		{revision, node.Key}
	)
	state.items, state.node = items, node

	react.UseEffect(
		function()
			start()
			return function()
				if drag_tool.IsActive(component, NAME) then drag_tool.Stop() end
			end
		end,
		{}
	)

	react.UseEffect(
		function()
			if not tree.current then return end

			-- a list has nothing to set, what is in it is what one looks for
			tree.current:ExpandToKey(node.IsList and node.Children[1] and node.Children[1].Key or node.Key)
			tree.current:SetSelectedKey(node.Key)
			tree.current:EnsureVisible(node.Key)
		end,
		{revision, node.Key}
	)

	react.UseEvent("ShowConstruction", function(slot)
		construction:Refresh()
		state.refresh(construction:GetKey(slot))
		start()
	end)

	react.UseEvent("Update", function()
		-- another outfit is worn, or the editor is gone
		if not construction:IsValid() or not stage.IsEditing() then
			props.Close()
			return
		end

		-- undo, a slider or a hem that is dragged
		if construction:Refresh() then state.refresh() end
	end)

	-- a problem is not in what is drawn until something is
	local problem = react.UsePoll(function()
		return construction.problem or ""
	end, 0.1)
	local slot = construction:GetSlot(node)
	local name = slot and construction:GetName(slot)
	local is_changed = react.UsePoll(
		function()
			local slot = state.node and state.slot
			return slot ~= nil and construction:IsChanged(slot)
		end,
		0.1
	)
	state.slot = slot
	local padding = Rect() + theme.active:GetPadding("S")
	local column = {
		GrowWidth = 1,
		GrowHeight = 1,
		FitHeight = false,
		AlignmentX = "stretch",
		ChildGap = 6,
		Padding = padding,
	}
	local screen = Panel.World.transform:GetSize()
	local size = Vec2(WIDTH, math.floor(screen.y - MARGIN * 2))

	local function save(text)
		local saved, why = construction:Save(slot, text)
		construction.problem = not saved and "not saved: " .. why or nil
		set_sure(false)
		state.refresh(construction:GetKey(slot))
	end

	return Window{
		Title = "CONSTRUCTION",
		Name = "construction",
		Size = size,
		-- next to the window of the stage
		Position = Vec2(screen.x - WIDTH - 20 - (stage.IsOpen() and STAGE_WIDTH or 0), MARGIN),
		Padding = "none",
		layout = {FitHeight = false, FitWidth = false},
		OnClose = props.Close,
	}{
		Splitter{
			InitialSize = math.floor(size.y * 0.42),
			MinSplitSize = 120,
			Vertical = true,
			layout = {GrowWidth = 1, GrowHeight = 1},
		}{
			Column{layout = column}{
				Row{layout = {GrowWidth = 1, AlignmentY = "center", ChildGap = 6}}{
					Button{
						Text = "Save as garment",
						Mode = "outline",
						Disabled = not slot,
						Tooltip = "write it into the files of the game, to be chosen for others as well",
						OnClick = function()
							name_prompt{
								Title = "NAME OF THE GARMENT",
								Text = name .. "_2",
								Validate = function(text)
									return construction:CheckGarmentName(text)
								end,
								OnSubmit = save,
							}
						end,
					},
					Button{
						Key = "over" .. tostring(is_sure),
						Text = is_sure and "Really write over it?" or "Save",
						Mode = "outline",
						Disabled = not (slot and is_changed),
						Tooltip = name and
							"write over " .. name .. ", which changes it for all who wear it. This can not be undone" or
							nil,
						OnClick = function()
							if is_sure then save() else set_sure(true) end
						end,
					},
					Button{
						Text = "Revert",
						Mode = "outline",
						Disabled = not (slot and is_changed),
						Tooltip = name and "make it like " .. name .. " again" or nil,
						OnClick = function()
							construction:Revert(slot)
						end,
					},
				},
				ScrollablePanel{ScrollX = false, ScrollY = true, layout = {GrowWidth = 1, GrowHeight = 1}}{
					construction_tree.New{
						Key = "tree",
						Ref = tree,
						Outline = construction.outline,
						Items = items,
						OnSelect = function(_, key)
							state.select(key)
						end,
					},
				},
			},
			Column{layout = column}{
				Text{Text = settings.title, Font = "body_strong M", layout = {GrowWidth = 1}},
				Text{
					Text = problem ~= "" and
						"Not shown yet: " .. problem or
						settings.help ~= "" and
						settings.help or
						HELP,
					Color = problem ~= "" and "text" or "text_disabled",
					Wrap = true,
					layout = {GrowWidth = 1},
				},
				settings.rows[1] and
				ScrollablePanel{ScrollX = false, ScrollY = true, layout = {GrowWidth = 1, GrowHeight = 1}}{
					PropertyEditor{
						-- rows are made anew only for another item or when there are others
						Key = node.Key,
						Ref = editor,
						Items = settings.rows,
						KeyWidth = 150,
						layout = {GrowWidth = 1, FitWidth = false},
					},
				} or
				nil,
			},
		},
	}
end)
local window, shown

-- slot is the one of the garment that is selected in it
function construction_window.Open(component, slot)
	if window and window:IsValid() and shown == component then
		event.Call("ShowConstruction", slot)
		window:BringToFront()
		return window
	end

	if window and window:IsValid() then window:Remove() end

	shown = component
	window = react.OpenWindow(WINDOW, ConstructionWindow, {Component = component, Slot = slot})
	return window
end

function construction_window.IsOpen()
	return window ~= nil and window:IsValid()
end

return construction_window
