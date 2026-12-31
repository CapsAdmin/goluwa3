local ffi = require("ffi")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local model_file = import("goluwa/render3d/model/file.lua")
local face_math = import("goluwa/render3d/animation/face.lua")
local colors = import("lua/hair/colors.lua")
local eyelashes = import("lua/gnm/hair/eyelashes.lua")
local eyebrows = import("lua/gnm/hair/eyebrows.lua")
local face = import("lua/gnm/face.lua")
-- the brows and the lashes of a face (face.lua). They grow on the average head, and each vertex of them is held by the two or three
-- points of the skin that it is above, so they go along to all other faces
local head_hair = {}
local STYLES = {
	male = {eyelashes = "short", eyebrows = "man"},
	female = {eyelashes = "woman", eyebrows = "woman"},
}
-- a place on the skin that holds something
local Place = ffi.typeof([[struct {
	uint16_t points[3];
	uint16_t eye;
	float shares[3];
}]])
-- where that is on a face, and which way things go there: away from the skin, along it, and across both
local Frame = ffi.typeof([[struct {
	float x, y, z;
	float nx, ny, nz;
	float tx, ty, tz;
	float bx, by, bz;
}]])
-- what a vertex is off the place that holds it, along the ways of its frame
local Held = ffi.typeof([[struct {
	uint32_t place;
	float offset[3];
	float normal[3];
}]])
local PlaceArray, FrameArray, HeldArray = ffi.typeof("$[?]", Place), ffi.typeof("$[?]", Frame), ffi.typeof("$[?]", Held)
local META = {}
META.__index = META
local sqrt = math.sqrt
local add, dot, cross, normalize = face_math.Add, face_math.Dot, face_math.Cross, face_math.Normalize
local averages = table.weak("k")

local function get_point(points, i)
	return {points[i * 3], points[i * 3 + 1], points[i * 3 + 2]}
end

-- the average head as eyebrows.lua and eyelashes.lua need it: its mesh, and the eyes with their openings as animation/face.lua has them
local function get_average(model)
	if averages[model] then return averages[model] end

	local average = face.New(model)
	local vertices = vertex_math.VertexType(model.vertex_count)
	model:FillVertices(average.points, average.normals, vertices)
	local first = {}

	for i = model.vertex_count - 1, 0, -1 do
		first[model.corners[i]] = i
	end

	local found = {
		eyes = {},
		geometry = {
			vertices = vertices,
			vertex_count = model.vertex_count,
			indices = model.indices,
			index_count = model.index_count,
		},
	}

	for index, point in ipairs{model.left_eye, model.right_eye} do
		local lids, position, ring = model.lids[index], get_point(average.points, point), {}
		local middle = {0, 0, 0}

		local function get_place(i)
			return {position = get_point(average.points, i), vertices = {first[i]}}
		end

		for i, inner in ipairs(lids.inner) do
			ring[i] = get_place(inner)
			ring[i].lip = get_place(lids.edge[i])
			middle = add(middle, ring[i].position, 1 / #lids.inner)
		end

		local up = {0, 1, 0}
		local out = normalize(add(middle, position, -1))
		local side = normalize(cross(up, out))

		-- to the outer corner
		if side[1] * position[1] < 0 then side = {-side[1], -side[2], -side[3]} end

		found.eyes[index] = {
			index = index,
			position = position,
			radius = average.points[model.radii * 3 + index - 1],
			ring = ring,
			up = up,
			out = out,
			side = side,
		}
	end

	averages[model] = {face = average, found = found}
	return averages[model]
end

-- how wide the opening of an eye is
local function get_width(self, points, index)
	local corners = self.corners[index]
	local d = add(get_point(points, corners[1]), get_point(points, corners[2]), -1)
	return sqrt(dot(d, d))
end

local function get_corners(model, average)
	local out = {}

	for index, lids in ipairs(model.lids) do
		local low, high = lids.edge[1], lids.edge[1]

		for _, point in ipairs(lids.edge) do
			if average.points[point * 3] < average.points[low * 3] then low = point end

			if average.points[point * 3] > average.points[high * 3] then high = point end
		end

		out[index] = {low, high}
	end

	return out
end

local function get_frames(places, count, points, normals, eyes, frames)
	for i = 0, count - 1 do
		local place, frame = places[i], frames[i]
		local a, b, c = place.points[0] * 3, place.points[1] * 3, place.points[2] * 3
		local u, v, w = place.shares[0], place.shares[1], place.shares[2]
		local x = points[a] * u + points[b] * v + points[c] * w
		local y = points[a + 1] * u + points[b + 1] * v + points[c + 1] * w
		local z = points[a + 2] * u + points[b + 2] * v + points[c + 2] * w
		local nx, ny, nz

		if place.eye > 0 then
			-- what is on the edge of a lid goes away from the eyeball
			local o = eyes + (place.eye - 1) * 3
			nx, ny, nz = x - points[o], y - points[o + 1], z - points[o + 2]
		else
			nx = normals[a] * u + normals[b] * v + normals[c] * w
			ny = normals[a + 1] * u + normals[b + 1] * v + normals[c + 1] * w
			nz = normals[a + 2] * u + normals[b + 2] * v + normals[c + 2] * w
		end

		local length = 1 / sqrt(nx * nx + ny * ny + nz * nz)
		nx, ny, nz = nx * length, ny * length, nz * length
		local tx, ty, tz = points[b] - points[a], points[b + 1] - points[a + 1], points[b + 2] - points[a + 2]
		local along = tx * nx + ty * ny + tz * nz
		tx, ty, tz = tx - nx * along, ty - ny * along, tz - nz * along
		length = 1 / sqrt(tx * tx + ty * ty + tz * tz)
		tx, ty, tz = tx * length, ty * length, tz * length
		frame.x, frame.y, frame.z = x, y, z
		frame.nx, frame.ny, frame.nz = nx, ny, nz
		frame.tx, frame.ty, frame.tz = tx, ty, tz
		frame.bx, frame.by, frame.bz = ny * tz - nz * ty, nz * tx - nx * tz, nx * ty - ny * tx
	end
end

local function place_vertices(held, count, places, frames, left, right, vertices)
	for i = 0, count - 1 do
		local by, vertex = held[i], vertices[i]
		local f, eye = frames[by.place], places[by.place].eye
		-- lashes are as long as the eye is wide
		local size = eye == 0 and 1 or eye == 1 and left or right
		local n, t, b = by.offset[0] * size, by.offset[1] * size, by.offset[2] * size
		vertex.position[0] = f.x + f.nx * n + f.tx * t + f.bx * b
		vertex.position[1] = f.y + f.ny * n + f.ty * t + f.by * b
		vertex.position[2] = f.z + f.nz * n + f.tz * t + f.bz * b
		n, t, b = by.normal[0], by.normal[1], by.normal[2]
		vertex.normal[0] = f.nx * n + f.tx * t + f.bx * b
		vertex.normal[1] = f.ny * n + f.ty * t + f.by * b
		vertex.normal[2] = f.nz * n + f.tz * t + f.bz * b
	end
end

-- made is from the BuildOn of one of them
local function new_part(self, made, is_on_lids)
	local model, average = self.face.model, self.average
	local geometry = assert(model_file.GetGeometry(made.mesh:Build{static = true}))
	local count, eyes = geometry.vertex_count, model.left_eye * 3
	local vertices = vertex_math.VertexType(count)
	ffi.copy(vertices, geometry.vertices, ffi.sizeof(vertices))
	-- all of a lash is held by the same place
	local place_of, list = {}, {}

	for i, by in ipairs(made.held) do
		if not place_of[by] then
			list[#list + 1] = {by, vertices[i - 1].position[0] > 0 and 1 or 2}
			place_of[by] = #list - 1
		end
	end

	local places, frames = PlaceArray(#list), FrameArray(#list)

	for i, info in ipairs(list) do
		local by, place = info[1], places[i - 1]
		place.eye = is_on_lids and info[2] or 0

		for k = 0, 2 do
			local entry = by[k + 1]
			place.points[k] = model.corners[(entry or by[1])[1]]
			place.shares[k] = entry and entry[2] or 0
		end
	end

	get_frames(places, #list, average.points, average.normals, eyes, frames)
	local held = HeldArray(count)

	for i = 0, count - 1 do
		local to, vertex = held[i], vertices[i]
		to.place = place_of[made.held[i + 1]]
		local f, p, n = frames[to.place], vertex.position, vertex.normal
		local x, y, z = p[0] - f.x, p[1] - f.y, p[2] - f.z
		to.offset[0] = x * f.nx + y * f.ny + z * f.nz
		to.offset[1] = x * f.tx + y * f.ty + z * f.tz
		to.offset[2] = x * f.bx + y * f.by + z * f.bz
		x, y, z = n[0], n[1], n[2]
		to.normal[0] = x * f.nx + y * f.ny + z * f.nz
		to.normal[1] = x * f.tx + y * f.ty + z * f.tz
		to.normal[2] = x * f.bx + y * f.by + z * f.bz
	end

	local part = {}

	-- on a face as it is now
	function part.Fill(vertices)
		local points = self.face.points
		get_frames(places, #list, points, self.face.normals, eyes, frames)
		place_vertices(
			held,
			count,
			places,
			frames,
			get_width(self, points, 1) / get_width(self, average.points, 1),
			get_width(self, points, 2) / get_width(self, average.points, 2),
			vertices
		)
	end

	part.Fill(vertices)
	part.mesh = self.new_mesh(vertices, count, geometry.indices, geometry.index_count, made.name)
	part.mesh.polygon.Strands = made.strands
	return part
end

-- build is that of looks.lua, without the brows or the lashes where `eyebrows` or `eyelashes` is "none". Returns {parts}, a part has a mesh, the name of it and that of its material.
-- new_mesh(vertices, count, indices, index_count, name) makes the meshes: {vertices, count, polygon, Update = function(self, fill)}, the last for META:Update
function head_hair.New(face, build, new_mesh)
	local average = get_average(face.model)
	local self = setmetatable(
		{
			face = face,
			average = average.face,
			parts = {},
			new_mesh = new_mesh,
		},
		META
	)
	self.corners = get_corners(face.model, average.face)
	local style = STYLES[build.body]

	local function add_part(made, material, is_on_lids)
		local part = new_part(self, made, is_on_lids)
		part.name = made.name
		-- for GetMaterial of a library that has the materials of the hair
		part.material = colors.GetMaterial(material, build)
		self.parts[#self.parts + 1] = part
	end

	if build.eyebrows ~= "none" then
		local config, form = eyebrows.Styles[style.eyebrows], eyebrows.GetForm(build)

		if config.paint then
			add_part(eyebrows.BuildPaintOn(average.found, style.eyebrows, form), config.paint)
		end

		add_part(eyebrows.BuildOn(average.found, style.eyebrows, form), config.material)
	end

	if build.eyelashes ~= "none" then
		add_part(
			eyelashes.BuildOn(average.found, style.eyelashes, eyelashes.GetForm(build)),
			eyelashes.Styles[style.eyelashes].material,
			true
		)
	end

	return self
end

-- when the face is another one
function META:Update()
	for _, part in ipairs(self.parts) do
		part.mesh:Update(part.Fill)
	end
end

return head_hair
