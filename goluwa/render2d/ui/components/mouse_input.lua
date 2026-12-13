local objects = import("goluwa/objects/objects.lua")
local system = import("goluwa/system.lua")
local event = import("goluwa/event.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local WALK_CONTINUE = 1
local WALK_DESCEND = 2
local WALK_SKIP_SUBTREE = 3
local META = objects.CreateTemplate("mouse_input")
META:StartStorable()
META:GetSet("Hovered", false)
META:GetSet("IgnoreMouseInput", false)
META:GetSet("FocusOnClick", false)
META:GetSet("BringToFrontOnClick", false)
META:GetSet("RedirectFocus", NULL)
META:GetSet("Cursor", "arrow")
META:GetSet("RequestMouse", false)
META:GetSet("PassThrough", false)
META:EndStorable()

function META:SetHovered(b)
	if self.Hovered == b then return end

	self.Hovered = b
	self.Owner:CallLocalEvent("OnHover", b)
end

function META:IsMouseButtonDown(button)
	self.button_states = self.button_states or {}
	local state = self.button_states[button]
	return state and state.press
end

function META:IsRequestMouseActive()
	if not self:GetRequestMouse() then return false end

	local gui = self.Owner.visual

	if gui and not gui:GetVisible() then return false end

	return true
end

function META:UpdateMouseRequest()
	local window = system.GetWindow()
	local active = self:IsRequestMouseActive()

	if active then
		window:PushMouseTrapRequest(self, false)
	else
		window:PopMouseTrapRequest(self)
	end

	self.mouse_request_active = active
	return active
end

function META:SetRequestMouse(b)
	b = not not b

	if self.RequestMouse == b then return end

	self.RequestMouse = b
	self:UpdateMouseRequest()
end

local mouse_input = {}
mouse_input.active_hover_query = mouse_input.active_hover_query or nil
mouse_input.cursor_override = mouse_input.cursor_override or nil
mouse_input.cursor_override_owner = mouse_input.cursor_override_owner or NULL
local reverse_query_cache_key = {}
local reverse_global_event_cache_key = {}

local function build_reverse_query_traversal_recursive(owner, traversal)
	local enter_index = traversal.count + 1
	traversal.count = enter_index
	traversal.elements[enter_index] = owner
	traversal.exit[enter_index] = false
	local children = owner:GetChildren()

	for i = #children, 1, -1 do
		build_reverse_query_traversal_recursive(children[i], traversal)
	end

	local exit_index = traversal.count + 1
	traversal.count = exit_index
	traversal.elements[exit_index] = owner
	traversal.exit[exit_index] = true
	traversal.skip_to[enter_index] = exit_index + 1
end

local function build_reverse_query_traversal(owner)
	local traversal = {
		count = 0,
		elements = {},
		exit = {},
		skip_to = {},
	}
	build_reverse_query_traversal_recursive(owner, traversal)
	return traversal
end

local function build_reverse_global_event_list_recursive(owner, elements)
	local children = owner:GetChildren()

	for i = #children, 1, -1 do
		build_reverse_global_event_list_recursive(children[i], elements)
	end

	elements[#elements + 1] = owner
end

local function build_reverse_global_event_list(owner)
	local elements = {}
	build_reverse_global_event_list_recursive(owner, elements)
	return elements
end

local function query_children_reverse(entity, context, on_enter, on_visit)
	local traversal = entity:GetCachedChildrenTraversal(reverse_query_cache_key, build_reverse_query_traversal)
	local elements = traversal.elements
	local exit = traversal.exit
	local skip_to = traversal.skip_to
	local count = traversal.count
	local index = 1

	while index <= count do
		local owner = elements[index]

		if exit[index] then
			local a, b, c, d, e, f, g, h = on_visit(context, owner, index)

			if a ~= nil then return a, b, c, d, e, f, g, h end

			index = index + 1
		else
			local action = on_enter and on_enter(context, owner, index) or WALK_CONTINUE

			if action == WALK_CONTINUE or action == WALK_DESCEND then
				index = index + 1
			elseif action == WALK_SKIP_SUBTREE then
				index = skip_to[index]
			else
				error("unknown query action: " .. tostring(action), 2)
			end
		end
	end
end

local function hovered_entity_query_enter(mouse_pos, owner)
	if owner.visual then
		if not owner.visual:GetVisible() then return WALK_SKIP_SUBTREE end

		if owner.visual.DrawAlpha <= 0 then return WALK_SKIP_SUBTREE end
	end

	if
		owner.mouse_input and
		owner.mouse_input:GetIgnoreMouseInput() and
		not owner.gmod_internal_dock
	then
		return WALK_SKIP_SUBTREE
	end

	return WALK_CONTINUE
end

local function hovered_entity_query_visit(context, owner)
	if not owner.visual or not owner.mouse_input then return end

	if owner.gmod_internal_dock then return end

	local mouse_pos = context.mouse_pos or context
	local hit_test = context.hit_test
	local is_hovered

	if hit_test then
		is_hovered = hit_test(owner, mouse_pos)
	else
		is_hovered = owner.visual:IsHovered(mouse_pos)
	end

	if not owner.mouse_input:GetIgnoreMouseInput() and is_hovered then
		return owner
	end
end

local function global_event_query_visit(context, owner)
	if owner.mouse_input then
		local res = owner:CallLocalEvent(
			context.event_name,
			context.a,
			context.b,
			context.c,
			context.d,
			context.e,
			context.f,
			context.g
		)

		if res then return res, owner.mouse_input end
	end
end

local function get_hovered_entity(entity, mouse_pos)
	return query_children_reverse(
		entity,
		{mouse_pos = mouse_pos},
		hovered_entity_query_enter,
		hovered_entity_query_visit
	)
end

local function get_hovered_entity_with_hit_test(entity, mouse_pos, hit_test)
	return query_children_reverse(
		entity,
		{mouse_pos = mouse_pos, hit_test = hit_test},
		hovered_entity_query_enter,
		hovered_entity_query_visit
	)
end

local function is_owner_or_descendant(target, owner)
	local current = target

	while current and current:IsValid() do
		if current == owner then return true end

		current = current:GetParent()
	end

	return false
end

local function get_active_hovered_entity(entity, mouse_pos)
	local cache = mouse_input.active_hover_query

	if cache and cache.entity == entity and cache.pos == mouse_pos then
		if not cache.resolved then
			cache.hovered = get_hovered_entity(entity, mouse_pos) or NULL
			cache.resolved = true
		end

		return cache.hovered
	end

	return get_hovered_entity(entity, mouse_pos)
end

local function call_global_event(entity, event_name, a, b, c, d, e, f, g)
	local context = {
		event_name = event_name,
		a = a,
		b = b,
		c = c,
		d = d,
		e = e,
		f = f,
		g = g,
	}
	local elements = entity:GetCachedChildrenTraversal(reverse_global_event_cache_key, build_reverse_global_event_list)

	for i = 1, #elements do
		local owner = elements[i]
		local res_a, res_b, res_c, res_d, res_e, res_f, res_g, res_h = global_event_query_visit(context, owner)

		if res_a ~= nil then
			return res_a, res_b, res_c, res_d, res_e, res_f, res_g, res_h
		end
	end
end

local Panel = import("goluwa/render2d/ui/panel.lua")
local input = import("goluwa/input.lua")
local Pointer = {}
Pointer.__index = Pointer
-- the window pointer has no root of its own: it always drives the current Panel.World
local window_pointer = setmetatable({pressed_entities = {}, last_hovered = NULL, inside = true}, Pointer)

function META.NewPointer(root)
	local pointer = setmetatable(
		{
			root = root,
			position = Vec2(),
			buttons = {},
			pressed_entities = {},
			last_hovered = NULL,
			inside = false,
		},
		Pointer
	)
	root.ui_pointer = pointer
	return pointer
end

function META.GetWindowPointer()
	return window_pointer
end

local capture_pointer

-- a capturing pointer takes the window's mouse and keyboard focus wherever no window panel is under the mouse;
-- pointer.Track(pointer, window_mouse_position) moves it, pointer.OnPressOutside(pointer, button) gets presses off its tree
-- and returns true to keep them from the window
function META.SetCapturePointer(pointer)
	capture_pointer = pointer

	-- the window input reaches a capturing pointer even when no panel anywhere has mouse input
	if pointer then
		mouse_input.AddListeners()
	elseif not META.Instances[1] then
		mouse_input.RemoveListeners()
	end
end

function META.GetCapturePointer()
	return capture_pointer
end

function META.GetPointer(entity)
	return entity:GetRoot().ui_pointer or window_pointer
end

function Pointer:GetRoot()
	return self.root or Panel.World
end

function Pointer:GetPosition()
	if self.root then return self.position end

	return system.GetWindow():GetMousePosition()
end

function Pointer:IsButtonDown(button)
	if self.root then return self.buttons[button] == true end

	return input.IsMouseDown(button)
end

function Pointer:IsWindow()
	return self.root == nil
end

-- whether the window's mouse and keyboard reach this pointer's tree: tooltips, menus and keyboard focus follow it
function Pointer:HasWindowInput()
	return self.root == nil or self == capture_pointer
end

function Pointer:IsInside()
	return self.inside
end

function Pointer:SetPosition(x, y)
	self.position.x = x
	self.position.y = y
	self.inside = true
end

function Pointer:Leave()
	self.inside = false
end

function Pointer:GetHoveredObject()
	return self.last_hovered
end

function Pointer:GetObjectAt(pos)
	return get_hovered_entity(self:GetRoot(), pos)
end

function META:GetGlobalMousePosition()
	return META.GetPointer(self.Owner):GetPosition()
end

function META:GetMousePosition()
	return self.Owner.transform:GlobalToLocal(META.GetPointer(self.Owner):GetPosition())
end

function META:IsGlobalMouseButtonDown(button)
	return META.GetPointer(self.Owner):IsButtonDown(button)
end

function META.GetHoveredObject()
	return window_pointer.last_hovered
end

function META.IsPressCapturedByUI()
	for _, pressed in pairs(window_pointer.pressed_entities) do
		if pressed:IsValid() and pressed ~= Panel.World then return true end
	end

	return false
end

function META:IsHoveredExclusively(mouse_pos)
	local pointer = META.GetPointer(self.Owner)

	if mouse_pos then
		local root = pointer:GetRoot()

		if not root then return false end

		return get_active_hovered_entity(root, mouse_pos) == self.Owner
	end

	return pointer.last_hovered == self.Owner
end

function META:IsExclusiveHit(mouse_pos, hit_test)
	local root = META.GetPointer(self.Owner):GetRoot()

	if not root then return false end

	return get_hovered_entity_with_hit_test(root, mouse_pos, hit_test) == self.Owner
end

function META:IsExclusiveHitOrDescendant(mouse_pos, hit_test)
	local root = META.GetPointer(self.Owner):GetRoot()

	if not root then return false end

	local hovered = get_hovered_entity_with_hit_test(root, mouse_pos, hit_test)
	return is_owner_or_descendant(hovered, self.Owner)
end

do
	local ignored

	local function hit_outside_ignored(owner, mouse_pos)
		return not is_owner_or_descendant(owner, ignored) and owner.visual:IsHovered(mouse_pos)
	end

	function META:GetHoveredObjectBelow(mouse_pos)
		local root = META.GetPointer(self.Owner):GetRoot()
		ignored = self.Owner
		local hovered = get_hovered_entity_with_hit_test(root, mouse_pos, hit_outside_ignored)
		ignored = nil
		return hovered or root
	end
end

function META:SetCursorOverride(cursor)
	mouse_input.cursor_override = cursor
	mouse_input.cursor_override_owner = self.Owner
	local window = system.GetWindow()

	if window and window.GetCursor and window.SetCursor and window:GetCursor() ~= cursor then
		window:SetCursor(cursor)
	end
end

function META:ClearCursorOverride()
	if mouse_input.cursor_override_owner == self.Owner then
		mouse_input.cursor_override = nil
		mouse_input.cursor_override_owner = NULL
	end
end

local function call_mouse_input_up(entity, button, press, pos)
	local current = entity

	while current:IsValid() do
		local transform = current.transform

		if not transform then break end

		if
			current:CallLocalEvent("OnMouseInput", button, press, transform:GlobalToLocal(pos))
		then
			break
		end

		current = current:GetParent()
	end
end

function Pointer:DispatchButton(button, press)
	local root = self:GetRoot()

	if not root then return end

	local pos = self:GetPosition()
	local result
	local takes_focus = self:HasWindowInput()

	if self.root then self.buttons[button] = press or nil end

	mouse_input.active_hover_query = {
		entity = root,
		pos = pos,
		resolved = false,
		hovered = NULL,
	}

	repeat
		local res = call_global_event(root, "OnGlobalMouseInput", button, press, pos)

		if res and press then
			result = true

			break
		end

		-- the wheel is delivered as button presses, but scrolling is not clicking: it must not move focus or raise windows
		local is_wheel = button:starts_with("mwheel_")

		if press then
			local hovered = self.inside and get_active_hovered_entity(root, pos) or NULL

			if
				hovered and
				hovered:IsValid() and
				hovered.mouse_input and
				hovered.mouse_input:GetPassThrough()
			then
				hovered = nil
			end

			if hovered and hovered:IsValid() then
				local mouse_comp = hovered.mouse_input

				if mouse_comp then
					self.pressed_entities[button] = hovered
					mouse_comp.button_states = mouse_comp.button_states or {}
					mouse_comp.button_states[button] = {press = press, pos = pos}

					-- keyboard focus belongs to the window: a surface in the world never takes it
					if takes_focus then
						local focus_source = is_wheel and NULL or hovered

						while
							focus_source:IsValid() and
							not (
								focus_source.mouse_input and
								focus_source.mouse_input:GetFocusOnClick()
							)
						do
							focus_source = focus_source:GetParent()
						end

						if focus_source:IsValid() then
							local target = focus_source

							if focus_source.mouse_input:GetRedirectFocus():IsValid() then
								target = focus_source.mouse_input:GetRedirectFocus()
							end

							target:RequestFocus()
						elseif not is_wheel then
							objects.SetFocusedObject(NULL)
						end
					end

					local bring_to_front_target = NULL

					if is_wheel then

					elseif mouse_comp:GetBringToFrontOnClick() then
						bring_to_front_target = hovered
					else
						local ancestor = hovered:GetParent()

						while ancestor:IsValid() do
							if ancestor.mouse_input and ancestor.mouse_input:GetBringToFrontOnClick() then
								bring_to_front_target = ancestor

								break
							end

							ancestor = ancestor:GetParent()
						end
					end

					if bring_to_front_target:IsValid() then bring_to_front_target:BringToFront() end

					call_mouse_input_up(hovered, button, press, pos)
					result = true

					break
				end
			elseif takes_focus and not is_wheel then
				objects.SetFocusedObject(NULL)
			end
		else
			local pressed = self.pressed_entities[button] or NULL

			if pressed:IsValid() then
				local mouse_comp = pressed.mouse_input

				if mouse_comp then
					mouse_comp.button_states = mouse_comp.button_states or {}
					mouse_comp.button_states[button] = {press = press, pos = pos}
					call_mouse_input_up(pressed, button, press, pos)
				end

				self.pressed_entities[button] = nil
				result = true

				break
			end
		end	
	until true

	mouse_input.active_hover_query = nil
	return result
end

-- moves hover to what is under the pointer and sends the move events, returns the cursor the hovered panel asks for
function Pointer:Update(skip_move)
	local root = self:GetRoot()

	if not root then return end

	local pos = self:GetPosition()
	local hovered = self.inside and get_hovered_entity(root, pos) or NULL

	if hovered ~= self.last_hovered then
		if self.last_hovered:IsValid() then
			local mouse = self.last_hovered.mouse_input

			if mouse then mouse:SetHovered(false) end

			self.last_hovered:CallLocalEvent("OnMouseLeave")
		end

		if hovered:IsValid() then
			local mouse = hovered.mouse_input

			if mouse then mouse:SetHovered(true) end

			hovered:CallLocalEvent("OnMouseEnter")
		end

		self.last_hovered = hovered
	end

	if not self.inside or skip_move then return end

	if
		self.last_x ~= pos.x or
		self.last_y ~= pos.y or
		self.root == nil and
		system.GetWindow():GetMouseTrapped()
	then
		local res, cmp = call_global_event(root, "OnGlobalMouseMove", pos)
		self.global_cursor = res and cmp:GetCursor() or nil
		self.last_x = pos.x
		self.last_y = pos.y
	end

	if self.global_cursor then return self.global_cursor end

	if hovered:IsValid() then
		local mouse = hovered.mouse_input

		if mouse then
			if hovered.transform then
				hovered:CallLocalEvent("OnMouseMove", hovered.transform:GlobalToLocal(pos))
			end

			if hovered.GreyedOut then return "no" end

			return mouse:GetCursor()
		end
	end
end

do
	-- a pass through panel (the held desktop) shows the world, so it does not keep the mouse from a capturing pointer
	local function is_over_window_panel()
		local hovered = window_pointer.last_hovered
		return hovered:IsValid() and
			hovered ~= Panel.World and
			not hovered.mouse_input:GetPassThrough()
	end

	function mouse_input.MouseInput(button, press)
		local capture = capture_pointer

		if
			capture and
			(
				press and
				not is_over_window_panel()
				or
				not press and
				capture.buttons[button]
			)
		then
			capture:Track(system.GetWindow():GetMousePosition())

			if not press or capture:IsInside() then
				capture:DispatchButton(button, press)
				return true
			end

			if capture:OnPressOutside(button) then return true end
		end

		return window_pointer:DispatchButton(button, press)
	end

	function mouse_input.Update()
		if not Panel.World then return end

		local overridden = mouse_input.cursor_override_owner and
			mouse_input.cursor_override_owner:IsValid() and
			mouse_input.cursor_override

		if not overridden then
			mouse_input.cursor_override = nil
			mouse_input.cursor_override_owner = NULL
		end

		local cursor = window_pointer:Update(overridden)
		local capture = capture_pointer

		if capture then
			if is_over_window_panel() and not next(capture.buttons) then
				capture:Leave()
				capture:Update()
			else
				capture:Track(system.GetWindow():GetMousePosition())
				cursor = capture:Update() or cursor
			end
		end

		cursor = overridden and mouse_input.cursor_override or cursor or "arrow"
		local window = system.GetWindow()

		if window:GetCursor() ~= cursor then window:SetCursor(cursor) end
	end

	function mouse_input.AddListeners()
		event.AddListener("MouseInput", "ecs_gui_system", mouse_input.MouseInput, {priority = 100})
		event.AddListener("PreUpdate", "ecs_gui_system", mouse_input.Update)
	end

	function mouse_input.RemoveListeners()
		event.RemoveListener("MouseInput", "ecs_gui_system")
		event.RemoveListener("PreUpdate", "ecs_gui_system")
	end
end

function META:OnFirstCreated()
	mouse_input.AddListeners()
end

function META:Initialize()
	self.Owner:EnsureComponent("visual")

	self.Owner:AddLocalListener("OnVisibilityChanged", function()
		self:UpdateMouseRequest()
	end, self)

	self:UpdateMouseRequest()
end

function META:OnRemove()
	local window = system.GetWindow()

	if window and window.PopMouseTrapRequest then
		window:PopMouseTrapRequest(self)
	end

	self.mouse_request_active = false
end

function META:OnLastRemoved()
	if not capture_pointer then mouse_input.RemoveListeners() end
end

return META:Register()
