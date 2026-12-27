local ffi = require("ffi")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local vegetation_pivots = import("goluwa/render3d/scatter/vegetation_pivots.lua")
local VertexType = vertex_math.VertexType
local Index32Array = ffi.typeof("uint32_t[?]")
local Index16Array = ffi.typeof("uint16_t[?]")
local sqrt, cos, sin, pi = math.sqrt, math.cos, math.sin, math.pi
local MeshBuilder = {}
MeshBuilder.__index = MeshBuilder

function MeshBuilder.New()
	return setmetatable(
		{
			vertices = VertexType(1024),
			vertex_capacity = 1024,
			vertex_count = 0,
			indices = Index32Array(3072),
			index_capacity = 3072,
			index_count = 0,
			chain_vertices = 0,
			r = 0,
			g = 0,
			b = 1,
			blend = 0,
		},
		MeshBuilder
	)
end

function MeshBuilder:SetColor(flutter, phase, stiffness)
	self.r, self.g, self.b = flutter, phase, stiffness
end

function MeshBuilder:SetTextureBlend(blend)
	self.blend = blend
end

function MeshBuilder:SetChain(px, py, pz, mx, my, mz, tx, ty, tz)
	self.chain = {px, py, pz, mx, my, mz, tx, ty, tz}
end

function MeshBuilder:GetChain()
	return self.chain
end

function MeshBuilder:RestoreChain(chain)
	self.chain = chain
end

function MeshBuilder:ClearChain()
	self.chain = nil
end

function MeshBuilder:Vertex(px, py, pz, nx, ny, nz, u, v)
	local count = self.vertex_count

	if count == self.vertex_capacity then
		local capacity = count * 2
		local vertices = VertexType(capacity)
		ffi.copy(vertices, self.vertices, ffi.sizeof(VertexType, count))
		self.vertices = vertices
		self.vertex_capacity = capacity
	end

	local length = sqrt(nx * nx + ny * ny + nz * nz)

	if length > 0 then nx, ny, nz = nx / length, ny / length, nz / length end

	local vertex = self.vertices[count]
	local position, normal, uv, color = vertex.position, vertex.normal, vertex.uv, vertex.vertex_color
	local chain = self.chain
	local pivot, mid, tip = vertex.pivot, vertex.chain_mid, vertex.chain_tip

	if chain then
		self.chain_vertices = self.chain_vertices + 1
		pivot[0], pivot[1], pivot[2], pivot[3] = chain[1], chain[2], chain[3], 1
		mid[0], mid[1], mid[2] = chain[4], chain[5], chain[6]
		tip[0], tip[1], tip[2] = chain[7], chain[8], chain[9]
	else
		pivot[0], pivot[1], pivot[2], pivot[3] = 0, 0, 0, 0
		mid[0], mid[1], mid[2] = 0, 0, 0
		tip[0], tip[1], tip[2] = 0, 0, 0
	end

	position[0], position[1], position[2] = px, py, pz
	normal[0], normal[1], normal[2] = nx, ny, nz
	uv[0], uv[1] = u, v
	color[0], color[1], color[2], color[3] = self.r, self.g, self.b, 1
	vertex.texture_blend = self.blend
	self.vertex_count = count + 1
	return count
end

function MeshBuilder:Triangle(a, b, c)
	local count = self.index_count

	if count + 3 > self.index_capacity then
		local capacity = self.index_capacity * 2
		local indices = Index32Array(capacity)
		ffi.copy(indices, self.indices, ffi.sizeof(Index32Array, count))
		self.indices = indices
		self.index_capacity = capacity
	end

	local indices = self.indices
	indices[count], indices[count + 1], indices[count + 2] = a, c, b
	self.index_count = count + 3
end

function MeshBuilder:Quad(a, b, c, d)
	self:Triangle(a, b, c)
	self:Triangle(a, c, d)
end

-- adds the vertices and triangles of another one
function MeshBuilder:Append(other)
	local first = self.vertex_count
	local vertex_count, index_count = first + other.vertex_count, self.index_count + other.index_count

	if vertex_count > self.vertex_capacity then
		local vertices = VertexType(vertex_count)
		ffi.copy(vertices, self.vertices, ffi.sizeof(VertexType, first))
		self.vertices, self.vertex_capacity = vertices, vertex_count
	end

	if index_count > self.index_capacity then
		local indices = Index32Array(index_count)
		ffi.copy(indices, self.indices, ffi.sizeof(Index32Array, self.index_count))
		self.indices, self.index_capacity = indices, index_count
	end

	ffi.copy(self.vertices + first, other.vertices, ffi.sizeof(VertexType, other.vertex_count))

	for i = 0, other.index_count - 1 do
		self.indices[self.index_count + i] = other.indices[i] + first
	end

	self.vertex_count, self.index_count = vertex_count, index_count
	self.chain_vertices = self.chain_vertices + other.chain_vertices
	return first
end

function MeshBuilder:GetVertexCount()
	return self.vertex_count
end

function MeshBuilder:GetIndexCount()
	return self.index_count
end

function MeshBuilder:IsEmpty()
	return self.index_count == 0
end

function MeshBuilder:GetPosition(index)
	local p = self.vertices[index].position
	return p[0], p[1], p[2]
end

function MeshBuilder:SetPosition(index, x, y, z)
	local p = self.vertices[index].position
	p[0], p[1], p[2] = x, y, z
end

function MeshBuilder:OffsetUV(first_vertex, du, dv)
	local vertices = self.vertices

	for i = first_vertex, self.vertex_count - 1 do
		local uv = vertices[i].uv
		uv[0], uv[1] = uv[0] + du, uv[1] + dv
	end
end

function MeshBuilder:SetVertexTextureBlend(index, blend)
	self.vertices[index].texture_blend = blend
end

function MeshBuilder:SetNormal(index, x, y, z)
	local length = sqrt(x * x + y * y + z * z)
	local n = self.vertices[index].normal
	n[0], n[1], n[2] = x / length, y / length, z / length
end

function MeshBuilder:GetNormal(index)
	local n = self.vertices[index].normal
	return n[0], n[1], n[2]
end

function MeshBuilder:BuildNormals(first_vertex, first_index)
	first_vertex = first_vertex or 0
	first_index = first_index or 0
	local vertices, indices = self.vertices, self.indices

	for i = first_vertex, self.vertex_count - 1 do
		local n = vertices[i].normal
		n[0], n[1], n[2] = 0, 0, 0
	end

	for i = first_index, self.index_count - 3, 3 do
		local a, b, c = indices[i], indices[i + 1], indices[i + 2]
		local pa, pb, pc = vertices[a].position, vertices[b].position, vertices[c].position
		local x1, y1, z1 = pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]
		local x2, y2, z2 = pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]
		local nx, ny, nz = z1 * y2 - y1 * z2, x1 * z2 - z1 * x2, y1 * x2 - x1 * y2

		for _, index in ipairs{a, b, c} do
			local n = vertices[index].normal
			n[0], n[1], n[2] = n[0] + nx, n[1] + ny, n[2] + nz
		end
	end

	for i = first_vertex, self.vertex_count - 1 do
		local n = vertices[i].normal
		local length = sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2])

		if length > 0 then
			n[0], n[1], n[2] = n[0] / length, n[1] / length, n[2] / length
		end
	end
end

function MeshBuilder:WeldNormals(first_vertex)
	local vertices = self.vertices
	local groups = {}

	for i = first_vertex or 0, self.vertex_count - 1 do
		local p = vertices[i].position
		local key = math.floor(p[0] * 10000 + 0.5) .. "," .. math.floor(p[1] * 10000 + 0.5) .. "," .. math.floor(p[2] * 10000 + 0.5)
		local group = groups[key]

		if group then group[#group + 1] = i else groups[key] = {i} end
	end

	for _, group in pairs(groups) do
		if group[2] then
			local x, y, z = 0, 0, 0

			for _, i in ipairs(group) do
				local n = vertices[i].normal
				x, y, z = x + n[0], y + n[1], z + n[2]
			end

			local length = sqrt(x * x + y * y + z * z)

			if length > 0 then
				for _, i in ipairs(group) do
					local n = vertices[i].normal
					n[0], n[1], n[2] = x / length, y / length, z / length
				end
			end
		end
	end
end

do
	local function normalize(x, y, z)
		local length = sqrt(x * x + y * y + z * z)

		if length == 0 then return 0, 1, 0 end

		return x / length, y / length, z / length
	end

	local function cross(ax, ay, az, bx, by, bz)
		return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
	end

	function MeshBuilder:Tube(points, options)
		local sides = options.sides
		local u_repeat = options.u_repeat or 1
		local v_length = options.v_length or 1
		local v = options.v_offset or 0
		local count = #points
		local p1, p2 = points[1], points[2]
		local tx, ty, tz = normalize(p2[1] - p1[1], p2[2] - p1[2], p2[3] - p1[3])
		local ax, ay, az = 0, 0, 1

		if math.abs(tz) > 0.9 then ax, ay, az = 1, 0, 0 end

		local rx, ry, rz = normalize(cross(tx, ty, tz, ax, ay, az))
		local ring_first = {}

		for i = 1, count do
			local point = points[i]
			local next_point = points[math.min(i + 1, count)]
			local prev_point = points[math.max(i - 1, 1)]
			local dx, dy, dz = normalize(
				next_point[1] - prev_point[1],
				next_point[2] - prev_point[2],
				next_point[3] - prev_point[3]
			)
			local dot = rx * dx + ry * dy + rz * dz
			rx, ry, rz = normalize(rx - dx * dot, ry - dy * dot, rz - dz * dot)
			local ux, uy, uz = cross(dx, dy, dz, rx, ry, rz)

			if i > 1 then
				local px, py, pz = prev_point[1] - point[1], prev_point[2] - point[2], prev_point[3] - point[3]
				v = v + sqrt(px * px + py * py + pz * pz) / v_length
			end

			self:SetColor(point[5] or 0, point[6] or 0, point[7] or 1)
			self:SetTextureBlend(point[8] or 0)
			ring_first[i] = self.vertex_count

			for side = 0, sides do
				local angle = side / sides * pi * 2
				local c, s = cos(angle), sin(angle)
				local nx, ny, nz = rx * c + ux * s, ry * c + uy * s, rz * c + uz * s
				local radius = point[4]
				self:Vertex(
					point[1] + nx * radius,
					point[2] + ny * radius,
					point[3] + nz * radius,
					nx,
					ny,
					nz,
					side / sides * u_repeat,
					v
				)
			end
		end

		for i = 1, count - 1 do
			local a, b = ring_first[i], ring_first[i + 1]

			for side = 0, sides - 1 do
				self:Quad(a + side, a + side + 1, b + side + 1, b + side)
			end
		end

		if options.cap then
			local last = points[count]
			local prev = points[count - 1]
			local dx, dy, dz = normalize(last[1] - prev[1], last[2] - prev[2], last[3] - prev[3])
			local tip = self:Vertex(
				last[1] + dx * last[4],
				last[2] + dy * last[4],
				last[3] + dz * last[4],
				dx,
				dy,
				dz,
				0.5 * u_repeat,
				v + last[4] / v_length
			)
			local a = ring_first[count]

			for side = 0, sides - 1 do
				self:Triangle(a + side, a + side + 1, tip)
			end
		end

		self:SetTextureBlend(0)
		return v
	end
end

function MeshBuilder:Card(cx, cy, cz, rx, ry, rz, ux, uy, uz, nx, ny, nz, uv)
	local a = self:Vertex(cx - rx - ux, cy - ry - uy, cz - rz - uz, nx, ny, nz, uv[1], uv[2])
	local b = self:Vertex(cx + rx - ux, cy + ry - uy, cz + rz - uz, nx, ny, nz, uv[3], uv[2])
	local c = self:Vertex(cx + rx + ux, cy + ry + uy, cz + rz + uz, nx, ny, nz, uv[3], uv[4])
	local d = self:Vertex(cx - rx + ux, cy - ry + uy, cz - rz + uz, nx, ny, nz, uv[1], uv[4])
	self:Quad(a, b, c, d)
	return a
end

function MeshBuilder:Polygon(points, uv, inside)
	local nx, ny, nz = 0, 0, 0

	for i = 1, #points do
		local a, b = points[i], points[i % #points + 1]
		nx = nx + (a[2] - b[2]) * (a[3] + b[3])
		ny = ny + (a[3] - b[3]) * (a[1] + b[1])
		nz = nz + (a[1] - b[1]) * (a[2] + b[2])
	end

	local p = points[1]

	if nx * (p[1] - inside[1]) + ny * (p[2] - inside[2]) + nz * (p[3] - inside[3]) < 0 then
		local reversed = {}

		for i = #points, 1, -1 do
			reversed[#reversed + 1] = points[i]
		end

		points, nx, ny, nz = reversed, -nx, -ny, -nz
	end

	local first

	for _, p in ipairs(points) do
		local u, v = uv(p[1], p[2], p[3], nx, ny, nz)
		local index = self:Vertex(p[1], p[2], p[3], nx, ny, nz, u, v)
		first = first or index
	end

	for i = 1, #points - 2 do
		self:Triangle(first, first + i, first + i + 1)
	end

	return first
end

do
	local abs = math.abs
	local INSIDE_ORIGIN = {0, 0, 0}

	local function box_uv(scale, grain)
		return function(x, y, z, nx, ny, nz)
			local ax, ay, az = abs(nx), abs(ny), abs(nz)
			local c = {x, y, z}
			local a, b

			if ax >= ay and ax >= az then
				a, b = 2, 3
			elseif ay >= az then
				a, b = 1, 3
			else
				a, b = 1, 2
			end

			if b == grain then a, b = b, a end

			return c[a] * scale, c[b] * scale
		end
	end

	MeshBuilder.BoxUV = box_uv

	function MeshBuilder:Box(x, y, z, sx, sy, sz, bevel, scale)
		local hx, hy, hz = sx / 2, sy / 2, sz / 2
		local b = math.min(bevel, hx, hy, hz)
		local grain = sx >= sy and sx >= sz and 1 or sy >= sz and 2 or 3
		local uv = box_uv(1 / scale, grain)
		local first = self.vertex_count
		local ix, iy, iz = hx - b, hy - b, hz - b

		for _, s in ipairs{-1, 1} do
			self:Polygon(
				{{s * hx, -iy, -iz}, {s * hx, iy, -iz}, {s * hx, iy, iz}, {s * hx, -iy, iz}},
				uv,
				INSIDE_ORIGIN
			)
			self:Polygon(
				{{-ix, s * hy, -iz}, {-ix, s * hy, iz}, {ix, s * hy, iz}, {ix, s * hy, -iz}},
				uv,
				INSIDE_ORIGIN
			)
			self:Polygon(
				{{-ix, -iy, s * hz}, {ix, -iy, s * hz}, {ix, iy, s * hz}, {-ix, iy, s * hz}},
				uv,
				INSIDE_ORIGIN
			)
		end

		if b > 0 then
			for _, s in ipairs{-1, 1} do
				for _, t in ipairs{-1, 1} do
					self:Polygon(
						{
							{s * hx, t * iy, -iz},
							{s * ix, t * hy, -iz},
							{s * ix, t * hy, iz},
							{s * hx, t * iy, iz},
						},
						uv,
						INSIDE_ORIGIN
					)
					self:Polygon(
						{
							{-ix, s * hy, t * iz},
							{-ix, s * iy, t * hz},
							{ix, s * iy, t * hz},
							{ix, s * hy, t * iz},
						},
						uv,
						INSIDE_ORIGIN
					)
					self:Polygon(
						{
							{s * hx, -iy, t * iz},
							{s * hx, iy, t * iz},
							{s * ix, iy, t * hz},
							{s * ix, -iy, t * hz},
						},
						uv,
						INSIDE_ORIGIN
					)

					for _, r in ipairs{-1, 1} do
						self:Polygon(
							{{s * hx, t * iy, r * iz}, {s * ix, t * hy, r * iz}, {s * ix, t * iy, r * hz}},
							uv,
							INSIDE_ORIGIN
						)
					end
				end
			end
		end

		self:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {x, y, z})
		return first
	end

	function MeshBuilder:Extrude(outline, depth, bevel, scale)
		local count = #outline
		local uv = box_uv(1 / scale, 0)
		local first = self.vertex_count
		local inset = {}
		local cx, cz = 0, 0

		for _, p in ipairs(outline) do
			cx, cz = cx + p[1] / count, cz + p[2] / count
		end

		for i, p in ipairs(outline) do
			local dx, dz = p[1] - cx, p[2] - cz
			local length = math.sqrt(dx * dx + dz * dz)
			inset[i] = {p[1] - dx / length * bevel, p[2] - dz / length * bevel}
		end

		local center = {cx, depth / 2, cz}
		local top, bottom = {}, {}

		for i = 1, count do
			top[i] = {inset[i][1], depth, inset[i][2]}
			bottom[i] = {inset[count + 1 - i][1], 0, inset[count + 1 - i][2]}
		end

		self:Polygon(top, uv, center)
		self:Polygon(bottom, uv, center)

		for i = 1, count do
			local j = i % count + 1
			local a, b = outline[i], outline[j]
			local ia, ib = inset[i], inset[j]
			self:Polygon(
				{
					{a[1], bevel, a[2]},
					{b[1], bevel, b[2]},
					{b[1], depth - bevel, b[2]},
					{a[1], depth - bevel, a[2]},
				},
				uv,
				center
			)

			if bevel > 0 then
				self:Polygon(
					{
						{a[1], depth - bevel, a[2]},
						{b[1], depth - bevel, b[2]},
						{ib[1], depth, ib[2]},
						{ia[1], depth, ia[2]},
					},
					uv,
					center
				)
				self:Polygon(
					{{ia[1], 0, ia[2]}, {ib[1], 0, ib[2]}, {b[1], bevel, b[2]}, {a[1], bevel, a[2]}},
					uv,
					center
				)
			end
		end

		return first
	end
end

do
	local function distance_to_segment(p, a, b)
		local abx, aby, abz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
		local apx, apy, apz = p[1] - a[1], p[2] - a[2], p[3] - a[3]
		local length_squared = abx * abx + aby * aby + abz * abz
		local t = length_squared > 0 and
			math.clamp((apx * abx + apy * aby + apz * abz) / length_squared, 0, 1) or
			0
		local dx, dy, dz = apx - abx * t, apy - aby * t, apz - abz * t
		return math.sqrt(dx * dx + dy * dy + dz * dz)
	end

	local function split(points, keep, first, last, tolerance, max_length)
		if last - first < 2 then return end

		local a, b = points[first], points[last]
		local worst, worst_index = 0, nil

		for i = first + 1, last - 1 do
			local d = distance_to_segment(points[i], a, b)

			if d > worst then worst, worst_index = d, i end
		end

		local chord = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)

		if worst <= tolerance and chord <= max_length then return end

		local at = worst > tolerance and worst_index or math.floor((first + last) / 2)
		keep[at] = true
		split(points, keep, first, at, tolerance, max_length)
		split(points, keep, at, last, tolerance, max_length)
	end

	-- the points of a polyline that keep it within `tolerance` of the original, no two kept neighbours further apart than `max_length`
	function MeshBuilder.SimplifyPath(points, tolerance, max_length)
		local keep = {[1] = true, [#points] = true}
		split(points, keep, 1, #points, tolerance, max_length)
		local out = {}

		for i = 1, #points do
			if keep[i] then out[#out + 1] = points[i] end
		end

		return out
	end
end

function MeshBuilder.Subdivide(contour, max_length)
	local out = {}

	for i, a in ipairs(contour) do
		local b = contour[i % #contour + 1]
		local length = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
		local steps = math.max(1, math.ceil(length / max_length))

		for k = 0, steps - 1 do
			local t = k / steps
			out[#out + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t}
		end
	end

	return out
end

do
	local function area(ring, points)
		local sum = 0

		for i = 1, #ring do
			local a, b = points[ring[i]], points[ring[i % #ring + 1]]
			sum = sum + a[1] * b[2] - b[1] * a[2]
		end

		return sum / 2
	end

	local function cross(a, b, c)
		return (b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1])
	end

	local function same(a, b)
		return a[1] == b[1] and a[2] == b[2]
	end

	local function crosses(a, b, c, d)
		if same(a, c) or same(a, d) or same(b, c) or same(b, d) then return false end

		local d1, d2 = cross(a, b, c), cross(a, b, d)
		local d3, d4 = cross(c, d, a), cross(c, d, b)
		return (d1 > 0) ~= (d2 > 0) and (d3 > 0) ~= (d4 > 0)
	end

	local function inside_triangle(p, a, b, c)
		return cross(a, b, p) >= 0 and cross(b, c, p) >= 0 and cross(c, a, p) >= 0
	end

	function MeshBuilder.Rings(contours)
		local points, rings = {}, {}

		for r, contour in ipairs(contours) do
			local ring = {}

			for _, p in ipairs(contour) do
				points[#points + 1] = p
				ring[#ring + 1] = #points
			end

			local a = area(ring, points)

			if (r == 1) ~= (a > 0) then
				local reversed = {}

				for i = #ring, 1, -1 do
					reversed[#reversed + 1] = ring[i]
				end

				ring = reversed
			end

			rings[r] = ring
		end

		return points, rings
	end

	function MeshBuilder.Triangulate(contours, grid)
		local points, rings = MeshBuilder.Rings(contours)
		local merged = {}

		for i, index in ipairs(rings[1]) do
			merged[i] = index
		end

		local holes = {}

		for r = 2, #rings do
			holes[#holes + 1] = rings[r]
		end

		local function rightmost(ring)
			local best = 1

			for i = 2, #ring do
				if points[ring[i]][1] > points[ring[best]][1] then best = i end
			end

			return best
		end

		table.sort(holes, function(a, b)
			return points[a[rightmost(a)]][1] > points[b[rightmost(b)]][1]
		end)

		for h, hole in ipairs(holes) do
			local m = rightmost(hole)
			local pm = points[hole[m]]
			local best, best_distance

			for i, index in ipairs(merged) do
				local pv = points[index]
				local distance = (pv[1] - pm[1]) ^ 2 + (pv[2] - pm[2]) ^ 2

				if not best_distance or distance < best_distance then
					local clear = true

					for k = 1, #merged do
						if crosses(pm, pv, points[merged[k]], points[merged[k % #merged + 1]]) then
							clear = false

							break
						end
					end

					for other = h, #holes do
						local ring = holes[other]

						for k = 1, clear and #ring or 0 do
							if crosses(pm, pv, points[ring[k]], points[ring[k % #ring + 1]]) then
								clear = false

								break
							end
						end
					end

					if clear then best, best_distance = i, distance end
				end
			end

			local spliced = {}

			for i = 1, best do
				spliced[#spliced + 1] = merged[i]
			end

			for k = 0, #hole do
				spliced[#spliced + 1] = hole[(m - 1 + k) % #hole + 1]
			end

			for i = best, #merged do
				spliced[#spliced + 1] = merged[i]
			end

			merged = spliced
		end

		local triangles = {}
		local ring = merged

		while #ring > 3 do
			local clipped = false

			for i = 1, #ring do
				local ia, ib, ic = ring[(i - 2) % #ring + 1], ring[i], ring[i % #ring + 1]
				local a, b, c = points[ia], points[ib], points[ic]

				if cross(a, b, c) > 1e-12 then
					local ear = true

					for k = 1, #ring do
						local p = points[ring[k]]

						if
							not same(p, a) and
							not same(p, b)
							and
							not same(p, c)
							and
							inside_triangle(p, a, b, c)
						then
							ear = false

							break
						end
					end

					if ear then
						triangles[#triangles + 1] = {ia, ib, ic}
						table.remove(ring, i)
						clipped = true

						break
					end
				end
			end

			if not clipped then
				local ia, ib, ic = ring[#ring], ring[1], ring[2]
				triangles[#triangles + 1] = {ia, ib, ic}
				table.remove(ring, 1)
			end
		end

		triangles[#triangles + 1] = {ring[1], ring[2], ring[3]}

		if grid then
			local du, dv = grid, grid

			if type(grid) == "table" then du, dv = grid[1], grid[2] end

			local clearance = math.min(du, dv) * 0.4
			local min_u, min_v, max_u, max_v = math.huge, math.huge, -math.huge, -math.huge

			for _, p in ipairs(points) do
				min_u, max_u = math.min(min_u, p[1]), math.max(max_u, p[1])
				min_v, max_v = math.min(min_v, p[2]), math.max(max_v, p[2])
			end

			local columns, rows = math.floor((max_u - min_u) / du), math.floor((max_v - min_v) / dv)
			local u0, v0 = (min_u + max_u - (columns - 1) * du) / 2, (min_v + max_v - (rows - 1) * dv) / 2

			for i = 0, columns - 1 do
				for j = 0, rows - 1 do
					local p = {u0 + i * du, v0 + j * dv}
					local clear = true

					for _, r in ipairs(rings) do
						for k = 1, #r do
							local a, b = points[r[k]], points[r[k % #r + 1]]
							local ex, ey = b[1] - a[1], b[2] - a[2]
							local t = math.clamp(((p[1] - a[1]) * ex + (p[2] - a[2]) * ey) / (ex * ex + ey * ey), 0, 1)

							if (a[1] + ex * t - p[1]) ^ 2 + (a[2] + ey * t - p[2]) ^ 2 < clearance * clearance then
								clear = false

								break
							end
						end

						if not clear then break end
					end

					if clear then
						for t, tri in ipairs(triangles) do
							local a, b, c = points[tri[1]], points[tri[2]], points[tri[3]]

							if cross(a, b, p) > 1e-12 and cross(b, c, p) > 1e-12 and cross(c, a, p) > 1e-12 then
								points[#points + 1] = p
								triangles[t] = {tri[1], tri[2], #points}
								triangles[#triangles + 1] = {tri[2], tri[3], #points}
								triangles[#triangles + 1] = {tri[3], tri[1], #points}

								break
							end
						end
					end
				end
			end
		end

		local fixed = {}

		for _, r in ipairs(rings) do
			for i = 1, #r do
				local a, b = r[i], r[i % #r + 1]
				fixed[math.min(a, b) * 1048576 + math.max(a, b)] = true
			end
		end

		for _ = 1, 1000 do
			local edges = {}

			for t, tri in ipairs(triangles) do
				for k = 1, 3 do
					local a, b = tri[k], tri[k % 3 + 1]
					local key = math.min(a, b) * 1048576 + math.max(a, b)
					local list = edges[key]

					if list then list[#list + 1] = t else edges[key] = {t} end
				end
			end

			local flipped = false
			local touched = {}

			for key, list in pairs(edges) do
				if #list == 2 and not fixed[key] and not touched[list[1]] and not touched[list[2]] then
					local t1, t2 = triangles[list[1]], triangles[list[2]]
					local a, b, c, d

					for k = 1, 3 do
						local x, y = t1[k], t1[k % 3 + 1]

						if math.min(x, y) * 1048576 + math.max(x, y) == key then
							a, b, c = x, y, t1[(k + 1) % 3 + 1]
						end
					end

					for k = 1, 3 do
						if t2[k] ~= a and t2[k] ~= b then d = t2[k] end
					end

					local pa, pb, pc, pd = points[a], points[b], points[c], points[d]

					if cross(pa, pd, pc) > 1e-12 and cross(pd, pb, pc) > 1e-12 then
						local ax, ay = pa[1] - pd[1], pa[2] - pd[2]
						local bx, by = pb[1] - pd[1], pb[2] - pd[2]
						local cx, cy = pc[1] - pd[1], pc[2] - pd[2]
						local det = (
								ax * ax + ay * ay
							) * (
								bx * cy - cx * by
							) - (
								bx * bx + by * by
							) * (
								ax * cy - cx * ay
							) + (
								cx * cx + cy * cy
							) * (
								ax * by - bx * ay
							)

						if det > 1e-18 then
							triangles[list[1]] = {a, d, c}
							triangles[list[2]] = {d, b, c}
							touched[list[1]], touched[list[2]] = true, true
							flipped = true
						end
					end
				end
			end

			if not flipped then break end
		end

		return points, triangles, rings
	end
end

function MeshBuilder:OrientedTriangle(a, b, c, nx, ny, nz)
	local pa, pb, pc = self.vertices[a].position, self.vertices[b].position, self.vertices[c].position
	local x1, y1, z1 = pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]
	local x2, y2, z2 = pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]

	if (y1 * z2 - z1 * y2) * nx + (z1 * x2 - x1 * z2) * ny + (x1 * y2 - y1 * x2) * nz < 0 then
		self:Triangle(a, c, b)
	else
		self:Triangle(a, b, c)
	end
end

do
	local SHARP = math.cos(math.rad(50))
	local EPSILON = 1e-4

	local function mapped_direction(map, u, v, w, du, dv)
		local x0, y0, z0 = map(u, v, w)
		local x1, y1, z1 = map(u + du * EPSILON, v + dv * EPSILON, w)
		local x, y, z = x1 - x0, y1 - y0, z1 - z0
		local length = math.sqrt(x * x + y * y + z * z)
		return x / length, y / length, z / length
	end

	function MeshBuilder:Slab(contours, depth, map, tile, options)
		local capped = not (options and options.start_cap == false and options.end_cap == false)
		local points, triangles, rings

		if capped then
			points, triangles, rings = MeshBuilder.Triangulate(contours, options and options.grid)
		else
			points, rings = MeshBuilder.Rings(contours)
		end

		local first = self.vertex_count
		local joined = options and options.joined
		local u_offset = options and options.u_offset or 0

		for face = 0, 1 do
			if face == 0 and options and options.start_cap == false then goto skip_face end

			if face == 1 and options and options.end_cap == false then goto skip_face end

			local w = face * depth
			local base = self.vertex_count

			for _, p in ipairs(points) do
				local u, v = p[1], p[2]
				local x, y, z = map(u, v, w)
				local ux, uy, uz = map(u + EPSILON, v, w)
				local vx, vy, vz = map(u, v + EPSILON, w)
				ux, uy, uz, vx, vy, vz = ux - x, uy - y, uz - z, vx - x, vy - y, vz - z
				local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
				local ox, oy, oz = map(u, v, depth - w)
				local length = math.sqrt(nx * nx + ny * ny + nz * nz)

				if nx * (x - ox) + ny * (y - oy) + nz * (z - oz) < 0 then length = -length end

				self:Vertex(x, y, z, nx / length, ny / length, nz / length, (u + u_offset) / tile, v / tile)
			end

			for _, t in ipairs(triangles) do
				local a, b, c = points[t[1]], points[t[2]], points[t[3]]
				local u, v = (a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3
				local fx, fy, fz = map(u, v, 0)
				local bx, by, bz = map(u, v, depth)
				local s = face == 0 and 1 or -1
				self:OrientedTriangle(
					base + t[1] - 1,
					base + t[2] - 1,
					base + t[3] - 1,
					(fx - bx) * s,
					(fy - by) * s,
					(fz - bz) * s
				)
			end

			::skip_face::
		end

		for _, ring in ipairs(rings) do
			local count = #ring
			local edge_normals = {}

			for i = 1, count do
				local a, b = points[ring[i]], points[ring[i % count + 1]]
				local du, dv = b[1] - a[1], b[2] - a[2]
				local length = math.sqrt(du * du + dv * dv)
				edge_normals[i] = {dv / length, -du / length, length}
			end

			local travelled = 0

			for i = 1, count do
				local j = i % count + 1
				local a, b = points[ring[i]], points[ring[j]]
				local n = edge_normals[i]
				local corner_normals = {}

				for side, k in ipairs{i, j} do
					local other = edge_normals[side == 1 and ((i - 2) % count + 1) or j]
					local nu, nv = n[1], n[2]

					if nu * other[1] + nv * other[2] > SHARP then
						nu, nv = nu + other[1], nv + other[2]
						local length = math.sqrt(nu * nu + nv * nv)
						nu, nv = nu / length, nv / length
					end

					corner_normals[side] = {nu, nv}
				end

				if not (joined and joined(a, b)) then
					local quad = {}

					for corner, spec in ipairs{
						{a, 0, 1, travelled},
						{b, 0, 2, travelled + n[3]},
						{b, depth, 2, travelled + n[3]},
						{a, depth, 1, travelled},
					} do
						local p, w, which, along = spec[1], spec[2], spec[3], spec[4]
						local x, y, z = map(p[1], p[2], w)
						local cn = corner_normals[which]
						local nx, ny, nz = mapped_direction(map, p[1], p[2], w, cn[1], cn[2])
						quad[corner] = self:Vertex(x, y, z, nx, ny, nz, along / tile, w / tile)
					end

					local nx, ny, nz = mapped_direction(map, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2, depth / 2, n[1], n[2])
					self:OrientedTriangle(quad[1], quad[2], quad[3], nx, ny, nz)
					self:OrientedTriangle(quad[1], quad[3], quad[4], nx, ny, nz)
				end

				travelled = travelled + n[3]
			end
		end

		return first
	end
end

function MeshBuilder.RoundCorners(points, radius, steps)
	local out = {points[1]}

	for i = 2, #points - 1 do
		local prev, p, next_point = points[i - 1], points[i], points[i + 1]

		local function toward(q)
			local dx, dy, dz = q[1] - p[1], q[2] - p[2], q[3] - p[3]
			local length = math.sqrt(dx * dx + dy * dy + dz * dz)
			local k = math.min(radius, length / 2) / length
			return {p[1] + dx * k, p[2] + dy * k, p[3] + dz * k}
		end

		local a, b = toward(prev), toward(next_point)

		for k = 0, steps do
			local t = k / steps
			local s = 1 - t
			out[#out + 1] = {
				s * s * a[1] + 2 * s * t * p[1] + t * t * b[1],
				s * s * a[2] + 2 * s * t * p[2] + t * t * b[2],
				s * s * a[3] + 2 * s * t * p[3] + t * t * b[3],
			}
		end
	end

	out[#out + 1] = points[#points]
	local unique = {out[1]}

	for i = 2, #out do
		local p, q = out[i], unique[#unique]

		if (p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2 > 1e-12 then
			unique[#unique + 1] = p
		end
	end

	return unique
end

function MeshBuilder:Patch(columns, rows, surface, color)
	local first = self.vertex_count
	local e = 1e-4

	for j = 0, rows do
		for i = 0, columns do
			local s, t = i / columns, j / rows
			local x, y, z, u, v = surface(s, t)
			local s0, s1, t0, t1 = math.max(s - e, 0), math.min(s + e, 1), math.max(t - e, 0), math.min(t + e, 1)
			local ax, ay, az = surface(s1, t)
			local bx, by, bz = surface(s0, t)
			local cx, cy, cz = surface(s, t1)
			local dx, dy, dz = surface(s, t0)
			ax, ay, az, cx, cy, cz = ax - bx, ay - by, az - bz, cx - dx, cy - dy, cz - dz
			local nx, ny, nz = ay * cz - az * cy, az * cx - ax * cz, ax * cy - ay * cx
			local length = math.sqrt(nx * nx + ny * ny + nz * nz)

			if length > 0 then nx, ny, nz = nx / length, ny / length, nz / length end

			if color then self:SetColor(color(s, t)) end

			self:Vertex(x, y, z, nx, ny, nz, u, v)
		end
	end

	for j = 0, rows - 1 do
		for i = 0, columns - 1 do
			local a = first + j * (columns + 1) + i
			local b = a + columns + 1
			self:Quad(a, a + 1, b + 1, b)
		end
	end

	if color then self:SetColor(0, 0, 1) end

	return first
end

function MeshBuilder:Lathe(profile, sides, scale)
	local first = self.vertex_count
	local count = #profile
	local length = 0

	for i = 1, count do
		if i > 1 then
			local a, b = profile[i - 1], profile[i]
			length = length + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
		end

		local p = profile[i]
		local prev, next_point = profile[math.max(i - 1, 1)], profile[math.min(i + 1, count)]
		local dr, dy = next_point[1] - prev[1], next_point[2] - prev[2]
		local nl = math.sqrt(dr * dr + dy * dy)
		local nr, ny = dy / nl, -dr / nl

		for side = 0, sides do
			local angle = side / sides * pi * 2
			local c, s = cos(angle), sin(angle)
			self:Vertex(
				c * p[1],
				p[2],
				s * p[1],
				c * nr,
				ny,
				s * nr,
				side / sides * pi * 2 * p[1] / scale,
				length / scale
			)
		end
	end

	for i = 0, count - 2 do
		local a, b = first + i * (sides + 1), first + (i + 1) * (sides + 1)

		for side = 0, sides - 1 do
			self:Quad(a + side, b + side, b + side + 1, a + side + 1)
		end
	end

	return first
end

local function transform_point(point, ax, ay, az, o)
	local x, y, z = point[0], point[1], point[2]
	point[0] = x * ax[1] + y * ay[1] + z * az[1] + o[1]
	point[1] = x * ax[2] + y * ay[2] + z * az[2] + o[2]
	point[2] = x * ax[3] + y * ay[3] + z * az[3] + o[3]
end

function MeshBuilder:Transform(first_vertex, ax, ay, az, o)
	local vertices = self.vertices

	for i = first_vertex, self.vertex_count - 1 do
		local p, n = vertices[i].position, vertices[i].normal
		local x, y, z = p[0], p[1], p[2]
		p[0] = x * ax[1] + y * ay[1] + z * az[1] + o[1]
		p[1] = x * ax[2] + y * ay[2] + z * az[2] + o[2]
		p[2] = x * ax[3] + y * ay[3] + z * az[3] + o[3]
		x, y, z = n[0], n[1], n[2]
		local nx = x * ax[1] + y * ay[1] + z * az[1]
		local ny = x * ax[2] + y * ay[2] + z * az[2]
		local nz = x * ax[3] + y * ay[3] + z * az[3]
		local length = sqrt(nx * nx + ny * ny + nz * nz)
		n[0], n[1], n[2] = nx / length, ny / length, nz / length

		if vertices[i].pivot[3] > 0.5 then
			transform_point(vertices[i].pivot, ax, ay, az, o)
			transform_point(vertices[i].chain_mid, ax, ay, az, o)
			transform_point(vertices[i].chain_tip, ax, ay, az, o)
		end
	end
end

function MeshBuilder:Build(options)
	assert(self.index_count > 0, "the mesh is empty")
	options = options or {}
	local vertex_count = self.vertex_count
	local vertices = VertexType(vertex_count)
	ffi.copy(vertices, self.vertices, ffi.sizeof(VertexType, vertex_count))
	local source, index_count = self.indices, 0

	for i = 0, self.index_count - 1, 3 do
		local a, b, c = source[i], source[i + 1], source[i + 2]
		local pa, pb, pc = vertices[a].position, vertices[b].position, vertices[c].position

		if
			not (
				pa[0] == pb[0] and
				pa[1] == pb[1] and
				pa[2] == pb[2]
			) and
			not (
				pa[0] == pc[0] and
				pa[1] == pc[1] and
				pa[2] == pc[2]
			)
			and
			not (
				pb[0] == pc[0] and
				pb[1] == pc[1] and
				pb[2] == pc[2]
			)
		then
			source[index_count], source[index_count + 1], source[index_count + 2] = a, b, c
			index_count = index_count + 3
		end
	end

	assert(index_count > 0, "the mesh has only degenerate triangles")
	self.index_count = index_count
	local indices

	if vertex_count > 65535 then
		indices = Index32Array(index_count)
		ffi.copy(indices, source, ffi.sizeof(Index32Array, index_count))
	else
		indices = Index16Array(index_count)

		for i = 0, index_count - 1 do
			indices[i] = source[i]
		end
	end

	vertex_math.BuildTangents(vertices, vertex_count, indices, index_count, options.tangents_by_area)

	if not options.static and self.chain_vertices < vertex_count then
		vegetation_pivots.ComputeArray(vertices, vertex_count, indices, index_count, true)
	end

	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices, index_count, true)
	polygon:SetBendHeight(options.bend_height or 0)
	polygon:SetRootChain(options.root_chain)
	polygon:SetLODLevel(options.lod_level or 0)
	polygon:SetLODDistance(options.lod_distance or 0)
	polygon:SetLODKeep(options.lod_keep or false)

	if options.name then polygon:SetName(options.name) end

	return polygon
end

return MeshBuilder
