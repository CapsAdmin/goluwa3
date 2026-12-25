local Vec2 = import("goluwa/structs/vec2.lua")
local Rect = import("goluwa/structs/rect.lua")
local objects = import("goluwa/objects/objects.lua")
local input = import("goluwa/input.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local gizmo = import("lua/gizmo.lua")
local HistoryView = import("lua/history_view.lua")
-- what the editors of data files (effects, moves, poses) have in common: their window at the left, its menus and its keys.
-- A session has a Document (editor_document.lua) and a Status, h has refresh, save and close
local document_editor = {}
local LIST_HEIGHT = 210
local MIN_SPLIT = 80
local HISTORY_SIZE = Vec2(300, 420)

function document_editor.IsTyping()
	local focused = objects:GetFocusedObject()
	return focused and focused:IsValid() and tostring(focused.Type):find("text") ~= nil
end

function document_editor.Step(session, h, redo)
	session.Document:Step(redo)
	h.refresh()
end

function document_editor.ErrorText(err)
	return (tostring(err):gsub("^.-:%d+: ", ""))
end

-- keys = {["ctrl+a"] = function, space = function, ...} come on top of saving and stepping through the history
function document_editor.UseShortcuts(session, h, keys)
	-- of the window: the key binds and the undo of the game itself come after it
	react.UseEvent(
		"WindowKeyInput",
		|_, key, press|-> do
			local control = input.IsControlDown()

			-- while a button is held the camera flies, where these are its keys
			if control and key == "s" and press and not input.IsMouseDown("button_1") and not input.IsMouseDown("button_2") then
				h.save()
				return true
			end

			if document_editor.IsTyping() or gizmo.GetStatus().active_drag then return end

			if control and (key == "z" or key == "y") then
				if press then
					document_editor.Step(session, h, key == "y" or input.IsShiftDown())
				end

				return true
			end

			local action = keys[(control and "ctrl+" or "") .. (input.IsAltDown() and "alt+" or "") .. key]

			if not action then return end

			-- an action that has nothing to do here leaves the key to others
			if press and action() == false then return end

			return true
		end
	)
end

function document_editor.Choices(list, current, on_pick)
	local items = {}

	for i, value in ipairs(list) do
		items[i] = MenuItem{
			Text = value,
			Icon = value == current and "check" or nil,
			OnClick = ||->on_pick(value),
		}
	end

	return items
end

function document_editor.HistoryItems(session, h)
	local history = session.Document.History
	local entries, index = history:GetEntries(), history:GetIndex()
	return {
		MenuItem{
			Text = history:CanUndo() and "undo " .. entries[index].Name or "undo",
			Icon = "undo",
			Tooltip = "ctrl+z",
			Disabled = not history:CanUndo(),
			OnClick = ||->document_editor.Step(session, h, false),
		},
		MenuItem{
			Text = history:CanRedo() and "redo " .. entries[index + 1].Name or "redo",
			Icon = "redo",
			Tooltip = "ctrl+y or ctrl+shift+z",
			Disabled = not history:CanRedo(),
			OnClick = ||->document_editor.Step(session, h, true),
		},
		MenuItem{
			Text = "history",
			Icon = session.HistoryShown and "check" or "menu",
			OnClick = ||-> do
				session.HistoryShown = not session.HistoryShown
				h.refresh()
			end,
		},
	}
end

function document_editor.Status(session, fallback)
	local status = session.Status
	return ui.Text{
		Text = status ~= "" and status or fallback or "",
		Color = status ~= "" and not status:find("^saved") and "negative" or "text_disabled",
		Font = "body XS",
		IgnoreMouseInput = true,
		layout = {GrowWidth = 1},
	}
end

local FIELD_HEIGHT = 28

function document_editor.SearchField(props)
	return ui.TextEdit{
		Key = props.Key,
		Text = "",
		Hint = props.Hint,
		Wrap = false,
		ScrollX = false,
		ScrollY = false,
		ScrollbarVisible = false,
		Size = Vec2(0, FIELD_HEIGHT),
		MinSize = Vec2(0, FIELD_HEIGHT),
		MaxSize = Vec2(0, FIELD_HEIGHT),
		OnTextChanged = |_, text|->props.OnChange(text),
		layout = {GrowWidth = 1},
	}
end

function document_editor.Properties(props)
	return ui.ScrollablePanel{
		ScrollX = false,
		ScrollY = true,
		Padding = "none",
		layout = {GrowWidth = 1, GrowHeight = 1},
	}{
		ui.Panel{
			Name = "PropertyEditorFrame",
			transform = true,
			layout = {
				GrowWidth = 1,
				FitHeight = true,
				FitWidth = false,
				MinSize = Vec2(props.Width - 24, 0),
				Padding = Rect(2, 2, 2, 2),
			},
		}{
			ui.PropertyEditor{
				Ref = props.Ref,
				Items = props.Items,
				layout = {GrowWidth = 1, GrowHeight = 1, FitWidth = false, MinSize = Vec2(props.Width - 28, 0)},
			},
		},
	}
end

-- the list of what there is to edit over what the selected one consists of, props = {Editor, Nodes, Columns, ShowHeader,
-- SelectedKey, OnSelect, OnContextMenu, Between, Items, Ref, Width}. The editor remembers the height of the list
function document_editor.Browser(props)
	local editor = props.Editor
	return ui.Splitter{
		Vertical = true,
		InitialSize = editor.LastListHeight or LIST_HEIGHT,
		MinSplitSize = MIN_SPLIT,
		OnChange = |size|-> do
			editor.LastListHeight = size
		end,
		layout = {GrowWidth = 1, GrowHeight = 1},
	}{
		ui.TreeTable{
			Mode = "list",
			AlternateRows = false,
			ShowHeader = props.ShowHeader ~= false,
			Items = props.Nodes,
			Columns = props.Columns,
			SelectedKey = props.SelectedKey,
			OnSelect = |node|-> do
				if node and node.Key ~= props.SelectedKey then props.OnSelect(node) end
			end,
			OnContextMenu = props.OnContextMenu,
			layout = {GrowWidth = 1},
		},
		ui.Column{
			layout = {
				GrowWidth = 1,
				GrowHeight = 1,
				FitHeight = false,
				AlignmentX = "stretch",
				ChildGap = 0,
				MinSize = Vec2(0, MIN_SPLIT),
			},
		}{
			props.Between or false,
			document_editor.Properties(props),
		},
	}
end

-- props = {Title, Name, Width, Dirty, Menu, Session, H, Ref, Children}
function document_editor.Window(props)
	local session = props.Session
	return ui.Window{
		Title = props.Dirty and props.Title .. " *" or props.Title,
		Name = props.Name,
		Ref = props.Ref,
		RequestMouse = true,
		Size = Vec2(props.Width, Panel.World.transform:GetSize().y),
		Position = Vec2(0, 0),
		Padding = Rect(),
		Minimizable = false,
		Maximizable = false,
		layout = {FitHeight = false, FitWidth = false},
		OnClose = props.H.close,
	}{
		ui.MenuBar{MenuKey = props.Name .. " menu", Items = props.Menu, layout = {GrowWidth = 1}},
		react.Fragment{}{props.Children},
		session.HistoryShown and react.Portal{Target = Panel.World}{
			HistoryView{
				Key = session.Document.History,
				History = session.Document.History,
				Size = HISTORY_SIZE,
				Position = Vec2(Panel.World.transform:GetSize().x - HISTORY_SIZE.x - 12, 80),
				OnClose = ||-> do
					session.HistoryShown = false
					props.H.refresh()
				end,
			},
		},
	}
end

return document_editor
