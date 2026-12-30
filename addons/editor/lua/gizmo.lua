local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local event = import("goluwa/event.lua")
local Panel = import("goluwa/render2d/ui/panel.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local Entity = import("goluwa/entities/entity.lua")
local input = import("goluwa/input.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local system = import("goluwa/system.lua")
local theme = import("lua/gizmo_theme.lua")
local brush_editor = import("lua/brush_editor.lua")
local bone_editor = import("lua/bone_editor.lua")
local clip_editor = import("lua/clip_editor.lua")
local terrain_editor = import("lua/terrain_editor.lua")
local drag_tool = import("lua/drag_tool.lua")
local editor_history = import("lua/editor_history.lua")
local gizmo = {}
local listener_key = "gui_gizmo_service"
-- sizes and colors come from the theme the editor's gizmos share
local TARGET_AXIS_PIXELS = theme.AXIS_PIXELS
local CONE_SEGMENTS = 20
local RING_SEGMENTS = 64
local ARC_SEGMENTS = 16
local DISC_SEGMENTS = 16
local CONE_LENGTH = theme.CONE_LENGTH
local CONE_RADIUS = theme.CONE_RADIUS
local SHAFT_WIDTH = theme.SHAFT_WIDTH
local ARC_RADIUS = theme.ARC_RADIUS
local SPHERE_RADIUS = theme.SPHERE_RADIUS
local PLANE_OFFSET = theme.PLANE_OFFSET
local PLANE_RADIUS = theme.PLANE_RADIUS
local VIEW_RING_RADIUS = theme.VIEW_RING_RADIUS
local BOX_HANDLE_SIZE = theme.HANDLE_SIZE
local BOX_CORNER_SIZE = theme.POINT_SIZE
local RING_HALF_WIDTH = theme.RING_HALF_WIDTH
local MOVE_SNAP = theme.MOVE_SNAP
local ROTATION_SNAP_DEGREES = theme.ROTATION_SNAP_DEGREES
-- the grids a drag keeps to: with a size every move or turn is a step of it, without one (0) only while shift is
-- held, in the steps above
local grids = pvars.Setup2{
	key = "editor_grid_position",
	category = "Editor",
	group = "Gizmo",
	default = 0,
	min = 0,
	help = "the step in meters the gizmo moves things by, 0 for none",
}
local angle_grid = pvars.Setup2{
	key = "editor_grid_angle",
	category = "Editor",
	group = "Gizmo",
	default = 0,
	min = 0,
	help = "the step in degrees the gizmo turns things by, 0 for none",
}

-- the step a move keeps to now, nil for none
local function get_move_step()
	local size = grids:Get()

	if size > 0 then return size end

	return input.IsShiftDown() and MOVE_SNAP or nil
end

local function get_angle_step()
	local size = angle_grid:Get()

	if size > 0 then return size end

	return input.IsShiftDown() and ROTATION_SNAP_DEGREES or nil
end

local ROTATION_TICK_DEGREES = theme.ROTATION_TICK_DEGREES
local PIVOT_RESET_SECONDS = 0.35
local MIN_SCALE_FACTOR = 1e-3
local AXIS_FLIP_MARGIN = 0.05
local BOX_DASH_PIXELS = theme.DASH_PIXELS
local hover_color = theme.colors.hover
local plane_color = theme.colors.plane
local box_color = theme.colors.handle
local box_line_color = theme.colors.outline
local hover_box_color = theme.colors.pick
local ring_color = theme.colors.ring
local axis_colors = theme.colors
local FEATURES = {
	"move_axes",
	"move_planes",
	"rotate_arcs",
	"rotate_view",
	"scale_axes",
	"box_corners",
	"box_faces",
}
-- the old exclusive modes, as sets of features
local MODE_PRESETS = {
	move = {move_axes = true, move_planes = true},
	rotate = {rotate_arcs = true, rotate_view = true},
	scale = {scale_axes = true, box_corners = true, box_faces = true},
	combined = {
		move_axes = true,
		move_planes = true,
		rotate_arcs = true,
		rotate_view = true,
		scale_axes = true,
		box_corners = true,
		box_faces = true,
	},
}
local AXIS_IDS = {"x", "y", "z"}
local state = {
	gizmo_entity = nil,
	features = {},
	space = "local",
	hovered_handle = nil,
	active_drag = nil,
	callback_owner = nil,
	state_changed = nil,
	last_pivot_press = -math.huge,
	axis_signs = {x = 1, y = 1, z = 1},
	-- the other selected entities: their boxes are drawn, and they are carried along when the gizmo's entity is
	-- moved, turned or scaled
	companions = {},
}

for _, name in ipairs(FEATURES) do
	state.features[name] = true
end

-- where the gizmo sits relative to its entity, in the entity's local space. Only the editor knows about it
local pivot_offsets = setmetatable({}, {__mode = "k"})

local function clamp(value, min_value, max_value)
	return math.max(min_value, math.min(max_value, value))
end

local function round_to(value, step)
	return math.floor(value / step + 0.5) * step
end

do -- meshes
	local function add_triangle(poly, a, b, c, normal)
		normal = normal or (b - a):GetCross(c - a):GetNormalized()
		poly:AddVertex{pos = a, uv = Vec2(0, 0), normal = normal}
		poly:AddVertex{pos = b, uv = Vec2(1, 0), normal = normal}
		poly:AddVertex{pos = c, uv = Vec2(0.5, 1), normal = normal}
	end

	local function add_quad(poly, a, b, c, d)
		local normal = (a - b):GetCross(a - c):GetNormalized()
		add_triangle(poly, a, b, c, normal)
		add_triangle(poly, a, c, d, normal)
	end

	local cache = {}

	local function cached(name, build)
		return function()
			if cache[name] then return cache[name] end

			local poly = Polygon3D.New()
			build(poly)
			poly:Upload()
			cache[name] = poly
			return poly
		end
	end

	-- base circle in the xy plane, tip at -z
	gizmo.GetConePolygon = cached("cone", function(poly)
		local base_center = Vec3(0, 0, 0)
		local tip = Vec3(0, 0, -1)

		for i = 0, CONE_SEGMENTS - 1 do
			local angle_a = (i / CONE_SEGMENTS) * math.pi * 2
			local angle_b = ((i + 1) / CONE_SEGMENTS) * math.pi * 2
			local a = Vec3(math.cos(angle_a), math.sin(angle_a), 0)
			local b = Vec3(math.cos(angle_b), math.sin(angle_b), 0)
			add_triangle(poly, a, b, tip)
			add_triangle(poly, base_center, b, a, Vec3(0, 0, -1))
		end
	end)

	-- a band of radius 1 in the xy plane, from x toward y
	local function build_ring(poly, segments, arc)
		local outer = 1 + RING_HALF_WIDTH
		local inner = 1 - RING_HALF_WIDTH
		local z_min = -RING_HALF_WIDTH
		local z_max = RING_HALF_WIDTH

		for i = 0, segments - 1 do
			local angle_a = (i / segments) * arc
			local angle_b = ((i + 1) / segments) * arc
			local cos_a, sin_a = math.cos(angle_a), math.sin(angle_a)
			local cos_b, sin_b = math.cos(angle_b), math.sin(angle_b)
			local outer_a_bottom = Vec3(cos_a * outer, sin_a * outer, z_min)
			local outer_a_top = Vec3(cos_a * outer, sin_a * outer, z_max)
			local outer_b_bottom = Vec3(cos_b * outer, sin_b * outer, z_min)
			local outer_b_top = Vec3(cos_b * outer, sin_b * outer, z_max)
			local inner_a_bottom = Vec3(cos_a * inner, sin_a * inner, z_min)
			local inner_a_top = Vec3(cos_a * inner, sin_a * inner, z_max)
			local inner_b_bottom = Vec3(cos_b * inner, sin_b * inner, z_min)
			local inner_b_top = Vec3(cos_b * inner, sin_b * inner, z_max)
			add_quad(poly, outer_a_bottom, outer_a_top, outer_b_top, outer_b_bottom)
			add_quad(poly, inner_a_bottom, inner_b_bottom, inner_b_top, inner_a_top)
			add_quad(poly, outer_a_top, inner_a_top, inner_b_top, outer_b_top)
			add_quad(poly, inner_a_bottom, outer_a_bottom, outer_b_bottom, inner_b_bottom)
		end
	end

	gizmo.GetRingPolygon = cached("ring", function(poly)
		build_ring(poly, RING_SEGMENTS, math.pi * 2)
	end)
	gizmo.GetArcPolygon = cached("arc", function(poly)
		build_ring(poly, ARC_SEGMENTS, math.pi / 2)
	end)
	gizmo.GetDiscPolygon = cached("disc", function(poly)
		local center = Vec3(0, 0, 0)

		for i = 0, DISC_SEGMENTS - 1 do
			local angle_a = (i / DISC_SEGMENTS) * math.pi * 2
			local angle_b = ((i + 1) / DISC_SEGMENTS) * math.pi * 2
			add_triangle(
				poly,
				center,
				Vec3(math.cos(angle_a), math.sin(angle_a), 0),
				Vec3(math.cos(angle_b), math.sin(angle_b), 0)
			)
		end
	end)
	-- origin, x and y: a matrix with two ring points as its x and y axes turns this into a slice of the ring
	gizmo.GetTrianglePolygon = cached("triangle", function(poly)
		add_triangle(poly, Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 1, 0))
	end)
end

local function get_polygon_triangles(polygon)
	local cached = polygon.raycast_triangles

	if cached then return cached end

	local triangles = {}
	local vertices = polygon.Vertices or {}
	local indices = polygon.indices

	if indices and indices[1] then
		for i = 1, #indices, 3 do
			triangles[#triangles + 1] = {indices[i], indices[i + 1], indices[i + 2]}
		end
	else
		for i = 1, #vertices, 3 do
			triangles[#triangles + 1] = {i, i + 1, i + 2}
		end
	end

	polygon.raycast_triangles = triangles
	return triangles
end

local function is_valid_entity(entity)
	return entity and entity.IsValid and entity:IsValid() or false
end

local function is_gizmo_entity(entity)
	return entity and
		entity:IsValid() and
		entity ~= Entity.World and
		not entity.static_world and
		entity.transform and
		entity.transform.Type == "transform_3d"
end

local function is_ui_hovering()
	local hovered = MouseInput.GetHoveredObject and MouseInput.GetHoveredObject() or NULL
	return hovered and
		hovered.IsValid and
		hovered:IsValid() and
		hovered ~= Panel.World or
		false
end

local function notify_state_changed()
	if not state.state_changed then return end

	local owner = state.callback_owner

	if owner and owner.IsValid and not owner:IsValid() then
		state.callback_owner = nil
		state.state_changed = nil
		return
	end

	state.state_changed(gizmo.GetStatus())
end

do -- transforms
	function gizmo.TransformPoint(matrix, position)
		local x, y, z = matrix:TransformVectorUnpacked(position.x, position.y, position.z)
		return Vec3(x, y, z)
	end

	function gizmo.TransformDirection(matrix, direction)
		local ox, oy, oz = matrix:TransformVectorUnpacked(0, 0, 0)
		local tx, ty, tz = matrix:TransformVectorUnpacked(direction.x, direction.y, direction.z)
		return Vec3(tx - ox, ty - oy, tz - oz):GetNormalized()
	end

	-- x, y and z become the matrix's axes, so a unit mesh can be stretched and sheared along any three directions
	gizmo.BasisMatrix = theme.BasisMatrix

	function gizmo.GetEntityWorldPosition(entity)
		local x, y, z = entity.transform:GetWorldMatrix():GetTranslation()
		return Vec3(x, y, z)
	end

	function gizmo.SetEntityWorldPosition(entity, world_position)
		entity.transform:SetPosition(entity.transform:WorldToLocalPosition(world_position))
	end

	local function get_local_rotation(transform)
		local _, interpolated_rotation = transform:GetRenderPositionRotation()
		return (
			transform.OverrideRotation or
			interpolated_rotation or
			transform.Rotation
		):GetNormalized()
	end

	local function get_world_rotation(transform)
		local rotation = get_local_rotation(transform)
		local owner = transform and transform.Owner
		local parent = owner and owner:GetParent()

		if parent and parent.IsValid and parent:IsValid() and parent.transform then
			local parent_rotation = get_world_rotation(parent.transform)
			local bone_rotation = transform:GetAttachedBoneRotation()

			if bone_rotation then parent_rotation = parent_rotation * bone_rotation end

			return (parent_rotation * rotation):GetNormalized()
		end

		return rotation
	end

	gizmo.GetWorldRotation = get_world_rotation

	function gizmo.SetEntityWorldRotation(entity, world_rotation)
		local parent = entity:GetParent()

		if parent and parent:IsValid() and parent.transform then
			local parent_rotation = get_world_rotation(parent.transform)
			local bone_rotation = entity.transform:GetAttachedBoneRotation()

			if bone_rotation then parent_rotation = parent_rotation * bone_rotation end

			entity.transform:SetRotation(parent_rotation:GetConjugated() * world_rotation)
			return
		end

		entity.transform:SetRotation(world_rotation)
	end
end

local transform_point = gizmo.TransformPoint
local transform_direction = gizmo.TransformDirection
local basis_matrix = gizmo.BasisMatrix

do -- pivot
	function gizmo.GetPivotWorldPosition(entity)
		local offset = pivot_offsets[entity]

		if offset then
			return transform_point(entity.transform:GetWorldMatrix(), offset)
		end

		return gizmo.GetEntityWorldPosition(entity)
	end

	function gizmo.SetPivotWorldPosition(entity, world_position)
		pivot_offsets[entity] = entity.transform:GetWorldMatrix():GetInverse():TransformVector(world_position)
	end

	function gizmo.ResetPivot(entity)
		entity = entity or state.gizmo_entity

		if entity then pivot_offsets[entity] = nil end
	end

	function gizmo.HasPivot(entity)
		entity = entity or state.gizmo_entity
		return entity ~= nil and pivot_offsets[entity] ~= nil
	end
end

-- an empty bounds is min > max, an unset one is infinite
local function is_usable_aabb(aabb)
	if not aabb then return false end

	local size_x = aabb.max_x - aabb.min_x
	local size_y = aabb.max_y - aabb.min_y
	local size_z = aabb.max_z - aabb.min_z
	local total = size_x + size_y + size_z
	return size_x >= 0 and
		size_y >= 0 and
		size_z >= 0 and
		total ~= math.huge and
		total >= 1e-6
end

-- only what the entity shows counts: a transform's own bounds are a placeholder cube that says nothing about it
local function get_own_local_aabb(entity)
	if entity.visual and entity.visual.GetAABB then
		return entity.visual:GetAABB()
	end

	return nil
end

local MAX_GROUP_BOUNDS = 300
local group_bounds = setmetatable({}, {__mode = "k"})

-- the bounds of everything visible under an entity that shows nothing itself, in that entity's space.
-- Kept for the frame: the gizmo asks for it when updating and again when drawing
local function get_group_local_aabb(entity)
	local frame = system.GetFrameNumber()
	local cached = group_bounds[entity]

	if cached and cached.frame == frame then return cached.aabb end

	local world_to_local = entity.transform:GetWorldMatrix():GetInverse()
	local aabb = {
		min_x = math.huge,
		min_y = math.huge,
		min_z = math.huge,
		max_x = -math.huge,
		max_y = -math.huge,
		max_z = -math.huge,
	}
	local count = 0

	for _, child in ipairs(entity:GetChildrenList()) do
		local child_aabb = child.transform and
			child.transform.Type == "transform_3d" and
			child.visual and
			get_own_local_aabb(child)

		if is_usable_aabb(child_aabb) then
			local matrix = child.transform:GetWorldMatrix()

			for x = 0, 1 do
				for y = 0, 1 do
					for z = 0, 1 do
						local point = world_to_local:TransformVector(
							gizmo.TransformPoint(
								matrix,
								Vec3(
									x == 0 and child_aabb.min_x or child_aabb.max_x,
									y == 0 and child_aabb.min_y or child_aabb.max_y,
									z == 0 and child_aabb.min_z or child_aabb.max_z
								)
							)
						)
						aabb.min_x = math.min(aabb.min_x, point.x)
						aabb.min_y = math.min(aabb.min_y, point.y)
						aabb.min_z = math.min(aabb.min_z, point.z)
						aabb.max_x = math.max(aabb.max_x, point.x)
						aabb.max_y = math.max(aabb.max_y, point.y)
						aabb.max_z = math.max(aabb.max_z, point.z)
					end
				end
			end

			count = count + 1

			if count >= MAX_GROUP_BOUNDS then break end
		end
	end

	group_bounds[entity] = {frame = frame, aabb = aabb}
	return aabb
end

local function get_entity_local_aabb(entity)
	local aabb = get_own_local_aabb(entity)

	if is_usable_aabb(aabb) then return aabb end

	aabb = get_group_local_aabb(entity)
	return is_usable_aabb(aabb) and aabb or nil
end

local get_gizmo_scale = theme.GetScale

-- two unit vectors at right angles to the direction and to each other
local function get_perpendiculars(direction)
	local reference = math.abs(direction:GetDot(orientation.UP_VECTOR)) > 0.9 and
		orientation.RIGHT_VECTOR or
		orientation.UP_VECTOR
	local u = direction:GetCross(reference)

	if u:GetLength() < 1e-5 then
		u = direction:GetCross(orientation.FORWARD_VECTOR)
	end

	u = u:GetNormalized()
	return u, direction:GetCross(u):GetNormalized()
end

local function get_camera_vector(center)
	local camera_vector = render3d.GetCamera():GetPosition() - center

	if camera_vector:GetLength() >= 1e-5 then
		return camera_vector:GetNormalized()
	end

	return orientation.FORWARD_VECTOR:Copy()
end

do -- mouse
	local world_to_screen = Matrix44()
	local screen_to_world = Matrix44()
	local near = Matrix44()
	local far = Matrix44()

	function gizmo.GetMouseRay()
		local window = system.GetWindow()
		local cam = render3d.GetCamera()

		if not (window and cam) then return nil end

		local viewport = cam:GetViewport()
		local mouse_pos = window:GetMousePosition()

		if not mouse_pos then return nil end

		local ndc_x = ((mouse_pos.x - viewport.x) / viewport.w) * 2 - 1
		local ndc_y = ((mouse_pos.y - viewport.y) / viewport.h) * 2 - 1
		cam:BuildViewMatrix():GetMultiplied(cam:BuildUnjitteredProjectionMatrix(), world_to_screen)
		world_to_screen:GetInverse(screen_to_world)
		local near_pos = screen_to_world:MultiplyVector(ndc_x, ndc_y, 0.25, 1, near)
		local far_pos = screen_to_world:MultiplyVector(ndc_x, ndc_y, 0.75, 1, far)
		local near_w, far_w = near_pos.m03, far_pos.m03
		local near_point = Vec3(near_pos.m00 / near_w, near_pos.m01 / near_w, near_pos.m02 / near_w)
		local far_point = Vec3(far_pos.m00 / far_w, far_pos.m01 / far_w, far_pos.m02 / far_w)
		return {origin = near_point, direction = (far_point - near_point):GetNormalized()}
	end

	-- nil when the ray runs so flat along the plane that the hit would be far away and jumpy
	function gizmo.IntersectRayPlane(ray, origin, normal)
		local denominator = ray.direction:GetDot(normal)

		if math.abs(denominator) < 0.03 then return nil end

		local distance = (origin - ray.origin):GetDot(normal) / denominator
		return ray.origin + ray.direction * distance
	end

	function gizmo.GetScreenSegmentDistance(point, start_pos, stop_pos)
		local dx = stop_pos.x - start_pos.x
		local dy = stop_pos.y - start_pos.y
		local len_sq = dx * dx + dy * dy
		local t = 0

		if len_sq > 1e-6 then
			t = clamp(((point.x - start_pos.x) * dx + (point.y - start_pos.y) * dy) / len_sq, 0, 1)
		end

		local ox = point.x - (start_pos.x + dx * t)
		local oy = point.y - (start_pos.y + dy * t)
		return math.sqrt(ox * ox + oy * oy)
	end

	local function signed_area(a, b, c)
		return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
	end

	local function point_in_triangle(point, a, b, c)
		local epsilon = 1e-5
		local ab = signed_area(a, b, point)
		local bc = signed_area(b, c, point)
		local ca = signed_area(c, a, point)
		local has_negative = ab < -epsilon or bc < -epsilon or ca < -epsilon
		local has_positive = ab > epsilon or bc > epsilon or ca > epsilon
		return not (has_negative and has_positive)
	end

	local segment_distance = gizmo.GetScreenSegmentDistance

	-- pixels from the mouse to the mesh as drawn on screen, 0 when the mouse is over it
	local function get_shape_distance(mouse_pos, shape)
		local cam = render3d.GetCamera()
		local vertices = shape.polygon.Vertices
		local projected = {}
		local best = math.huge

		for _, triangle in ipairs(shape.triangles) do
			local p0, p1, p2

			for corner = 1, 3 do
				local index = triangle[corner]
				local point = projected[index]

				if point == nil then
					point = cam:WorldPositionToScreenUnjittered(transform_point(shape.matrix, vertices[index].pos)) or
						false
					projected[index] = point
				end

				if corner == 1 then
					p0 = point
				elseif corner == 2 then
					p1 = point
				else
					p2 = point
				end
			end

			if p0 and p1 and p2 then
				if point_in_triangle(mouse_pos, p0, p1, p2) then return 0 end

				best = math.min(
					best,
					segment_distance(mouse_pos, p0, p1),
					segment_distance(mouse_pos, p1, p2),
					segment_distance(mouse_pos, p2, p0)
				)
			end
		end

		return best
	end

	local function get_sphere_distance(mouse_pos, sphere)
		local cam = render3d.GetCamera()
		local center = cam:WorldPositionToScreenUnjittered(sphere.position)

		if not center then return math.huge end

		local edge = cam:WorldPositionToScreenUnjittered(sphere.position + cam:GetRotation():Right() * sphere.radius, nil, nil, true)
		local radius = edge and (edge - center):GetLength() or 0
		return math.max((mouse_pos - center):GetLength() - radius, 0)
	end

	function gizmo.GetHandleScreenDistance(mouse_pos, handle)
		local best = math.huge

		for _, sphere in ipairs(handle.spheres or {}) do
			best = math.min(best, get_sphere_distance(mouse_pos, sphere))
		end

		for _, shape in ipairs(handle.shapes or {}) do
			if best == 0 then break end

			best = math.min(best, get_shape_distance(mouse_pos, shape))
		end

		return best
	end
end

local function mesh_shape(polygon, matrix)
	return {polygon = polygon, matrix = matrix, triangles = get_polygon_triangles(polygon)}
end

local function get_gizmo_axes(entity)
	if state.space == "local" then
		local rotation = gizmo.GetWorldRotation(entity.transform)
		return {
			{id = "x", direction = rotation:Right(), color = axis_colors.x},
			{id = "y", direction = rotation:Up(), color = axis_colors.y},
			{id = "z", direction = rotation:Forward(), color = axis_colors.z},
		}
	end

	return {
		{id = "x", direction = orientation.RIGHT_VECTOR:Copy(), color = axis_colors.x},
		{id = "y", direction = orientation.UP_VECTOR:Copy(), color = axis_colors.y},
		{id = "z", direction = orientation.FORWARD_VECTOR:Copy(), color = axis_colors.z},
	}
end

-- the entity's local bounds as a box in the world: a center, a unit direction and a half length per local axis
local function get_box(entity, local_directions)
	local aabb = get_entity_local_aabb(entity)

	if not aabb then return nil end

	local matrix = entity.transform:GetWorldMatrix()
	local min = transform_point(matrix, Vec3(aabb.min_x, aabb.min_y, aabb.min_z))
	local max = transform_point(matrix, Vec3(aabb.max_x, aabb.max_y, aabb.max_z))
	local box = {
		center = (min + max) * 0.5,
		directions = local_directions,
		half = {
			x = (
					transform_point(matrix, Vec3(aabb.max_x, aabb.min_y, aabb.min_z)) - min
				):GetLength() * 0.5,
			y = (
					transform_point(matrix, Vec3(aabb.min_x, aabb.max_y, aabb.min_z)) - min
				):GetLength() * 0.5,
			z = (
					transform_point(matrix, Vec3(aabb.min_x, aabb.min_y, aabb.max_z)) - min
				):GetLength() * 0.5,
		},
	}

	function box:GetPoint(x, y, z)
		return self.center + self.directions.x * (
				self.half.x * x
			) + self.directions.y * (
				self.half.y * y
			) + self.directions.z * (
				self.half.z * z
			)
	end

	-- which of the six faces look at the camera, as front[axis][sign]. A handle or edge on none of them is behind the box
	function box:GetFrontFaces()
		local camera_position = render3d.GetCamera():GetPosition()
		local front = {}

		for _, id in ipairs(AXIS_IDS) do
			front[id] = {}

			for sign = -1, 1, 2 do
				local normal = self.directions[id] * sign
				local face_center = self.center + normal * self.half[id]
				front[id][sign] = (camera_position - face_center):GetDot(normal) > 0
			end
		end

		return front
	end

	return box
end

local function get_local_directions(entity)
	local matrix = entity.transform:GetWorldMatrix()
	return {
		x = transform_direction(matrix, Vec3(1, 0, 0)),
		y = transform_direction(matrix, Vec3(0, 1, 0)),
		z = transform_direction(matrix, Vec3(0, 0, 1)),
	}
end

-- a part of the selected entity that takes the gizmo over while it is selected, such as a face of a brush. It
-- is a table that says where the gizmo sits and which handles it has, and is told what the drags do:
--	center, axes = {x, y, z}	where the gizmo is and its three directions, in the world
--	move = {z = true}		the axes that get an arrow
--	rotate = true			whether it has the rotation arcs and the view ring
--	BeginDrag(kind)			"move" or "rotate" is starting, false refuses it
--	Move(delta)			the world vector the arrow has been dragged by since the drag began
--	Rotate(rotation, center)	the turn since the drag began, as a quaternion about the center
--	EndDrag()
local function get_target(entity)
	if state.active_drag and state.active_drag.target then
		return state.active_drag.target
	end

	return brush_editor.GetGizmoTarget() or
		bone_editor.GetGizmoTarget(entity) or
		clip_editor.GetGizmoTarget(entity)
end

local TARGET_FEATURES = {move_axes = true, rotate_arcs = true, rotate_view = true}

local function get_target_definition(entity, target)
	local center = target.center
	local scale = get_gizmo_scale(center)

	if not scale then return nil end

	local camera_vector = get_camera_vector(center)
	local axes = {}

	for i, id in ipairs(AXIS_IDS) do
		local direction = target.axes[id]
		-- an arrow keeps its own direction, it says which way the part moves. The others turn to the camera
		local sign = (target.move[id] or direction:GetDot(camera_vector) >= 0) and 1 or -1
		axes[i] = {id = id, direction = direction * sign, sign = sign, color = axis_colors[id]}
	end

	return {
		entity = entity,
		target = target,
		center = center,
		scale = scale,
		camera_vector = camera_vector,
		axes = axes,
		local_directions = target.axes,
	}
end

local function get_gizmo_definition(entity)
	if not is_gizmo_entity(entity) then return nil end

	local target = get_target(entity)

	if target then return get_target_definition(entity, target) end

	local center = gizmo.GetPivotWorldPosition(entity)
	local scale = get_gizmo_scale(center)

	if not scale then return nil end

	local local_directions = get_local_directions(entity)
	local features = state.features
	local camera_vector = get_camera_vector(center)
	local axes = get_gizmo_axes(entity)

	-- each axis is drawn toward whichever side faces the camera, so the handles sit in the octant that is seen
	-- from the front. A side is kept until the view is clearly past edge on, and for the length of a drag
	for _, axis in ipairs(axes) do
		local sign = state.axis_signs[axis.id]
		local facing = axis.direction:GetDot(camera_vector)

		if not state.active_drag and facing * sign < -AXIS_FLIP_MARGIN then
			sign = -sign
			state.axis_signs[axis.id] = sign
		end

		axis.direction = axis.direction * sign
		axis.sign = sign
	end

	return {
		entity = entity,
		center = center,
		scale = scale,
		camera_vector = camera_vector,
		axes = axes,
		local_directions = local_directions,
		box = (features.box_corners or features.box_faces) and get_box(entity, local_directions) or nil,
	}
end

-- the entity's own axis that points most nearly along the direction: scale only exists along those
local function get_closest_local_axis(def, direction)
	local best_id
	local best_dot = -1

	for _, id in ipairs(AXIS_IDS) do
		local dot = math.abs(def.local_directions[id]:GetDot(direction))

		if dot > best_dot then
			best_dot = dot
			best_id = id
		end
	end

	return best_id
end

local function build_handles(def)
	local handles = {}
	local target = def.target
	local features = target and TARGET_FEATURES or state.features
	local scale = def.scale
	local center = def.center
	local axes = def.axes
	local unit_box = debug_draw.GetUnitBoxPolygon()

	local function add(handle)
		handle.def = def
		handles[#handles + 1] = handle
		return handle
	end

	local function shaft(direction, length)
		local right, up = get_perpendiculars(direction)
		local width = scale * SHAFT_WIDTH
		return mesh_shape(
			unit_box,
			basis_matrix(
				center + direction * (length * 0.5),
				right * width,
				up * width,
				direction * length
			)
		)
	end

	for i, axis in ipairs(axes) do
		local direction = axis.direction
		local a = axes[i % 3 + 1].direction
		local b = axes[(i + 1) % 3 + 1].direction

		if features.move_axes and (not target or target.move[axis.id]) then
			-- a part may travel another way than its axis points, the arrow shows where it goes
			local direction = target and
				target.move_directions and
				target.move_directions[axis.id] or
				direction
			local right, up = get_perpendiculars(direction)
			local cone_length = scale * CONE_LENGTH
			local cone_radius = scale * CONE_RADIUS
			local shaft_length = scale - cone_length
			add{
				id = "move_" .. axis.id,
				kind = "move",
				priority = 3,
				margin = 6,
				color = axis.color,
				position = center + direction * (scale * 0.8),
				direction = direction,
				shapes = {
					shaft(direction, shaft_length),
					mesh_shape(
						gizmo.GetConePolygon(),
						-- the cone always points along the positive axis, so on a flipped arrow it points back at the gizmo
						basis_matrix(
							center + direction * (axis.sign > 0 and shaft_length or scale),
							right * cone_radius,
							up * cone_radius,
							direction * (-cone_length * axis.sign)
						)
					),
				},
			}
		end

		if features.move_planes then
			local radius = scale * PLANE_RADIUS
			local position = center + (a + b) * (scale * PLANE_OFFSET)
			add{
				id = "plane_" .. axis.id,
				kind = "plane",
				priority = 4,
				margin = 3,
				color = plane_color,
				position = position,
				normal = direction,
				a = a,
				b = b,
				shapes = {
					mesh_shape(
						gizmo.GetDiscPolygon(),
						basis_matrix(position, a * radius, b * radius, direction * radius)
					),
				},
			}
		end

		if features.rotate_arcs and (not target or target.rotate) then
			local radius = scale * ARC_RADIUS
			add{
				id = "rotate_" .. axis.id,
				kind = "rotate",
				priority = 2,
				margin = 7,
				color = axis.color,
				position = center + (a + b):GetNormalized() * radius,
				direction = direction,
				shapes = {
					mesh_shape(
						gizmo.GetArcPolygon(),
						basis_matrix(center, a * radius, b * radius, direction * radius)
					),
				},
			}
		end

		if features.scale_axes then
			local distance = scale * ARC_RADIUS
			local position = center + direction * distance
			add{
				id = "scale_" .. axis.id,
				kind = "scale",
				priority = 5,
				margin = 4,
				color = axis.color,
				position = position,
				direction = direction,
				distance = distance,
				local_axis = get_closest_local_axis(def, direction),
				spheres = {{position = position, radius = scale * SPHERE_RADIUS}},
				-- the sphere needs something to sit on when the arrows are off
				shapes = not features.move_axes and {shaft(direction, distance)} or nil,
			}
		end
	end

	if features.rotate_view and input.IsAltDown() and (not target or target.rotate) then
		local radius = scale * VIEW_RING_RADIUS
		local right, up = get_perpendiculars(def.camera_vector)
		add{
			id = "rotate_view",
			kind = "rotate",
			priority = 2,
			margin = 8,
			color = axis_colors.view,
			position = center,
			direction = def.camera_vector,
			shapes = {
				mesh_shape(
					gizmo.GetRingPolygon(),
					basis_matrix(center, right * radius, up * radius, def.camera_vector * radius)
				),
			},
		}
	end

	local box = def.box

	if box then
		local directions = box.directions
		local front = box:GetFrontFaces()
		local dragged = state.active_drag and state.active_drag.handle_id

		local function cube(position, handle_size)
			local size = get_gizmo_scale(position)

			if not size then return nil end

			size = size * handle_size
			return {
				mesh_shape(
					unit_box,
					basis_matrix(position, directions.x * size, directions.y * size, directions.z * size)
				),
			}
		end

		if features.box_faces then
			for _, id in ipairs(AXIS_IDS) do
				for sign = -1, 1, 2 do
					local x = id == "x" and sign or 0
					local y = id == "y" and sign or 0
					local z = id == "z" and sign or 0
					local position = box:GetPoint(x, y, z)
					local handle_id = "face_" .. id .. (sign > 0 and "+" or "-")
					-- a handle behind the box is left out, unless it is the one being dragged
					local shown = front[id][sign] or dragged == handle_id
					local shapes = shown and box.half[id] > 1e-5 and cube(position, BOX_HANDLE_SIZE)

					if shapes then
						add{
							id = handle_id,
							kind = "box",
							priority = 3.5,
							margin = 3,
							color = box_color,
							position = position,
							anchor = box:GetPoint(-x, -y, -z),
							local_axis = id,
							shapes = shapes,
						}
					end
				end
			end
		end

		if features.box_corners then
			for x = -1, 1, 2 do
				for y = -1, 1, 2 do
					for z = -1, 1, 2 do
						local position = box:GetPoint(x, y, z)
						local id = string.format("corner_%d_%d_%d", x, y, z)
						local shown = front.x[x] or front.y[y] or front.z[z] or dragged == id
						local shapes = shown and cube(position, BOX_CORNER_SIZE)

						if shapes then
							add{
								id = id,
								kind = "box",
								priority = 3.5,
								margin = 3,
								color = box_color,
								position = position,
								anchor = box:GetPoint(-x, -y, -z),
								shapes = shapes,
							}
						end
					end
				end
			end
		end
	end

	return handles
end

local function find_hovered_handle(entity)
	local def = get_gizmo_definition(entity)
	local window = system.GetWindow()

	if not (def and window) then return nil end

	local mouse_pos = window:GetMousePosition()
	local camera_position = render3d.GetCamera():GetPosition()
	local best, best_distance, best_depth

	for _, handle in ipairs(build_handles(def)) do
		local distance = gizmo.GetHandleScreenDistance(mouse_pos, handle)

		if distance <= handle.margin then
			local depth = (handle.position - camera_position):GetLength()
			local better

			if not best then
				better = true
			elseif distance ~= best_distance then
				-- the handle under the mouse beats one that is only near, and the nearer of two near ones wins
				better = distance < best_distance
			elseif handle.priority ~= best.priority then
				better = handle.priority > best.priority
			else
				better = depth < best_depth
			end

			if better then
				best, best_distance, best_depth = handle, distance, depth
			end
		end
	end

	return best
end

do -- drags
	-- how far along a world segment the mouse has moved since the drag began, by its direction on screen
	local function start_axis(drag, from, to)
		local cam = render3d.GetCamera()
		local start_screen = cam:WorldPositionToScreenUnjittered(from, nil, nil, true)
		local stop_screen = cam:WorldPositionToScreenUnjittered(to, nil, nil, true)

		if not (start_screen and stop_screen) then return nil end

		local axis = stop_screen - start_screen
		local length = axis:GetLength()
		local world_length = (to - from):GetLength()

		if length < 1e-3 or world_length < 1e-6 then return nil end

		drag.screen_direction = axis / length
		drag.screen_length = length
		drag.world_length = world_length
		return drag
	end

	local function get_axis_offset(drag, mouse_pos)
		return (
				mouse_pos - drag.start_mouse_position
			):GetDot(drag.screen_direction) / drag.screen_length * drag.world_length
	end

	-- where the mouse is around the ring, as a unit vector in the ring's own two axes
	local function get_ring_vector(drag, mouse_pos)
		local cam = render3d.GetCamera()
		local u_screen = cam:WorldPositionToScreenUnjittered(drag.center + drag.u * drag.radius, nil, nil, true)
		local v_screen = cam:WorldPositionToScreenUnjittered(drag.center + drag.v * drag.radius, nil, nil, true)

		if not (u_screen and v_screen) then return nil end

		local ux = u_screen.x - drag.center_screen.x
		local uy = u_screen.y - drag.center_screen.y
		local vx = v_screen.x - drag.center_screen.x
		local vy = v_screen.y - drag.center_screen.y
		local det = ux * vy - uy * vx

		if math.abs(det) < 1e-5 then return nil end

		local dx = mouse_pos.x - drag.center_screen.x
		local dy = mouse_pos.y - drag.center_screen.y
		local ring_vector = Vec2((dx * vy - dy * vx) / det, (ux * dy - uy * dx) / det)

		if ring_vector:GetLength() < 1e-5 then return nil end

		return ring_vector:GetNormalized()
	end

	-- scales the entity by a factor per local axis, with the pivot staying where it is in the world
	local function apply_scale(drag, pivot, factor_x, factor_y, factor_z)
		local directions = drag.local_directions
		local relative = drag.start_world_position - pivot
		local position = pivot + relative + directions.x * (
				relative:GetDot(directions.x) * (
					factor_x - 1
				)
			) + directions.y * (
				relative:GetDot(directions.y) * (
					factor_y - 1
				)
			) + directions.z * (
				relative:GetDot(directions.z) * (
					factor_z - 1
				)
			)
		local start = drag.start_scale
		drag.entity.transform:SetScale(Vec3(start.x * factor_x, start.y * factor_y, start.z * factor_z))
		gizmo.SetEntityWorldPosition(drag.entity, position)
	end

	local function axis_factors(local_axis, factor)
		return local_axis == "x" and factor or 1,
		local_axis == "y" and factor or 1,
		local_axis == "z" and factor or 1
	end

	function gizmo.BeginDrag(handle)
		local entity = state.gizmo_entity
		local window = system.GetWindow()

		if not (handle and window and is_gizmo_entity(entity)) then return nil end

		local def = handle.def
		local drag = {
			kind = handle.kind,
			handle_id = handle.id,
			entity = entity,
			center = def.center,
			start_mouse_position = window:GetMousePosition():Copy(),
			start_world_position = gizmo.GetEntityWorldPosition(entity),
			start_scale = entity.transform:GetScale():Copy(),
			local_directions = def.local_directions,
			target = def.target,
		}

		if
			drag.target and
			drag.target.BeginDrag(handle.kind == "move" and "move" or "rotate") == false
		then
			return nil
		end

		if handle.kind == "move" then
			drag.direction = handle.direction
			drag.moves_pivot = not drag.target and input.IsControlDown()
			return start_axis(drag, def.center, def.center + handle.direction * def.scale)
		end

		if handle.kind == "plane" then
			local ray = gizmo.GetMouseRay()
			drag.start_hit = ray and gizmo.IntersectRayPlane(ray, def.center, handle.normal)

			if not drag.start_hit then return nil end

			drag.normal = handle.normal
			drag.a = handle.a
			drag.b = handle.b
			drag.moves_pivot = input.IsControlDown()
			return drag
		end

		if handle.kind == "scale" then
			drag.local_axis = handle.local_axis
			return start_axis(drag, def.center, handle.position)
		end

		if handle.kind == "box" then
			drag.local_axis = handle.local_axis
			drag.anchor = handle.anchor
			drag.box_center = def.box.center
			return start_axis(drag, handle.anchor, handle.position)
		end

		-- rotate
		drag.center_screen = render3d.GetCamera():WorldPositionToScreenUnjittered(def.center, nil, nil, true)

		if not drag.center_screen then return nil end

		drag.direction = handle.direction
		drag.radius = def.scale
		drag.color = handle.color
		drag.u, drag.v = get_perpendiculars(handle.direction)
		drag.start_ring_vector = get_ring_vector(drag, drag.start_mouse_position)

		if not drag.start_ring_vector then return nil end

		drag.start_world_rotation = gizmo.GetWorldRotation(entity.transform):Copy()
		drag.last_raw_angle = 0
		drag.total_angle = 0
		drag.angle = 0
		return drag
	end

	function gizmo.UpdateDrag()
		local drag = state.active_drag
		local window = system.GetWindow()

		if not (drag and window) then return end

		if not is_gizmo_entity(drag.entity) then
			gizmo.FinishDrag()
			return
		end

		local mouse_pos = window:GetMousePosition()
		local shift = input.IsShiftDown()

		if drag.kind == "move" or drag.kind == "plane" then
			local delta

			if drag.kind == "move" then
				local offset = get_axis_offset(drag, mouse_pos)
				local step = get_move_step()

				if step then offset = round_to(offset, step) end

				delta = drag.direction * offset
			else
				local ray = gizmo.GetMouseRay()
				local hit = ray and gizmo.IntersectRayPlane(ray, drag.center, drag.normal)

				if not hit then return end

				delta = hit - drag.start_hit
				local step = get_move_step()

				if step then
					delta = drag.a * round_to(delta:GetDot(drag.a), step) + drag.b * round_to(delta:GetDot(drag.b), step)
				end
			end

			if drag.target then
				drag.target.Move(delta)
			elseif drag.moves_pivot then
				gizmo.SetPivotWorldPosition(drag.entity, drag.center + delta)
			else
				gizmo.SetEntityWorldPosition(drag.entity, drag.start_world_position + delta)
			end

			return
		end

		if drag.kind == "scale" then
			local factor = math.max(1 + get_axis_offset(drag, mouse_pos) / drag.world_length, MIN_SCALE_FACTOR)

			if shift then
				apply_scale(drag, drag.center, factor, factor, factor)
			else
				apply_scale(drag, drag.center, axis_factors(drag.local_axis, factor))
			end

			return
		end

		if drag.kind == "box" then
			local offset = get_axis_offset(drag, mouse_pos) / drag.world_length
			-- alt scales about the middle of the box, so both sides move
			local from_center = input.IsAltDown()
			local factor = math.max(1 + offset * (from_center and 2 or 1), MIN_SCALE_FACTOR)
			local pivot = from_center and drag.box_center or drag.anchor

			if drag.local_axis then
				apply_scale(drag, pivot, axis_factors(drag.local_axis, factor))
			else
				apply_scale(drag, pivot, factor, factor, factor)
			end

			return
		end

		local ring_vector = get_ring_vector(drag, mouse_pos)

		if not ring_vector then return end

		local start = drag.start_ring_vector
		local raw_angle = math.atan2(start.x * ring_vector.y - start.y * ring_vector.x, start:GetDot(ring_vector))
		-- the angle from the start wraps at half a turn, so the total is summed from its steps
		local step = raw_angle - drag.last_raw_angle

		if step > math.pi then
			step = step - math.pi * 2
		elseif step < -math.pi then
			step = step + math.pi * 2
		end

		drag.last_raw_angle = raw_angle
		drag.total_angle = drag.total_angle + step
		drag.angle = drag.total_angle
		local angle_step = get_angle_step()

		if angle_step then
			drag.angle = math.rad(round_to(math.deg(drag.total_angle), angle_step))
		end

		local rotation = QuatFromAxis(drag.angle, drag.direction)

		if drag.target then
			drag.target.Rotate(rotation, drag.center)
			return
		end

		gizmo.SetEntityWorldRotation(drag.entity, (rotation * drag.start_world_rotation):GetNormalized())
		local offset = drag.start_world_position - drag.center

		if offset:GetLength() > 1e-6 then
			gizmo.SetEntityWorldPosition(drag.entity, drag.center + rotation:VecMul(offset))
		end
	end

	local function end_drag()
		local drag = state.active_drag
		state.active_drag = nil

		if drag and drag.target then
			drag.target.EndDrag()
		elseif drag and not drag.moves_pivot and is_valid_entity(drag.entity) then
			local kind = drag.kind == "plane" and "move" or drag.kind == "box" and "scale" or drag.kind

			if drag.companions and drag.companions[1] then
				-- one step in the history for all of them
				editor_history.Begin(kind .. " " .. (#drag.companions + 1) .. " entities")

				for _, companion in ipairs(drag.companions) do
					if is_valid_entity(companion.entity) then
						editor_history.RecordTransform(kind, companion.entity, companion.history_before)
					end
				end

				-- last, as what the step is about
				editor_history.RecordTransform(kind, drag.entity, drag.history_before)
				editor_history.End()
			else
				editor_history.RecordTransform(kind, drag.entity, drag.history_before)
			end
		end
	end

	-- where each companion is relative to the dragged entity when a drag begins
	local function capture_companions(drag)
		drag.companions = {}

		if drag.target or drag.moves_pivot then return end

		local inverse = drag.entity.transform:GetWorldMatrix():GetInverse()

		for _, entity in ipairs(state.companions) do
			if
				is_valid_entity(entity) and
				entity ~= drag.entity and
				entity.transform and
				not entity.transform.Is2D
			then
				drag.companions[#drag.companions + 1] = {
					entity = entity,
					relative = entity.transform:GetWorldMatrix():GetMultiplied(inverse, Matrix44()),
					history_before = editor_history.CaptureTransform(entity),
				}
			end
		end
	end

	local function carry_companions(drag)
		if not (drag and drag.companions and drag.companions[1]) then return end

		if not is_valid_entity(drag.entity) then return end

		local world = drag.entity.transform:GetWorldMatrix()

		for _, companion in ipairs(drag.companions) do
			if is_valid_entity(companion.entity) then
				companion.entity.transform:FitWorldMatrix(companion.relative:GetMultiplied(world, Matrix44()))
			end
		end
	end

	gizmo.CaptureCompanions = capture_companions
	gizmo.CarryCompanions = carry_companions
	gizmo.EndDrag = end_drag

	function gizmo.FinishDrag()
		if not state.active_drag then return end

		end_drag()
		notify_state_changed()
	end
end

do -- drawing
	local add_line = theme.Line
	local add_text = theme.Text

	local function draw_shape(id, shape, color)
		theme.Mesh(id, shape.polygon, shape.matrix, color)
	end

	local function draw_handle(handle, color)
		for i, shape in ipairs(handle.shapes or {}) do
			draw_shape(listener_key .. handle.id .. i, shape, color)
		end

		for i, sphere in ipairs(handle.spheres or {}) do
			theme.Sphere(listener_key .. handle.id .. "sphere" .. i, sphere.position, sphere.radius, color)
		end
	end

	local function draw_box_lines(box, color, width)
		local front = box:GetFrontFaces()
		color = color or box_line_color
		width = width or 1

		for x = -1, 1, 2 do
			for y = -1, 1, 2 do
				-- an edge with both of its faces turned away is behind the box, so it is dashed
				add_line(
					box:GetPoint(-1, x, y),
					box:GetPoint(1, x, y),
					color,
					width,
					not (front.y[x] or front.z[y]) and BOX_DASH_PIXELS
				)
				add_line(
					box:GetPoint(x, -1, y),
					box:GetPoint(x, 1, y),
					color,
					width,
					not (front.x[x] or front.z[y]) and BOX_DASH_PIXELS
				)
				add_line(
					box:GetPoint(x, y, -1),
					box:GetPoint(x, y, 1),
					color,
					width,
					not (front.x[x] or front.y[y]) and BOX_DASH_PIXELS
				)
			end
		end
	end

	local function draw_size_label(box)
		local cam = render3d.GetCamera()
		local lowest
		local left, right = math.huge, -math.huge

		for x = -1, 1, 2 do
			for y = -1, 1, 2 do
				for z = -1, 1, 2 do
					local point = box:GetPoint(x, y, z)
					local screen = cam:WorldPositionToScreenUnjittered(point, nil, nil, true)

					if screen then
						left = math.min(left, screen.x)
						right = math.max(right, screen.x)

						if not lowest or screen.y > lowest.y then lowest = screen end
					end
				end
			end
		end

		if not lowest then return end

		theme.ScreenText(
			Vec2((left + right) * 0.5, lowest.y + 22),
			string.format("%.2f x %.2f x %.2f", box.half.x * 2, box.half.y * 2, box.half.z * 2)
		)
	end

	-- while rotating only the ring is shown: where the drag began, where it is now and the angle between
	local function draw_rotation(drag)
		local center = drag.center
		local radius = drag.radius
		local u, v = drag.u, drag.v
		local start_angle = math.atan2(drag.start_ring_vector.y, drag.start_ring_vector.x)

		local function ring_point(angle, distance)
			return center + (u * math.cos(angle) + v * math.sin(angle)) * (distance or radius)
		end

		draw_shape(
			listener_key .. "rotation_ring",
			mesh_shape(
				gizmo.GetRingPolygon(),
				basis_matrix(center, u * radius, v * radius, drag.direction * radius)
			),
			ring_color
		)
		-- the swept angle, at most one turn of it, as slices from the center
		local sweep = clamp(drag.angle, -math.pi * 2, math.pi * 2)
		local slices = math.ceil(math.abs(sweep) / math.rad(5))
		local fill = Color(drag.color.r, drag.color.g, drag.color.b, 0.25)
		local triangle = gizmo.GetTrianglePolygon()

		for i = 1, slices do
			local from = ring_point(start_angle + sweep * (i - 1) / slices) - center
			local to = ring_point(start_angle + sweep * i / slices) - center
			draw_shape(
				listener_key .. "rotation_slice" .. i,
				{polygon = triangle, matrix = basis_matrix(center, from, to, drag.direction)},
				fill
			)
		end

		local tick = math.rad(get_angle_step() or ROTATION_TICK_DEGREES)

		for i = 0, math.floor(math.pi * 2 / tick + 0.5) - 1 do
			local angle = start_angle + i * tick
			add_line(ring_point(angle, radius * 0.94), ring_point(angle), ring_color)
		end

		local stop = ring_point(start_angle + drag.angle)
		add_line(center, ring_point(start_angle), ring_color, 1)
		add_line(center, stop, drag.color, 2)
		debug_draw.DrawSphere{
			id = listener_key .. "rotation_dot",
			position = stop,
			radius = radius * 0.035,
			color = hover_color,
			draw_direct = true,
			ignore_z = true,
			translucent = false,
		}
		add_text(stop, string.format("%.1f°", math.deg(drag.angle)), 0, -26)
	end

	local function draw_gizmo()
		local entity = state.gizmo_entity

		if not is_gizmo_entity(entity) then
			state.gizmo_entity = nil
			state.hovered_handle = nil
			gizmo.EndDrag()
			notify_state_changed()
			return
		end

		local def = get_gizmo_definition(entity)

		if not def then return end

		local drag = state.active_drag
		local lit = drag and drag.handle_id or state.hovered_handle and state.hovered_handle.id
		local lit_box = false

		if def.box then draw_box_lines(def.box) end

		for _, handle in ipairs(build_handles(def)) do
			-- a drag hides every handle but its own; the box stays as the thing being changed
			if not drag or handle.id == lit or handle.kind == "box" then
				if not (drag and drag.kind == "rotate" and handle.kind ~= "box") then
					draw_handle(handle, handle.id == lit and hover_color or handle.color)
				end

				if handle.id == lit and handle.kind == "box" then lit_box = true end
			end
		end

		if drag and drag.kind == "rotate" then draw_rotation(drag) end

		if lit_box and def.box then draw_size_label(def.box) end

		-- the pivot shows as a dot while it is being placed, and for as long as it is off the entity's origin
		if def.target then

		-- a part has no pivot of its own
		elseif
			(
				not drag and
				input.IsControlDown()
			) or
			(
				drag and
				drag.moves_pivot
			)
			or
			gizmo.HasPivot(entity)
		then
			debug_draw.DrawSphere{
				id = listener_key .. "pivot",
				position = def.center,
				radius = def.scale * 0.03,
				color = Color(1, 1, 1, 1),
				draw_direct = true,
				ignore_z = true,
				translucent = false,
			}
		end
	end

	function gizmo.Draw3D()
		if state.gizmo_entity ~= nil and not state.hidden then draw_gizmo() end

		for _, companion in ipairs(state.companions) do
			if
				companion ~= state.gizmo_entity and
				is_valid_entity(companion) and
				is_gizmo_entity(companion)
			then
				local box = get_box(companion, get_local_directions(companion))

				if box then draw_box_lines(box) end
			end
		end

		local hover = state.hover_entity

		-- the selected entity already shows its box with the gizmo
		if hover and hover ~= state.gizmo_entity and is_gizmo_entity(hover) then
			local box = get_box(hover, get_local_directions(hover))

			if box then draw_box_lines(box, hover_box_color, 2) end
		end
	end
end

local function handle_gizmo_mouse_input(button, press)
	if button ~= "button_1" then return end

	if press then
		if state.hidden or is_ui_hovering() then return end

		local handle = state.hovered_handle or find_hovered_handle(state.gizmo_entity)

		if not handle then return end

		if
			not handle.def.target and
			input.IsControlDown() and
			(
				handle.kind == "move" or
				handle.kind == "plane"
			)
		then
			local now = system.GetElapsedTime()

			-- a second ctrl click puts the pivot back on the entity
			if now - state.last_pivot_press < PIVOT_RESET_SECONDS then
				state.last_pivot_press = -math.huge
				gizmo.ResetPivot(state.gizmo_entity)
				state.hovered_handle = nil
				return true
			end

			state.last_pivot_press = now
		end

		local drag = gizmo.BeginDrag(handle)

		if not drag then return end

		if not drag.target then
			drag.history_before = editor_history.CaptureTransform(drag.entity)
		end

		gizmo.CaptureCompanions(drag)
		state.active_drag = drag
		state.hovered_handle = nil
		notify_state_changed()
		return true
	end

	if state.active_drag then
		gizmo.FinishDrag()
		return true
	end
end

local function update_hovered_handle()
	if state.active_drag then
		gizmo.UpdateDrag()
		gizmo.CarryCompanions(state.active_drag)
		return
	end

	if state.hidden or is_ui_hovering() then
		state.hovered_handle = nil
		return
	end

	state.hovered_handle = find_hovered_handle(state.gizmo_entity)
end

function gizmo.EnableGizmo(entity)
	local next_entity = is_gizmo_entity(entity) and entity or nil

	if state.gizmo_entity == next_entity then return next_entity end

	drag_tool.SetEntity(next_entity)
	brush_editor.SetEntity(next_entity)
	terrain_editor.SetEntity(next_entity)

	if next_entity and next_entity.displacement then
		next_entity.displacement:Activate()
	elseif next_entity and next_entity.static_mesh then
		next_entity.static_mesh:Activate()
	elseif next_entity and next_entity.decal then
		next_entity.decal:Activate()
	end

	state.gizmo_entity = next_entity
	state.hovered_handle = nil
	gizmo.EndDrag()
	notify_state_changed()
	return next_entity
end

-- every handle of the current gizmo as it would be drawn now: id, kind and world position, for tools and tests
function gizmo.GetHandles()
	local def = get_gizmo_definition(state.gizmo_entity)
	return def and build_handles(def) or {}
end

-- the entities selected along with the gizmo's own
function gizmo.SetCompanions(entities)
	state.companions = entities or {}
end

-- an entity whose bounds are outlined, as the thing a click would select
function gizmo.SetHoverEntity(entity)
	state.hover_entity = is_valid_entity(entity) and entity or nil
end

function gizmo.GetHoverEntity()
	return state.hover_entity
end

-- whether a world point is inside the entity's bounding box. False for an entity with no bounds
function gizmo.IsPointInBounds(entity, point)
	if not is_gizmo_entity(entity) then return false end

	local box = get_box(entity, get_local_directions(entity))

	if not box then return false end

	local offset = point - box.center

	for _, id in ipairs(AXIS_IDS) do
		if math.abs(offset:GetDot(box.directions[id])) > box.half[id] then
			return false
		end
	end

	return true
end

-- whether the entity is something the gizmo can sit on, and so something worth selecting in the viewport
function gizmo.CanEdit(entity)
	return is_valid_entity(entity) and is_gizmo_entity(entity) or false
end

function gizmo.SetHidden(hidden)
	state.hidden = hidden
	state.hovered_handle = nil
end

function gizmo.DisableGizmo()
	return gizmo.EnableGizmo(nil)
end

-- the size of the grid moves ("position", meters) or turns ("angle", degrees) keep to, 0 for none
function gizmo.GetGrid(kind)
	return (kind == "angle" and angle_grid or grids):Get()
end

function gizmo.SetGrid(kind, size)
	(kind == "angle" and angle_grid or grids):Set(size)
end

function gizmo.GetFeatureNames()
	return FEATURES
end

function gizmo.GetFeatures()
	local features = {}

	for _, name in ipairs(FEATURES) do
		features[name] = state.features[name]
	end

	return features
end

function gizmo.GetFeature(name)
	return state.features[name] == true
end

function gizmo.SetFeature(name, enabled)
	if state.features[name] == nil then return false end

	enabled = enabled == true

	if state.features[name] == enabled then return enabled end

	state.features[name] = enabled
	state.hovered_handle = nil
	gizmo.EndDrag()
	notify_state_changed()
	return enabled
end

-- a mode is a preset of features: move, rotate, scale or combined (all of them)
function gizmo.SetMode(mode)
	local preset = MODE_PRESETS[mode]

	if not preset or gizmo.GetMode() == mode then return gizmo.GetMode() end

	for _, name in ipairs(FEATURES) do
		state.features[name] = preset[name] == true
	end

	state.hovered_handle = nil
	gizmo.EndDrag()
	notify_state_changed()
	return mode
end

-- the preset the enabled features add up to, or "custom"
function gizmo.GetMode()
	for mode, preset in pairs(MODE_PRESETS) do
		local matches = true

		for _, name in ipairs(FEATURES) do
			if state.features[name] ~= (preset[name] == true) then
				matches = false

				break
			end
		end

		if matches then return mode end
	end

	return "custom"
end

function gizmo.SetSpace(space)
	if space ~= "local" and space ~= "world" then return state.space end

	if state.space == space then return state.space end

	state.space = space
	state.hovered_handle = nil
	gizmo.EndDrag()
	notify_state_changed()
	return state.space
end

function gizmo.GetSpace()
	return state.space
end

function gizmo.GetStatus()
	return {
		mode = gizmo.GetMode(),
		features = gizmo.GetFeatures(),
		space = state.space,
		hovered_handle = state.hovered_handle,
		active_drag = state.active_drag,
		-- one that was removed since it was drawn last is not there to ask about
		gizmo_entity = is_gizmo_entity(state.gizmo_entity) and state.gizmo_entity or nil,
		hidden = state.hidden == true,
	}
end

function gizmo.SetStateChangedCallback(owner, callback)
	state.callback_owner = owner
	state.state_changed = callback
end

function gizmo.Clear(owner)
	if owner and state.callback_owner ~= owner then return end

	state.gizmo_entity = nil
	state.hovered_handle = nil
	gizmo.EndDrag()
	drag_tool.SetEntity(nil)
	brush_editor.SetEntity(nil)
	terrain_editor.SetEntity(nil)

	if not owner or state.callback_owner == owner then
		state.callback_owner = nil
		state.state_changed = nil
	end

	notify_state_changed()
end

event.AddListener("Draw3DForwardOverlay", listener_key, gizmo.Draw3D)
event.AddListener("Update", listener_key .. "_update", update_hovered_handle)

event.AddListener(
	"WindowMouseInput",
	listener_key .. "_window_mouse",
	function(window, button, press)
		return handle_gizmo_mouse_input(button, press)
	end,
	{priority = 101}
)

return gizmo
