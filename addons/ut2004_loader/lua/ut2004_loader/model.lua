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
		r:Skip(16 + 8 + 1)
		local node = {
			vert_pool = r:Compact(),
			surf = r:Compact(),
		}
		r:Compact()
		r:Compact()
		r:Compact()
		r:Compact()
		r:Compact()
		r:Skip(16)
		node.zone_front = r:U8()
		node.zone_back = r:U8()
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

-- the polygons of every visible node, grouped by surface material and two sidedness, in engine space
-- material_size(material_ref) returns the texture size the surface uv vectors are scaled by
function model.BuildSubmeshes(self, material_size)
	local groups = {}
	local order = {}
	local points, vectors, verts = self.points, self.vectors, self.verts

	for i = 0, self.node_count - 1 do
		local node = self.nodes[i]
		local surf = self.surfs[node.surf]

		if node.vertex_count >= 3 and surf and bit.band(surf.flags, SKIP_FLAGS) == 0 then
			local two_sided = bit.band(surf.flags, model.PF_TWO_SIDED) ~= 0
			local key = surf.material .. (two_sided and ":2" or ":1")
			local group = groups[key]

			if not group then
				group = {
					material = surf.material,
					two_sided = two_sided,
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

	return submeshes
end

return model
