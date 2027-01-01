local objects = import("goluwa/objects/objects.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Mesh = RENDER_2D and import("goluwa/render/mesh.lua")
local IndexBuffer = RENDER_2D and import("goluwa/render/index_buffer.lua")
local render = RENDER_2D and import("goluwa/render/render.lua")
local ffi = require("ffi")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local vertex_extras = import("goluwa/render3d/gbuffer/vertex_extras.lua")
local tasks = import("goluwa/tasks.lua")
local Polygon3D = objects.CreateTemplate("render3d_polygon_3d")

function Polygon3D.New()
	local self = Polygon3D:CreateObject()
	self.Vertices = {}
	self.i = 1
	self.mesh = NULL
	self:SetAABB(AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge))
	return self
end

function Polygon3D:__tostring2()
	return ("[%i vertices]"):format(#self.Vertices)
end

Polygon3D:GetSet("Vertices")
Polygon3D:GetSet("BendHeight", 0)
Polygon3D:GetSet("RootChain", nil)
Polygon3D:GetSet("MaterialSlot", nil)
Polygon3D:GetSet("LODLevel", 0)
Polygon3D:GetSet("LODDistance", 0)
Polygon3D:GetSet("LODBillboard", false)
Polygon3D:GetSet("LODKeep", false)
-- it is drawn as it is and never simplified (cluster_lod), for one that has meshes for further away of its own
Polygon3D:GetSet("KeepDetail", false)
Polygon3D:GetSet("GridCells", nil)
Polygon3D:GetSet(
	"AABB",
	AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)
)
Polygon3D.i = nil

function Polygon3D:AddVertex(vertex)
	self.Vertices[self.i] = vertex

	if vertex.pos then self.AABB:ExpandVec3(vertex.pos) end

	self.i = self.i + 1
end

do
	local function position_key(pos)
		return math.floor(pos.x * 10000 + 0.5) .. "," .. math.floor(pos.y * 10000 + 0.5) .. "," .. math.floor(pos.z * 10000 + 0.5)
	end

	local SHELL_GRID_CELLS = 32

	local function build_shell_grid(vertices, triangles)
		local bounds = AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)
		local boxes = {}

		for tri = 0, triangles - 1 do
			local box = AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)

			for k = 1, 3 do
				box:ExpandVec3(vertices[tri * 3 + k].pos)
			end

			boxes[tri + 1] = box
			bounds:Expand(box)
		end

		local cell = math.max(
				bounds.max_x - bounds.min_x,
				bounds.max_y - bounds.min_y,
				bounds.max_z - bounds.min_z,
				1e-3
			) / SHELL_GRID_CELLS
		local cells = {}

		for _, box in ipairs(boxes) do
			for z = math.floor((box.min_z - bounds.min_z) / cell), math.floor((box.max_z - bounds.min_z) / cell) do
				for y = math.floor((box.min_y - bounds.min_y) / cell), math.floor((box.max_y - bounds.min_y) / cell) do
					for x = math.floor((box.min_x - bounds.min_x) / cell), math.floor((box.max_x - bounds.min_x) / cell) do
						local key = (z * (SHELL_GRID_CELLS + 1) + y) * (SHELL_GRID_CELLS + 1) + x
						local list = cells[key]

						if not list then
							list = {}
							cells[key] = list
						end

						list[#list + 1] = box
					end
				end
			end
		end

		return {bounds = bounds, cell = cell, cells = cells}
	end

	function Polygon3D:IsNearHeightShell(x, y, z, radius)
		local grid = self.shell_grid
		local bounds = grid.bounds

		if
			x < bounds.min_x - radius or
			y < bounds.min_y - radius or
			z < bounds.min_z - radius or
			x > bounds.max_x + radius or
			y > bounds.max_y + radius or
			z > bounds.max_z + radius
		then
			return false
		end

		local cell = grid.cell
		local cells = grid.cells
		local last = SHELL_GRID_CELLS

		for cz = math.max(math.floor((z - radius - bounds.min_z) / cell), 0), math.min(math.floor((z + radius - bounds.min_z) / cell), last) do
			for cy = math.max(math.floor((y - radius - bounds.min_y) / cell), 0), math.min(math.floor((y + radius - bounds.min_y) / cell), last) do
				for cx = math.max(math.floor((x - radius - bounds.min_x) / cell), 0), math.min(math.floor((x + radius - bounds.min_x) / cell), last) do
					local list = cells[(cz * (last + 1) + cy) * (last + 1) + cx]

					if list then
						for _, box in ipairs(list) do
							local dx = math.max(box.min_x - x, x - box.max_x, 0)
							local dy = math.max(box.min_y - y, y - box.max_y, 0)
							local dz = math.max(box.min_z - z, z - box.max_z, 0)

							if dx * dx + dy * dy + dz * dz <= radius * radius then
								return true
							end
						end
					end
				end
			end
		end

		return false
	end

	function Polygon3D:AddHeightShell()
		local vertices = self.Vertices
		local count = self.i - 1
		local triangles = count / 3
		local keys = {}
		local edges = {}
		self.shell_grid = build_shell_grid(vertices, triangles)

		for i = 1, count do
			keys[i] = position_key(vertices[i].pos)
		end

		for tri = 0, triangles - 1 do
			for k = 0, 2 do
				local ka, kb = keys[tri * 3 + (k + 1) % 3 + 1], keys[tri * 3 + (k + 2) % 3 + 1]
				local key = ka < kb and ka .. "|" .. kb or kb .. "|" .. ka
				local list = edges[key]

				if not list then
					list = {}
					edges[key] = list
				end

				list[#list + 1] = {tri, k}
			end
		end

		local neighbors = {}

		for _, list in pairs(edges) do
			for _, entry in ipairs(list) do
				for _, other in ipairs(list) do
					if other[1] ~= entry[1] then
						neighbors[entry[1] * 3 + entry[2]] = other[1]

						break
					end
				end
			end
		end

		for tri = 0, triangles - 1 do
			local n0, n1, n2 = neighbors[tri * 3] or -1, neighbors[tri * 3 + 1] or -1, neighbors[tri * 3 + 2] or -1

			for k = 1, 3 do
				local copy = table.copy(vertices[tri * 3 + k])
				copy.pivot = {n0, n1, n2, 0}
				copy.vertex_color = nil
				vertices[tri * 3 + k] = copy
			end

			for k = 1, 3 do
				local v = vertices[tri * 3 + k]
				local t = v.tangent
				self:AddVertex{
					pos = v.pos,
					uv = v.uv,
					normal = v.normal,
					tangent = {x = t.x, y = t.y, z = t.z, w = t.w * 2},
					texture_blend = v.texture_blend,
					pivot = {
						n0 >= 0 and n0 + triangles or -1,
						n1 >= 0 and n1 + triangles or -1,
						n2 >= 0 and n2 + triangles or -1,
						0,
					},
				}
			end
		end

		for tri = 0, triangles - 1 do
			for k = 0, 2 do
				if not neighbors[tri * 3 + k] then
					local a = vertices[tri * 3 + (k + 1) % 3 + 1]
					local b = vertices[tri * 3 + (k + 2) % 3 + 1]

					local function skirt(v, top)
						local t = v.tangent
						return {
							pos = v.pos,
							uv = v.uv,
							normal = v.normal,
							tangent = {x = t.x, y = t.y, z = t.z, w = top and 3 or 4},
							pivot = {tri, -1, -1, 0},
						}
					end

					self:AddVertex(skirt(a, true))
					self:AddVertex(skirt(b, true))
					self:AddVertex(skirt(b, false))
					self:AddVertex(skirt(a, true))
					self:AddVertex(skirt(b, false))
					self:AddVertex(skirt(a, false))
				end
			end
		end
	end
end

function Polygon3D:Clear()
	self.i = 1
	list.clear(self.Vertices)
	self:SetAABB(AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge))
end

function Polygon3D:UnreferenceVertices()
	self.mesh = NULL
	self:Clear()
end

function Polygon3D:GetMesh()
	return self.mesh
end

local VertexType = vertex_math.VertexType
Polygon3D.VertexType = VertexType
local VERTEX_ATTRIBUTES = vertex_layout.GetAttributes(0, "core")

local function build_mesh(
	self,
	vertices,
	vertex_count,
	indices,
	index_type,
	index_count,
	mode,
	dedupe,
	split
)
	local allow_shared = not self.Dynamic and mode ~= "host"
	local uniform

	if split then
		uniform = split.uniform
	elseif allow_shared then
		uniform = vertex_layout.GetUniformExtras(vertices, vertex_count)
	end

	local shared = allow_shared and
		uniform and
		vertex_extras.GetShared(uniform, vertex_count) or
		nil
	local core, extras

	if split and (shared or split.extras) then
		core, extras = split.core, split.extras
	else
		core, extras = vertex_layout.Split(vertices, vertex_count, not shared)
	end

	local function create_extras()
		if shared then return shared, vertex_layout.EXTRAS_BINDING, false end

		return vertex_extras.New(extras, nil, mode or "owned"),
		vertex_layout.EXTRAS_BINDING,
		true
	end

	if dedupe then
		self.mesh = Mesh.NewDeduped(
			VERTEX_ATTRIBUTES,
			core,
			indices,
			index_type,
			index_count,
			nil,
			shared and uniform or extras,
			create_extras
		)
	else
		self.mesh = Mesh.New(VERTEX_ATTRIBUTES, core, indices, index_type, index_count, nil, mode)
		self.mesh:SetExtras(create_extras())
	end
end

local function count_off_face_normal(n, fx, fy, fz, face_length, off, total)
	local normal_length = math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2])

	if normal_length <= 0 then return off, total end

	if math.abs(n[0] * fx + n[1] * fy + n[2] * fz) < 0.25 * face_length * normal_length then
		off = off + 1
	end

	return off, total + 1
end

function Polygon3D:UploadVertexArray(
	vertices,
	vertex_count,
	indices,
	index_count,
	keep_packed,
	mode,
	aabb,
	index_type,
	split
)
	if not aabb then
		aabb = AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge)

		for i = 0, vertex_count - 1 do
			local position = vertices[i].position
			local x, y, z = position[0], position[1], position[2]

			if x < aabb.min_x then aabb.min_x = x end

			if y < aabb.min_y then aabb.min_y = y end

			if z < aabb.min_z then aabb.min_z = z end

			if x > aabb.max_x then aabb.max_x = x end

			if y > aabb.max_y then aabb.max_y = y end

			if z > aabb.max_z then aabb.max_z = z end
		end
	end

	self:SetAABB(aabb)
	self.indices = nil
	self.indices_base = nil

	if not mode and indices and index_count >= 3 then
		local step = math.max(1, math.floor(index_count / 3 / 1024)) * 3
		local off, total = 0, 0

		for i = 0, index_count - 3, step do
			local a, b, c = vertices[indices[i]], vertices[indices[i + 1]], vertices[indices[i + 2]]
			local ap, bp, cp = a.position, b.position, c.position
			local x1, y1, z1 = bp[0] - ap[0], bp[1] - ap[1], bp[2] - ap[2]
			local x2, y2, z2 = cp[0] - ap[0], cp[1] - ap[1], cp[2] - ap[2]
			local fx, fy, fz = y1 * z2 - z1 * y2, z1 * x2 - x1 * z2, x1 * y2 - y1 * x2
			local face_length = math.sqrt(fx * fx + fy * fy + fz * fz)

			if face_length > 1e-12 then
				off, total = count_off_face_normal(a.normal, fx, fy, fz, face_length, off, total)
				off, total = count_off_face_normal(b.normal, fx, fy, fz, face_length, off, total)
				off, total = count_off_face_normal(c.normal, fx, fy, fz, face_length, off, total)
			end
		end

		self.normals_off_faces = total > 0 and off / total or nil
	end

	if keep_packed then
		self.packed = {
			vertices = vertices,
			vertex_count = vertex_count,
			indices = indices,
			index_count = index_count,
		}
	end

	if Mesh then
		build_mesh(
			self,
			vertices,
			vertex_count,
			indices,
			index_type or (vertex_count > 65535 and "uint32_t" or "uint16_t"),
			index_count,
			mode,
			not mode,
			split
		)
	end
end

function Polygon3D:AppendClusterVertices(vertices, vertex_count, indices, index_count)
	local index_type = ffi.sizeof(indices) / index_count == 4 and "uint32_t" or "uint16_t"

	if index_type == "uint16_t" and vertex_count > 65535 then
		index_type = "uint32_t"
		local wide = ffi.new("uint32_t[?]", index_count)

		for i = 0, index_count - 1 do
			wide[i] = indices[i]
		end

		indices = wide
	end

	build_mesh(self, vertices, vertex_count, indices, index_type, index_count, nil, true)
end

-- draws vertices that a gpu pass writes into vertex_buffer (core layout, kept by the caller), every vertex with the
-- same extras (a vertex_layout.GetUniformExtras string)
function Polygon3D:UseVertexBuffer(vertex_buffer, index_buffer, aabb, uniform_extras)
	self:SetAABB(aabb)
	self.indices = nil
	self.mesh = Mesh.FromVertexBuffer(vertex_buffer, index_buffer, "gpu vertices")
	self.mesh:SetExtras(
		vertex_extras.GetShared(uniform_extras, vertex_buffer:GetVertexCount()),
		vertex_layout.EXTRAS_BINDING,
		false
	)
end

-- vertices beyond vertex_count stay as they are
function Polygon3D:UpdateVertexArray(vertices, vertex_count)
	local mesh = self.mesh
	assert(
		mesh.extras_owned,
		"UpdateVertexArray needs a Dynamic polygon: its extras buffer is shared"
	)
	vertex_layout.SplitInto(vertices, vertex_count, mesh.vertex_buffer.data, mesh.extras.data)
	mesh.vertex_buffer:Upload(vertex_count)
	mesh.extras:Upload(vertex_count)
end

local CHAIN_FIELDS = {"chain_mid", "chain_tip"}

function Polygon3D:GetVertices()
	local packed = self.packed

	if packed then
		self.packed = nil
		local vertices = {}
		local packed_vertices = packed.vertices

		for i = 1, packed.vertex_count do
			local v = packed_vertices[i - 1]
			local vertex = {
				pos = Vec3(v.position[0], v.position[1], v.position[2]),
				normal = Vec3(v.normal[0], v.normal[1], v.normal[2]),
				uv = Vec2(v.uv[0], v.uv[1]),
				tangent = {x = v.tangent[0], y = v.tangent[1], z = v.tangent[2], w = v.tangent[3]},
				texture_blend = v.texture_blend,
			}
			local color = v.vertex_color

			if color[0] ~= 0 or color[1] ~= 0 or color[2] ~= 0 or color[3] ~= 0 then
				vertex.vertex_color = {r = color[0], g = color[1], b = color[2], a = color[3]}
			end

			local pivot = v.pivot

			if pivot[0] ~= 0 or pivot[1] ~= 0 or pivot[2] ~= 0 or pivot[3] ~= 0 then
				vertex.pivot = {x = pivot[0], y = pivot[1], z = pivot[2], w = pivot[3]}
			end

			for field = 1, #CHAIN_FIELDS do
				local name = CHAIN_FIELDS[field]
				local point = v[name]

				if point[0] ~= 0 or point[1] ~= 0 or point[2] ~= 0 then
					vertex[name] = {x = point[0], y = point[1], z = point[2]}
				end
			end

			vertices[i] = vertex
		end

		if packed.indices then
			local indices = {}

			for i = 1, packed.index_count do
				indices[i] = packed.indices[i - 1] + 1
			end

			self.indices = indices
			self.indices_base = 1
		end

		self.Vertices = vertices
		self.i = packed.vertex_count + 1
	end

	return self.Vertices
end

function Polygon3D:GetVertexCount()
	local packed = self.packed

	if packed then return packed.vertex_count end

	return #self.Vertices
end

function Polygon3D:GetVertexPosition(i)
	local packed = self.packed

	if packed then
		local position = packed.vertices[i - 1].position
		return position[0], position[1], position[2]
	end

	local pos = self.Vertices[i].pos
	return pos.x, pos.y, pos.z
end

-- without keep_inside the triangles that lie wholly inside the box are removed, with it only the ones that touch it stay
function Polygon3D:ClipToWorldAABB(world_matrix, aabb, keep_inside)
	local inside = {}
	local any_inside = false

	for i = 1, self:GetVertexCount() do
		local x, y, z = world_matrix:TransformVectorUnpacked(self:GetVertexPosition(i))
		inside[i] = x >= aabb.min_x and
			x <= aabb.max_x and
			y >= aabb.min_y and
			y <= aabb.max_y and
			z >= aabb.min_z and
			z <= aabb.max_z
		any_inside = any_inside or inside[i]
	end

	if not any_inside then
		if keep_inside then return nil end

		return self
	end

	local vertices = self:GetVertices()
	local indices = self.indices
	local copy = Polygon3D.New()
	local removed = 0

	for i = 1, #indices - 2, 3 do
		local a, b, c = indices[i], indices[i + 1], indices[i + 2]
		local dropped

		if keep_inside then
			dropped = not (inside[a] or inside[b] or inside[c])
		else
			dropped = inside[a] and inside[b] and inside[c]
		end

		if dropped then
			removed = removed + 1
		else
			copy:AddVertex(vertices[a])
			copy:AddVertex(vertices[b])
			copy:AddVertex(vertices[c])
		end
	end

	if removed == 0 then return self end

	if copy.i == 1 then return nil end

	copy:SetMaterialSlot(self.MaterialSlot)
	copy:SetLODLevel(self.LODLevel)
	copy:SetLODDistance(self.LODDistance)
	copy:SetLODBillboard(self.LODBillboard)
	copy:SetLODKeep(self.LODKeep)
	copy:SetKeepDetail(self.KeepDetail)
	copy:Upload()
	return copy
end

do
	local function lerp_field(a, b, t)
		if type(a) == "number" or type(a) == "cdata" then return a + (b - a) * t end

		if type(a) ~= "table" then return a end

		local out = {}

		for key, value in pairs(a) do
			local other = b[key]

			if type(value) == "number" and type(other) == "number" then
				out[key] = value + (other - value) * t
			else
				out[key] = value
			end
		end

		return out
	end

	-- the skin of the mesh being clipped: its vertices carry skin_index, the ones made where a plane cuts an
	-- edge carry skin_weights (bone to weight) blended from the two ends
	local clip_skin

	local function get_skin_weights(vertex)
		if vertex.skin_weights then return vertex.skin_weights end

		local out = {}
		local first = vertex.skin_index * 4

		for k = first, first + 3 do
			local weight = clip_skin.BoneWeights[k]

			if weight > 0 then
				local bone = clip_skin.BoneIndices[k]
				out[bone] = (out[bone] or 0) + weight
			end
		end

		return out
	end

	-- the vertices of the mesh being clipped that one is made of, by index from 0, with how much of each
	local function get_origins(vertex)
		return vertex.clip_origins or {[vertex.skin_index] = 1}
	end

	local function mix_shares(a, b, t)
		local out = {}

		for key, share in pairs(a) do
			out[key] = share * (1 - t)
		end

		for key, share in pairs(b) do
			out[key] = (out[key] or 0) + share * t
		end

		return out
	end

	local function interpolate(a, b, t)
		local out = {}

		for key, value in pairs(a) do
			local other = b[key]
			out[key] = other == nil and value or lerp_field(value, other, t)
		end

		if out.normal then out.normal = out.normal:GetNormalized() end

		if clip_skin then
			out.skin_index = nil
			out.skin_weights = mix_shares(get_skin_weights(a), get_skin_weights(b), t)
			out.clip_origins = mix_shares(get_origins(a), get_origins(b), t)
		end

		return out
	end

	-- the skin of a clipped mesh: for each of its vertices the four bones that weigh most
	local function build_skin(vertices, polygon)
		local count = #vertices
		local origins, shares = ffi.new("int32_t[?]", count * 4), ffi.new("float[?]", count * 4)
		local indices = ffi.new(ffi.typeof(clip_skin.BoneIndices), count * 4)
		local weights = ffi.new("float[?]", count * 4)

		for i, vertex in ipairs(vertices) do
			local sorted = {}

			for bone, weight in pairs(get_skin_weights(vertex)) do
				sorted[#sorted + 1] = {bone, weight}
			end

			table.sort(sorted, function(x, y)
				return x[2] > y[2]
			end)

			local total = 0

			for k = 1, math.min(#sorted, 4) do
				total = total + sorted[k][2]
			end

			for k = 1, math.min(#sorted, 4) do
				indices[(i - 1) * 4 + k - 1] = sorted[k][1]
				weights[(i - 1) * 4 + k - 1] = total > 0 and sorted[k][2] / total or 0
			end

			if total == 0 then weights[(i - 1) * 4] = 1 end

			sorted, total = {}, 0

			for index, share in pairs(get_origins(vertex)) do
				sorted[#sorted + 1] = {index, share}
			end

			table.sort(sorted, function(x, y)
				return x[2] > y[2]
			end)

			for k = 1, math.min(#sorted, 4) do
				total = total + sorted[k][2]
			end

			for k = 1, math.min(#sorted, 4) do
				origins[(i - 1) * 4 + k - 1] = sorted[k][1]
				shares[(i - 1) * 4 + k - 1] = sorted[k][2] / total
			end
		end

		return {
			BoneIndices = indices,
			BoneWeights = weights,
			Flexes = {},
			-- the mesh it was cut from, and up to four vertices of that for each of its own, the first with the largest share
			ClippedFrom = {Polygon = polygon, Indices = origins, Shares = shares},
		}
	end

	local function clip_polygon(polygon, plane)
		local nx, ny, nz, d = plane[1], plane[2], plane[3], plane[4]
		local out = {}
		local count = #polygon

		for i = 1, count do
			local a = polygon[i]
			local b = polygon[i % count + 1]
			local pa, pb = a.clip_pos or a.pos, b.clip_pos or b.pos
			local da = pa.x * nx + pa.y * ny + pa.z * nz - d
			local db = pb.x * nx + pb.y * ny + pb.z * nz - d

			if da >= 0 then out[#out + 1] = a end

			if (da >= 0) ~= (db >= 0) then
				out[#out + 1] = interpolate(a, b, da / (da - db))
			end
		end

		return out
	end

	-- planes are {x, y, z, d} in mesh space; the side where dot(normal, position) >= d is kept and crossing triangles are split.
	-- A skinned mesh stays skinned, without its flexes. It is cut as it is bound or, with skin_matrices (twelve
	-- floats a bone, as a rig has them), where those put its vertices: the planes then cut the model as it is posed.
	-- With flip the triangles of the new mesh face the other way
	function Polygon3D:ClipToPlanes(planes, skin_matrices, flip)
		local vertices = self:GetVertices()
		clip_skin = self.Skin

		if clip_skin then
			for i, vertex in ipairs(vertices) do
				vertex.skin_index = i - 1

				if skin_matrices then
					local x, y, z = vertex.pos.x, vertex.pos.y, vertex.pos.z
					local px, py, pz = 0, 0, 0

					for k = (i - 1) * 4, (i - 1) * 4 + 3 do
						local weight = clip_skin.BoneWeights[k]

						if weight > 0 then
							local o = clip_skin.BoneIndices[k] * 12
							local m = skin_matrices
							px = px + (m[o] * x + m[o + 1] * y + m[o + 2] * z + m[o + 3]) * weight
							py = py + (m[o + 4] * x + m[o + 5] * y + m[o + 6] * z + m[o + 7]) * weight
							pz = pz + (m[o + 8] * x + m[o + 9] * y + m[o + 10] * z + m[o + 11]) * weight
						end
					end

					vertex.clip_pos = Vec3(px, py, pz)
				end
			end
		end

		local indices = self.indices
		local copy = Polygon3D.New()
		local changed = false
		local triangle_count = indices and #indices / 3 or #vertices / 3

		for triangle = 0, triangle_count - 1 do
			local base = triangle * 3
			local polygon = indices and
				{
					vertices[indices[base + 1]],
					vertices[indices[base + 2]],
					vertices[indices[base + 3]],
				} or
				{vertices[base + 1], vertices[base + 2], vertices[base + 3]}

			for _, plane in ipairs(planes) do
				local clipped = clip_polygon(polygon, plane)

				if
					#clipped ~= 3 or
					clipped[1] ~= polygon[1] or
					clipped[2] ~= polygon[2] or
					clipped[3] ~= polygon[3]
				then
					changed = true
				end

				polygon = clipped

				if #polygon < 3 then break end
			end

			for i = 2, #polygon - 1 do
				copy:AddVertex(polygon[1])
				copy:AddVertex(polygon[flip and i + 1 or i])
				copy:AddVertex(polygon[flip and i or i + 1])
			end
		end

		if not changed and not flip then
			clip_skin = nil
			return self
		end

		if copy.i == 1 then
			clip_skin = nil
			return nil
		end

		if clip_skin then
			copy.Skin = build_skin(copy.Vertices, self)
			clip_skin = nil
		end

		copy:SetMaterialSlot(self.MaterialSlot)
		copy:SetLODLevel(self.LODLevel)
		copy:SetLODDistance(self.LODDistance)
		copy:SetLODBillboard(self.LODBillboard)
		copy:SetLODKeep(self.LODKeep)
		copy:SetKeepDetail(self.KeepDetail)
		copy:Upload()
		return copy
	end
end

function Polygon3D:GetIndices()
	self:GetVertices()
	return self.indices
end

local function pack_vertices(polygon, vertex_count)
	local vertices = VertexType(vertex_count)

	for i = 1, vertex_count do
		local v = polygon.Vertices[i]
		local idx = i - 1

		if v.pos then
			vertices[idx].position[0] = v.pos.x or v.pos[1] or 0
			vertices[idx].position[1] = v.pos.y or v.pos[2] or 0
			vertices[idx].position[2] = v.pos.z or v.pos[3] or 0
		end

		if v.normal then
			vertices[idx].normal[0] = v.normal.x or v.normal[1] or 0
			vertices[idx].normal[1] = v.normal.y or v.normal[2] or 0
			vertices[idx].normal[2] = v.normal.z or v.normal[3] or 0
		else
			vertices[idx].normal[0] = 0
			vertices[idx].normal[1] = 0
			vertices[idx].normal[2] = 1
		end

		if v.uv then
			vertices[idx].uv[0] = v.uv.x or v.uv[1] or 0
			vertices[idx].uv[1] = v.uv.y or v.uv[2] or 0
		end

		if v.tangent then
			vertices[idx].tangent[0] = v.tangent.x or v.tangent[1] or 0
			vertices[idx].tangent[1] = v.tangent.y or v.tangent[2] or 0
			vertices[idx].tangent[2] = v.tangent.z or v.tangent[3] or 0
			vertices[idx].tangent[3] = v.tangent.w or v.tangent[4] or 1
		else
			vertices[idx].tangent[0] = 0
			vertices[idx].tangent[1] = 0
			vertices[idx].tangent[2] = 0
			vertices[idx].tangent[3] = 1
		end

		vertices[idx].texture_blend = v.texture_blend or 0
		local vertex_color = v.vertex_color or v.color

		if vertex_color then
			vertices[idx].vertex_color[0] = vertex_color.r or vertex_color[1] or 0
			vertices[idx].vertex_color[1] = vertex_color.g or vertex_color[2] or 0
			vertices[idx].vertex_color[2] = vertex_color.b or vertex_color[3] or 0
			vertices[idx].vertex_color[3] = vertex_color.a or vertex_color[4] or 0
		else
			vertices[idx].vertex_color[0] = 0
			vertices[idx].vertex_color[1] = 0
			vertices[idx].vertex_color[2] = 0
			vertices[idx].vertex_color[3] = 0
		end

		local pivot = v.pivot

		if pivot then
			vertices[idx].pivot[0] = pivot.x or pivot[1] or 0
			vertices[idx].pivot[1] = pivot.y or pivot[2] or 0
			vertices[idx].pivot[2] = pivot.z or pivot[3] or 0
			vertices[idx].pivot[3] = pivot.w or pivot[4] or 1
		else
			vertices[idx].pivot[0] = 0
			vertices[idx].pivot[1] = 0
			vertices[idx].pivot[2] = 0
			vertices[idx].pivot[3] = 0
		end

		for field = 1, #CHAIN_FIELDS do
			local name = CHAIN_FIELDS[field]
			local point = v[name]
			local out = vertices[idx][name]

			if point then
				out[0] = point.x or point[1] or 0
				out[1] = point.y or point[2] or 0
				out[2] = point.z or point[3] or 0
			else
				out[0] = 0
				out[1] = 0
				out[2] = 0
			end
		end
	end

	return vertices
end

function Polygon3D:PackVertices()
	local vertex_count = #self.Vertices

	if vertex_count == 0 then return end

	self:BuildBoundingBox()

	if not self.Vertices[1].uv then self:BuildUVsPlanar() end

	if not self.Vertices[1].normal then self:BuildNormals() end

	if not self.Vertices[1].tangent then self:BuildTangents() end

	return pack_vertices(self, vertex_count), vertex_count
end

function Polygon3D:Upload(indices, keep_packed)
	self.indices = indices
	self.indices_base = indices and type(indices) == "table" and 1 or nil

	if indices and type(indices) == "table" then
		local gpu_indices = {}

		for i = 1, #indices do
			gpu_indices[i] = indices[i] - 1
		end

		indices = gpu_indices
	end

	local vertices, vertex_count = self:PackVertices()

	if not vertices then return end

	if keep_packed then
		assert(not indices, "Upload keeps only non indexed vertices packed")
		self.packed = {vertices = vertices, vertex_count = vertex_count, index_count = 0}
		self.Vertices = {}
	end

	local index_type = "uint16_t"

	if vertex_count > 65535 then index_type = "uint32_t" end

	local index_count

	if indices then
		index_count = #indices
		indices = IndexBuffer.IndicesToArray(indices, index_type)
	end

	if Mesh then
		build_mesh(
			self,
			vertices,
			vertex_count,
			indices,
			index_type,
			index_count,
			nil,
			not self.Dynamic
		)
	end
end

function Polygon3D:UpdateVertices()
	local mesh = self.mesh
	local vertex_count = #self.Vertices

	if not mesh or mesh.vertex_buffer:GetVertexCount() ~= vertex_count then
		return false
	end

	self:BuildBoundingBox()
	local core, extras = vertex_layout.Split(pack_vertices(self, vertex_count), vertex_count, true)
	local vertex_buffer = mesh.vertex_buffer
	ffi.copy(vertex_buffer.data, core, vertex_buffer.byte_size)
	vertex_buffer:Upload()
	ffi.copy(mesh.extras.data, extras, mesh.extras.byte_size)
	mesh.extras:Upload()
	mesh:ForgetContent()
	return true
end

function Polygon3D:CloneDynamic(vertex_buffer)
	local clone = Polygon3D.New()
	clone:SetAABB(self.AABB)
	clone:SetBendHeight(self.BendHeight)
	clone:SetRootChain(self.RootChain)
	clone:SetMaterialSlot(self.MaterialSlot)
	clone:SetLODLevel(self.LODLevel)
	clone:SetLODDistance(self.LODDistance)
	clone:SetLODBillboard(self.LODBillboard)
	clone:SetLODKeep(self.LODKeep)
	clone:SetKeepDetail(self.KeepDetail)
	clone.indices = self.indices
	clone.indices_base = self.indices_base
	clone.Skin = self.Skin
	clone.SkinSource = self
	clone.Dynamic = true
	clone.mesh = self.mesh:CloneDynamic(vertex_buffer)

	if not vertex_buffer then
		local dynamic = clone.mesh.vertex_buffer
		local count = dynamic:GetVertexCount()
		-- the fourth of each is how much it is pressed together (skinning.lua), 8 bits for each of four directions
		local positions = ffi.new("float[?]", count * 4)

		for i = 0, count - 1 do
			ffi.copy(positions + i * 4, dynamic.data + i * dynamic.stride, 12)
		end

		dynamic.previous_positions = render.CreateBuffer{
			byte_size = count * 16,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			data = positions,
			label = "skinned previous positions",
		}
	end

	return clone
end

function Polygon3D:Draw()
	local mesh = self.mesh

	if not mesh:IsValid() then return end

	mesh:Draw()
end

do
	function Polygon3D:BuildBoundingBox()
		self:SetAABB(AABB(math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge))

		for _, vtx in ipairs(self.Vertices) do
			if vtx and vtx.pos then self.AABB:ExpandVec3(vtx.pos) end
		end
	end

	function Polygon3D:BuildUVsPlanar(scale, axis)
		scale = scale or 1
		axis = axis or "auto"

		for _, vertex in ipairs(self.Vertices) do
			local u, v

			if axis == "auto" then
				local n = vertex.normal or Vec3(0, 1, 0)
				local absX, absY, absZ = math.abs(n.x), math.abs(n.y), math.abs(n.z)

				if absY >= absX and absY >= absZ then
					u, v = vertex.pos.x, vertex.pos.z
				elseif absX >= absZ then
					u, v = vertex.pos.z, vertex.pos.y
				else
					u, v = vertex.pos.x, vertex.pos.y
				end
			elseif axis == "x" then
				u, v = vertex.pos.z, vertex.pos.y
			elseif axis == "y" then
				u, v = vertex.pos.x, vertex.pos.z
			else
				u, v = vertex.pos.x, vertex.pos.y
			end

			vertex.uv = Vec2(u * scale, v * scale)
		end
	end

	function Polygon3D:BuildUVsBox(scale)
		scale = scale or 1

		if not self.Vertices[1].normal then self:BuildNormals() end

		local indices = self.indices or {}

		if not self.indices then
			for i = 1, #self.Vertices do
				indices[i] = i
			end
		end

		for i = 1, #indices - 2, 3 do
			local ai = indices[i + 0]
			local bi = indices[i + 1]
			local ci = indices[i + 2]
			local a = self.Vertices[ai]
			local b = self.Vertices[bi]
			local c = self.Vertices[ci]
			local edge1 = b.pos - a.pos
			local edge2 = c.pos - a.pos
			local faceNormal = edge1:Cross(edge2):Normalize()
			local absX = math.abs(faceNormal.x)
			local absY = math.abs(faceNormal.y)
			local absZ = math.abs(faceNormal.z)

			for _, idx in ipairs({ai, bi, ci}) do
				local v = self.Vertices[idx]
				local u, vCoord

				if absY >= absX and absY >= absZ then
					u, vCoord = v.pos.x, v.pos.z
				elseif absX >= absZ then
					u, vCoord = v.pos.z, v.pos.y
				else
					u, vCoord = v.pos.x, v.pos.y
				end

				v.uv = Vec2(u * scale, vCoord * scale)
			end
		end
	end

	function Polygon3D:BuildNormals(flipped)
		local indices = self.indices or {}

		if not self.indices then
			for i = 1, #self.Vertices do
				indices[i] = i
			end
		end

		for i = 1, #indices - 2, 3 do
			local a = self.Vertices[indices[i + 0]]
			local b = self.Vertices[indices[i + 1]]
			local c = self.Vertices[indices[i + 2]]

			if a and b and c then
				local normal

				if flipped then
					normal = (c.pos - a.pos):Cross(b.pos - a.pos):GetNormalized()
				else
					normal = (b.pos - a.pos):Cross(c.pos - a.pos):GetNormalized()
				end

				a.normal = normal
				b.normal = normal
				c.normal = normal
			end
		end
	end

	local function triangle_tangents(a, b, c, epsilon)
		local x1 = b.pos.x - a.pos.x
		local x2 = c.pos.x - a.pos.x
		local y1 = b.pos.y - a.pos.y
		local y2 = c.pos.y - a.pos.y
		local z1 = b.pos.z - a.pos.z
		local z2 = c.pos.z - a.pos.z
		local s1 = b.uv.x - a.uv.x
		local s2 = c.uv.x - a.uv.x
		local t1 = b.uv.y - a.uv.y
		local t2 = c.uv.y - a.uv.y
		local denom = (s1 * t2 - s2 * t1)

		if not (math.abs(denom) > epsilon) then return nil end

		local r = 1 / denom
		return (t2 * x1 - t1 * x2) * r,
		(t2 * y1 - t1 * y2) * r,
		(t2 * z1 - t1 * z2) * r,
		(s1 * x2 - s2 * x1) * r,
		(s1 * y2 - s2 * y1) * r,
		(s1 * z2 - s2 * z1) * r
	end

	local function accumulate_direction(directions, index, x, y, z)
		local sum = directions[index]

		if sum then
			sum.x = sum.x + x
			sum.y = sum.y + y
			sum.z = sum.z + z
		else
			directions[index] = Vec3(x, y, z)
		end
	end

	function Polygon3D:BuildTangents(first, last)
		local tan1 = {}
		local tan2 = {}
		local tangent_epsilon = 1e-9
		first = first or 1
		last = last or #self.Vertices
		local indices = self.indices
		local from, to = 1, indices and #indices or 0

		if not indices then
			indices = {}
			from, to = first, last

			for i = first, last do
				indices[i] = i
			end
		end

		for i = from, to - 2, 3 do
			local ai = indices[i + 0]
			local bi = indices[i + 1]
			local ci = indices[i + 2]
			local a = self.Vertices[ai]
			local b = self.Vertices[bi]
			local c = self.Vertices[ci]

			if a and b and c and a.uv and b.uv and c.uv then
				local sx, sy, sz, tx, ty, tz = triangle_tangents(a, b, c, tangent_epsilon)

				if sx then
					accumulate_direction(tan1, ai, sx, sy, sz)
					accumulate_direction(tan1, bi, sx, sy, sz)
					accumulate_direction(tan1, ci, sx, sy, sz)
					accumulate_direction(tan2, ai, tx, ty, tz)
					accumulate_direction(tan2, bi, tx, ty, tz)
					accumulate_direction(tan2, ci, tx, ty, tz)
				end
			end
		end

		for i = first, last do
			local vertex = self.Vertices[i]

			if not vertex.tangent and vertex.normal then
				local normal = vertex.normal:GetNormalized()
				local tangent = tan1[i]
				local bitangent = tan2[i]

				if tangent then tangent = tangent - normal * normal:GetDot(tangent) end

				if not tangent or tangent:GetLengthSquared() <= tangent_epsilon then
					local projected_bitangent = bitangent and (bitangent - normal * normal:GetDot(bitangent)) or nil

					if projected_bitangent and projected_bitangent:GetLengthSquared() > tangent_epsilon then
						tangent = projected_bitangent:GetCross(normal)
					end
				end

				if not tangent or tangent:GetLengthSquared() <= tangent_epsilon then
					local reference = math.abs(normal.y) < 0.999 and Vec3(0, 1, 0) or Vec3(1, 0, 0)
					tangent = reference:GetCross(normal)
				end

				tangent = tangent:GetNormalized()
				local handedness = 1

				if bitangent and bitangent:GetLengthSquared() > tangent_epsilon then
					if normal:GetCross(tangent):GetDot(bitangent) < 0 then handedness = -1 end
				end

				vertex.tangent = {
					x = tangent.x,
					y = tangent.y,
					z = tangent.z,
					w = handedness,
				}
			end
		end
	end

	function Polygon3D:IterateFaces(cb)
		local indices = self.indices or {}

		if not self.indices then
			for i = 1, #self.Vertices do
				indices[i] = i
			end
		end

		for i = 1, #indices - 2, 3 do
			local ai = indices[i + 0]
			local bi = indices[i + 1]
			local ci = indices[i + 2]
			cb(self.Vertices[ai], self.Vertices[bi], self.Vertices[ci])
		end
	end

	function Polygon3D:SmoothNormals()
		local temp = {}
		local i = 1

		for _, vertex in ipairs(self.Vertices) do
			local x, y, z = vertex.pos.x, vertex.pos.y, vertex.pos.z
			temp[x] = temp[x] or {}
			temp[x][y] = temp[x][y] or {}
			temp[x][y][z] = temp[x][y][z] or {}
			temp[x][y][z][i] = vertex
			i = i + 1
		end

		for _, x in pairs(temp) do
			for _, y in pairs(x) do
				for _, z in pairs(y) do
					local normal = Vec3(0)

					for _, vertex in pairs(z) do
						normal = normal + vertex.normal
					end

					normal:Normalize()

					for _, vertex in pairs(z) do
						vertex.normal = normal
					end

					tasks.Wait()
				end
			end
		end
	end

	function Polygon3D:LoadObj(data, generate_normals)
		local positions = {}
		local texcoords = {}
		local normals = {}
		local output = {}
		local lines = {}
		local i = 1

		for line in data:gmatch("(.-)\n") do
			local parts = line:gsub("%s+", " "):trim():split(" ")
			list.insert(lines, parts)
			tasks.ReportProgress("inserting lines", math.huge)
			tasks.Wait()
			i = i + 1
		end

		local vert_count = #lines

		for _, parts in pairs(lines) do
			if parts[1] == "v" and #parts >= 4 then
				list.insert(positions, Vec3(tonumber(parts[2]), tonumber(parts[3]), tonumber(parts[4])))
			elseif parts[1] == "vt" and #parts >= 3 then
				list.insert(texcoords, Vec2(tonumber(parts[2]), tonumber(parts[3])))
			elseif not generate_normals and parts[1] == "vn" and #parts >= 4 then
				list.insert(
					normals,
					Vec3(tonumber(parts[2]), tonumber(parts[3]), tonumber(parts[4])):GetNormalized()
				)
			end

			self:ReportProgress("parsing lines", vert_count)
			self:Wait()
		end

		for _, parts in pairs(lines) do
			if parts[1] == "f" and #parts > 3 then
				local first, previous

				for i = 2, #parts do
					local current = parts[i]:split("/")

					if i == 2 then first = current end

					if i >= 4 then
						local v1, v2, v3 = {}, {}, {}
						v1.pos_index = tonumber(first[1])
						v2.pos_index = tonumber(current[1])
						v3.pos_index = tonumber(previous[1])
						v1.pos = positions[tonumber(first[1])]
						v2.pos = positions[tonumber(current[1])]
						v3.pos = positions[tonumber(previous[1])]

						if #texcoords > 0 then
							v1.uv = texcoords[tonumber(first[2])]
							v2.uv = texcoords[tonumber(current[2])]
							v3.uv = texcoords[tonumber(previous[2])]
						end

						if #normals > 0 then
							v1.normal = normals[tonumber(first[3])]
							v2.normal = normals[tonumber(current[3])]
							v3.normal = normals[tonumber(previous[3])]
						end

						list.insert(output, v1)
						list.insert(output, v2)
						list.insert(output, v3)
					end

					previous = current
				end
			end

			tasks.ReportProgress("solving indices", vert_count)
			tasks.Wait()
		end

		if generate_normals then
			local vertex_normals = {}
			local count = #output / 3

			for i = 1, count do
				local a, b, c = output[1 + (i - 1) * 3 + 0],
				output[1 + (i - 1) * 3 + 1],
				output[1 + (i - 1) * 3 + 2]
				local normal = (b.pos - a.pos):Cross(c.pos - a.pos):GetNormalized()
				vertex_normals[a.pos_index] = vertex_normals[a.pos_index] or Vec3()
				vertex_normals[a.pos_index] = (vertex_normals[a.pos_index] + normal)
				vertex_normals[b.pos_index] = vertex_normals[b.pos_index] or Vec3()
				vertex_normals[b.pos_index] = (vertex_normals[b.pos_index] + normal)
				vertex_normals[c.pos_index] = vertex_normals[c.pos_index] or Vec3()
				vertex_normals[c.pos_index] = (vertex_normals[c.pos_index] + normal)
				tasks.ReportProgress("generating normals", count)
				tasks.Wait()
			end

			local default_normal = Vec3(0, 0, -1)

			for i = 1, count do
				local n = vertex_normals[output[i].pos_index] or default_normal
				n:Normalize()
				normals[i] = n
				output[i].normal = n
				tasks.ReportProgress("smoothing normals", count)
				tasks.Wait()
			end
		end

		return output
	end
end

Polygon3D:Register()
return Polygon3D
