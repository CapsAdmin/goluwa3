local react = import("goluwa/render2d/ui/react.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Tree = react.Element(import("goluwa/render2d/ui/widgets/tree.lua"))
local IconButton = import("goluwa/render2d/ui/widgets/icon_button.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
-- the tree of a garment_outline.lua: rows with buttons to add something and to switch them off, a menu, and that can be
-- dragged to another place
local construction_tree = {}

local function open_menu(anchor, items)
	local children = {}

	for i, item in ipairs(items) do
		children[i] = MenuItem{
			Text = item.Text,
			Icon = item.Icon,
			Tooltip = item.Tooltip,
			Disabled = item.Disabled,
			OnClick = item.OnClick,
		}
	end

	if not children[1] then return end

	Panel.OpenContextMenu(
		{
			Anchor = anchor,
			OnClose = function(self)
				self:Remove()
			end,
		},
		children
	)
	return true
end

function construction_tree.Find(nodes, key)
	for _, node in ipairs(nodes) do
		if node.Key == key then return node end

		local found = node.Children and construction_tree.Find(node.Children, key)

		if found then return found end
	end
end

-- the buttons at the end of a row of the outline
local function build_row_buttons(node)
	if not (node.Add or node.Switch) then return end

	local row = Panel.New{
		Name = "OutlineButtons",
		transform = true,
		layout = {
			Direction = "x",
			FitWidth = true,
			FitHeight = true,
			GrowWidth = 0,
			AlignmentY = "center",
		},
	}

	if node.Add then
		IconButton{
			Parent = row,
			Icon = "plus",
			Tooltip = "add something here",
			OnClick = function(self)
				open_menu(self, node.Add())
				return true
			end,
		}
	end

	if node.Switch then
		local off = node.IsOff()
		IconButton{
			Parent = row,
			Icon = node.Switch.Icons[off and 2 or 1],
			TextColor = off and "text_disabled" or nil,
			Tooltip = node.Switch.Tooltip,
			OnClick = function()
				node.Switch.OnClick()
				return true
			end,
		}
	end

	return row
end

-- props: Outline and its Items, OnSelect(node, key), Key and Ref
function construction_tree.New(props)
	local outline = props.Outline
	return Tree{
		Key = props.Key,
		Ref = props.Ref,
		Items = props.Items,
		FlattenSingleRoot = true,
		CustomPanelPosition = "after_label",
		OnGetNodePanel = build_row_buttons,
		OnIsNodeDimmed = function(node)
			return node.IsOff and node.IsOff()
		end,
		OnSelect = props.OnSelect,
		OnNodeContextMenu = function(node)
			return open_menu(nil, node.Menu and node.Menu() or node.Add and node.Add() or {})
		end,
		OnCanDragNode = function(node)
			return node.List ~= nil and not node.IsList and not node.Fixed
		end,
		OnCanDropInside = function(node)
			return node.IsList == true
		end,
		OnCanDrop = function(drop)
			return outline:CanDrop(drop)
		end,
		OnDrop = function(drop)
			return outline:Drop(drop)
		end,
	}
end

return construction_tree
