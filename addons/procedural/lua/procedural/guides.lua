local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
-- draws where the numbers of what is selected in an outline are on the model. A number that the mouse is on is pointed
-- out on the model, and the other way around, and it can be dragged there.
-- outline:GetGuides(node, side) gives {lines = {{points, group, closed}}, handles = {{key, at, axis, group, rate}}} in
-- the space of the model. outline:GetNumber(key) gives {Text, Value, Unit} and outline:SetNumber(key, value) what the
-- number is after that
local guides = {}
local META = {}
META.__index = META
-- in pixels
local ARROW, HANDLE_REACH, LINE_REACH = 30, 9, 8
local LABEL_WIDTH, LABEL_HEIGHT = 90, 15
local AXES = {{0.95, 0.35, 0.3}, {0.45, 0.85, 0.35}, {0.35, 0.6, 1}}
local BONE, JOINT_REACH = {1, 0.55, 0.85}, 10
-- for a step of the wheel
local ROLL = math.rad(5)
local LINE, ACTIVE_LINE = {0.35, 0.85, 0.95}, {1, 0.85, 0.35}

function guides.New(state)
	return setmetatable({state = state, highlighted = {}}, META)
end

local function get_distance(px, py, a, b)
	local dx, dy = b.x - a.x, b.y - a.y
	local length = dx * dx + dy * dy
	local t = length > 0 and
		math.clamp(((px - a.x) * dx + (py - a.y) * dy) / length, 0, 1) or
		0
	return math.sqrt((a.x + dx * t - px) ^ 2 + (a.y + dy * t - py) ^ 2)
end

-- the key of the number that a panel is about, and its control. A table has rows which are about all in them
local function get_panel_key(panel)
	while panel and panel.IsValid and panel:IsValid() do
		if panel.ComponentIndex and panel.Vector then
			return panel.Vector.PropertyKey .. "/" .. panel.ComponentIndex, panel
		end

		if panel.PropertyKey then return panel.PropertyKey, panel end

		if panel.Name == "property_list_row" then
			return panel.List.Node.Key .. "/" .. panel.Index .. "/", panel
		end

		if panel.Info and panel.Info.key then return panel.Info.key, panel end

		panel = panel:GetParent()
	end
end

local function find_controls(panel, controls)
	for _, child in ipairs(panel:GetChildren()) do
		if child.ComponentIndex and child.Vector then
			controls[child.Vector.PropertyKey .. "/" .. child.ComponentIndex] = child
		elseif child.PropertyKey and child.Highlighted ~= nil then
			controls[child.PropertyKey] = child
		elseif child.Name == "property_list_row" then
			controls[child.List.Node.Key .. "/" .. child.Index .. "/"] = child
		end

		find_controls(child, controls)
	end
end

-- editor is the property editor with the numbers
function META:get_control(key)
	local editor = self.state.settings_editor

	if not (editor and editor:IsValid()) then return end

	local control = self.controls and self.controls[key]

	if not (control and control:IsValid()) then
		self.controls = {}
		find_controls(editor, self.controls)
		control = self.controls[key]
	end

	return control
end

-- slot is "number" or "row", there is one of each
function META:highlight(slot, key)
	local last = self.highlighted[slot]
	local control = key and self:get_control(key)

	if last == control then return end

	if last and last:IsValid() then last.Highlighted = false end

	if control then control.Highlighted = true end

	self.highlighted[slot] = control
end

-- gives where a place on the model is in a panel of that size
local function get_projection(camera, size)
	local viewport = camera:GetViewport()
	local scale_x, scale_y = size.x / viewport.w, size.y / viewport.h
	local position = Vec3()
	return function(x, y, z)
		position.x, position.y, position.z = x, y, z
		local spot = camera:WorldPositionToScreen(position, viewport.w, viewport.h, true)
		return Vec2(spot.x * scale_x, spot.y * scale_y)
	end
end

function META:project(size)
	local state = self.state
	local camera = state.view:GetCamera()
	local eye = camera:GetPosition()
	local to_screen = get_projection(camera, size)
	local found = state.outline:GetGuides(state.node, eye.z >= 0 and 1 or -1)
	local lines, handles = {}, {}

	for i, line in ipairs(found.lines) do
		local out = {group = line.group, closed = line.closed, spots = {}, behind = {}}
		local cx, cy, cz = 0, 0, 0

		for _, point in ipairs(line.points) do
			cx, cy, cz = cx + point[1], cy + point[2], cz + point[3]
		end

		local count = #line.points
		cx, cy, cz = cx / count, cy / count, cz / count

		for n, point in ipairs(line.points) do
			local x, y, z = point[1], point[2], point[3]
			out.spots[n] = to_screen(x, y, z)
			-- the far side of a ring
			out.behind[n] = line.closed and
				(
					x - cx
				) * (
					eye.x - x
				) + (
					y - cy
				) * (
					eye.y - y
				) + (
					z - cz
				) * (
					eye.z - z
				) < 0
		end

		lines[i] = out
	end

	local per_pixel = 2 * math.tan(camera:GetFOV() / 2) / size.y

	for _, handle in ipairs(found.handles) do
		local at, axis = handle.at, handle.axis
		local away = math.sqrt((at[1] - eye.x) ^ 2 + (at[2] - eye.y) ^ 2 + (at[3] - eye.z) ^ 2)
		local length = ARROW * per_pixel * away
		local from = to_screen(at[1], at[2], at[3])
		local to = to_screen(at[1] + axis[1] * length, at[2] + axis[2] * length, at[3] + axis[3] * length)

		-- one that points at the eye can not be dragged
		if get_distance(from.x, from.y, to, to) > ARROW * 0.25 then
			local main = 1

			for i = 2, 3 do
				if math.abs(axis[i]) > math.abs(axis[main]) then main = i end
			end

			handles[#handles + 1] = {
				key = handle.key,
				group = handle.group,
				from = from,
				to = to,
				color = AXES[main],
				-- how much the number grows for a pixel along the arrow
				rate = handle.rate * length,
			}
		end
	end

	return lines, handles
end

-- the group of a number is that of its row, also if it has no handle itself
local function find_group(handles, key)
	local row = key:match("^(.*/)%d*$")

	for _, handle in ipairs(handles) do
		if handle.key == key or row and handle.key:sub(1, #row) == row then
			return handle.group
		end
	end
end

-- what the mouse is on, in the picture or in the list of numbers
function META:update_hover(panel, lines, handles)
	local hovered = MouseInput.GetHoveredObject()
	self.hovered = nil

	if self.drag then
		self.key = self.drag.key
		return
	end

	if hovered == panel then
		local mouse = panel.transform:GlobalToLocal(panel:GetPointer():GetPosition())
		local best = HANDLE_REACH
		self.key = nil

		for _, handle in ipairs(handles) do
			if handle.group == nil or handle.group == self.group then
				local distance = get_distance(mouse.x, mouse.y, handle.from:GetLerped(0.35, handle.to), handle.to)

				if distance < best then
					best, self.hovered, self.key = distance, handle, handle.key
				end
			end
		end

		if not self.hovered then
			best = LINE_REACH

			for _, line in ipairs(lines) do
				if line.group ~= nil then
					for i, spot in ipairs(line.spots) do
						local other = line.spots[i + 1] or line.closed and line.spots[1]
						local distance = other and get_distance(mouse.x, mouse.y, spot, other)

						if distance and distance < best then best, self.group = distance, line.group end
					end
				end
			end
		end

		return
	end

	local key, control = get_panel_key(hovered)

	-- one that is being dragged keeps the mouse
	if
		self.used and
		self.used:IsValid() and
		self.used.IsDragging and
		self.used:IsDragging()
	then
		return
	end

	self.key, self.used = key, control

	if key then self.group = find_group(handles, key) or self.group end
end

local function draw_line(a, b, width, color, alpha)
	render2d.SetColor(0, 0, 0, alpha * 0.5)
	render2d.DrawLine(a.x, a.y, b.x, b.y, width + 2)
	render2d.SetColor(color[1], color[2], color[3], alpha)
	render2d.DrawLine(a.x, a.y, b.x, b.y, width)
end

local function draw_arrow(handle, bright)
	local from, to = handle.from, handle.to
	local width = bright and 3 or 2
	draw_line(from, to, width, handle.color, bright and 1 or 0.85)
	local along = (to - from):GetNormalized()
	local across = Vec2(-along.y, along.x)
	local size = bright and 8 or 6
	draw_line(to, to - along * size + across * size * 0.6, width, handle.color, 1)
	draw_line(to, to - along * size - across * size * 0.6, width, handle.color, 1)
end

local function is_free(taken, x, y)
	for _, other in ipairs(taken) do
		if
			math.abs(other.y - y) < LABEL_HEIGHT - 0.01 and
			math.abs(other.x - x) < LABEL_WIDTH
		then
			return false
		end
	end

	return true
end

local function draw_label(text, x, y, bright)
	local font = theme.active:GetFont("body", bright and "S" or "XS")
	render2d.SetColor(0, 0, 0, 0.8)
	font:DrawText(text, x + 1, y + 1)
	render2d.SetColor(1, 1, 1, bright and 1 or 0.75)
	font:DrawText(text, x, y)
end

-- a place on the screen as a ray into the scene
local function get_ray(camera, panel, position)
	local size, viewport = panel.transform:GetSize(), camera:GetViewport()
	local spot = panel.transform:GlobalToLocal(position)
	return camera:GetPosition(),
	camera:ScreenToWorldDirection(
		Vec2(spot.x / size.x * viewport.w, spot.y / size.y * viewport.h),
		viewport.w,
		viewport.h
	)
end

-- the bones of the Pose of a preview, seen through the model. The joint that the mouse is on says its name and can be
-- dragged
function META:DrawBones(panel, pose)
	self.panel = panel
	local bones = pose:GetBones()
	local to_screen = get_projection(self.state.view:GetCamera(), panel.transform:GetSize())
	local spots = {}

	for i, bone in ipairs(bones) do
		spots[i] = to_screen(bone[3], bone[4], bone[5])
	end

	for i, bone in ipairs(bones) do
		local parent = spots[bone[2] + 1]

		if parent then draw_line(parent, spots[i], 2, BONE, 0.9) end
	end

	self.joint = self.joint_drag and self.joint_drag.index

	if not self.drag and not self.joint and MouseInput.GetHoveredObject() == panel then
		local mouse = panel.transform:GlobalToLocal(panel:GetPointer():GetPosition())
		local best = JOINT_REACH

		for i, spot in ipairs(spots) do
			local distance = (spot - mouse):GetLength()

			if distance < best then best, self.joint = distance, i end
		end
	end

	render2d.SetTexture(nil)

	for i, spot in ipairs(spots) do
		local size = i == self.joint and 8 or 5
		render2d.SetColor(0, 0, 0, 0.7)
		render2d.DrawRect(spot.x - size / 2 - 1, spot.y - size / 2 - 1, size + 2, size + 2)
		render2d.SetColor(1, 1, 1, 1)
		render2d.DrawRect(spot.x - size / 2, spot.y - size / 2, size, size)
	end

	if self.joint then
		local spot = spots[self.joint]
		draw_label(bones[self.joint][1], spot.x + 10, spot.y + 6, true)
	end
end

function META:HideBones()
	self.joint = nil
end

-- the joint goes along a plane that faces the eye
function META:press_joint(position)
	local pose, camera = self.state.preview.Pose, self.state.view:GetCamera()
	local size = self.panel.transform:GetSize()
	local eye, ray = get_ray(camera, self.panel, position)
	local _, normal = get_ray(camera, self.panel, self.panel.transform:LocalToGlobal(size * 0.5))
	local at = Vec3(pose:Grab(self.joint))
	local depth = (at - eye):GetDot(normal)
	self.joint_drag = {
		index = self.joint,
		normal = normal:Copy(),
		depth = depth,
		-- from where it was pressed to the joint
		off = at - (eye + ray * (depth / ray:GetDot(normal))),
	}
	return true
end

function META:move_joint(position)
	local drag = self.joint_drag
	local eye, ray = get_ray(self.state.view:GetCamera(), self.panel, position)
	local at = eye + ray * (drag.depth / ray:GetDot(drag.normal)) + drag.off
	self.state.preview.Pose:Move(at.x, at.y, at.z)
	self.state.pose_changed = true
	return true
end

-- turns the joint that is held, returns whether there is one
function META:Roll(steps)
	if not self.joint_drag then return false end

	self.state.preview.Pose:Roll(steps * ROLL)
	self.state.pose_changed = true
	return true
end

function META:Draw(panel)
	local state = self.state

	if not (state.outline and state.outline.GetGuides and state.node and state.fitted) then
		return
	end

	if self.node_key ~= state.node.Key then
		self.node_key, self.group, self.key, self.drag, self.used = state.node.Key, nil, nil, nil, nil
	end

	local lines, handles = self:project(panel.transform:GetSize())
	self:update_hover(panel, lines, handles)
	-- so there is something to drag from the start
	local first = lines[1] and lines[math.ceil(#lines / 2)].group
	self.group = self.group or first
	self:highlight("number", self.hovered and self.hovered.key or self.drag and self.drag.key)
	local row

	for _, handle in ipairs(handles) do
		if handle.group ~= nil and handle.group == self.group then
			row = handle.key:match("^(.*/)%d+$")

			break
		end
	end

	self:highlight("row", row)

	for _, bright in ipairs{false, true} do
		for _, line in ipairs(lines) do
			if (line.group ~= nil and line.group == self.group) == bright then
				for i, spot in ipairs(line.spots) do
					local other = line.spots[i + 1] or line.closed and line.spots[1]

					if other then
						draw_line(
							spot,
							other,
							bright and 2 or 1,
							bright and ACTIVE_LINE or LINE,
							(line.behind[i] and 0.25 or 0.9) * (bright and 1 or 0.7)
						)
					end
				end
			end
		end
	end

	-- the one that is pointed at has the first choice of where its label goes
	local taken = {}

	for _, pointed in ipairs{true, false} do
		for _, handle in ipairs(handles) do
			local is_pointed = handle.key == self.key

			if
				(
					handle.group == nil or
					handle.group == self.group or
					is_pointed
				)
				and
				is_pointed == pointed
			then
				draw_arrow(handle, pointed)
				local number = state.outline:GetNumber(handle.key)

				if number then
					local text = pointed and
						(
							"%s  %s%s"
						):format(number.Text, tostring(math.round(number.Value, 2)), number.Unit) or
						number.Text
					local x, y = handle.to.x + 8, handle.to.y - 8

					-- the nearest free place above or below
					for i = 0, #taken * 4 do
						local other_y = y + math.ceil(i / 2) * (i % 2 == 0 and -1 or 1) * LABEL_HEIGHT / 2

						if is_free(taken, x, other_y) then
							y = other_y

							break
						end
					end

					taken[#taken + 1] = {x = x, y = y}
					draw_label(text, x, y, pointed)
				end
			end
		end
	end
end

-- a press in the picture, returns whether it is on a handle
function META:Press(position)
	local handle = self.hovered

	if not handle then return self.joint ~= nil and self:press_joint(position) end

	local number = self.state.outline:GetNumber(handle.key)

	if not number then return false end

	local along = handle.to - handle.from
	self.drag = {
		key = handle.key,
		start = position:Copy(),
		value = number.Value,
		along = along,
		-- a whole arrow is this much
		rate = handle.rate * number.PerMeter / along:GetDot(along),
	}
	return true
end

function META:Move(position)
	if self.joint_drag then return self:move_joint(position) end

	local drag = self.drag

	if not drag then return false end

	local value = drag.value + (position - drag.start):GetDot(drag.along) * drag.rate
	value = self.state.outline:SetNumber(drag.key, math.round(value, 2))
	local control = self:get_control(drag.key)

	if control then control:SetValue(value, false) end

	return true
end

function META:Release()
	local dragging = self.drag ~= nil or self.joint_drag ~= nil

	if self.joint_drag then self.state.preview.Pose:Release() end

	self.drag, self.joint_drag = nil, nil
	return dragging
end

return guides
