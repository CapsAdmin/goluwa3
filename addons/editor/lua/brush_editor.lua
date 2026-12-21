local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local event = import("goluwa/event.lua")
local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local units = import("goluwa/static_world/units.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local editor_history = import("lua/editor_history.lua")
local theme = import("lua/gizmo_theme.lua")
local brush_editor = {}
local listener_key = "brush_editor"
-- sizes, colors and snapping come from the theme the editor's gizmos share
local VERTEX_PICK_PIXELS = theme.POINT_PICK_PIXELS
local EDGE_PICK_PIXELS = theme.LINE_PICK_PIXELS
local SNAP_ROTATION = math.rad(theme.ROTATION_SNAP_DEGREES)
local CLICK_PIXELS = 4
local NOTICE_SECONDS = 2.5
local WORLD_AXES = {x = Vec3(1, 0, 0), y = Vec3(0, 1, 0), z = Vec3(0, 0, 1)}
local colors = theme.colors
local state = {
	brush = nil,
	faces = {},
	vertices = {},
	edges = {},
	selected = nil,
	selected_points = nil,
	hovered = nil,
	-- a point or edge being dragged
	drag = nil,
	-- the selected face being dragged by the gizmo
	face_drag = nil,
	face_press = nil,
	notice = nil,
}
-- what the gizmo is given while a face is selected: an arrow along the face's normal and the rotation arcs
local face_target = {axes = {}, move = {z = true}, move_directions = {}, rotate = true}

local function is_ui_hovering()
	local hovered = MouseInput.GetHoveredObject and MouseInput.GetHoveredObject() or NULL
	return hovered and
		hovered.IsValid and
		hovered:IsValid() and
		hovered ~= Panel.World or
		false
end

local function point_in_polygon(point, polygon)
	local inside = false
	local previous = polygon[#polygon]

	for _, current in ipairs(polygon) do
		if
			(
				current.y > point.y
			) ~= (
				previous.y > point.y
			)
			and
			point.x < (
				previous.x - current.x
			) * (
				point.y - current.y
			) / (
				previous.y - current.y
			) + current.x
		then
			inside = not inside
		end

		previous = current
	end

	return inside
end

local function distance_to_segment(point, a, b)
	local dx, dy = b.x - a.x, b.y - a.y
	local length_sq = dx * dx + dy * dy
	local t = length_sq > 0 and
		math.clamp(((point.x - a.x) * dx + (point.y - a.y) * dy) / length_sq, 0, 1) or
		0
	local x, y = a.x + dx * t, a.y + dy * t
	return math.sqrt((point.x - x) ^ 2 + (point.y - y) ^ 2)
end

local function find_nearest(points, point)
	local best, best_distance = nil, math.huge

	for i, other in ipairs(points) do
		local distance = (other - point):GetLength()

		if distance < best_distance then best, best_distance = i, distance end
	end

	return best
end

local function get_centroid(points)
	local sum = Vec3(0, 0, 0)

	for _, point in ipairs(points) do
		sum = sum + point
	end

	return sum / #points
end

local function intersect_view_plane(mouse_position, origin)
	local cam = render3d.GetCamera()
	local forward = cam:GetRotation():GetForward()
	local direction = cam:ScreenToWorldDirection(mouse_position)
	local ray_origin = cam:GetPosition()
	local t = (origin - ray_origin):GetDot(forward) / direction:GetDot(forward)
	return ray_origin + direction * t
end

local function rotate_around_axis(point, pivot, axis, angle)
	local offset = point - pivot
	local cos, sin = math.cos(angle), math.sin(angle)
	return pivot + offset * cos + axis:GetCross(offset) * sin + axis * (
			axis:GetDot(offset) * (
				1 - cos
			)
		)
end

local function update_geometry()
	local brush = state.brush
	local cam = render3d.GetCamera()
	local cam_position = cam:GetPosition()
	local faces, vertices, edges = {}, {}, {}
	local source = brush:GetVertices()

	for i, point in ipairs(source) do
		local world = units.PositionToEngine(point)
		vertices[i] = {
			source = point,
			world = world,
			screen = cam:WorldPositionToScreenUnjittered(world),
			front = false,
		}
	end

	local seen = {}

	for i, side in ipairs(brush.sides) do
		local corners = brush:GetSideCorners(i)

		if corners then
			local world, screen, indices = {}, {}, {}
			local visible = true

			for k, corner in ipairs(corners) do
				world[k] = units.PositionToEngine(corner)
				screen[k] = cam:WorldPositionToScreenUnjittered(world[k])
				indices[k] = find_nearest(source, corner)

				if not screen[k] then visible = false end
			end

			local center = units.PositionToEngine(brush:GetSideCenter(i))
			local normal = units.PlaneToEngine(side).normal
			local front = normal:GetDot(cam_position - center) > 0

			for k = 1, #corners do
				local a, b = indices[k], indices[k % #corners + 1]
				local key = math.min(a, b) * 4096 + math.max(a, b)
				local edge = seen[key]

				if not edge then
					edge = {a = a, b = b, front = false}
					seen[key] = edge
					edges[#edges + 1] = edge
				end

				if front then
					edge.front = true
					vertices[a].front = true
				end
			end

			if visible then
				faces[i] = {
					world = world,
					screen = screen,
					corners = corners,
					center = center,
					normal = normal,
					depth = (center - cam_position):GetLength(),
					front = front,
				}
			end
		end
	end

	state.faces, state.vertices, state.edges = faces, vertices, edges
end

-- says why an edit was refused, next to the mouse for a moment
local function refused(reason)
	if reason ~= "vertex_limit" then return end

	state.notice = {
		text = "brush is at its limit of " .. state.brush:GetMaxVertices() .. " corners, raise Max Vertices on the brush to go on",
		time = system.GetElapsedTime(),
	}
end

-- the snap grid of a move, in the brush's own units
local function get_move_snap()
	return theme.MOVE_SNAP / units.meters
end

local function snap(value, step)
	return math.floor(value / step + 0.5) * step
end

local function find_side_through(points)
	for i, side in ipairs(state.brush.sides) do
		local touching = true

		for _, point in ipairs(points) do
			if math.abs(side.normal:Dot(point) - side.dist) > 0.1 then
				touching = false

				break
			end
		end

		if touching then return i end
	end
end

local function update_edit_drag(mouse_position)
	local drag = state.drag

	if not drag.moved and (mouse_position - drag.start_mouse):GetLength() < 1 then
		return
	end

	local shift = input.IsShiftDown()

	if
		drag.moved and
		drag.last_x == mouse_position.x and
		drag.last_y == mouse_position.y and
		drag.last_shift == shift
	then
		return
	end

	drag.moved = true
	drag.last_x, drag.last_y, drag.last_shift = mouse_position.x, mouse_position.y, shift
	local points = {}
	local moved = {}

	for i, point in ipairs(drag.start_points) do
		points[i] = point
	end

	if drag.kind == "move" then
		local delta = units.PositionFromEngine(intersect_view_plane(mouse_position, drag.grab) - drag.start_hit)

		if input.IsShiftDown() then
			local reference = drag.start_points[drag.indices[1]]
			local target = reference + delta
			local step = get_move_snap()
			delta = Vec3(snap(target.x, step), snap(target.y, step), snap(target.z, step)) - reference
		end

		for _, index in ipairs(drag.indices) do
			points[index] = drag.start_points[index] + delta
			list.insert(moved, points[index])
		end
	else
		local current = mouse_position - drag.pivot_screen
		local angle = math.atan2(
			drag.start_vector.x * current.y - drag.start_vector.y * current.x,
			drag.start_vector:GetDot(current)
		)

		if input.IsShiftDown() then
			angle = math.floor(angle / SNAP_ROTATION + 0.5) * SNAP_ROTATION
		end

		for _, index in ipairs(drag.indices) do
			points[index] = units.PositionFromEngine(
				rotate_around_axis(
					units.PositionToEngine(drag.start_points[index]),
					drag.pivot,
					drag.axis,
					angle
				)
			)
			list.insert(moved, points[index])
		end
	end

	local ok, reason = state.brush:RebuildFromPoints(points, drag.start_sides, moved)

	if ok then state.selected_points = moved else refused(reason) end
end

-- which way the middle of a face goes when its plane is pushed out. The plane moves along its normal, but the
-- face is the piece of it between the sides around it, and where those lean the face slides along them
local TRAVEL_PROBE = 1

local function get_face_travel(brush, index, normal)
	local side = brush.sides[index]
	local dist = side.dist
	local from = brush:GetSideCenter(index)
	local travel

	for _, step in ipairs{TRAVEL_PROBE, -TRAVEL_PROBE} do
		side.dist = dist + step
		brush.corners = nil

		if brush:GetSideCorners(index) then
			travel = (brush:GetSideCenter(index) - from) * (step > 0 and 1 or -1)

			break
		end
	end

	side.dist = dist
	brush.corners = nil

	if not travel then return normal end

	-- GetSideCenter is in the brush's units, a direction needs no more than the difference
	travel = units.PositionToEngine(from + travel) - units.PositionToEngine(from)

	-- nearly along the face, a small pull of the arrow would move the plane a long way
	if travel:GetLength() < 1e-6 or travel:GetNormalized():GetDot(normal) < 0.2 then
		return normal
	end

	return travel:GetNormalized()
end

-- the selected face as the gizmo's target: where it is and which way it faces. The other two axes lie in the
-- face, the first along one of its edges
local function update_face_target()
	if state.face_drag and state.face_drag.kind == "rotate" then return end

	local brush = state.brush
	local side = state.selected and brush.sides[state.selected]
	local corners = side and brush:GetSideCorners(state.selected)

	if not corners then
		if not state.face_drag then state.selected = nil end

		return
	end

	local normal = units.PlaneToEngine(side).normal
	local along = units.PositionToEngine(corners[2]) - units.PositionToEngine(corners[1])
	along = along - normal * along:GetDot(normal)

	if along:GetLength() < 1e-6 then return end

	along = along:GetNormalized()
	face_target.center = units.PositionToEngine(brush:GetSideCenter(state.selected))
	face_target.axes.x = along
	face_target.axes.y = normal:GetCross(along):GetNormalized()
	face_target.axes.z = normal

	-- the arrow keeps its direction through a drag
	if not state.face_drag then
		face_target.move_directions.z = get_face_travel(brush, state.selected, normal)
	end
end

function face_target.BeginDrag(kind)
	local brush = state.brush
	local corners = state.selected and brush:GetSideCorners(state.selected)

	if not corners then return false end

	local start_points = brush:GetVertices()
	local indices = {}

	for i, corner in ipairs(corners) do
		indices[i] = find_nearest(start_points, corner)
	end

	state.face_drag = {
		kind = kind,
		history_before = editor_history.CaptureBrush(brush),
		side = state.selected,
		start_dist = brush.sides[state.selected].dist,
		start_points = start_points,
		start_sides = brush.sides,
		indices = indices,
	}
end

-- the arrow pushes and pulls the face's plane along its normal, by as much as keeps the face under the arrow:
-- the sides around it grow or shrink to meet it
function face_target.Move(delta)
	local drag = state.face_drag
	local offset = delta:GetDot(face_target.axes.z) / units.meters
	local _, reason = state.brush:SetSideDist(drag.side, drag.start_dist + offset)
	refused(reason)
end

-- the arcs turn the face's corners about its middle, and the brush becomes the shape around the result
function face_target.Rotate(rotation, center)
	local drag = state.face_drag
	local points = {}
	local moved = {}

	for i, point in ipairs(drag.start_points) do
		points[i] = point
	end

	for _, index in ipairs(drag.indices) do
		local offset = units.PositionToEngine(drag.start_points[index]) - center
		points[index] = units.PositionFromEngine(center + rotation:VecMul(offset))
		moved[#moved + 1] = points[index]
	end

	local ok, reason = state.brush:RebuildFromPoints(points, drag.start_sides, moved)

	if ok then state.selected = find_side_through(moved) else refused(reason) end
end

function face_target.EndDrag()
	local drag = state.face_drag
	state.face_drag = nil

	if not (drag and state.brush and state.brush.Owner:IsValid()) then return end

	state.brush:Recenter()
	editor_history.RecordBrush(
		drag.kind == "move" and "push or pull face of" or "rotate face of",
		state.brush,
		drag.history_before
	)
end

local function find_hovered(mouse_position)
	local best, best_distance = nil, VERTEX_PICK_PIXELS

	for i, vertex in ipairs(state.vertices) do
		if vertex.front and vertex.screen then
			local distance = (mouse_position - vertex.screen):GetLength()

			if distance < best_distance then
				best, best_distance = {kind = "vertex", index = i}, distance
			end
		end
	end

	if best then return best end

	best_distance = EDGE_PICK_PIXELS

	for i, edge in ipairs(state.edges) do
		local a, b = state.vertices[edge.a].screen, state.vertices[edge.b].screen

		if edge.front and a and b then
			local distance = distance_to_segment(mouse_position, a, b)

			if distance < best_distance then
				best, best_distance = {kind = "edge", index = i}, distance
			end
		end
	end

	if best then return best end

	best_distance = math.huge

	for i, face in pairs(state.faces) do
		if
			face.front and
			face.depth < best_distance and
			point_in_polygon(mouse_position, face.screen)
		then
			best, best_distance = {kind = "face", index = i}, face.depth
		end
	end

	return best
end

local function update()
	local brush = state.brush

	if not brush then return end

	if not brush.Owner:IsValid() then
		brush_editor.SetEntity(nil)
		return
	end

	local mouse_position = system.GetWindow():GetMousePosition()

	if state.drag then update_edit_drag(mouse_position) end

	update_geometry()
	update_face_target()
	state.hovered = nil

	if not (state.drag or state.face_drag) and not is_ui_hovering() then
		state.hovered = find_hovered(mouse_position)
	end
end

local function draw()
	local brush = state.brush

	if not (brush and brush.Owner:IsValid()) then return end

	local hovered = state.hovered

	-- the outline, as the bounding box of an entity is drawn: what is behind the brush is dashed
	for _, edge in ipairs(state.edges) do
		theme.Line(
			state.vertices[edge.a].world,
			state.vertices[edge.b].world,
			colors.outline,
			theme.LINE_WIDTH,
			not edge.front and theme.DASH_PIXELS
		)
	end

	local matrix = brush.Owner.transform:GetWorldMatrix()
	local hovered_face = hovered and
		hovered.kind == "face" and
		hovered.index ~= state.selected and
		hovered.index

	for _, entry in ipairs{{hovered_face, colors.pick_fill}, {state.selected, colors.part_fill}} do
		local polygon = entry[1] and brush:GetSidePolygon(entry[1])

		if polygon then
			theme.Mesh(listener_key .. "_fill_" .. entry[1], polygon, matrix, entry[2])
		end
	end

	local selected_face = state.faces[state.selected]

	if selected_face then
		local count = #selected_face.world

		for k = 1, count do
			theme.Line(selected_face.world[k], selected_face.world[k % count + 1], colors.part, theme.BOLD_LINE_WIDTH)
		end
	end

	if hovered and hovered.kind == "edge" then
		local edge = state.edges[hovered.index]
		theme.Line(
			state.vertices[edge.a].world,
			state.vertices[edge.b].world,
			colors.hover,
			theme.BOLD_LINE_WIDTH
		)
	end

	for i, vertex in ipairs(state.vertices) do
		if vertex.front then
			local lit = hovered and hovered.kind == "vertex" and hovered.index == i
			theme.Cube(
				listener_key .. "_vertex_" .. i,
				vertex.world,
				theme.POINT_SIZE,
				lit and colors.hover or colors.handle
			)
		end
	end

	local points = state.selected_points

	if points then
		for i, point in ipairs(points) do
			theme.Cube(
				listener_key .. "_selected_point_" .. i,
				units.PositionToEngine(point),
				theme.POINT_SIZE,
				state.drag and colors.hover or colors.part
			)
		end

		if #points == 2 then
			theme.Line(
				units.PositionToEngine(points[1]),
				units.PositionToEngine(points[2]),
				state.drag and colors.hover or colors.part,
				theme.BOLD_LINE_WIDTH
			)
		end
	end

	local notice = state.notice

	if notice then
		if system.GetElapsedTime() - notice.time > NOTICE_SECONDS then
			state.notice = nil
		else
			local mouse_position = system.GetWindow():GetMousePosition()
			theme.ScreenText(Vec2(mouse_position.x, mouse_position.y - 30), notice.text)
		end
	end
end

local function end_drag()
	local drag = state.drag
	state.drag = nil

	if drag and state.brush.Owner:IsValid() then
		editor_history.RecordBrush(drag.kind .. " brush points of", state.brush, drag.history_before)
	end
end

local function begin_edit_drag(window, points)
	local mouse_position = window:GetMousePosition():Copy()
	local start_points = state.brush:GetVertices()
	local indices = {}
	local engine = {}

	for i, point in ipairs(points) do
		indices[i] = find_nearest(start_points, point)
		engine[i] = units.PositionToEngine(start_points[indices[i]])
	end

	local drag = {
		history_before = editor_history.CaptureBrush(state.brush),
		kind = input.IsKeyDown("r") and "rotate" or "move",
		start_points = start_points,
		start_sides = state.brush.sides,
		start_mouse = mouse_position,
		indices = indices,
		moved = false,
	}

	if drag.kind == "move" then
		drag.grab = get_centroid(engine)
		drag.start_hit = intersect_view_plane(mouse_position, drag.grab)
	else
		local cam = render3d.GetCamera()
		local forward = cam:GetRotation():GetForward()
		local axis = forward

		for name, world_axis in pairs(WORLD_AXES) do
			if input.IsKeyDown(name) then
				axis = world_axis:GetDot(forward) >= 0 and world_axis or world_axis * -1
			end
		end

		local pivot_points = engine

		if #engine == 1 then
			pivot_points = {}

			for i, point in ipairs(start_points) do
				pivot_points[i] = units.PositionToEngine(point)
			end
		end

		drag.axis = axis
		drag.pivot = get_centroid(pivot_points)
		drag.pivot_screen = cam:WorldPositionToScreenUnjittered(drag.pivot)

		if not drag.pivot_screen then return end

		drag.start_vector = mouse_position - drag.pivot_screen

		if drag.start_vector:GetLength() < 1e-3 then return end
	end

	state.drag = drag
	return true
end

local function mouse_input(window, button, press)
	if button ~= "button_1" or not state.brush then return end

	if not press then
		local face_press = state.face_press
		state.face_press = nil

		-- a face is picked by a click. A press that moved before its release turned the camera
		if
			face_press and
			state.brush.sides[face_press.index] and
			(
				window:GetMousePosition() - face_press.position
			):GetLength() <= CLICK_PIXELS
		then
			state.selected, state.selected_points = face_press.index, nil
		end

		if not state.drag then return end

		state.brush:Recenter()
		end_drag()
		return true
	end

	if is_ui_hovering() or state.face_drag then return end

	local hovered = state.hovered

	-- a press beside the brush is left alone: a drag from there turns the camera, and the editor lets go of the
	-- face or points on a click
	if not hovered then return end

	if hovered.kind == "face" then
		state.face_press = {index = hovered.index, position = window:GetMousePosition():Copy()}
		return
	end

	local points

	if hovered.kind == "vertex" then
		points = {state.vertices[hovered.index].source}
	else
		local edge = state.edges[hovered.index]
		points = {state.vertices[edge.a].source, state.vertices[edge.b].source}
	end

	state.selected, state.selected_points = nil, points
	return begin_edit_drag(window, points)
end

function brush_editor.SetEntity(entity)
	if state.drag then end_drag() end

	state.selected = nil
	state.selected_points = nil
	state.hovered = nil
	state.face_drag = nil
	state.face_press = nil
	state.notice = nil
	state.faces, state.vertices, state.edges = {}, {}, {}
	state.brush = entity and entity.brush

	if state.brush then state.brush:Activate() end
end

-- whether the brush editor wants the mouse: a drag is on, or it is over a point or an edge
function brush_editor.IsBusy()
	local hovered = state.hovered
	return state.drag ~= nil or
		state.face_drag ~= nil or
		hovered ~= nil and
		hovered.kind ~= "face"
end

-- whether the mouse is over a part of the brush
function brush_editor.IsHovering()
	return state.hovered ~= nil
end

-- lets go of the selected face or points. Returns whether there was anything to let go of
function brush_editor.ClearSelection()
	if not (state.selected or state.selected_points) then return false end

	state.selected, state.selected_points = nil, nil
	return true
end

-- the selected face as a target for the gizmo, nil when no face is selected
function brush_editor.GetGizmoTarget()
	if not state.brush then return nil end

	if state.face_drag or (state.selected and face_target.center) then
		return face_target
	end

	return nil
end

function brush_editor.GetSelectedSide()
	return state.selected
end

function brush_editor.SelectSide(index)
	if not (state.brush and state.brush.sides[index]) then return false end

	state.selected, state.selected_points = index, nil
	return true
end

event.AddListener("Update", listener_key, update)
event.AddListener("Draw3DForwardOverlay", listener_key, draw)
event.AddListener("WindowMouseInput", listener_key, mouse_input, {priority = 100})
return brush_editor
