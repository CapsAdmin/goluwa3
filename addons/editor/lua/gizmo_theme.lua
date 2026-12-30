-- the look shared by the editor's gizmos (the entity gizmo, the brush editor, later the terrain tools): colors,
-- line widths, handle sizes, and the few ways they draw. A gizmo that draws through here matches the others
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local theme = {}
-- every size below that is not in pixels is a fraction of the gizmo scale: AXIS_PIXELS on screen, wherever it is
theme.AXIS_PIXELS = 140
theme.MIN_DEPTH = 0.05
theme.CONE_LENGTH = 0.2
theme.CONE_RADIUS = 0.055
theme.SHAFT_WIDTH = 0.014
theme.ARC_RADIUS = 0.62
theme.SPHERE_RADIUS = 0.035
theme.PLANE_OFFSET = 0.2
theme.PLANE_RADIUS = 0.05
theme.VIEW_RING_RADIUS = 1.05
theme.RING_HALF_WIDTH = 0.008
-- a cube that stretches something (a face of a box), and the smaller cube that sits on a corner or a point
theme.HANDLE_SIZE = 0.08
theme.POINT_SIZE = theme.HANDLE_SIZE / 1.5
-- lines, in pixels: outlines are thin, what is hovered or selected is bold, what is behind is dashed
theme.LINE_WIDTH = 1
theme.BOLD_LINE_WIDTH = 2
theme.DASH_PIXELS = 5
-- how near the mouse has to be to a point or a line to pick it, in pixels
theme.POINT_PICK_PIXELS = 10
theme.LINE_PICK_PIXELS = 6
theme.MOVE_SNAP = 0.25
theme.ROTATION_SNAP_DEGREES = 5
theme.ROTATION_TICK_DEGREES = 15
theme.colors = {
	x = Color(0.95, 0.32, 0.28, 1),
	y = Color(0.30, 0.82, 0.34, 1),
	z = Color(0.28, 0.56, 0.96, 1),
	view = Color(0.6, 0.6, 0.6, 0.8),
	-- the handle under the mouse, or the one being dragged
	hover = Color(1, 0.78, 0.12, 1),
	plane = Color(0.85, 0.85, 0.85, 0.75),
	-- cubes on boxes and points
	handle = Color(0.55, 0.55, 0.55, 0.9),
	-- the outline of what is selected
	outline = Color(0.8, 0.8, 0.8, 0.45),
	-- what a click would select
	pick = Color(0.25, 0.6, 1, 1),
	pick_fill = Color(0.25, 0.6, 1, 0.18),
	-- a selected part of the selection: a face, an edge, a point
	part = Color(1, 0.55, 0.15, 1),
	part_fill = Color(1, 0.55, 0.15, 0.3),
	ring = Color(0.8, 0.8, 0.8, 0.6),
}
-- lines and labels found while drawing the 3d part, drawn in the 2d pass of the same frame
local lines = {}
local texts = {}
local MAX_PENDING = 20000

-- how long AXIS_PIXELS is in the world at this position, nil when it is behind the camera
function theme.GetScale(position)
	local cam = render3d.GetCamera()
	local viewport_height = cam.Viewport.h

	if cam.OrthoMode then
		return theme.AXIS_PIXELS * 2 * cam.OrthoHalfHeight / viewport_height
	end

	local depth = (position - cam:GetPosition()):GetDot(cam:GetRotation():GetForward())

	if depth < theme.MIN_DEPTH then return nil end

	return theme.AXIS_PIXELS * 2 * math.tan(cam:GetFOV() / 2) * depth / viewport_height
end

-- x, y and z become the matrix's axes, so a unit mesh can be stretched and sheared along any three directions
function theme.BasisMatrix(origin, x, y, z)
	local m = Matrix44():Identity()
	m.m00, m.m01, m.m02 = x.x, x.y, x.z
	m.m10, m.m11, m.m12 = y.x, y.y, y.z
	m.m20, m.m21, m.m22 = z.x, z.y, z.z
	m.m30, m.m31, m.m32 = origin.x, origin.y, origin.z
	return m
end

-- a line between two world points, on top of the scene. dash is the length of its dashes in pixels
function theme.Line(from, to, color, width, dash)
	if #lines > MAX_PENDING then lines = {} end

	lines[#lines + 1] = {
		from = from,
		to = to,
		color = color,
		width = width or theme.LINE_WIDTH,
		dash = dash,
	}
end

-- a label centered on a world position, moved by x and y pixels
function theme.Text(position, text, x, y)
	if #texts > MAX_PENDING then texts = {} end

	texts[#texts + 1] = {position = position, text = text, x = x or 0, y = y or 0}
end

-- a label centered on a screen position
function theme.ScreenText(screen, text)
	if #texts > MAX_PENDING then texts = {} end

	texts[#texts + 1] = {screen = screen, text = text}
end

-- the three below draw at once, so they belong in a 3d overlay pass
function theme.Mesh(id, polygon, matrix, color)
	debug_draw.DrawMesh{
		id = id,
		polygon3d = polygon,
		matrix = matrix,
		color = color,
		draw_direct = true,
		ignore_z = true,
		translucent = color.a < 1,
		double_sided = true,
	}
end

function theme.Sphere(id, position, radius, color)
	debug_draw.DrawSphere{
		id = id,
		position = position,
		radius = radius,
		color = color,
		draw_direct = true,
		ignore_z = true,
		translucent = color.a < 1,
	}
end

local world_directions = {x = Vec3(1, 0, 0), y = Vec3(0, 1, 0), z = Vec3(0, 0, 1)}

-- the matrix of a handle cube: size is a fraction of the gizmo scale at the position, directions are the cube's
-- axes (the world's when left out). Nil when the position is behind the camera
function theme.GetCubeMatrix(position, size, directions)
	local scale = theme.GetScale(position)

	if not scale then return nil end

	directions = directions or world_directions
	scale = scale * size
	return theme.BasisMatrix(position, directions.x * scale, directions.y * scale, directions.z * scale)
end

function theme.Cube(id, position, size, color, directions)
	local matrix = theme.GetCubeMatrix(position, size, directions)

	if matrix then theme.Mesh(id, debug_draw.GetUnitBoxPolygon(), matrix, color) end
end

local function clip_stretch(t0, t1, p, q)
	if p == 0 then
		if q >= 0 then return t0, t1 end

		return
	end

	local t = q / p

	if p < 0 then t0 = math.max(t0, t) else t1 = math.min(t1, t) end

	if t0 <= t1 then return t0, t1 end
end

-- the stretch of the segment from (x, y) along (dx, dy) that is on screen, as two fractions of it. Nil when
-- none of it is
local function clip_to_screen(x, y, dx, dy, margin)
	local width, height = render2d.GetSize()
	local t0, t1 = clip_stretch(0, 1, -dx, x + margin)

	if t0 then t0, t1 = clip_stretch(t0, t1, dx, width + margin - x) end

	if t0 then t0, t1 = clip_stretch(t0, t1, -dy, y + margin) end

	if t0 then t0, t1 = clip_stretch(t0, t1, dy, height + margin - y) end

	return t0, t1
end

local function draw_2d()
	local cam = render3d.GetCamera()
	render2d.SetTexture(nil)

	for _, line in ipairs(lines) do
		local from, to = cam:WorldLineToScreenUnjittered(line.from, line.to)

		if from then
			local dx, dy = to.x - from.x, to.y - from.y
			render2d.SetColor(line.color.r, line.color.g, line.color.b, line.color.a)
			local length = math.sqrt(dx * dx + dy * dy)
			local angle = math.atan2(dy, dx)
			-- the part of the line on screen. With the camera inside a large box an edge is millions of pixels
			-- long, and drawing its dashes one by one stops the frame
			local t0, t1 = clip_to_screen(from.x, from.y, dx, dy, line.width)

			if not t0 or length <= 0 then

			elseif line.dash then
				-- equal dashes and gaps, starting and ending on a dash
				local count = math.max(math.floor(length / (line.dash * 2)), 1)
				local step = length / (count * 2 + 1)
				local first = math.max(math.floor(t0 * length / (step * 2)), 0)
				local last = math.min(math.ceil(t1 * length / (step * 2)), count)

				for i = first, last do
					local t = i * 2 * step / length
					render2d.DrawRectf(from.x + dx * t, from.y + dy * t, step, line.width, angle, 0, line.width / 2)
				end
			else
				render2d.DrawRectf(
					from.x + dx * t0,
					from.y + dy * t0,
					length * (t1 - t0),
					line.width,
					angle,
					0,
					line.width / 2
				)
			end
		end
	end

	for _, text in ipairs(texts) do
		local screen = text.screen or cam:WorldPositionToScreenUnjittered(text.position, nil, nil, true)

		if screen then
			-- the block is placed by its top left corner and its width is only known after drawing
			local width = #text.text * 6.5
			debug_draw.DrawTextBlock(
				{text.text},
				screen.x + (text.x or 0) - width * 0.5,
				screen.y + (text.y or 0) - 7,
				{padding = 5, background_alpha = 0.6}
			)
		end
	end

	lines = {}
	texts = {}
end

event.AddListener("DrawDebug2D", "gizmo_theme", draw_2d)
return theme
