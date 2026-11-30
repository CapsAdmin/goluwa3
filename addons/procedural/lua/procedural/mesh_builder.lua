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
			self:Polygon({{s * hx, -iy, -iz}, {s * hx, iy, -iz}, {s * hx, iy, iz}, {s * hx, -iy, iz}}, uv, INSIDE_ORIGIN)
			self:Polygon({{-ix, s * hy, -iz}, {-ix, s * hy, iz}, {ix, s * hy, iz}, {ix, s * hy, -iz}}, uv, INSIDE_ORIGIN)
			self:Polygon({{-ix, -iy, s * hz}, {ix, -iy, s * hz}, {ix, iy, s * hz}, {-ix, iy, s * hz}}, uv, INSIDE_ORIGIN)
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
						uv, INSIDE_ORIGIN
					)
					self:Polygon(
						{
							{-ix, s * hy, t * iz},
							{-ix, s * iy, t * hz},
							{ix, s * iy, t * hz},
							{ix, s * hy, t * iz},
						},
						uv, INSIDE_ORIGIN
					)
					self:Polygon(
						{
							{s * hx, -iy, t * iz},
							{s * hx, iy, t * iz},
							{s * ix, iy, t * hz},
							{s * ix, -iy, t * hz},
						},
						uv, INSIDE_ORIGIN
					)

					for _, r in ipairs{-1, 1} do
						self:Polygon(
							{{s * hx, t * iy, r * iz}, {s * ix, t * hy, r * iz}, {s * ix, t * iy, r * hz}},
							uv, INSIDE_ORIGIN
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
				uv, center
			)

			if bevel > 0 then
				self:Polygon(
					{
						{a[1], depth - bevel, a[2]},
						{b[1], depth - bevel, b[2]},
						{ib[1], depth, ib[2]},
						{ia[1], depth, ia[2]},
					},
					uv, center
				)
				self:Polygon(
					{{ia[1], 0, ia[2]}, {ib[1], 0, ib[2]}, {b[1], bevel, b[2]}, {a[1], bevel, a[2]}},
					uv, center
				)
			end
		end

		return first
	end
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
	local vertex_count, index_count = self.vertex_count, self.index_count
	local vertices = VertexType(vertex_count)
	ffi.copy(vertices, self.vertices, ffi.sizeof(VertexType, vertex_count))
	local indices

	if vertex_count > 65535 then
		indices = Index32Array(index_count)
		ffi.copy(indices, self.indices, ffi.sizeof(Index32Array, index_count))
	else
		indices = Index16Array(index_count)

		for i = 0, index_count - 1 do
			indices[i] = self.indices[i]
		end
	end

	vertex_math.BuildTangents(vertices, vertex_count, indices, index_count)

	if not options.static and self.chain_vertices < vertex_count then
		vegetation_pivots.ComputeArray(vertices, vertex_count, indices, index_count, true)
	end

	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices, index_count, true)
	polygon:SetBendHeight(options.bend_height or 0)
	polygon:SetRootChain(options.root_chain)
	polygon:SetLODLevel(options.lod_level or 0)
	polygon:SetLODDistance(options.lod_distance or 0)

	if options.name then polygon:SetName(options.name) end

	return polygon
end

return MeshBuilder
