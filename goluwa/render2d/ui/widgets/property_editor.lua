local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec4 = import("goluwa/structs/vec4.lua")
local Ang3 = import("goluwa/structs/ang3.lua")
local Rect = import("goluwa/structs/rect.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local system = import("goluwa/system.lua")
local timer = import("goluwa/timer.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local Button = import("goluwa/render2d/ui/widgets/button.lua")
local Collapsible = import("goluwa/render2d/ui/widgets/collapsible.lua")
local ColorPicker = import("goluwa/render2d/ui/widgets/color_picker.lua")
local Window = import("goluwa/render2d/ui/widgets/window.lua")
local Column = import("goluwa/render2d/ui/elements/column.lua")
local Text = import("goluwa/render2d/ui/elements/text.lua")
local TabBar = import("goluwa/render2d/ui/widgets/tab_bar.lua")
local PropertyAsset = import("goluwa/render2d/ui/widgets/properties/asset.lua")
local PropertySound = import("goluwa/render2d/ui/widgets/properties/sound.lua")
local PropertyBoolean = import("goluwa/render2d/ui/widgets/properties/boolean.lua")
local PropertyCode = import("goluwa/render2d/ui/widgets/properties/code.lua")
local PropertyColorRange = import("goluwa/render2d/ui/widgets/properties/color_range.lua")
local PropertyCurve = import("goluwa/render2d/ui/widgets/properties/curve.lua")
local CurveEditor = import("goluwa/render2d/ui/widgets/curve_editor.lua")
local PropertyDivider = import("goluwa/render2d/ui/widgets/properties/divider.lua")
local PropertyList = import("goluwa/render2d/ui/widgets/properties/list.lua")
local PropertyShape = import("goluwa/render2d/ui/widgets/properties/shape.lua")
local IconButton = import("goluwa/render2d/ui/widgets/icon_button.lua")
local clipboard = import("goluwa/bindings/clipboard.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local PropertyEnum = import("goluwa/render2d/ui/widgets/properties/enum.lua")
local PropertyNumber = import("goluwa/render2d/ui/widgets/properties/number.lua")
local PropertyObject = import("goluwa/render2d/ui/widgets/properties/object.lua")
local PropertyRow = import("goluwa/render2d/ui/widgets/properties/row.lua")
local PropertyText = import("goluwa/render2d/ui/widgets/properties/text.lua")
local PropertyValue = import("goluwa/render2d/ui/widgets/properties/value.lua")
local PropertyVector = import("goluwa/render2d/ui/widgets/properties/vector.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local META = Panel:CreateTemplate("property_editor")
META.CMP.transform = {}
META.CMP.layout = {
	Direction = "y",
	GrowWidth = 1,
	FitHeight = true,
	AlignmentX = "stretch",
}
META.CMP.visual = {}
META.CMP.mouse_input = {}
META.CMP.clickable = {}
META.CMP.animation = {}
META:StartStorable()
META:GetSet("Items", nil)
META:GetSet("CategoryOrder", nil)
META:GetSet("Filter", "")
META:GetSet("SelectedKey", nil)
META:GetSet("NumberPrecision", 2)
META:GetSet("ValueWidth", 10)
META:GetSet("FontSize", nil)
META:GetSet("RowPadding", nil)
META:GetSet("Gap", nil)
META:GetSet("KeyWidth", 180)
META:GetSet("DividerWidth", nil)
META:GetSet("DividerDrawAlpha", 1)
META:GetSet("RowHeight", nil)
META:GetSet("MultilineRowHeight", nil)
META:GetSet("LabelInset", nil)
META:GetSet("HeaderGap", nil)
META:EndStorable()

function META.OnChange(node, value, key, path) end

function META.OnSelect(node, key, path) end

function META.OnAction(node, key, path) end

function META.OnContextActions(object, info) end

function META.OnGetCategoryBadge(object, name) end

function META.OnCategoryContextMenu(object, name, owner) end

function META.OnGetPropertyBadge(object, info) end

function META.OnPropertyEdited(target, info, old_value, new_value, set) end

-- the property infos to show for an object in place of its own, nil for its own
function META.OnGetProperties(object) end

function META.OnPropertyChangeStart() end

function META.OnPropertyChangeEnd() end

local function build_path(parent_path, index)
	if parent_path then return parent_path .. "/" .. index end

	return tostring(index)
end

local function has_entries(list)
	return list and next(list) ~= nil
end

local function get_node_text(node, path)
	return tostring(node.Text or node.Label or node.Name or node.Key or path or "Property")
end

local function get_node_key(node, path)
	return tostring(node.Key or node.Id or path)
end

local function get_node_children(node)
	return node.Children or {}
end

local function filter_nodes(nodes, tokens, scope)
	local out = {}

	for _, node in ipairs(nodes) do
		local node_scope = get_node_text(node):lower()

		if scope then node_scope = scope .. " " .. node_scope end

		local children = get_node_children(node)

		if has_entries(children) then
			local kept = filter_nodes(children, tokens, node_scope)

			if #kept > 0 then
				local copy = table.shallow_copy(node)
				copy.Children = kept
				out[#out + 1] = copy
			end
		else
			local haystack = node_scope .. " " .. (node.Search or ""):lower()
			local found = true

			for _, token in ipairs(tokens) do
				if not haystack:find(token, 1, true) then
					found = false

					break
				end
			end

			if found then out[#out + 1] = node end
		end
	end

	return out
end

local function find_node_by_key(nodes, target_key, parent_path, category_key)
	for index, node in ipairs(nodes or {}) do
		local path = build_path(parent_path, index)
		local key = get_node_key(node, path)
		local top_category_key = category_key or key

		if key == target_key then return node, path, top_category_key end

		local found_node, found_path, found_category_key = find_node_by_key(get_node_children(node), target_key, path, top_category_key)

		if found_node then return found_node, found_path, found_category_key end
	end
end

local function find_first_leaf(nodes, parent_path)
	for index, node in ipairs(nodes or {}) do
		local path = build_path(parent_path, index)

		if not has_entries(get_node_children(node)) then return node, path end

		local found_node, found_path = find_first_leaf(get_node_children(node), path)

		if found_node then return found_node, found_path end
	end
end

local function is_valid_object(obj)
	local obj_type = type(obj)

	if obj_type ~= "table" and obj_type ~= "userdata" and obj_type ~= "cdata" then
		return false
	end

	return obj and obj.IsValid and obj:IsValid() or false
end

local function get_object_label(obj)
	if not is_valid_object(obj) then return "object" end

	local name = obj.GetName and obj:GetName() or ""
	local key = obj.GetKey and obj:GetKey() or ""
	local base = name ~= "" and name or key ~= "" and key or (obj.Type or "object")

	if name ~= "" and key ~= "" and key ~= name then
		base = name .. " [" .. key .. "]"
	end

	return base
end

local function get_material_display_text(material)
	if not material then return "None" end

	if material.vmt_path and material.vmt_path ~= "" then
		return material.vmt_path
	end

	return get_object_label(material)
end

local function get_material_preview_texture(material)
	if not material then return nil end

	local texture = material.GetAlbedoTexture and material:GetAlbedoTexture() or nil

	if texture and texture.IsReady and not texture:IsReady() then return nil end

	return texture
end

local function on_control_change(value, old_value, control)
	control.Editor:commit_value(control.Node, value, control.PropertyKey, control.PropertyPath, control)
end

local function on_before_context_menu(control)
	control.Editor:sync_selection(control.PropertyKey)
end

local function on_action_click(button)
	local editor = button.Editor
	editor:trigger_action(button.Node, button.PropertyKey, button.PropertyPath)
end

local function on_sound_play(path, control)
	control.Node.PlayAction(path)
end

local function on_object_action(control)
	local node = control.Node
	node.OnActionButton(
		node,
		control.PropertyKey,
		control.PropertyPath,
		control,
		control.Editor.commit_value_callback
	)
end

local function on_object_draw_action(control, button, size)
	local node = control.Node
	node.OnDrawActionButton(node, button, size, node.Value, control.PropertyKey, control.PropertyPath)
end

local function on_swatch_click(control)
	local node = control.Node
	local editor = control.Editor

	if node.OnSwatchClick then
		node.OnSwatchClick(node, control:GetValue(), control.PropertyKey, control.PropertyPath, control)
	else
		editor:open_color_picker_window(control)
	end
end

local function on_category_toggle(collapsed, category)
	category.Editor._collapsed_state[category.CategoryKey] = collapsed
end

local function get_string_tooltip(control)
	local value = control.Node.Value

	if value == nil then return "" end

	return tostring(value)
end

local property_types = {
	boolean = {},
	enum = {},
	number = {},
	integer = {},
	string = {},
	asset = {},
	sound = {},
	action = {},
	vec2 = {
		components = {"x", "y"},
		factory = function(v)
			return Vec2(v[1], v[2])
		end,
	},
	vec3 = {
		components = {"x", "y", "z"},
		factory = function(v)
			return Vec3(v[1], v[2], v[3])
		end,
	},
	vec4 = {
		components = {"x", "y", "z", "w"},
		factory = function(v)
			return Vec4(v[1], v[2], v[3], v[4])
		end,
	},
	ang3 = {
		components = {"x", "y", "z"},
		factory = function(v)
			return Ang3(v[1], v[2], v[3])
		end,
	},
	rect = {
		components = {"x", "y", "w", "h"},
		factory = function(v)
			return Rect(v[1], v[2], v[3], v[4])
		end,
	},
	quat = {
		components = {"x", "y", "z", "w"},
		factory = function(v)
			return Quat(v[1], v[2], v[3], v[4])
		end,
	},
	color = {
		components = {"r", "g", "b", "a"},
		factory = function(v)
			return Color(v[1], v[2], v[3], v[4])
		end,
	},
	-- a list of numbers, Components has a name for each
	numbers = {
		factory = function(v)
			return {unpack(v)}
		end,
	},
	material = {
		object = true,
		default_precision = nil,
		get_display_text = get_material_display_text,
		get_preview_texture = get_material_preview_texture,
	},
	texture = {object = true},
	scatter_set = {
		object = true,
		get_display_text = function(set)
			return set and get_object_label(set) or "None"
		end,
	},
}
property_types.number.default_precision = 3
property_types.integer.default_precision = 0
local property_type_aliases = {
	render3d_material = "material",
	render_texture = "texture",
	render3d_scatter_set = "scatter_set",
}

function META.PropDefaults()
	return {Items = {}}
end

function META:update_metrics()
	local font_size = self.FontSize or "S"
	local padding = self.RowPadding or "XS"
	self._font_size = font_size
	self._padding = padding
	self._gap = self.Gap or "none"
	self._padding_rect = type(padding) == "string" and
		Rect() + theme.active:GetPadding(padding)
		or
		type(padding) == "number" and
		Rect() + padding or
		padding
	self._row_height = self.RowHeight or
		(
			theme.active:ResolveFontSize(font_size) + self._padding_rect.y + self._padding_rect.h
		)
	self._multiline_row_height = self.MultilineRowHeight or self._row_height * 3
	self._label_inset = self.LabelInset or self._padding_rect.x
	self._key_width = self.KeyWidth
	self._divider_width = theme.active:ResolveSize(self.DividerWidth or "XS")
end

function META:OnThemeChanged()
	self:update_metrics()
	self:rebuild_categories()
end

function META:OnDraw()
	theme.active:Draw(self)
end

local function on_tab_change(name, tab_bar)
	tab_bar.Editor:SetActiveTab(name)
end

function META:OnCreate()
	META.BaseClass.OnCreate(self)
	self:update_metrics()
	self._collapsed_state = {}
	self._closed_by_default = {}
	self._quat_rows = {}
	self._typed_rotations = {}
	self._category_refs = {}
	self._category_key_columns = {}
	self._category_dividers = {}
	self._row_infos = {}
	self._value_windows = {}

	self:CallOnRemove(
		function()
			for _, entry in pairs(self._value_windows) do
				if entry.window:IsValid() then entry.window:Remove() end
			end
		end,
		"value_windows"
	)

	self._listeners = {}
	self._property_change_sync_blocked = 0
	self._selected_key = self.SelectedKey
	self._tab_bar = TabBar{
		Parent = self,
		IsInternal = true,
		Editor = self,
		FontSize = self._font_size,
		OnChange = on_tab_change,
	}
	self._content = Column{
		Parent = self,
		IsInternal = true,
		layout = {
			GrowWidth = 1,
			FitHeight = true,
			AlignmentX = "stretch",
			ChildGap = 0,
		},
	}
	self.commit_value_callback = function(node, value, key, path, panel)
		return self:commit_value(node, value, key, path, panel)
	end
	self:rebuild_categories()
end

function META:SetFilter(text)
	text = text or ""
	self._filter = text
	local tokens = {}

	for token in text:lower():gmatch("%S+") do
		tokens[#tokens + 1] = token
	end

	self._filter_tokens = #tokens > 0 and tokens or nil

	if self._content then self:rebuild_categories() end

	return self
end

function META:GetFilter()
	return self._filter or ""
end

function META:SetItems(items)
	self._items = items or {}

	if self._content then self:rebuild_categories() end

	return self
end

function META:GetItems()
	return self._items
end

function META:GetKeyWidth()
	return self._key_width
end

function META:SetKeyWidth(width)
	self.KeyWidth = width
	self._key_width = width

	if self._category_key_columns then self:apply_shared_key_width() end

	return self
end

function META:SetSelectedKey(key)
	self:sync_selection(key)
	return self
end

function META:GetSelectedKey()
	return self._selected_key
end

-- marks the row of a property as the selected one and lights it for a moment, to point it out
function META:PointOutKey(key, seconds)
	local info = self._row_infos[key]

	if not info then return nil end

	self:sync_selection(key)
	info.flash_until = system.GetUnscaledElapsedTime() + (seconds or 1.2)
	return info.panel
end

function META:GetPanelForKey(key)
	local info = self._row_infos[key]
	return info and info.panel or nil
end

function META:Rebuild()
	self:rebuild_categories()
	return self
end

-- opens every category and group, but for the groups that are made closed: those are out of the way on purpose
function META:ExpandAll()
	for key, category in pairs(self._category_refs) do
		if not self._closed_by_default[key] then category:SetCollapsed(false) end
	end

	return self
end

function META:CollapseAll()
	for _, category in pairs(self._category_refs) do
		category:SetCollapsed(true)
	end

	return self
end

function META:ExpandToKey(key)
	local _, _, category_key = find_node_by_key(self._items, key)

	if category_key then
		local category = self._category_refs[category_key]

		if category then category:SetCollapsed(false) end

		for _, item in ipairs(self._items) do
			if get_node_key(item) == category_key then
				for _, child in ipairs(get_node_children(item)) do
					if child.IsGroup and find_node_by_key(child.Children, key) then
						self._category_refs[child.Key]:SetCollapsed(false)
					end
				end
			end
		end
	end

	return self
end

function META:UpdateValueForKey(key, value)
	local info = self._row_infos[key]

	if not info then return false end

	info.node.Value = value
	local control = info.editor_panel

	if control and control.SetValue then control:SetValue(value, false) end

	return true
end

function META:RefreshValueForKey(key)
	local info = self._row_infos[key]

	if not (info and info.node.GetValue) then return false end

	return self:UpdateValueForKey(key, info.node.GetValue(info.node, key, info.path))
end

function META:refresh_row_text(info)
	if not info or not info.text then return end

	local node = info.node
	local color

	if self._selected_key == info.key then
		color = theme.active:ResolveColor("text", "property_selection")
	elseif node.IsEnabled and not node.IsEnabled() then
		color = theme.active:GetColor("text_disabled")
	else
		color = theme.active:GetColor(node.LabelColor or "text")
	end

	info.text.text:SetColor(color)
end

function META:refresh_all_row_text()
	for _, info in pairs(self._row_infos) do
		self:refresh_row_text(info)
	end
end

function META:sync_selection(key, keep_collapsed)
	if not key then
		self._selected_key = nil
		self.OnSelect(nil, nil, nil)
		return
	end

	local previous_key = self._selected_key
	self._selected_key = key
	local node, path, category_key = find_node_by_key(self._items, key)

	if category_key and not keep_collapsed then
		local category = self._category_refs[category_key]

		if category then category:SetCollapsed(false) end
	end

	self:refresh_row_text(self._row_infos[previous_key])
	self:refresh_row_text(self._row_infos[key])
	self.OnSelect(node, key, path)
end

function META:commit_value(node, value, key, path, panel)
	local applied_value = value
	local applied = true
	self.OnPropertyChangeStart()
	node.Value = applied_value

	if panel and panel.SetValue then panel:SetValue(applied_value, false) end

	self:sync_selection(key)

	if node.OnChange then
		applied = node.OnChange(node, value, key, path) ~= false
	end

	if not applied and node.GetValue then
		applied_value = node.GetValue(node, key, path)
		node.Value = applied_value

		if panel and panel.SetValue then panel:SetValue(applied_value, false) end
	end

	if applied then self.OnChange(node, applied_value, key, path) end

	self.OnPropertyChangeEnd()
end

function META:trigger_action(node, key, path)
	self:sync_selection(key)

	if node.OnAction then node.OnAction(node, key, path) end

	self.OnAction(node, key, path)
end

function META:open_context_menu(info)
	local control = info.editor_panel

	if control and control.OpenContextMenu then return control:OpenContextMenu() end
end

function META:get_row_height(node)
	if node.RowHeight then return node.RowHeight end

	if node.Multiline then
		return node.MultilineHeight or self._multiline_row_height
	end

	return self._row_height
end

function META:apply_shared_key_width()
	for _, column in ipairs(self._category_key_columns) do
		column.layout:SetMinSize(Vec2(self._key_width, 0))
		column.layout:SetMaxSize(Vec2(self._key_width, 0))
		column.layout:InvalidateLayout(true)
	end

	for _, divider in ipairs(self._category_dividers) do
		divider:update_position()
	end
end

function META:get_live_control(key)
	local info = self._row_infos[key]

	if info then return info.editor_panel end

	-- one of the two colors of a range
	local range_key, index = key:match("^(.*)/(%d+)$")
	info = range_key and self._row_infos[range_key]
	return info and
		info.editor_panel and
		info.editor_panel.ValueProxies and
		info.editor_panel.ValueProxies[tonumber(index)]
end

-- a window that edits the value of a row outlives the row: it is given the control that shows the value now
local function bind_value_window(entry, control)
	entry.widget.Control = control

	if entry.widget.Rebind then
		entry.widget:Rebind(control.Node, control:GetValue())
	elseif entry.widget:GetValue() ~= control:GetValue() then
		entry.widget:SetValue(control:GetValue(), false)
	end
end

function META:track_value_window(window, control)
	for _, child in ipairs(window:GetChildrenList()) do
		if child.Control then
			local entry = {
				window = window,
				widget = child,
				name = control.Name,
				kind = control.Node and control.Node.Kind,
			}
			self._value_windows[control.PropertyKey] = entry
			-- a window of that key that was open already is used again, with what it showed then
			bind_value_window(entry, control)
			return
		end
	end
end

-- after the rows are built anew. A window whose row is gone or is of another type now is closed
function META:update_value_windows()
	for key, entry in pairs(self._value_windows) do
		local control = entry.window:IsValid() and self:get_live_control(key)

		if
			control and
			control.Name == entry.name and
			(
				control.Node and
				control.Node.Kind
			) == entry.kind
		then
			bind_value_window(entry, control)
		else
			self._value_windows[key] = nil

			if entry.window:IsValid() then entry.window:Remove() end
		end
	end
end

function META:open_color_picker_window(control)
	local node = control.Node
	local window_size = Vec2(380, 430)
	local world_size = Panel.World.transform:GetSize()
	local mouse_pos = system.GetWindow():GetMousePosition():Copy() + Vec2(16, 16)
	mouse_pos.x = math.min(mouse_pos.x, math.max(world_size.x - window_size.x, 0))
	mouse_pos.y = math.min(mouse_pos.y, math.max(world_size.y - window_size.y, 0))
	local window = Panel.World:Ensure(
		Window{
			Key = "PropertyColorPickerWindow/" .. control.PropertyKey,
			Title = "COLOR: " .. get_node_text(node, control.PropertyPath),
			Size = window_size,
			Position = mouse_pos,
		}{
			ColorPicker{
				Value = control:GetValue(),
				Control = control,
				OnChange = function(color, old_color, picker)
					picker.Control:SetValue(color, true)
				end,
				layout = {GrowWidth = 1},
			},
		}
	)
	self:track_value_window(window, control)
end

function META:open_curve_editor_window(control)
	local node = control.Node
	local window_size = Vec2(440, 560)
	local world_size = Panel.World.transform:GetSize()
	local mouse_pos = system.GetWindow():GetMousePosition():Copy() + Vec2(16, 16)
	mouse_pos.x = math.min(mouse_pos.x, math.max(world_size.x - window_size.x, 0))
	mouse_pos.y = math.min(mouse_pos.y, math.max(world_size.y - window_size.y, 0))
	local window = Panel.World:Ensure(
		Window{
			Key = "PropertyCurveEditorWindow/" .. control.PropertyKey,
			Title = "CURVE: " .. get_node_text(node, control.PropertyPath),
			Size = window_size,
			Position = mouse_pos,
		}{
			CurveEditor{
				Value = control:GetValue(),
				Kind = node.Kind,
				Min = node.Min,
				Max = node.Max,
				Control = control,
				OnChange = function(value, editor)
					editor.Control:SetValue(value, true)
				end,
				layout = {GrowWidth = 1, GrowHeight = 1},
			},
		}
	)
	self:track_value_window(window, control)
end

function META:create_control(node, path, key)
	local kind = node.Type or node.Editor
	kind = property_type_aliases[kind] or kind
	local type_info = property_types[kind]

	if not type_info and type(node.Value) == "boolean" then
		kind = "boolean"
		type_info = property_types.boolean
	end

	local padding = node.Padding or self._padding
	local gap = node.Gap or self._gap
	local row_height = self:get_row_height(node)
	local size = Vec2(self.ValueWidth, row_height)
	local shared = {
		Editor = self,
		Node = node,
		PropertyKey = key,
		PropertyPath = path,
		Default = node.Default,
		DefaultEncoded = node.DefaultEncoded,
		OnChange = on_control_change,
		OnBeforeContextMenu = on_before_context_menu,
	}
	local control

	if kind == "action" then
		return Button{
			Editor = self,
			Node = node,
			PropertyKey = key,
			PropertyPath = path,
			Text = node.ButtonText or node.ActionText or "Run",
			FontSize = self._font_size,
			Padding = padding,
			Mode = node.Mode or "outline",
			OnClick = on_action_click,
		}
	elseif kind == "boolean" then
		shared.Value = node.Value == true
		shared.FontSize = self._font_size
		shared.Padding = padding
		shared.ChildGap = node.Gap
		control = PropertyBoolean(shared)
	elseif kind == "enum" then
		shared.Value = node.Value
		shared.Options = node.Options or {}
		shared.Text = node.Value == nil and "Select..." or tostring(node.Value)
		shared.FontSize = self._font_size
		shared.Searchable = node.Searchable ~= false
		shared.Padding = padding
		shared.layout = {
			MinSize = size,
			MaxSize = Vec2(0, size.y),
			GrowWidth = 1,
		}
		control = PropertyEnum(shared)
	elseif kind == "number" or kind == "integer" then
		local is_integer = (node.NumberType or "float") == "int" or kind == "integer"
		shared.Value = tonumber(node.Value) or 0
		shared.Min = node.Min
		shared.Max = node.Max
		shared.Step = node.Step or (is_integer and 1 or 0.1)
		shared.Integer = is_integer
		shared.Precision = node.Precision ~= nil and node.Precision or self.NumberPrecision
		shared.DragStep = node.DragStep
		shared.DragPrecisionBoost = node.DragPrecisionBoost
		shared.ShowStepper = node.ShowStepper == true
		shared.ShowSlider = node.ShowSlider == true
		shared.Logarithmic = node.Logarithmic == true
		shared.Cursor = node.Cursor or "vertical_resize"
		shared.Size = size
		shared.MinSize = size
		shared.MaxSize = Vec2(0, size.y)
		shared.Padding = padding
		shared.FontSize = self._font_size
		shared.layout = {FitWidth = false}
		control = PropertyNumber(shared)
	elseif type_info and (type_info.components or node.Components) then
		shared.Value = node.Value
		shared.Components = type_info.components or node.Components
		shared.Factory = type_info.factory
		shared.Min = node.Min
		shared.Max = node.Max
		shared.Precision = node.Precision ~= nil and node.Precision or self.NumberPrecision
		shared.DragStep = node.DragStep
		shared.DragPrecisionBoost = node.DragPrecisionBoost
		shared.Cursor = node.Cursor
		shared.Swatch = kind == "color"
		shared.SwatchSize = node.SwatchSize
		shared.ComponentWidth = node.ComponentWidth
		shared.ValueWidth = self.ValueWidth
		shared.RowHeight = row_height
		shared.FontSize = self._font_size
		shared.FieldPadding = padding
		shared.ChildGap = gap
		shared.OnSwatchClick = on_swatch_click
		shared.layout = {
			MinSize = size,
			MaxSize = Vec2(0, size.y),
		}
		control = PropertyVector(shared)
	elseif type_info and type_info.object then
		shared.Value = node.Value
		shared.RowHeight = row_height
		shared.FontSize = self._font_size
		shared.FieldPadding = padding
		shared.ChildGap = gap
		shared.ActionButtonSize = node.ActionButtonSize
		shared.ActionPreviewPadding = node.ActionPreviewPadding
		shared.GetDisplayText = node.GetDisplayText or type_info.get_display_text
		shared.GetActionTexture = node.GetActionTexture or node.GetPreviewTexture or type_info.get_preview_texture
		shared.OnDrawActionButton = node.OnDrawActionButton and on_object_draw_action or nil
		shared.OnActionButton = on_object_action
		shared.layout = {
			MinSize = size,
			MaxSize = Vec2(0, size.y),
		}
		control = PropertyObject(shared)
	elseif kind == "asset" or kind == "sound" then
		shared.Value = node.Value == nil and "" or tostring(node.Value)
		shared.AssetCategory = node.AssetCategory
		shared.Tooltip = get_string_tooltip
		shared.TooltipMaxWidth = 360
		shared.FontSize = self._font_size
		shared.Padding = padding
		shared.Size = size
		shared.MinSize = size
		shared.MaxSize = Vec2(0, size.y)

		if kind == "sound" then
			shared.OnPlay = node.PlayAction and on_sound_play or nil
			control = PropertySound(shared)
		else
			control = PropertyAsset(shared)
		end
	elseif kind == "curve" then
		shared.Value = node.Value
		shared.Kind = node.Kind
		shared.Min = node.Min
		shared.Max = node.Max
		shared.Size = size
		shared.MinSize = size
		shared.MaxSize = Vec2(0, size.y)
		shared.layout = {FitWidth = false}
		control = PropertyCurve(shared)
	elseif kind == "color_range" then
		shared.Value = node.Value
		shared.RowHeight = row_height
		shared.layout = {
			MinSize = size,
			MaxSize = Vec2(0, size.y),
		}
		control = PropertyColorRange(shared)
	elseif kind == "code" then
		shared.Value = node.Value == nil and "" or tostring(node.Value)
		shared.Language = node.CodeLanguage
		shared.OnGetStatus = node.GetStatus
		shared.FontSize = self._font_size
		shared.FieldPadding = padding
		shared.RowHeight = row_height
		shared.layout = {
			MinSize = size,
			MaxSize = Vec2(0, size.y),
		}
		control = PropertyCode(shared)
	elseif node.Multiline then
		shared.Value = node.Value == nil and "" or tostring(node.Value)
		shared.ApplyText = node.ApplyText
		shared.FontSize = self._font_size
		shared.FieldPadding = padding
		shared.ValueWidth = self.ValueWidth
		shared.RowHeight = row_height
		shared.Tooltip = kind == "string" and get_string_tooltip or nil
		shared.TooltipMaxWidth = 360
		shared.ChildGap = gap
		control = PropertyText(shared)
	else
		shared.Value = node.Value == nil and "" or tostring(node.Value)
		shared.Tooltip = kind == "string" and get_string_tooltip or nil
		shared.TooltipMaxWidth = 360
		shared.FontSize = self._font_size
		shared.Padding = padding
		shared.Size = size
		shared.MinSize = size
		shared.MaxSize = Vec2(0, size.y)
		shared.layout = {FitWidth = false}
		control = PropertyValue(shared)
	end

	if control.DefaultEncoded == nil and control.Default == nil then
		control:SetDefaultEncoded(control:EncodeValue())
	end

	return control
end

function META:collect_rows(nodes, parent_path, label_prefix, out, first, last)
	for index = first or 1, last or #nodes do
		local node = nodes[index]
		local path = build_path(parent_path, index)
		local label = label_prefix and
			(
				label_prefix .. " / " .. get_node_text(node, path)
			)
			or
			get_node_text(node, path)

		if has_entries(get_node_children(node)) then
			self:collect_rows(get_node_children(node), path, label, out)
		else
			out[#out + 1] = {
				node = node,
				path = path,
				key = get_node_key(node, path),
				label = label,
			}
		end
	end
end

function META:build_rows_panel(entries, indent)
	local left_children = {}
	local right_children = {}

	for i, entry in ipairs(entries) do
		local alternate = i % 2 == 0
		local info = {
			key = entry.key,
			node = entry.node,
			path = entry.path,
			is_hovered = false,
		}
		self._row_infos[entry.key] = info
		local height = self:get_row_height(entry.node)
		info.panel = PropertyRow{
			Name = "property_label_row",
			Editor = self,
			Info = info,
			Alternate = alternate,
			Selectable = true,
			Tooltip = entry.node.Description,
			TooltipMaxWidth = 420,
			layout = {
				MinSize = Vec2(0, height),
				MaxSize = Vec2(0, height),
				Padding = Rect(self._label_inset, 0, 0, 0),
			},
		}
		info.text = Text{
			Parent = info.panel,
			Text = entry.label,
			Highlight = self._filter_tokens,
			FontSize = self._font_size,
			Elide = true,
			ElideString = "...",
			IgnoreMouseInput = true,
			layout = {
				GrowWidth = 1,
				MinSize = Vec2(10, 0),
				FitWidth = false,
				FitHeight = true,
			},
		}
		local badge = entry.node.Badge

		if badge then
			Text{
				Parent = info.panel,
				Text = badge.Text,
				FontSize = self._font_size,
				Color = badge.Color,
				IgnoreMouseInput = true,
				layout = {FitWidth = true, FitHeight = true},
			}
		end

		self:refresh_row_text(info)
		left_children[i] = info.panel
		info.editor_panel = self:create_control(entry.node, entry.path, entry.key)
		local editor_row = PropertyRow{
			Name = "property_editor_row",
			Editor = self,
			Info = info,
			Alternate = alternate,
			Tooltip = entry.node.Description,
			TooltipMaxWidth = 420,
			layout = {
				MinSize = Vec2(0, height),
				MaxSize = Vec2(0, height),
				AlignmentY = entry.node.Multiline and "start" or "center",
			},
		}
		editor_row:AddChild(info.editor_panel)

		if entry.node.RowButtons then
			for _, button in ipairs(entry.node.RowButtons) do
				IconButton{
					Parent = editor_row,
					Icon = button.Icon,
					Tooltip = button.Tooltip,
					OnClick = button.OnClick,
				}
			end
		end

		right_children[i] = editor_row
	end

	local split_row = Panel.New{
		Name = "property_split_row",
		transform = true,
		layout = {
			Direction = "x",
			GrowWidth = 1,
			FitHeight = true,
			AlignmentY = "stretch",
			ChildGap = 0,
			Padding = Rect(indent or 0, 0, 0, 0),
		},
		visual = true,
	}
	local key_column = Column{
		layout = {
			GrowWidth = 0,
			FitHeight = true,
			FitWidth = false,
			AlignmentX = "stretch",
			ChildGap = 0,
			MinSize = Vec2(self._key_width, 0),
			MaxSize = Vec2(self._key_width, 0),
		},
		visual = {Clipping = true},
	}(left_children)
	self._category_key_columns[#self._category_key_columns + 1] = key_column
	split_row{
		key_column,
		Column{
			layout = {
				GrowWidth = 1,
				FitHeight = true,
				FitWidth = false,
				AlignmentX = "stretch",
				ChildGap = 0,
			},
		}(right_children),
	}
	self._category_dividers[#self._category_dividers + 1] = PropertyDivider{
		Parent = split_row,
		Editor = self,
		Container = split_row,
		Thickness = self._divider_width,
		RestAlpha = self.DividerDrawAlpha,
	}
	return split_row
end

local function is_block(node)
	return node.IsGroup or node.Type == "list" or node.Type == "add" or node.Type == "panel"
end

local function open_node_menu(actions, items)
	items = items or {}

	for _, action in ipairs(actions) do
		items[#items + 1] = MenuItem{Text = action.Text, Icon = action.Icon, OnClick = action.OnClick}
	end

	Panel.OpenContextMenu({
		OnClose = function(self)
			self:Remove()
		end,
	}, items)
	return true
end

local function on_group_header_menu(collapsible)
	return open_node_menu(collapsible.CategoryNode.ContextActions)
end

local function on_list_header_menu(collapsible)
	local node = collapsible.CategoryNode
	local actions = node.Actions
	local items = {
		MenuItem{
			Text = "Add item",
			Icon = "plus",
			OnClick = function()
				actions.Add()
			end,
		},
	}

	if actions.Sort then
		items[#items + 1] = MenuItem{Text = "Sort", OnClick = actions.Sort}
	end

	if actions.Copy then
		items[#items + 1] = MenuItem{
			Text = "Copy as Lua",
			Icon = "copy",
			OnClick = function()
				clipboard.Set(actions.Copy())
			end,
		}
	end

	if actions.Paste then
		items[#items + 1] = MenuItem{
			Text = "Paste lines as items",
			Icon = "paste",
			OnClick = function()
				actions.Paste(clipboard.Get() or "")
			end,
		}
	end

	items[#items + 1] = MenuItem{
		Text = "Clear",
		Icon = "trash",
		Disabled = #node.Items == 0,
		OnClick = actions.Clear,
	}
	return open_node_menu(node.ContextActions or {}, items)
end

function META:build_list_panel(node, path, level, is_last)
	local key = get_node_key(node, path)
	local collapsed = self._collapsed_state[key]

	if node.Collapsed == true then self._closed_by_default[key] = true end

	if collapsed == nil then collapsed = node.Collapsed == true end

	if self._filter_tokens then collapsed = false end

	local toggle_size, guide_step = theme.active:GetTreeMetrics()
	local body = PropertyList{
		Editor = self,
		Node = node,
		Path = path,
		Level = level,
		Indent = level * guide_step + toggle_size,
	}
	local list = Collapsible{
		Editor = self,
		CategoryKey = key,
		CategoryNode = node,
		Title = get_node_text(node, path),
		Tooltip = node.Description,
		TooltipMaxWidth = 420,
		Badge = tostring(#node.Items),
		BadgeColor = "text_disabled",
		HeaderMode = "text",
		HeaderHeight = self:get_row_height(node),
		HeaderPadding = Rect(0, 0, 4, 0),
		HeaderGap = self.HeaderGap or "XXS",
		HeaderFontSize = self._font_size,
		HeaderTextColor = "text",
		Tree = {Level = level, IsLast = is_last},
		HeaderButtons = node.Display ~= "chips" and
			{
				{Icon = "plus", Tooltip = "Add item", OnClick = node.Actions.Add},
			} or
			nil,
		OnHeaderContextMenu = on_list_header_menu,
		Padding = "none",
		Collapsed = collapsed,
		OnToggle = on_category_toggle,
	}{body}
	self._category_refs[key] = list

	if node.FocusIndex then
		timer.Delay(0.05, function()
			if body:IsValid() then body:Focus() end
		end)
	end

	return list
end

function META:build_item_group(list, item, index, path, level, is_last)
	local actions = list.Node.Actions
	local count = #list.Node.Items
	local collapsed = self._collapsed_state[item.Key]

	if collapsed == nil then collapsed = item.Collapsed ~= false end

	if self._filter_tokens then collapsed = false end

	local buttons = {}

	if index > 1 then
		buttons[#buttons + 1] = {
			Icon = "arrow_up",
			Tooltip = "Move up",
			OnClick = function()
				actions.Move(index, index - 1)
			end,
		}
	end

	if index < count then
		buttons[#buttons + 1] = {
			Icon = "arrow_down",
			Tooltip = "Move down",
			OnClick = function()
				actions.Move(index, index + 1)
			end,
		}
	end

	for _, button in ipairs(item.HeaderButtons or {}) do
		buttons[#buttons + 1] = button
	end

	local group = Collapsible{
		Editor = self,
		CategoryKey = item.Key,
		Title = index .. "  " .. get_node_text(item, path),
		HeaderMode = "text",
		HeaderHeight = self:get_row_height(item),
		HeaderPadding = Rect(0, 0, 4, 0),
		Tree = {Level = level, IsLast = is_last},
		HeaderGap = self.HeaderGap or "XXS",
		HeaderFontSize = self._font_size,
		HeaderTextColor = "text",
		HeaderButtons = buttons,
		OnHeaderContextMenu = function()
			list:OpenItemMenu(index)
			return true
		end,
		Padding = "none",
		Collapsed = collapsed,
		OnToggle = on_category_toggle,
	}(self:build_blocks(item.Children, path, level))
	self._category_refs[item.Key] = group
	return group
end

function META:build_blocks(nodes, path, level)
	local children = {}
	local entries = {}
	local blocks = {}

	for index, node in ipairs(nodes) do
		if is_block(node) then
			blocks[#blocks + 1] = index
		else
			self:collect_rows(nodes, path, nil, entries, index, index)
		end
	end

	if #entries > 0 then
		local toggle_size, guide_step = theme.active:GetTreeMetrics()
		children[1] = self:build_rows_panel(entries, level > 1 and (level - 1) * guide_step + toggle_size or 0)
	end

	for position, index in ipairs(blocks) do
		local block = nodes[index]
		local block_path = build_path(path, index)
		local is_last = position == #blocks

		if block.Type == "list" then
			children[#children + 1] = self:build_list_panel(block, block_path, level, is_last)
		elseif block.Type == "add" then
			children[#children + 1] = self:build_add_panel(block, block_path)
		elseif block.Type == "panel" then
			children[#children + 1] = block.Build(block, self)
		else
			children[#children + 1] = self:build_group_panel(block, block_path, level, is_last)
		end
	end

	return children
end

function META:build_add_panel(node, path)
	local height = self:get_row_height(node)
	local row = Panel.New{
		Name = "property_add_row",
		transform = true,
		layout = {
			Direction = "x",
			GrowWidth = 1,
			AlignmentX = "center",
			AlignmentY = "center",
			MinSize = Vec2(0, height),
			MaxSize = Vec2(0, height),
		},
	}
	IconButton{
		Parent = row,
		Icon = "plus",
		Tooltip = node.Tooltip or "Add",
		OnClick = function()
			open_node_menu(node.Items)
		end,
	}
	return row
end

function META:build_group_panel(node, path, level, is_last)
	local key = get_node_key(node, path)
	local collapsed = self._collapsed_state[key]

	if node.Collapsed == true then self._closed_by_default[key] = true end

	if collapsed == nil then collapsed = node.Collapsed == true end

	if self._filter_tokens then collapsed = false end

	local group = Collapsible{
		Editor = self,
		CategoryKey = key,
		CategoryNode = node,
		Title = get_node_text(node, path),
		Tooltip = node.Description,
		TooltipMaxWidth = 420,
		HeaderMode = "text",
		HeaderHeight = self:get_row_height(node),
		HeaderPadding = Rect(0, 0, 4, 0),
		Tree = {Level = level, IsLast = is_last},
		HeaderGap = self.HeaderGap or "XXS",
		HeaderFontSize = self._font_size,
		HeaderTextColor = "text",
		OnHeaderContextMenu = node.ContextActions and on_group_header_menu or nil,
		Padding = "none",
		Collapsed = collapsed,
		OnToggle = on_category_toggle,
	}(self:build_blocks(get_node_children(node), path, level + 1))
	self._category_refs[key] = group
	return group
end

local function on_category_header_context_menu(category)
	local node = category.CategoryNode
	local items = category.Editor.OnCategoryContextMenu(node.Object, node.Text, node.Owner)

	if not items or #items == 0 then return end

	Panel.OpenContextMenu({
		OnClose = function(self)
			self:Remove()
		end,
	}, items)
	return true
end

function META:build_category_panel(node, path, key)
	local collapsed = self._collapsed_state[key]

	if collapsed == nil then
		collapsed = node.Collapsed == true or node.Expanded == false
	end

	if node.Collapsed == true then self._closed_by_default[key] = true end

	if self._filter_tokens then collapsed = false end

	local children = self:build_blocks(get_node_children(node), path, 1)

	if #children == 0 then
		children[1] = Text{
			Text = "No editable properties.",
			FontSize = self._font_size,
			Color = "text_disabled",
			IgnoreMouseInput = true,
		}
	end

	local badge = node.Badge

	if badge and badge.HideWithTabs and self._tabs_visible then badge = nil end

	local category = Collapsible{
		Editor = self,
		CategoryKey = key,
		CategoryNode = node,
		OnHeaderContextMenu = on_category_header_context_menu,
		Title = get_node_text(node, path),
		Tooltip = node.Description,
		TooltipMaxWidth = 420,
		Badge = badge and badge.Text,
		BadgeColor = badge and badge.Color,
		HeaderButtonColor = node.Badge and node.Badge.HeaderColor or "primary",
		HeaderMode = "filled",
		HeaderHeight = self:get_row_height(node),
		HeaderPadding = node.HeaderPadding or self._padding,
		HeaderGap = node.HeaderGap ~= nil and node.HeaderGap or self.HeaderGap or "XXS",
		HeaderFontSize = self._font_size,
		HeaderTextColor = "text_on_accent",
		Padding = "none",
		Collapsed = collapsed,
		OnToggle = on_category_toggle,
	}(children)
	self._category_refs[key] = category
	return category
end

function META:SetActiveTab(name)
	self._active_tab = name
	self:rebuild_categories()
	return self
end

function META:GetActiveTab()
	return self._active_tab
end

function META:update_tabs(items)
	local tabs = {}
	local seen = {}

	for _, node in ipairs(items) do
		if node.Tab and not seen[node.Tab] then
			seen[node.Tab] = true
			tabs[#tabs + 1] = node.Tab
		end
	end

	self._tabs_visible = #tabs >= 2

	if #tabs < 2 then
		self._tab_bar:SetTabs({})
		return nil
	end

	local active = seen[self._active_tab] and self._active_tab or tabs[1]
	self._tab_bar:SetTabs(tabs)
	self._tab_bar:SetValue(active)
	return active
end

-- the panel this one is scrolled in, if any
local function find_scroll_panel(panel)
	local parent = panel:GetParent()

	while parent and parent:IsValid() do
		if parent.HoldScroll then return parent end

		parent = parent:GetParent()
	end
end

function META:rebuild_categories()
	-- the rows are built anew, which leaves nothing to scroll for a moment: the place is kept
	local scroll_panel = find_scroll_panel(self)

	if scroll_panel then scroll_panel:HoldScroll() end

	self._row_infos = {}
	self._category_refs = {}
	self._category_key_columns = {}
	self._category_dividers = {}
	self._content:RemoveChildren()
	local items = self._filter_tokens and
		filter_nodes(self._items, self._filter_tokens) or
		self._items
	local active_tab = self:update_tabs(items)
	local visible = {}

	if #items == 0 then
		self._content:AddChild(
			Text{
				Text = "No matches.",
				FontSize = self._font_size,
				Color = "text_disabled",
				IgnoreMouseInput = true,
				layout = {Padding = Rect() + self._padding_rect},
			}
		)
	end

	for index, node in ipairs(items) do
		if not active_tab or node.Tab == active_tab then
			local path = build_path(nil, index)
			visible[#visible + 1] = node
			self._content:AddChild(self:build_category_panel(node, path, get_node_key(node, path)))
		end
	end

	if self._selected_key and not find_node_by_key(visible, self._selected_key) then
		self._selected_key = nil
	end

	if not self._selected_key then
		local first_node, first_path = find_first_leaf(visible)
		self._selected_key = first_node and get_node_key(first_node, first_path) or nil
	end

	if self._selected_key then
		self:sync_selection(self._selected_key, true)
	else
		self.OnSelect(nil, nil, nil)
	end

	self:apply_shared_key_width()
	self:update_value_windows()
end

do
	local function get_component_name(entity, component)
		for name, value in pairs(entity.component_map or {}) do
			if value == component then return name end
		end

		return component.Type or "component"
	end

	local function set_target_property(target, info, value)
		if info.set then
			info.set(target, value)
		else
			objects.SetProperty(target, info.var_name, value)
		end
	end

	local function is_property_active(value)
		return value ~= nil and
			value ~= false and
			value ~= 0 and
			value ~= "none" and
			value ~= ""
	end

	local function add_to_category(children, groups, category_key, info, node)
		if not info.category then
			children[#children + 1] = node
			return
		end

		local group = groups[info.category]

		if not group then
			group = {
				Key = category_key .. "/#" .. info.category,
				Text = info.category,
				IsGroup = true,
				Collapsed = info.category_collapsed == true,
				Children = {},
			}
			groups[info.category] = group
			children[#children + 1] = group
		end

		group.Children[#group.Children + 1] = node
	end

	-- whether a property is what it is when its object is made
	local function is_default_value(target, info)
		local ok, value = pcall(objects.GetProperty, target, info.var_name)

		if not ok then return false end

		local default = info.default

		if value == nil or default == nil then
			return value == default or
				type(value) == "table" and
				not getmetatable(value)
				and
				next(value) == nil
		end

		if type(value) == "cdata" then return tostring(value) == tostring(default) end

		if type(value) == "table" then return false end

		return value == default
	end

	local function build_context_actions(editor, info, target)
		local out

		if info.context_actions then
			out = {}

			for _, action in ipairs(info.context_actions) do
				out[#out + 1] = {
					Text = action.Text,
					OnClick = function()
						action.action(target)
					end,
				}
			end
		end

		local extra = editor.OnContextActions(target, info)

		if extra then
			out = out or {}

			for _, action in ipairs(extra) do
				out[#out + 1] = action
			end
		end

		return out
	end

	-- a rotation is kept as a quaternion and shown as pitch, yaw and roll in degrees. The angles that were typed
	-- are what the row keeps showing for as long as the rotation is still the one they made, since the same
	-- rotation read back can come out as other angles
	local function quat_to_degrees(q)
		local ang = q:GetAngles()
		return Vec3(math.deg(ang.x), math.deg(ang.y), math.deg(ang.z))
	end

	local function degrees_to_quat(v)
		return Quat():SetAngles(Ang3(math.rad(v.x), math.rad(v.y), math.rad(v.z)))
	end

	local function is_same_rotation(a, b)
		return math.abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w) > 0.999999
	end

	local function show_as_degrees(editor, node_key, target, get_value)
		-- kept on the editor so the typed angles are still shown after its rows are built again
		local function get_typed()
			local typed = editor._typed_rotations[node_key]

			if typed and typed.target == target then return typed end
		end

		return function()
			local q = get_value()

			if q == nil then return nil end

			local typed = get_typed()

			if typed and is_same_rotation(q, typed.quat) then return typed.degrees:Copy() end

			editor._typed_rotations[node_key] = nil
			return quat_to_degrees(q)
		end,
		function(degrees)
			local typed = {target = target, degrees = Vec3(degrees.x, degrees.y, degrees.z)}
			typed.quat = degrees_to_quat(typed.degrees)
			editor._typed_rotations[node_key] = typed
			return typed.quat:Copy()
		end
	end

	local function build_property_node(editor, target, category_key, category_name, info)
		if info.type == "action" then
			return {
				Type = "action",
				Key = category_key .. "/" .. (info.key or info.var_name),
				Text = info.var_name,
				ButtonText = info.button_text,
				-- one that turns something on stays lit as long as it is
				Mode = info.is_active and info.is_active(target) and "filled" or nil,
				OnAction = function()
					info.action(target)
				end,
			}
		end

		local resolved_type = property_type_aliases[info.type] or info.type
		local enums = info.enums or info.get_enums and info.get_enums(target)
		local node_type = enums and
			"enum" or
			info.asset and
			"asset" or
			info.code and
			"code" or
			resolved_type
		local get_value

		if info.get then
			get_value = function()
				return info.get(target)
			end
		else
			get_value = function()
				return objects.GetProperty(target, info.var_name)
			end
		end

		-- a property that holds a table is rows for what its shape says is in it, or its Lua source without one
		if info.shape or info.type == "table" then
			local badge = editor.OnGetPropertyBadge(target, info)
			local options = {
				target = target,
				key = category_key .. "/" .. (info.key or info.var_name),
				text = info.var_name,
				description = badge and badge.Tooltip,
				default = info.default,
				get = get_value,
				set = function(value)
					local old_value = get_value()

					if type(old_value) == "table" and not getmetatable(old_value) then
						old_value = table.copy(old_value)
					end

					editor._property_change_sync_blocked = editor._property_change_sync_blocked + 1
					local ok, err = pcall(set_target_property, target, info, value)
					editor._property_change_sync_blocked = math.max(0, editor._property_change_sync_blocked - 1)

					if not ok then
						print("editor failed to set property", target, category_name, info.var_name, err)
					else
						editor.OnPropertyEdited(target, info, old_value, get_value(), set_target_property)
					end

					return ok
				end,
				rebuild = function()
					timer.Delay(0, function()
						if editor:IsValid() and is_valid_object(editor._object) then
							editor:SetObject(editor._object)
						end
					end)
				end,
			}

			if info.shape then return PropertyShape.BuildNode(info.shape, options) end

			return PropertyShape.BuildSourceNode(options)
		end

		local requires = info.requires
		local badge = editor.OnGetPropertyBadge(target, info)
		local node_key = category_key .. "/" .. (info.key or info.var_name)
		local context_actions = build_context_actions(editor, info, target)
		local shown_value = get_value
		local from_shown
		local default = info.copy and info.copy() or info.default

		if node_type == "quat" then
			local as_quat = editor._quat_rows[node_key]

			if not as_quat then
				node_type = "vec3"
				shown_value, from_shown = show_as_degrees(editor, node_key, target, get_value)

				if default ~= nil then default = quat_to_degrees(default) end
			end

			context_actions = context_actions or {}
			context_actions[#context_actions + 1] = {
				Text = as_quat and "Show as degrees" or "Show as quaternion",
				OnClick = function()
					editor._quat_rows[node_key] = not as_quat or nil

					timer.Delay(0, function()
						if editor:IsValid() and is_valid_object(editor._object) then
							editor:SetObject(editor._object)
						end
					end)
				end,
			}
		end

		local node = {
			Type = node_type,
			IsEnabled = info.ReadOnly and
				function()
					return false
				end or
				requires and
				function()
					if type(requires) == "string" then
						return is_property_active(target[requires])
					end

					for i = 1, #requires do
						if not is_property_active(target[requires[i]]) then return false end
					end

					return true
				end,
			Key = node_key,
			Text = info.var_name,
			Value = shown_value(),
			Default = default,
			GetValue = shown_value,
			Min = info.min,
			Max = info.max,
			ShowSlider = info.slider,
			Multiline = info.multiline,
			AssetCategory = info.asset,
			CodeLanguage = info.code,
			ContextActions = context_actions,
			Badge = badge,
			LabelColor = badge and badge.Color,
			Description = badge and badge.Tooltip,
			GetStatus = info.status and function()
				return info.status(target)
			end,
		}
		local display_type = node_type

		if info.validate == "integer" then display_type = "integer" end

		local type_info = property_types[display_type]

		if type_info then
			if type_info.default_precision then
				node.Precision = type_info.default_precision
			end

			if type_info.get_display_text then
				node.GetDisplayText = type_info.get_display_text
			end

			if type_info.get_preview_texture then
				node.GetPreviewTexture = type_info.get_preview_texture
			end
		end

		if node_type == "material" or node_type == "texture" then
			node.OnActionButton = function(_, key, path, panel, commit_value)
				event.Call("PickObject", node_type, function(obj)
					commit_value(node, obj, key, path, panel)
				end)
			end
		end

		-- a property that can be picked in the scene (info.pick names what, a bone for example) gets a button for it.
		-- The pick sets it like an edit from outside the row, so the row follows
		if info.pick then
			node.RowButtons = {
				{
					Icon = "target",
					Tooltip = "pick in the scene",
					OnClick = function()
						event.Call(
							"PickObject",
							info.pick,
							function(value)
								local old_value = get_value()

								if old_value == value then return end

								set_target_property(target, info, value)
								editor.OnPropertyEdited(target, info, old_value, get_value(), set_target_property)
							end,
							{target = target}
						)
					end,
				},
			}
		end

		-- {{Icon, Tooltip, OnClick}, ...}
		if info.get_row_buttons then node.RowButtons = info.get_row_buttons(target) end

		if node_type == "enum" and enums then
			node.Options = {}

			for _, option in ipairs(enums) do
				node.Options[#node.Options + 1] = {
					Text = tostring(option),
					Value = option,
				}
			end
		end

		node.OnChange = function(_, next_value)
			if node_type == "integer" or info.validate == "integer" then
				next_value = math.floor((tonumber(next_value) or 0) + 0.5)
			end

			if from_shown then next_value = from_shown(next_value) end

			local old_value = get_value()

			if type(old_value) == "cdata" then
				old_value = old_value:Copy()
			elseif type(old_value) == "table" and not getmetatable(old_value) then
				old_value = table.copy(old_value)
			end

			editor._property_change_sync_blocked = editor._property_change_sync_blocked + 1
			local ok, err = pcall(set_target_property, target, info, next_value)
			editor._property_change_sync_blocked = math.max(0, editor._property_change_sync_blocked - 1)

			if not ok then
				print("editor failed to set property", target, category_name, info.var_name, err)
			else
				editor.OnPropertyEdited(target, info, old_value, get_value(), set_target_property)
			end

			return ok
		end
		return node
	end

	function META:SetObject(obj)
		for i = 1, #self._listeners do
			self._listeners[i]()
		end

		list.clear(self._listeners)
		self._object = obj
		local items = {}

		if is_valid_object(obj) then
			local categories = {}

			if obj.component_list then
				for _, component in ipairs(obj.component_list) do
					if component and component.IsValid and component:IsValid() then
						local component_name = get_component_name(obj, component)
						categories[#categories + 1] = {
							object = component,
							key = obj:GetGUID() .. "/" .. component_name,
							name = component_name,
						}
					end
				end
			else
				categories[#categories + 1] = {
					object = obj,
					key = obj:GetGUID() .. "/properties",
					name = get_object_label(obj),
				}
			end

			local order = {}

			for index, name in ipairs(self.CategoryOrder or {}) do
				order[name] = index
			end

			table.sort(categories, function(a, b)
				-- "script:label" is another script, ranked with the first
				local rank_a = order[a.name] or order[a.name:match("^[^:]+")] or math.huge
				local rank_b = order[b.name] or order[b.name:match("^[^:]+")] or math.huge

				if rank_a ~= rank_b then return rank_a < rank_b end

				return a.name < b.name
			end)

			for _, category in ipairs(categories) do
				local children = {}
				local groups = {}
				local more = {}
				-- the rows of something else of the object than its properties
				local rows = self.OnGetProperties(category.object)

				for _, info in ipairs(rows and {} or objects.GetStorableVariables(category.object)) do
					if info.Hidden then goto continue end

					if
						category.object.IsPropertyHidden and
						category.object:IsPropertyHidden(info.var_name)
					then
						goto continue
					end

					local node = build_property_node(self, category.object, category.key, category.name, info)

					-- what is seldom changed and is as it was made is kept out of the way
					if info.Advanced and is_default_value(category.object, info) then
						more[#more + 1] = node
					else
						add_to_category(children, groups, category.key, info, node)
					end

					::continue::
				end

				for _, info in ipairs(rows or category.object:GetDynamicProperties()) do
					add_to_category(
						children,
						groups,
						category.key,
						info,
						build_property_node(self, category.object, category.key, category.name, info)
					)
				end

				if more[1] then
					children[#children + 1] = {
						Key = category.key .. "/#more",
						Text = "more",
						IsGroup = true,
						Collapsed = true,
						Children = more,
					}
				end

				local badge = self.OnGetCategoryBadge(category.object, category.name)
				items[#items + 1] = {
					Key = category.key,
					Text = category.name,
					Object = category.object,
					Owner = obj,
					Expanded = true,
					Children = children,
					Badge = badge,
					Tab = badge and badge.Tab,
					Description = badge and badge.Tooltip,
				}
				self._listeners[#self._listeners + 1] = category.object:AddPropertyListener(function(_, key)
					if not self:IsValid() then return end

					if key == "DynamicProperties" then
						timer.Delay(0, function()
							PropertyValue.CallAfterDrag(self, function()
								if self:IsValid() and self._object == obj then self:SetObject(obj) end
							end)
						end)

						return
					end

					self:refresh_all_row_text()

					if self._property_change_sync_blocked > 0 then return end

					self:RefreshValueForKey(category.key .. "/" .. key)
					-- rows for what is in a table, as "Build.weight" of a property Build
					local start = category.key .. "/" .. key .. "."

					for row_key, info in pairs(self._row_infos) do
						if row_key:sub(1, #start) == start and info.node.GetValue then
							local value = info.node.GetValue(info.node, row_key, info.path)

							if value ~= info.node.Value then self:UpdateValueForKey(row_key, value) end
						end
					end
				end)
			end
		end

		self:SetItems(items)
	end
end

return META:Register()
