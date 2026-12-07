local ffi = require("ffi")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local units = import("lua/ut2004_loader/units.lua")
local model = {}
model.PF_INVISIBLE = 0x00000001
model.PF_TWO_SIDED = 0x00000100
model.PF_FAKE_BACKDROP = 0x00000080
model.PF_PORTAL = 0x04000000
local SKIP_FLAGS = bit.bor(model.PF_INVISIBLE, model.PF_FAKE_BACKDROP, model.PF_PORTAL)
local float_array_t = ffi.typeof("float[?]")
local int32_array_t = ffi.typeof("int32_t[?]")
local uint32_array_t = ffi.typeof("uint32_t[?]")

local function read_vectors(r)
	local count = r:Compact()
	local out = float_array_t(math.max(count, 1) * 3)
	local src = r:Pointer()
	r:Skip(count * 12)
	ffi.copy(out, src, count * 12)
	return out, count
end

-- UModel up to the vertex pool, what is needed to rebuild the polygons of the world
function model.Read(pkg, export)
	local r = pkg:SeekData(export)
	r:Skip(25 + 16)
	local self = {}
	self.vectors, self.vector_count = read_vectors(r)
	self.points, self.point_count = read_vectors(r)
	local node_count = r:Compact()
	local nodes = {}

	for i = 0, node_count - 1 do
		local px, py, pz = r:Vector()
		local node = {plane = {px, py, pz, r:F32()}}
		r:Skip(8 + 1)
		node.vert_pool = r:Compact()
		node.surf = r:Compact()
		node.back = r:Compact()
		node.front = r:Compact()
		r:Compact()
		r:Compact()
		r:Compact()
		r:Skip(16)
		node.zone_back = r:U8()
		node.zone_front = r:U8()
		node.vertex_count = r:U8()
		r:Skip(8 + 12)
		nodes[i] = node
	end

	self.nodes, self.node_count = nodes, node_count
	local surf_count = r:Compact()
	local surfs = {}

	for i = 0, surf_count - 1 do
		local surf = {
			material = r:Compact(),
			flags = r:U32(),
			base = r:Compact(),
			normal = r:Compact(),
			texture_u = r:Compact(),
			texture_v = r:Compact(),
		}
		r:Compact()
		surf.actor = r:Compact()
		r:Skip(20)
		surfs[i] = surf
	end

	self.surfs, self.surf_count = surfs, surf_count
	local vert_count = r:Compact()
	local verts = int32_array_t(math.max(vert_count, 1))

	for i = 0, vert_count - 1 do
		verts[i] = r:Compact()
		r:Compact()
	end

	self.verts, self.vert_count = verts, vert_count
	return self
end

-- the zone a point is in, by walking the tree like UModel::PointRegion
function model.GetPointZone(self, x, y, z)
	if self.node_count == 0 then return 0 end

	local index, node, front = 0, nil, false

	while index >= 0 do
		node = self.nodes[index]
		local plane = node.plane
		front = x * plane[1] + y * plane[2] + z * plane[3] - plane[4] >= 0
		index = front and node.front or node.back
	end

	return front and node.zone_front or node.zone_back
end

local function surface_uv(self, surf, px, py, pz, usize, vsize)
	local points, vectors = self.points, self.vectors
	local b, u, v = surf.base * 3, surf.texture_u * 3, surf.texture_v * 3
	local dx, dy, dz = px - points[b], py - points[b + 1], pz - points[b + 2]
	return (dx * vectors[u] + dy * vectors[u + 1] + dz * vectors[u + 2]) / usize,
	(dx * vectors[v] + dy * vectors[v + 1] + dz * vectors[v + 2]) / vsize
end

-- a sky zone polygon that is atmosphere: {material, zone, count, positions relative to the sky camera, uvs}
local function get_backdrop_polygon(self, node, surf, placement, material_size)
	local positions = {}
	local points, verts = self.points, self.verts

	for k = 0, node.vertex_count - 1 do
		local p = verts[node.vert_pool + k] * 3
		positions[k * 3 + 1], positions[k * 3 + 2], positions[k * 3 + 3] = points[p], points[p + 1], points[p + 2]
	end

	local usize, vsize = material_size(surf.material)
	local uvs = {}
	local o = placement.origin

	for k = 0, node.vertex_count - 1 do
		local x, y, z = positions[k * 3 + 1], positions[k * 3 + 2], positions[k * 3 + 3]
		uvs[k * 2 + 1], uvs[k * 2 + 2] = surface_uv(self, surf, x, y, z, usize, vsize)
		positions[k * 3 + 1], positions[k * 3 + 2], positions[k * 3 + 3] = x - o[1], y - o[2], z - o[3]
	end

	return {
		material = surf.material,
		zone = placement.zone,
		count = node.vertex_count,
		positions = positions,
		uvs = uvs,
	}
end

-- the polygons of every visible node, grouped by surface material, two sidedness and sky zone, in engine space
-- material_size(material_ref) returns the texture size the surface uv vectors are scaled by,
-- sky_placements (sky.Find) move the polygons of sky zones; the ones it says are atmosphere are returned as
-- backdrop polygons instead
function model.BuildSubmeshes(self, material_size, sky_placements)
	local groups = {}
	local order = {}
	local backdrop = {}
	local points, vectors, verts = self.points, self.vectors, self.verts

	for i = 0, self.node_count - 1 do
		local node = self.nodes[i]
		local surf = self.surfs[node.surf]

		if node.vertex_count >= 3 and surf and bit.band(surf.flags, SKIP_FLAGS) == 0 then
			local two_sided = bit.band(surf.flags, model.PF_TWO_SIDED) ~= 0
			local placement = sky_placements and node.sky_zone and sky_placements[node.sky_zone]
			local polygon = placement and
				node.sky_atmosphere and
				get_backdrop_polygon(self, node, surf, placement, material_size)

			if polygon then
				backdrop[#backdrop + 1] = polygon
			else
				local key = surf.material .. (
						two_sided and
						":2" or
						":1"
					) .. (
						placement and
						":sky" .. placement.zone or
						""
					)
				local group = groups[key]

				if not group then
					group = {
						material = surf.material,
						two_sided = two_sided,
						placement = placement,
						nodes = {},
						triangles = 0,
						corners = 0,
					}
					groups[key] = group
					order[#order + 1] = key
				end

				group.nodes[#group.nodes + 1] = node
				group.triangles = group.triangles + node.vertex_count - 2
				group.corners = group.corners + node.vertex_count
			end
		end
	end

	table.sort(order)
	local scale = units.SCALE
	local submeshes = {}

	for _, key in ipairs(order) do
		local group = groups[key]
		local usize, vsize = material_size(group.material)
		local vertices = vertex_math.VertexType(group.corners)
		local indices = uint32_array_t(group.triangles * 3)
		local vertex_count, index_count = 0, 0
		local min_x, min_y, min_z = math.huge, math.huge, math.huge
		local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

		for _, node in ipairs(group.nodes) do
			local surf = self.surfs[node.surf]
			local b, n = surf.base * 3, surf.normal * 3
			local u, v = surf.texture_u * 3, surf.texture_v * 3
			local bx, by, bz = points[b], points[b + 1], points[b + 2]
			local nx, ny, nz = vectors[n], vectors[n + 1], vectors[n + 2]
			local ux, uy, uz = vectors[u], vectors[u + 1], vectors[u + 2]
			local vx, vy, vz = vectors[v], vectors[v + 1], vectors[v + 2]
			local first = vertex_count

			for k = 0, node.vertex_count - 1 do
				local p = verts[node.vert_pool + k] * 3
				local px, py, pz = points[p], points[p + 1], points[p + 2]
				local dx, dy, dz = px - bx, py - by, pz - bz
				local vertex = vertices[vertex_count]

				if group.placement then
					px, py, pz = group.placement:Transform(px, py, pz)
				end

				local x, y, z = py * scale, pz * scale, -px * scale
				vertex.position[0], vertex.position[1], vertex.position[2] = x, y, z
				vertex.normal[0], vertex.normal[1], vertex.normal[2] = ny, nz, -nx
				vertex.uv[0] = (dx * ux + dy * uy + dz * uz) / usize
				vertex.uv[1] = (dx * vx + dy * vy + dz * vz) / vsize
				vertex.vertex_color[0], vertex.vertex_color[1], vertex.vertex_color[2], vertex.vertex_color[3] = 1, 1, 1, 1
				min_x, min_y, min_z = math.min(min_x, x), math.min(min_y, y), math.min(min_z, z)
				max_x, max_y, max_z = math.max(max_x, x), math.max(max_y, y), math.max(max_z, z)
				vertex_count = vertex_count + 1
			end

			for k = 1, node.vertex_count - 2 do
				indices[index_count] = first
				indices[index_count + 1] = first + k
				indices[index_count + 2] = first + k + 1
				index_count = index_count + 3
			end
		end

		vertex_math.BuildTangents(vertices, vertex_count, indices, index_count)
		submeshes[#submeshes + 1] = {
			material = group.material,
			two_sided = group.two_sided,
			vertices = vertices,
			vertex_count = vertex_count,
			indices = indices,
			index_count = index_count,
			min = {min_x, min_y, min_z},
			max = {max_x, max_y, max_z},
		}
	end

	return submeshes, backdrop
end

return model
