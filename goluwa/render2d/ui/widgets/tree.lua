local Vec2 = import("goluwa/structs/vec2.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local system = import("goluwa/system.lua")
local Text = import("goluwa/render2d/ui/elements/text.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local input = import("goluwa/input.lua")
local Rect = import("goluwa/structs/rect.lua")
local DIMMED_ALPHA = 0.45
local META = Panel:CreateTemplate("tree")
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
META:GetSet("IndentSize", nil)
META:GetSet("ToggleSize", nil)
META:GetSet("GuideStep", nil)
META:GetSet("BoxSize", nil)
META:GetSet("CustomPanelPosition", "before_label")
META:GetSet("LabelGrow", nil)
META:GetSet("ToggleOnRowClick", false)
-- with this, a click with ctrl held adds a row to the selection or takes it out, and one with shift held selects
-- all rows from the last one clicked to this one. The row selected last stays the one GetSelectedKey gives
META:GetSet("MultiSelect", false)
META:GetSet("DoubleClickTime", 0.3)
META:GetSet("AnimationTime", 0.18)
META:GetSet("DragThreshold", nil)
META:GetSet("LineColor", "border")
META:GetSet("BoxFillColor", "surface")
META:GetSet("BoxOutlineColor", "border")
META:GetSet("GlyphColor", "text")
META:GetSet("SelectedColor", "primary")
META:GetSet("HoverColor", "primary")
META:GetSet("RowFont", "body")
META:GetSet("LabelPadding", "XS")
META:GetSet("RowGap", nil)
META:GetSet("DropIndicatorColor", "primary")
META:GetSet("RefreshDebounce", 0)
-- with one root, the root is a header row with no toggle that is always open, and what is under it starts at
-- the left edge as roots do, one step and one line less on every row
META:GetSet("FlattenSingleRoot", false)
META:EndStorable()

-- room to the left, so the toggles and the header icon do not touch the edge of what the tree is in
local function get_tree_padding()
	return Rect(theme.active:GetSize("XS"), 0, 0, 0)
end

function META.PropDefaults()
	return {layout = {Padding = theme.Dynamic(get_tree_padding)}}
end

local function build_path(parent_path, index)
	if parent_path then return parent_path .. "/" .. index end

	return tostring(index)
end

function META:SetFlattenSingleRoot(flatten)
	self.FlattenSingleRoot = flatten == true

	if self._ready then self:Rebuild() end

	return self
end

-- whether this node is the one root that is shown as a header
function META:is_header(node)
	return self.FlattenSingleRoot and
		self._items and
		#self._items == 1 and
		self._items[1] == node
end

-- what a row's guide lines are drawn from: the row's own place in the tree, or one level up when the root is
-- a header
function META:get_guide_meta(meta)
	if
		not (
			self.FlattenSingleRoot and
			self._items and
			#self._items == 1
		) or
		meta.level == 0
	then
		return meta
	end

	local continuations = {}

	for i = 2, meta.level do
		continuations[i - 1] = meta.continuations[i] == true
	end

	return {
		level = meta.level - 1,
		index = meta.index,
		is_last = meta.is_last,
		parent_key = meta.parent_key,
		continuations = continuations,
		-- the rows right under the header have a line up to it
		joined = meta.level == 1,
	}
end

-- the column a toggle is centred in. A theme may draw its toggle a bit larger than the box, so there is
-- room for that on both sides, or it is cut off at the left edge of the tree
function META:GetToggleSize()
	return math.max(
		theme.active:ResolveSize(self.ToggleSize or "M"),
		self:GetBoxSize() + theme.active:GetSize("XXS")
	)
end

-- a tree's icons are a bit larger than the theme's, they are what a row is told apart by
function META:GetIconSize()
	return theme.active:GetSize("icon") + theme.active:GetSize("XXXS")
end

function META:GetBoxSize()
	return theme.active:ResolveSize(self.BoxSize or "toggle_box")
end

function META:GetDragThreshold()
	return theme.active:ResolveSize(self.DragThreshold or "XXS")
end

function META:GetGuideStep()
	if self.GuideStep then return theme.active:ResolveSize(self.GuideStep) end

	-- from the middle of a toggle to the middle of the icon beside it, so the line down to a node's children
	-- comes from the middle of its icon
	local toggle_size = self:GetToggleSize()
	local to_icon = toggle_size - math.floor(toggle_size / 2) + theme.active:GetSize("XXS") + math.floor(self:GetIconSize() / 2)
	return math.max(theme.active:ResolveSize(self.IndentSize or "M"), to_icon)
end

function META:OnCreate()
	self._items = self._items or {}
	self._expanded_state = {}
	self._row_infos = {}
	self._row_order = {}
	self._layout_serial = 0
	self._drag_state = {active = false, source_key = nil, drop_info = nil}
	self._row_click_times = {}
	self._click_clock = 0
	self._last_update_time = system.GetUnscaledElapsedTime()
	self._pending_expand_animation_key = nil
	self._mutation_blocked = 0
	self._pending_refresh = false
	self._refresh_deadline = 0
	self._refresh_debounce = self.RefreshDebounce
	self._refreshing = false
	self._ready = false
	META.BaseClass.OnCreate(self)
	self._ready = true
	self:Rebuild()
	self._pending_expand_animation_key = nil
	self._drag_enabled = true
	self:AddGlobalEvent("Update")
end

function META:OnUpdate()
	local now = system.GetUnscaledElapsedTime()
	self._click_clock = self._click_clock + math.min(now - self._last_update_time, self.DoubleClickTime / 2)
	self._last_update_time = now

	if
		self._pending_refresh and
		system.GetUnscaledElapsedTime() >= self._refresh_deadline
	then
		self._pending_refresh = false
		self:Refresh(true)
	end

	self:materialize_visible_rows()
end

function META:OnLayoutUpdated()
	self._layout_serial = self._layout_serial + 1
end

function META.OnGetText() end

function META.OnGetNodePanel() end

-- the buttons at the right edge of a row, a list of {Name, Icon, ActiveIcon, Color, Tooltip, IsActive(), OnClick()}. Those that are not active are only seen
-- while the row is hovered
function META.OnGetNodeButtons(node, key, path) end

function META.OnIncludeNode() end

function META.OnCanDragNode() end

function META.OnCanDropInside() end

function META.OnCanDrop() end

function META.OnIsExpanded() end

function META.OnGetDynamicChildren() end

function META.OnGetTextColor() end

function META.OnIsNodeDimmed(node, path, key) end

function META.OnSelect() end

function META.OnSelectionChanged() end

function META.OnToggle() end

function META.OnDrop() end

function META.OnNodeHover() end

function META.OnNodeDoubleClick(node, key, path) end

function META.OnNodeContextMenu() end

function META:BlockMutations()
	self._mutation_blocked = self._mutation_blocked + 1
	return self
end

function META:UnblockMutations()
	self._mutation_blocked = math.max(0, self._mutation_blocked - 1)
	return self
end

function META:AreMutationsBlocked()
	return self._mutation_blocked > 0
end

function META:Refresh(force)
	return self:Rebuild(force)
end

function META:SetItems(new_items)
	self._items = new_items or {}

	if self._ready then self:Rebuild() end

	return self
end

function META:GetItems()
	return self._items
end

function META:SetSelectedKey(key)
	local previous_key = self._selected_key
	self._selected_key = key

	-- a row outside of what is selected becomes the only one selected
	if self._selection and not (key and self._selection[key]) then
		self:clear_selection_set()
	end

	if not self._ready then return self end

	self:refresh_row_text(self._row_infos[previous_key])
	self:refresh_row_text(self._row_infos[key])
	return self
end

-- every selected key, the one GetSelectedKey gives first
function META:GetSelectedKeys()
	local keys = {}

	if self._selected_key then keys[1] = self._selected_key end

	if self._selection then
		for _, key in ipairs(self._row_order) do
			if self._selection[key] and key ~= self._selected_key then
				keys[#keys + 1] = key
			end
		end
	end

	return keys
end

function META:SetSelectedKeys(keys)
	self._selection = nil

	if keys[2] then
		self._selection = {}

		for _, key in ipairs(keys) do
			self._selection[key] = true
		end
	end

	self._selected_key = keys[1]
	self:refresh_selection()
	return self
end

function META:clear_selection_set()
	if not self._selection then return end

	self._selection = nil
	self:refresh_selection()
end

function META:refresh_selection()
	if not self._ready then return end

	for _, info in pairs(self._row_infos) do
		self:refresh_row_text(info)
	end
end

-- a click with ctrl or shift held, see MultiSelect
function META:select_with_modifier(node, path, key, range)
	local selection = self._selection or {}
	self._selection = selection

	if self._selected_key then selection[self._selected_key] = true end

	local anchor = self._anchor_key or self._selected_key

	if range and anchor and self._row_infos[anchor] then
		for selected in pairs(selection) do
			selection[selected] = nil
		end

		local inside = false

		for _, row_key in ipairs(self._row_order) do
			local edge = row_key == anchor or row_key == key
			local info = self._row_infos[row_key]

			if
				(
					edge or
					inside
				)
				and
				info and
				not info.node.Disabled and
				not self:is_header(info.node)
			then
				selection[row_key] = true
			end

			if edge then
				if inside or anchor == key then break end

				inside = true
			end
		end

		selection[key] = true
		self:set_selected(node, path, key)
	elseif selection[key] and next(selection, next(selection)) ~= nil then
		-- taken out of the selection. When it was the one selected last, another one is
		selection[key] = nil

		if key == self._selected_key then
			for _, row_key in ipairs(self._row_order) do
				local info = selection[row_key] and self._row_infos[row_key]

				if info then
					self:set_selected(info.node, info.path, info.key)

					break
				end
			end
		end
	else
		selection[key] = true
		self._anchor_key = key
		self:set_selected(node, path, key)
	end

	self:refresh_selection()
	self.OnSelectionChanged(self:GetSelectedKeys())
end

function META:GetSelectedKey()
	return self._selected_key
end

function META:ExpandAll()
	self:apply_branch_state(self._items, nil, true)
	self:refresh_visibility()
	return self
end

function META:CollapseAll()
	self:apply_branch_state(self._items, nil, false)
	self:refresh_visibility()
	return self
end

function META:ExpandToKey(key)
	self:expand_to_key(self._items, nil, key)
	self:refresh_visibility()
	return self
end

function META:EnsureVisible(key, padding)
	if key == nil then return self end

	local info = self._row_infos[key]

	if not (info and info.clip and info.clip:IsValid()) then return self end

	local parent = self:GetParent()

	while parent and parent.IsValid and parent:IsValid() do
		if parent.ScrollChildIntoView then
			parent:ScrollChildIntoView(info.clip, padding)

			break
		end

		parent = parent:GetParent()
	end

	return self
end

function META:OnThemeChanged()
	self:Rebuild(true)
end

function META:Rebuild(force)
	if not self._ready then return self end

	if not force and self._refresh_debounce > 0 then
		self._pending_refresh = true
		self._refresh_deadline = system.GetUnscaledElapsedTime() + self._refresh_debounce
		return self
	end

	self._refreshing = true
	self:clear_drag_state()
	self._row_infos = {}
	self._row_order = {}
	self:RemoveAllChildren()
	local insert_index = 1

	for index, node in ipairs(self._items) do
		insert_index = self:add_node(
			node,
			{
				level = 0,
				index = index,
				is_last = index == #self._items,
				parent_key = nil,
				continuations = {},
			},
			nil,
			insert_index
		)
	end

	self:refresh_visibility()
	self._refreshing = false
	return self
end

function META:RefreshBranchForKey(key)
	if key == nil then return self:Rebuild() end

	local descriptor = self:find_item_descriptor(self._items, nil, nil, 0, {}, key)

	if not descriptor then return self:Rebuild() end

	local start_index

	for i, row_key in ipairs(self._row_order) do
		if row_key == key then
			start_index = i

			break
		end
	end

	if not start_index then return self:Rebuild() end

	self:clear_drag_state()
	self:remove_node_rows(key)
	self:add_node(descriptor.node, descriptor.meta, descriptor.parent_path, start_index)
	self:refresh_visibility()

	if self._pending_expand_animation_key == key then
		self._pending_expand_animation_key = nil
	end

	return self
end

function META:AddNode(node, parent_key)
	if not node then return self, "node is nil" end

	local insert_after_index = #self._row_order

	if parent_key then
		local parent_info = self._row_infos[parent_key]

		if not parent_info then return self:Rebuild(), "rebuild" end

		parent_info.has_children = true
		local found_child = false

		for i = #self._row_order, 1, -1 do
			local info = self._row_infos[self._row_order[i]]

			if info and info.parent_key == parent_key then
				insert_after_index = i
				found_child = true

				break
			end
		end

		if not found_child then
			for i = 1, #self._row_order do
				if self._row_order[i] == parent_key then
					insert_after_index = i

					break
				end
			end
		end

		if
			not self:is_expanded(parent_info.node, parent_info.path, parent_key, parent_info.has_children)
		then
			return self, "not expanded"
		end
	end

	local parent_info = parent_key and self._row_infos[parent_key] or nil
	local parent_path = parent_info and parent_info.path or nil
	local child_index = parent_info and #self:get_children(parent_info.node, parent_info.path) + 1 or 1
	local path = build_path(parent_path, child_index)
	local key = self:get_key(node, path)

	if self._row_infos[key] then return self, "no row info" end

	local continuations = {}

	if parent_info then
		local current = parent_info

		while current do
			local depth = 1

			for _ in current.path:gmatch("/") do
				depth = depth + 1
			end

			continuations[depth] = not (current.meta and current.meta.is_last)
			current = current.parent_key and self._row_infos[current.parent_key] or nil
		end
	end

	local level = 0

	if parent_info then
		for _ in parent_info.path:gmatch("/") do
			level = level + 1
		end
	end

	local meta = {
		level = level + 1,
		index = child_index,
		is_last = true,
		parent_key = parent_key,
		continuations = continuations,
	}
	self:add_node(node, meta, parent_path, insert_after_index + 1)
	self:refresh_visibility()
	return self
end

function META:remove_node_rows(key)
	local start_index

	for i, row_key in ipairs(self._row_order) do
		if row_key == key then
			start_index = i

			break
		end
	end

	if not start_index then return end

	local end_index = start_index

	for i = start_index + 1, #self._row_order do
		local info = self._row_infos[self._row_order[i]]

		if not (info and self:is_key_in_branch(key, info.key)) then break end

		end_index = i
	end

	for i = end_index, start_index, -1 do
		local row_key = self._row_order[i]
		local info = self._row_infos[row_key]

		if info and info.clip and info.clip:IsValid() then info.clip:Remove() end

		self._row_infos[row_key] = nil
		table.remove(self._row_order, i)
	end
end

function META:refresh_branch_children(parent_key)
	local parent_index

	for i, row_key in ipairs(self._row_order) do
		if row_key == parent_key then
			parent_index = i

			break
		end
	end

	if not parent_index then return end

	self:remove_node_rows_children(parent_key, parent_index)
	local parent_info = self._row_infos[parent_key]

	if not parent_info then return end

	local children = self:get_children(parent_info.node, parent_info.path)
	local level = 0

	for _ in parent_info.path:gmatch("/") do
		level = level + 1
	end

	local insert_index = parent_index + 1
	-- the lines of the levels above go on past these rows as they do past the parent's, and the parent's own
	-- level goes on when it has a sibling after it
	local parent_meta = parent_info.meta or {}
	local continuations = table.shallow_copy(parent_meta.continuations or {})

	for i = 1, level do
		if continuations[i] == nil then continuations[i] = false end
	end

	continuations[level + 1] = not parent_meta.is_last

	for child_index, child in ipairs(children) do
		local meta = {
			level = level + 1,
			index = child_index,
			is_last = child_index == #children,
			parent_key = parent_key,
			continuations = continuations,
		}
		insert_index = self:add_node(child, meta, parent_info.path, insert_index) or insert_index
	end

	self:refresh_visibility()
end

function META:remove_node_rows_children(parent_key, parent_index)
	local end_index

	for i = parent_index + 1, #self._row_order do
		local info = self._row_infos[self._row_order[i]]

		if not (info and self:is_key_in_branch(parent_key, info.key)) then break end

		end_index = i
	end

	if end_index then
		for i = end_index, parent_index + 1, -1 do
			local row_key = self._row_order[i]
			local info = self._row_infos[row_key]

			if info and info.clip and info.clip:IsValid() then info.clip:Remove() end

			self._row_infos[row_key] = nil
			table.remove(self._row_order, i)
		end
	end
end

function META:update_layout_now(entity)
	if not entity or not entity:IsValid() or not entity.layout then return end

	entity.layout:InvalidateLayout()
	local root = entity.layout
	local parent = entity:GetParent()

	while parent and parent:IsValid() and parent.layout do
		root = parent.layout
		parent = parent:GetParent()
	end

	if root.busy ~= nil then root:UpdateLayout() end
end

function META:get_text(node, path)
	local val = self.OnGetText(node, path)

	if val ~= nil then return tostring(val) end

	return tostring(node.Text or node.Label or node.Name or node.Value or node.Id or "Item")
end

function META:get_children(node, path)
	local dynamic = self.OnGetDynamicChildren(node, path)

	if dynamic ~= nil then return dynamic end

	return node.Children or {}
end

function META:has_children(node, path)
	if next(self:get_children(node, path)) then return true end

	if node.HasChildren ~= nil then return not not node.HasChildren end

	return false
end

function META:has_unexpanded_children(node, path)
	local dynamic = self.OnGetDynamicChildren(node, path)

	if dynamic ~= nil then return next(dynamic) ~= nil end

	if next(node.Children or {}) then return true end

	if node.HasChildren ~= nil then return not not node.HasChildren end

	return false
end

function META:get_key(node, path)
	return tostring(node.Key or node.Id or path)
end

function META:is_selected(node, path, key)
	if self._selection and self._selection[key] then return true end

	return self._selected_key ~= nil and self._selected_key == key
end

function META:is_expanded(node, path, key, has_children)
	if not has_children then return false end

	if self:is_header(node) then return true end

	local val = self.OnIsExpanded(node, path, key)

	if val ~= nil then return not not val end

	local expanded = self._expanded_state[key]

	if expanded == nil then
		expanded = node.Expanded == true
		self._expanded_state[key] = expanded
	end

	return expanded
end

function META:get_text_token(node, path, key)
	if node.Disabled then return "text_disabled" end

	if self:is_selected(node, path, key) then return "text_on_accent" end

	local color = self.OnGetTextColor(node, path, key)

	if color ~= nil then return color end

	return node.TextColor
end

function META:refresh_row_text(info)
	if not info or not info.text or not info.text:IsValid() then return end

	local selected = self:is_selected(info.node, info.path, info.key)
	info.text.style:SetBackgroundColor(selected and self.SelectedColor or nil)
	info.text.text:SetColor(self:get_text_token(info.node, info.path, info.key))
end

function META:is_key_in_branch(source_key, candidate_key)
	local current_key = candidate_key

	while current_key do
		if current_key == source_key then return true end

		local current_info = self._row_infos[current_key]

		if not current_info then break end

		current_key = current_info.parent_key
	end

	return false
end

function META:should_seed_open_fraction(meta)
	return meta.parent_key and
		self._pending_expand_animation_key and
		self:is_key_in_branch(self._pending_expand_animation_key, meta.parent_key)
end

function META:clear_drag_state()
	self._drag_state.active = false
	self._drag_state.source_key = nil
	self._drag_state.drop_info = nil
end

function META:can_drag_node(node, path, key)
	local val = self.OnCanDragNode(node, path, key)

	if val ~= nil then return not not val end

	return not node.Disabled
end

function META:can_drop_inside(node, path, key, has_children)
	local val = self.OnCanDropInside(node, path, key, has_children)

	if val ~= nil then return not not val end

	return has_children
end

function META:find_drop_info(source_info, global_pos)
	if not source_info then return nil end

	for _, key in ipairs(self._row_order) do
		local target_info = self._row_infos[key]

		if
			target_info and
			target_info.clip and
			target_info.clip:IsValid() and
			target_info.clip.visual and
			target_info.clip.visual:GetVisible() and
			target_info.clip.visual:IsHovered(global_pos)
		then
			if target_info.key == source_info.key then return nil end

			local local_pos = target_info.clip.transform:GlobalToLocal(global_pos)
			local height = math.max(target_info.clip.transform:GetHeight(), 1)
			local position
			local allow_inside = self:can_drop_inside(target_info.node, target_info.path, target_info.key, target_info.has_children)

			if allow_inside then
				local edge_size = math.max(4, height * 0.25)

				if local_pos.y <= edge_size then
					position = "before"
				elseif local_pos.y >= height - edge_size then
					position = "after"
				else
					position = "inside"
				end
			else
				position = local_pos.y < height / 2 and "before" or "after"
			end

			local parent_info
			local parent_key

			if position == "inside" then
				parent_info = target_info
				parent_key = target_info.key
			else
				parent_key = target_info.parent_key
				parent_info = parent_key and self._row_infos[parent_key] or nil
			end

			if self:is_key_in_branch(source_info.key, parent_key) then return nil end

			local drop_info = {
				source_node = source_info.node,
				source_key = source_info.key,
				source_path = source_info.path,
				target_node = target_info.node,
				target_key = target_info.key,
				target_path = target_info.path,
				parent_node = parent_info and parent_info.node or nil,
				parent_key = parent_key,
				parent_path = parent_info and parent_info.path or nil,
				position = position,
			}
			local can_drop = self.OnCanDrop(drop_info)

			if can_drop ~= nil and not can_drop then return nil end

			return drop_info
		end
	end

	return nil
end

function META:begin_drag(row_info)
	if not self._drag_enabled or not row_info then return end

	if
		row_info.toggle and
		row_info.toggle.mouse_input and
		row_info.toggle.mouse_input:GetHovered()
	then
		if
			row_info.body and
			row_info.body.draggable and
			row_info.body.draggable:IsDragging()
		then
			row_info.body.draggable:StopDragging()
		end

		return
	end

	self._drag_state.active = false
	self._drag_state.source_key = row_info.key
	self._drag_state.drop_info = nil

	-- with ctrl or shift held the click that follows decides what is selected, and one of several selected rows
	-- stays one of them until then
	if
		self.MultiSelect and
		(
			input.IsControlDown() or
			input.IsShiftDown() or
			self._selection and
			self._selection[row_info.key]
		)
	then
		return
	end

	self:set_selected(row_info.node, row_info.path, row_info.key)
end

function META:update_drag(row_info, delta, global_pos)
	if
		not self._drag_enabled or
		not row_info or
		self._drag_state.source_key ~= row_info.key
	then
		return true
	end

	if not self._drag_state.active then
		if delta:GetLength() < self:GetDragThreshold() then return true end

		self._drag_state.active = true
	end

	self._drag_state.drop_info = self:find_drop_info(row_info, global_pos)
	return true
end

function META:finish_drag(row_info)
	if
		not self._drag_enabled or
		not row_info or
		self._drag_state.source_key ~= row_info.key
	then
		return
	end

	local drop_info = self._drag_state.active and self._drag_state.drop_info or nil
	self:clear_drag_state()

	if drop_info then self.OnDrop(drop_info) end
end

function META:update_row_display(info)
	if not self._ready then return end

	if not (info and info.clip and info.clip:IsValid()) then return end

	local open_fraction = info.open_fraction or 0

	if not info.body then
		local target_h = (self._row_height or 0) * open_fraction
		info.clip.transform:SetHeight(target_h)
		info.clip.visual:SetVisible(target_h > 0.001)
		return
	end

	if not info.body:IsValid() then return end

	local clip_w = info.clip.transform:GetWidth()

	if open_fraction > 0.001 then info.clip.visual:SetVisible(true) end

	info.body.transform:SetWidth(clip_w)
	local body_h = info.body.transform:GetHeight()

	if open_fraction > 0.001 and body_h <= 0.001 and not self._materializing then
		self:update_layout_now(info.clip)
		body_h = info.body.transform:GetHeight()
	end

	local target_h = body_h * open_fraction
	info.clip.transform:SetHeight(target_h)
	info.clip.visual:SetVisible(target_h > 0.001)
	info.body.transform:SetY(-(body_h - target_h))

	if info.buttons then
		local size = info.buttons.transform:GetSize()
		-- the edge of a window is drawn over the last pixels
		info.buttons.transform:SetPosition(
			Vec2(
				clip_w - size.x - theme.active:GetSize("line") * 2,
				math.floor((body_h - size.y) / 2)
			)
		)
	end
end

function META:is_row_visible(info)
	local parent_key = info and info.parent_key

	while parent_key do
		local parent_info = self._row_infos[parent_key]

		if not parent_info then break end

		if
			not self:is_expanded(parent_info.node, parent_info.path, parent_info.key, parent_info.has_children)
		then
			return false
		end

		parent_key = parent_info.parent_key
	end

	return true
end

function META:refresh_visibility()
	for _, key in ipairs(self._row_order) do
		local info = self._row_infos[key]

		if not (info and info.clip and info.clip:IsValid() and info.clip.visual) then
			goto continue
		end

		local target = self:is_row_visible(info) and 1 or 0

		if info.open_fraction == nil then
			info.open_fraction = target
			self:update_row_display(info)
		elseif info.open_fraction ~= target then
			if self.AnimationTime <= 0 then
				info.open_fraction = target
				self:update_row_display(info)
			else
				local tree = self
				local animation_time = self.AnimationTime
				tree.animation:Animate{
					id = "tree_row_open_" .. key,
					get = function()
						return info.open_fraction or 0
					end,
					set = function(v)
						info.open_fraction = v
						tree:update_row_display(info)
					end,
					to = target,
					time = animation_time,
					interpolation = target > (info.open_fraction or 0) and "outExpo" or "outCubic",
				}
			end
		end

		::continue::
	end

	self:update_layout_now(self)
end

function META:fire_toggle(node, expanded, key, path)
	local val = self.OnIsExpanded(node, path, key)

	if val == nil then self._expanded_state[key] = expanded end

	self.OnToggle(node, expanded, key, path)
end

function META:set_expanded(node, path, key, expanded)
	if expanded then
		self._pending_expand_animation_key = key
		local dynamic_children = self.OnGetDynamicChildren(node, path)

		if dynamic_children ~= nil then
			node.Children = dynamic_children
			self:fire_toggle(node, expanded, key, path)
			self:refresh_branch_children(key)
			return
		end
	end

	self:fire_toggle(node, expanded, key, path)
	self:refresh_visibility()
end

function META:set_selected(node, path, key)
	local previous_key = self._selected_key
	self._selected_key = key

	if key ~= previous_key then self.OnSelect(node, key, path) end

	self:refresh_row_text(self._row_infos[previous_key])
	self:refresh_row_text(self._row_infos[key])
end

function META:apply_branch_state(nodes, parent_path, expanded)
	for index, node in ipairs(nodes) do
		local path = build_path(parent_path, index)
		local key = self:get_key(node, path)
		local children = self:get_children(node, path)

		if next(children) then
			self:fire_toggle(node, expanded, key, path)
			self:apply_branch_state(children, path, expanded)
		end
	end
end

function META:find_item_descriptor(nodes, parent_path, parent_key, level, continuations, target_key)
	for index, node in ipairs(nodes) do
		local path = build_path(parent_path, index)
		local key = self:get_key(node, path)
		local meta = {
			level = level,
			index = index,
			is_last = index == #nodes,
			parent_key = parent_key,
			continuations = continuations,
		}

		if key == target_key then
			return {node = node, path = path, key = key, meta = meta, parent_path = parent_path}
		end

		local children = self:get_children(node, path)

		if next(children) then
			local child_continuations = table.shallow_copy(continuations)
			child_continuations[level + 1] = index ~= #nodes
			local found = self:find_item_descriptor(children, path, key, level + 1, child_continuations, target_key)

			if found then return found end
		end
	end
end

function META:expand_to_key(nodes, parent_path, target_key)
	for index, node in ipairs(nodes) do
		local path = build_path(parent_path, index)
		local key = self:get_key(node, path)
		local children = self:get_children(node, path)

		if key == target_key then return true end

		if next(children) and self:expand_to_key(children, path, target_key) then
			self:fire_toggle(node, true, key, path)
			return true
		end
	end

	return false
end

-- a node is dimmed when the tree's owner says so or when the node does (IsDimmed(node), asked at every draw)
function META:is_dimmed(node, path, key)
	if self.OnIsNodeDimmed(node, path, key) then return true end

	return node.IsDimmed ~= nil and node.IsDimmed(node) ~= nil
end

function META:materialize_row(row_info)
	local tree = self
	local node = row_info.node
	local path = row_info.path
	local key = row_info.key
	local meta = row_info.meta
	local has_children = row_info.has_children
	local selected = self:is_selected(node, path, key)
	local expanded = self:is_expanded(node, path, key, has_children)
	local custom_panel = self.OnGetNodePanel(node, path, key, selected, has_children, expanded)

	local function on_row_layout_changed()
		tree:update_row_display(row_info)
	end

	local label = self:make_label(node, path, key, selected, row_info)
	local row_children = {}

	if not self:is_header(node) then
		local guide_meta = self:get_guide_meta(meta)
		row_children[1] = has_children and
			self:make_toggle(node, path, key, guide_meta, row_info) or
			self:make_toggle_placeholder(guide_meta)
	end

	if self:is_header(node) then
		row_children[#row_children + 1] = self:make_header_icon(node, path, key, has_children)
	elseif node.Icon then
		row_children[#row_children + 1] = self:make_icon(node, path, key)
	end

	if self.CustomPanelPosition == "before_label" then
		if custom_panel then row_children[#row_children + 1] = custom_panel end

		row_children[#row_children + 1] = label
	else
		row_children[#row_children + 1] = label

		if custom_panel then row_children[#row_children + 1] = custom_panel end
	end

	-- small icons after the label for what else the node has: Badges is a list of {Icon, Color}
	for _, badge in ipairs(node.Badges or {}) do
		row_children[#row_children + 1] = self:make_badge(node, path, key, badge)
	end

	-- a small icon after the label that says something about the node's state: Mark(node) gives its name (and
	-- colour) at every draw, nil for none
	if node.Mark then
		row_children[#row_children + 1] = self:make_mark(node, path, key)
	end

	local row = Panel.New{
		IsInternal = true,
		Name = "TreeRowBody",
		-- Tooltip on a node is text or a function(node) that gives it when the row is hovered, nil for none
		Tooltip = node.Tooltip and
			(
				type(node.Tooltip) == "function" and
				function()
					return node.Tooltip(node)
				end or
				node.Tooltip
			)
			or
			nil,
		transform = true,
		layout = {
			Direction = "x",
			AlignmentY = "stretch",
			FitHeight = true,
			GrowWidth = 1,
			FitWidth = false,
			-- no gap: an icon then has the same room to the toggle's box, from what the toggle's column
			-- leaves beside it, as to the label, from the label's padding
			ChildGap = self.RowGap or 0,
			Floating = true,
		},
		visual = true,
		mouse_input = {
			Cursor = node.Disabled and "arrow" or "pointer",
			OnHover = function(self, is_hovered)
				row_info.hovered = is_hovered
				tree.OnNodeHover(node, key, path, row_info, is_hovered, self.Owner)
			end,
		},
		draggable = self._drag_enabled and self:can_drag_node(node, path, key),
		OnDragStarted = function()
			tree:begin_drag(row_info)
		end,
		OnDrag = function(self, delta, global_pos)
			return tree:update_drag(row_info, delta, global_pos)
		end,
		OnDragStopped = function()
			tree:finish_drag(row_info)
		end,
		clickable = {
			DoubleClickKey = key,
			DoubleClickTime = self.DoubleClickTime,
		},
		OnClick = function(self)
			if node.Disabled then return end

			local now = tree._click_clock
			local last_click = tree._row_click_times[key]
			local is_double_click = last_click and now - last_click <= tree.DoubleClickTime

			if is_double_click then
				tree._row_click_times[key] = nil
			else
				tree._row_click_times[key] = now
			end

			if tree.MultiSelect and (input.IsControlDown() or input.IsShiftDown()) then
				tree:select_with_modifier(node, path, key, input.IsShiftDown())
				return true
			end

			local had_several = tree._selection ~= nil
			tree:clear_selection_set()
			tree._anchor_key = key
			tree:set_selected(node, path, key)

			if had_several then tree.OnSelectionChanged(tree:GetSelectedKeys()) end

			if is_double_click and tree.OnNodeDoubleClick(node, key, path) then
				return true
			end

			if has_children then
				if tree.ToggleOnRowClick or is_double_click then
					tree:set_expanded(node, path, key, not tree:is_expanded(node, path, key, has_children))
				end
			end

			return true
		end,
		OnDoubleClick = function() end,
		OnRightClick = function(self)
			if node.Disabled then return end

			-- a right click on one of several selected rows is about all of them
			if not (tree._selection and tree._selection[key]) then
				local had_several = tree._selection ~= nil
				tree:clear_selection_set()
				tree:set_selected(node, path, key)

				if had_several then tree.OnSelectionChanged(tree:GetSelectedKeys()) end
			end

			return tree.OnNodeContextMenu(node, key, path, row_info, self.Owner)
		end,
	}(row_children)
	row_info.body = row
	local buttons = self.OnGetNodeButtons(node, key, path)
	row_info.buttons = buttons and self:make_buttons(row, row_info, buttons) or nil
	row:AddLocalListener("OnTransformChanged", on_row_layout_changed)
	row:AddLocalListener("OnLayoutUpdated", on_row_layout_changed)
	row_info.clip:AddChild(row)
	self:update_row_display(row_info)
end

do
	local VIEW_MARGIN = 160

	function META:materialize_visible_rows()
		local _, y1, _, y2 = self.transform:GetVisibleLocalRect(0, 0, self.transform:GetWidth(), 1000000)

		if not y1 then return end

		if not self._row_height then
			local first = self._row_infos[self._row_order[1]]

			if not first then return end

			if not first.body then self:materialize_row(first) end

			self:update_layout_now(self)
			self:update_row_display(first)
			local height = first.body.transform:GetHeight()

			if height <= 4 then return end

			self._row_height = height

			for _, key in ipairs(self._row_order) do
				self:update_row_display(self._row_infos[key])
			end

			self:update_layout_now(self)
			return
		end

		if
			self._materialize_serial == self._layout_serial and
			self._materialize_y1 == y1 and
			self._materialize_y2 == y2 and
			self._materialize_count == #self._row_order
		then
			return
		end

		self._materialize_y1 = y1
		self._materialize_y2 = y2
		self._materialize_count = #self._row_order
		self._materialize_serial = self._layout_serial
		y1 = y1 - VIEW_MARGIN
		y2 = y2 + VIEW_MARGIN
		local pending

		for _, key in ipairs(self._row_order) do
			local info = self._row_infos[key]
			local clip = info.clip

			if not info.body and clip.visual:GetVisible() then
				local y = clip.transform:GetY()

				if y + clip.transform:GetHeight() >= y1 and y <= y2 then
					pending = pending or {}
					pending[#pending + 1] = info
				end
			end
		end

		if not pending then return end

		self._materializing = true

		for _, info in ipairs(pending) do
			self:materialize_row(info)
		end

		self._materializing = false
		self:update_layout_now(self)

		for _, info in ipairs(pending) do
			self:update_row_display(info)
		end

		self:update_layout_now(self)
	end
end

function META:add_node(node, meta, parent_path, insert_index)
	insert_index = insert_index or 1
	local path = build_path(parent_path, meta.index)
	local key = self:get_key(node, path)
	local include = self.OnIncludeNode(node, path, key)

	if include ~= nil and not include then return insert_index end

	local children = self:get_children(node, path)
	local has_children = next(children) ~= nil or self:has_unexpanded_children(node, path)
	local expanded = self:is_expanded(node, path, key, has_children)
	local selected = self:is_selected(node, path, key)
	local tree = self
	local row_info = {
		tree = tree,
		node = node,
		path = path,
		key = key,
		surface = selected and self.SelectedColor or nil,
		parent_key = meta.parent_key,
		has_children = has_children,
		open_fraction = self:should_seed_open_fraction(meta) and 0 or nil,
		toggle = nil,
	}
	self._row_infos[key] = row_info
	table.insert(self._row_order, insert_index, key)
	row_info.meta = meta

	local function on_row_layout_changed()
		tree:update_row_display(row_info)
	end

	local clip = Panel.New{
		IsInternal = true,
		Name = "TreeRow",
		Ref = function(self)
			row_info.clip = self
		end,
		transform = {
			Size = Vec2(0, 0),
		},
		layout = {
			GrowWidth = 1,
			FitHeight = false,
		},
		visual = {
			Clipping = true,
			Visible = false,
			OnPostDraw = function(self)
				local drop_info = tree._drag_state.active and tree._drag_state.drop_info or nil
				local is_source = tree._drag_state.active and tree._drag_state.source_key == key

				if not is_source and (not drop_info or drop_info.target_key ~= key) then
					return
				end

				self.Owner:SetState("theme_role", "tree_drop_indicator")
				self.Owner:SetState(
					"drop_indicator_opts",
					{
						color = tree.DropIndicatorColor,
						source = is_source,
						position = drop_info and drop_info.target_key == key and drop_info.position or nil,
						thickness = theme.active:GetSize("XXXS"),
					}
				)
				theme.active:DrawPost(self.Owner)
			end,
		},
		mouse_input = true,
		animation = true,
	}(row)
	clip:AddLocalListener("OnTransformChanged", on_row_layout_changed)
	clip:AddLocalListener("OnLayoutUpdated", on_row_layout_changed)
	tree:AddChild(clip, insert_index)
	insert_index = insert_index + 1

	if has_children then
		local child_continuations = table.shallow_copy(meta.continuations)
		child_continuations[meta.level + 1] = not meta.is_last

		for child_index, child in ipairs(children) do
			insert_index = tree:add_node(
				child,
				{
					level = meta.level + 1,
					index = child_index,
					is_last = child_index == #children,
					parent_key = key,
					continuations = child_continuations,
				},
				path,
				insert_index
			)
		end
	end

	return insert_index
end

do
	function META:make_toggle(node, path, key, meta, row_info)
		local tree = self
		local toggle_size = self:GetToggleSize()
		local guide_step = self:GetGuideStep()
		local box_size = self:GetBoxSize()
		local center_x = meta.level * guide_step + math.floor(toggle_size / 2)
		local half_box = math.floor(box_size / 2)
		return Panel.New{
			IsInternal = true,
			Name = "TreeToggle",
			Ref = function(self)
				row_info.toggle = self
			end,
			transform = {
				Size = Vec2(
					math.max(toggle_size, meta.level * guide_step + toggle_size + theme.active:GetSize("XXS")),
					toggle_size
				),
			},
			visual = {
				OnDraw = function(self)
					local row_has_children = tree:has_children(node, path)
					local current_expanded = tree:is_expanded(node, path, key, row_has_children)
					self.Owner:SetState("theme_role", row_has_children and "tree_toggle" or "tree_guides")
					self.Owner:SetState("tree_meta", meta)
					self.Owner:SetState(
						"tree_opts",
						{
							line_color = tree.LineColor,
							box_fill = tree.BoxFillColor,
							box_outline = tree.BoxOutlineColor,
							glyph_color = tree.GlyphColor,
							toggle_size = toggle_size,
							guide_step = guide_step,
							box_size = box_size,
							line_start_x = row_has_children and (center_x + half_box) or center_x,
							expanded = current_expanded,
							panel = self.Owner,
							hovered = self.Owner.mouse_input:GetHovered(),
						}
					)
					theme.active:Draw(self.Owner)
				end,
			},
			mouse_input = {
				Cursor = "pointer",
			},
			OnClick = function()
				tree:set_expanded(node, path, key, not tree:is_expanded(node, path, key, true))
				return true
			end,
			clickable = true,
		}
	end

	function META:make_label(node, path, key, selected, row_info)
		local tree = self
		local label_grow = tree.LabelGrow == true or tree.CustomPanelPosition == "after_label"
		return Panel.New{
			IsInternal = true,
			Name = "TreeLabel",
			transform = true,
			layout = {
				FitWidth = not label_grow,
				FitHeight = true,
				GrowWidth = label_grow and 1 or nil,
				Padding = tree.LabelPadding,
			},
			visual = {
				OnDraw = function(self)
					self.Owner:SetState("theme_role", "tree_label")
					self.Owner:SetState("selected", tree:is_selected(node, path, key))
					self.Owner:SetState("selected_color", tree.SelectedColor)
					self.Owner:SetState("hovered", row_info.hovered)
					self.Owner:SetState("hover_color", theme.active:GetHoverTint(tree.HoverColor))
					theme.active:Draw(self.Owner)

					if row_info.text and row_info.text:IsValid() then
						row_info.text.visual:SetDrawAlpha(tree:is_dimmed(node, path, key) and DIMMED_ALPHA or 1)
					end
				end,
			},
			mouse_input = {
				IgnoreMouseInput = true,
			},
		}{
			Text{
				Ref = function(self)
					row_info.text = self
					tree:refresh_row_text(row_info)
				end,
				Text = tree:get_text(node, path),
				Font = node.Font or (tree:is_header(node) and "body_strong" or tree.RowFont),
				BackgroundColor = selected and tree.SelectedColor or nil,
				Color = node.Disabled and
					"text_disabled" or
					(
						selected and
						"text_on_accent" or
						nil
					),
				IgnoreMouseInput = true,
				layout = {
					FitWidth = true,
					FitHeight = true,
				},
			},
		}
	end

	function META:make_icon(node, path, key)
		local tree = self
		local size = self:GetIconSize()
		return Panel.New{
			IsInternal = true,
			Name = "TreeIcon",
			transform = {Size = Vec2(size, size)},
			layout = {
				SelfAlignmentY = "center",
				GrowWidth = 0,
				FitWidth = false,
			},
			mouse_input = {IgnoreMouseInput = true},
			style = true,
			visual = {
				OnDraw = function(self)
					local name = node.Icon

					if type(name) == "function" then
						name = name(node, tree:is_expanded(node, path, key, tree:has_children(node, path)))
					end

					local dimmed = tree:is_dimmed(node, path, key)

					if dimmed then render2d.PushAlphaMultiplier(DIMMED_ALPHA) end

					-- DrawIcon(node, size) on a node draws a picture of its own in place of the icon, and
					-- says false while it has none
					if not (node.DrawIcon and node.DrawIcon(node, self.Owner.transform:GetSize())) then
						theme.active:DrawIcon(
							name,
							self.Owner.transform:GetSize(),
							{
								color = theme.active:ResolveColor(node.IconColor or self.Owner.style:GetResolvedForegroundColor(), "text"),
								inset = 0,
							}
						)
					end

					if dimmed then render2d.PopAlphaMultiplier() end
				end,
			},
		}
	end

	-- the header root's icon sits in the column the toggles under it are in, with a line from it down to them
	function META:make_header_icon(node, path, key, has_children)
		local tree = self
		local icon_size = self:GetIconSize()
		local toggle_size = self:GetToggleSize()
		return Panel.New{
			IsInternal = true,
			Name = "TreeHeaderIcon",
			transform = {Size = Vec2(math.max(toggle_size, icon_size), toggle_size)},
			mouse_input = {IgnoreMouseInput = true},
			style = true,
			visual = {
				OnDraw = function(self)
					local size = self.Owner.transform:GetSize()
					local line = theme.active:GetSize("line")
					local center_x = math.floor(toggle_size / 2)
					local center_y = math.floor(size.y / 2)
					local line_top = center_y
					local name = node.Icon

					if type(name) == "function" then name = name(node, true) end

					if name then
						local x = center_x - math.floor(icon_size / 2)
						local y = center_y - math.floor(icon_size / 2)
						render2d.PushMatrix(x, y)
						theme.active:DrawIcon(
							name,
							Vec2(icon_size, icon_size),
							{
								color = theme.active:ResolveColor(node.IconColor or self.Owner.style:GetResolvedForegroundColor(), "text"),
								inset = 0,
							}
						)
						render2d.PopMatrix()
						line_top = y + icon_size + line
					end

					if has_children and line_top < size.y then
						render2d.DrawShape{
							x = 0,
							y = 0,
							w = size.x,
							h = size.y,
							color = theme.active:GetColor(tree.LineColor or "border"),
							texture = false,
							int = true,
							layers = {{x = center_x, y = line_top, w = line, h = size.y - line_top}},
						}
					end
				end,
			},
		}
	end

	function META:make_badge(node, path, key, badge)
		local tree = self
		local size = math.floor(theme.active:GetSize("icon") * 0.85)
		return Panel.New{
			IsInternal = true,
			Name = "TreeBadge",
			transform = {Size = Vec2(size, size)},
			layout = {
				SelfAlignmentY = "center",
				GrowWidth = 0,
				FitWidth = false,
			},
			mouse_input = {IgnoreMouseInput = true},
			style = true,
			visual = {
				OnDraw = function(self)
					render2d.PushAlphaMultiplier(tree:is_dimmed(node, path, key) and DIMMED_ALPHA * 0.8 or 0.8)
					theme.active:DrawIcon(
						badge.Icon,
						self.Owner.transform:GetSize(),
						{
							color = theme.active:ResolveColor(badge.Color or self.Owner.style:GetResolvedForegroundColor(), "text"),
						}
					)
					render2d.PopAlphaMultiplier()
				end,
			},
		}
	end

	function META:make_buttons(row, row_info, buttons)
		local size = math.floor(theme.active:GetSize("icon") * 1.2)
		local panel = Panel.New{
			IsInternal = true,
			Name = "TreeButtons",
			Parent = row,
			transform = {Size = Vec2(size * #buttons, size)},
			layout = {Floating = true},
			visual = true,
		}

		for i, button in ipairs(buttons) do
			local is_hovered = false
			Panel.New{
				IsInternal = true,
				Name = "TreeButton" .. button.Name,
				Parent = panel,
				Tooltip = button.Tooltip,
				transform = {Size = Vec2(size, size), Position = Vec2((i - 1) * size, 0)},
				layout = {Floating = true},
				visual = {
					OnDraw = function()
						local is_active = button.IsActive()

						if not (is_active or row_info.hovered or row_info.button_hovered) then return end

						local active = theme.active
						-- the name of the row can be under it
						render2d.SetTexture(nil)
						render2d.SetColor(active:GetColor("surface"):Unpack())
						render2d.DrawRect(0, 0, size, size)

						if is_active then
							local r, g, b = active:GetColor(button.Color):Unpack()
							render2d.SetColor(r, g, b, 0.25)
							render2d.DrawRect(1, 1, size - 2, size - 2)
						end

						active:DrawIcon(
							is_active and button.ActiveIcon or button.Icon,
							Vec2(size, size),
							{
								origin_x = 0.5,
								origin_y = 0.5,
								color = active:GetColor(is_active and button.Color or is_hovered and "text" or "text_disabled"),
							}
						)
					end,
				},
				mouse_input = {
					Cursor = "pointer",
					OnHover = function(_, hovered)
						is_hovered = hovered

						if hovered then
							row_info.button_hovered = i
						elseif row_info.button_hovered == i then
							row_info.button_hovered = nil
						end
					end,
				},
				clickable = {},
				OnClick = function()
					button.OnClick()
					return true
				end,
			}
		end

		return panel
	end

	function META:make_mark(node, path, key)
		local size = theme.active:GetSize("icon")
		return Panel.New{
			IsInternal = true,
			Name = "TreeMark",
			transform = {Size = Vec2(size, size)},
			layout = {
				SelfAlignmentY = "center",
				GrowWidth = 0,
				FitWidth = false,
			},
			mouse_input = {IgnoreMouseInput = true},
			style = true,
			visual = {
				OnDraw = function(self)
					local name, color = node.Mark(node)

					if not name then return end

					render2d.PushAlphaMultiplier(DIMMED_ALPHA)
					theme.active:DrawIcon(
						name,
						self.Owner.transform:GetSize(),
						{
							color = theme.active:ResolveColor(color or self.Owner.style:GetResolvedForegroundColor(), "text"),
						}
					)
					render2d.PopAlphaMultiplier()
				end,
			},
		}
	end

	function META:make_toggle_placeholder(meta)
		local toggle_size = self:GetToggleSize()
		local guide_step = self:GetGuideStep()
		return Panel.New{
			IsInternal = true,
			Name = "TreeTogglePlaceholder",
			transform = {
				Size = Vec2(
					math.max(toggle_size, meta.level * guide_step + toggle_size + theme.active:GetSize("XXS")),
					toggle_size
				),
			},
			visual = {
				OnDraw = function(self)
					self.Owner:SetState("theme_role", "tree_guides")
					self.Owner:SetState("tree_meta", meta)
					self.Owner:SetState(
						"tree_opts",
						{
							line_color = self.LineColor,
							toggle_size = toggle_size,
							guide_step = guide_step,
						}
					)
					theme.active:Draw(self.Owner)
				end,
			},
			mouse_input = {
				IgnoreMouseInput = true,
			},
		}
	end
end

return META:Register()
