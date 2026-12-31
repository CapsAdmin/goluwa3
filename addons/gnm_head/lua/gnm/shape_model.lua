local ffi = require("ffi")
-- points that weights move, and vertices that are drawn at them. What there is of a person is in body_model.lua
local META = {}

-- two for each quad, as numbers of points and of vertices, clockwise seen from outside
function META:MakeTriangles(quads)
	self.index_count = quads * 6
	self.indices = ffi.new("uint16_t[?]", self.index_count)
	self.triangles = ffi.new("uint16_t[?]", self.index_count)
	local n = 0

	for quad = 0, quads * 4 - 1, 4 do
		for _, corner in ipairs{0, 2, 1, 0, 3, 2} do
			self.indices[n] = self.quads[quad + corner]
			self.triangles[n] = self.corners[self.indices[n]]
			n = n + 1
		end
	end
end

-- what is at the end of a file, see models/gnm/source/gnm_face.py of goluwa-assets: the teeth and the tongue, whose points come after the radii of
-- the eyes, and how the muscles move the points
function META:TakeFace(file, header)
	local count = header.mouth_quads
	local quads = file:Take("uint16_t", count * 4)
	self.mouth = {
		quads = quads,
		count = count,
		kinds = file:Take("uint8_t", count),
		index_count = count * 6,
		triangles = ffi.new("uint16_t[?]", count * 6),
		first = self.radii + 1,
		last = self.radii,
	}

	for i = 0, count * 4 - 1 do
		self.mouth.last = math.max(self.mouth.last, quads[i])
	end

	for quad = 0, count - 1 do
		for i, corner in ipairs{0, 2, 1, 0, 3, 2} do
			self.mouth.triangles[quad * 6 + i - 1] = quads[quad * 4 + corner]
		end
	end

	-- by name: count, points and moves, 3 for each
	self.expressions = {}

	for _, info in ipairs(header.expressions) do
		local points = file:Take("uint16_t", info.points)
		local packed, moves = file:Take("int16_t", info.points * 3), ffi.new("float[?]", info.points * 3)

		for i = 0, info.points * 3 - 1 do
			moves[i] = packed[i] * info.scale
		end

		self.expressions[info.name] = {count = info.points, points = points, moves = moves}
	end
end

local function add_normals(points, out, triangles, count)
	for i = 0, count - 1, 3 do
		local a, b, c = triangles[i] * 3, triangles[i + 1] * 3, triangles[i + 2] * 3
		local ax, ay, az = points[a], points[a + 1], points[a + 2]
		local ux, uy, uz = points[c] - ax, points[c + 1] - ay, points[c + 2] - az
		local vx, vy, vz = points[b] - ax, points[b + 1] - ay, points[b + 2] - az
		local x, y, z = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
		out[a], out[a + 1], out[a + 2] = out[a] + x, out[a + 1] + y, out[a + 2] + z
		out[b], out[b + 1], out[b + 2] = out[b] + x, out[b + 1] + y, out[b + 2] + z
		out[c], out[c + 1], out[c + 2] = out[c] + x, out[c + 1] + y, out[c + 2] + z
	end
end

-- a smooth normal for each point
function META:GetNormals(points, out)
	ffi.fill(out, self.point_count * 3 * ffi.sizeof("float"))
	add_normals(points, out, self.triangles, self.index_count)
	add_normals(points, out, self.mouth.triangles, self.mouth.index_count)

	for i = 0, (self.mouth.last + 1) * 3 - 1, 3 do
		local x, y, z = out[i], out[i + 1], out[i + 2]
		local length = math.max(math.sqrt(x * x + y * y + z * z), 1e-20)
		out[i], out[i + 1], out[i + 2] = x / length, y / length, z / length
	end

	return out
end

-- what is drawn of a head with these points
function META:FillVertices(points, normals, vertices)
	local corners = self.corners

	for i = 0, self.vertex_count - 1 do
		local vertex, o = vertices[i], corners[i] * 3
		vertex.position[0], vertex.position[1], vertex.position[2] = points[o], points[o + 1], points[o + 2]
		vertex.normal[0], vertex.normal[1], vertex.normal[2] = normals[o], normals[o + 1], normals[o + 2]
	end
end

return META
