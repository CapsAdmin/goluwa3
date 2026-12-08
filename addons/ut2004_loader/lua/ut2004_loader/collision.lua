local Vec3 = import("goluwa/structs/vec3.lua")
local MeshShape = import("goluwa/physics/shapes/mesh.lua")
local units = import("lua/ut2004_loader/units.lua")
local static_mesh = import("lua/ut2004_loader/static_mesh.lua")
-- what blocks players in UT2004 as static triangle meshes in engine space: the BSP's solid surfaces, blocking
-- volumes, static mesh sections with EnableCollision and the terrain
local collision = {}
-- physics triangles face along cross(b - a, c - a), the rendered ones face against it (orientation.FRONT_FACE)
collision.CELL_SIZE = 4096
collision.FRICTION = 0.8
collision.PF_NOT_SOLID = 0x00000008
collision.PF_PORTAL = 0x04000000
collision.PF_FAKE_BACKDROP = 0x00000080
local SKIP_FLAGS = bit.bor(collision.PF_NOT_SOLID, collision.PF_PORTAL)

local function engine_vertex(x, y, z)
	return Vec3(y * units.SCALE, z * units.SCALE, -x * units.SCALE)
end

-- the polygons of a BSP model as triangles, grouped in cells of CELL_SIZE units so no body spans the whole level;
-- transform (optional) is an actor matrix from units.ActorTransform for brushes
function collision.AddModel(cells, bsp, transform)
	local points, verts = bsp.points, bsp.verts
	local corners = {}

	for i = 0, bsp.node_count - 1 do
		local node = bsp.nodes[i]
		local surf = bsp.surfs[node.surf]

		if
			node.vertex_count >= 3 and
			not node.sky_zone and
			surf and
			bit.band(surf.flags, SKIP_FLAGS) == 0
		then
			local p = verts[node.vert_pool] * 3
			local cx, cy = points[p], points[p + 1]

			if transform then
				cx, cy = units.TransformPoint(transform, cx, cy, points[p + 2])
			end

			local sky = bit.band(surf.flags, collision.PF_FAKE_BACKDROP) ~= 0
			local key = (
					sky and
					"sky:" or
					""
				) .. math.floor(cx / collision.CELL_SIZE) .. ":" .. math.floor(cy / collision.CELL_SIZE)
			local cell = cells[key]

			if not cell then
				cell = {vertices = {}, indices = {}, lookup = {}, sky = sky}
				cells[key] = cell
				cells[#cells + 1] = cell
			end

			local first = #cell.vertices

			for k = 0, node.vertex_count - 1 do
				local point = verts[node.vert_pool + k]
				local index = not transform and cell.lookup[point]

				if not index then
					local o = point * 3
					local x, y, z = points[o], points[o + 1], points[o + 2]

					if transform then x, y, z = units.TransformPoint(transform, x, y, z) end

					cell.vertices[#cell.vertices + 1] = engine_vertex(x, y, z)
					index = #cell.vertices - 1

					if not transform then cell.lookup[point] = index end
				end

				corners[k] = index
			end

			for k = 1, node.vertex_count - 2 do
				local indices = cell.indices
				indices[#indices + 1] = corners[0]
				indices[#indices + 1] = corners[k + 1]
				indices[#indices + 1] = corners[k]
			end
		end
	end
end

-- a static mesh's colliding sections in its local engine space with the actor's scale baked in, as mesh shapes do
-- not scale; shared between actors with the same mesh and scale
do
	local cache = setmetatable({}, {__mode = "k"})

	function collision.GetMeshShape(mesh, scale)
		local key = string.format("%.4f:%.4f:%.4f", scale.x, scale.y, scale.z)
		cache[mesh] = cache[mesh] or {}

		if cache[mesh][key] == nil then
			local src = mesh.vertices
			local vertices, indices, lookup = {}, {}, {}
			-- a mirroring scale turns the faces around once more
			local flip = scale.x * scale.y * scale.z < 0

			for slot, section in ipairs(mesh.sections) do
				if mesh.collides[slot] then
					local triangles = static_mesh.GetSectionTriangles(mesh, section)

					for _, index in ipairs(triangles) do
						if not lookup[index] then
							local o = index * 6
							local v = engine_vertex(src[o], src[o + 1], src[o + 2])
							vertices[#vertices + 1] = Vec3(v.x * scale.x, v.y * scale.y, v.z * scale.z)
							lookup[index] = #vertices - 1
						end
					end

					for i = 1, #triangles - 2, 3 do
						local a, b, c = lookup[triangles[i]], lookup[triangles[i + 1]], lookup[triangles[i + 2]]

						if flip then b, c = c, b end

						indices[#indices + 1] = a
						indices[#indices + 1] = b
						indices[#indices + 1] = c
					end
				end
			end

			cache[mesh][key] = indices[1] and MeshShape.New{Vertices = vertices, indices = indices} or false
		end

		return cache[mesh][key] or nil
	end
end

-- a terrain chunk from terrain.BuildChunks, already in engine space
function collision.GetChunkShape(chunk)
	local vertices, indices = {}, {}

	for i = 0, chunk.vertex_count - 1 do
		local p = chunk.vertices[i].position
		vertices[i + 1] = Vec3(p[0], p[1], p[2])
	end

	for i = 0, chunk.index_count - 3, 3 do
		indices[i + 1], indices[i + 2], indices[i + 3] = chunk.indices[i], chunk.indices[i + 2], chunk.indices[i + 1]
	end

	return MeshShape.New{Vertices = vertices, indices = indices}
end

function collision.GetCellShape(cell)
	return MeshShape.New{Vertices = cell.vertices, indices = cell.indices}
end

-- whether a static mesh actor blocks players (they trace with an extent)
function collision.ActorBlocks(props)
	return props.bCollideActors ~= false and
		props.bBlockActors ~= false and
		props.bBlockNonZeroExtentTraces ~= false
end

return collision
