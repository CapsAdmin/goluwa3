local mtl_material = import("lua/crysis_loader/mtl_material.lua")
local cry_units = import("lua/crysis_loader/units.lua")
local vfs = import("goluwa/vfs.lua")
local file_path = import("goluwa/filesystem/path.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Buffer = import("goluwa/structs/buffer.lua")
local packed_mesh = import("goluwa/render3d/model/packed_mesh.lua")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local vegetation_pivots = import("goluwa/render3d/scatter/vegetation_pivots.lua")
local blob = import("goluwa/codecs/internal/blob.lua")
local file_source = import("goluwa/filesystem/file_source.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Texture = import("goluwa/render/texture.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local lod = import("goluwa/render3d/model/lod.lua")
local render = import("goluwa/render/render.lua")
local convex_hull = import("goluwa/physics/convex_hull.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local cry_physics = import("lua/codecs/cry_physics.lua")
local cgf = {}
cgf.FILE_TYPE_GEOMETRY = 0xFFFF0000
cgf.FILE_TYPE_ANIMATION = 0xFFFF0001
cgf.VERSION_744 = 0x744
cgf.VERSION_745 = 0x745
cgf.VERSION_MESH_COMPILED = 0x800
cgf.CHUNK_MESH = 0xCCCC0000
cgf.CHUNK_HELPER = 0xCCCC0001
cgf.CHUNK_NODE = 0xCCCC000B
cgf.CHUNK_MTL_NAME = 0xCCCC0014
cgf.CHUNK_EXPORT_FLAGS = 0xCCCC0015
cgf.CHUNK_DATA_STREAM = 0xCCCC0016
cgf.CHUNK_MESH_SUBSETS = 0xCCCC0017
cgf.CHUNK_MESH_PHYSICS_DATA = 0xCCCC0018
cgf.CHUNK_COMPILED_BONES = 0xACDC0000
cgf.CHUNK_COMPILED_INT_SKIN_VERTICES = 0xACDC0005
cgf.CHUNK_COMPILED_EXT_TO_INT_MAP = 0xACDC0006
cgf.MAX_SIBLING_LODS = 4

local function assert_old_cgf_version(version)
	if version ~= cgf.VERSION_744 and version ~= cgf.VERSION_745 then
		error(string.format("unsupported cgf version 0x%X", version))
	end
end

local function normalize_chunk_version(version)
	return bit.band(version, 0x7FFFFFFF)
end

local function get_chunk_entry_size(version)
	if version == cgf.VERSION_745 then return 20 end

	return 16
end

local function read_vec2(file)
	return Vec2(file:ReadFloat(), file:ReadFloat())
end

local function read_vec3(file)
	return Vec3(file:ReadFloat(), file:ReadFloat(), file:ReadFloat())
end

local function transform_direction(matrix, vec)
	local origin = matrix:TransformVector(Vec3(0, 0, 0))
	return (matrix:TransformVector(vec) - origin):GetNormalized()
end

local function chunk_body_offset(chunk)
	return chunk.offset + 16
end

local function infer_744_chunk_sizes(chunks, file_size, chunk_table_offset)
	local ordered = {}

	for i, chunk in ipairs(chunks) do
		ordered[i] = chunk
	end

	table.sort(ordered, function(a, b)
		return a.offset < b.offset
	end)

	for i, chunk in ipairs(ordered) do
		local next_offset = ordered[i + 1] and ordered[i + 1].offset or file_size

		if chunk_table_offset > chunk.offset and chunk_table_offset < next_offset then
			next_offset = chunk_table_offset
		end

		chunk.size = math.max(0, next_offset - chunk.offset)
	end
end

function cgf.ReadHeader(file)
	file:SetPosition(0)
	local signature = file:ReadString(8)

	if signature:sub(1, 6) ~= "CryTek" then error("not a CryTek chunk file") end

	local header = {
		signature = signature,
		file_type = file:ReadU32LE(),
		version = file:ReadU32LE(),
		chunk_table_offset = file:ReadU32LE(),
	}
	assert_old_cgf_version(header.version)
	return header
end

function cgf.ReadChunks(file, header)
	header = header or cgf.ReadHeader(file)
	file:PushPosition(header.chunk_table_offset)
	local chunk_count = file:ReadU32()
	local entry_size = get_chunk_entry_size(header.version)
	local chunks = {}

	for index = 1, chunk_count do
		local chunk = {
			index = index,
			type = file:ReadU32(),
			raw_version = file:ReadU32(),
			offset = file:ReadU32(),
			id = file:ReadU32(),
		}
		chunk.version = normalize_chunk_version(chunk.raw_version)

		if entry_size == 20 then chunk.size = file:ReadU32() end

		chunks[index] = chunk
	end

	file:PopPosition()

	if entry_size == 16 then
		infer_744_chunk_sizes(chunks, file:GetSize(), header.chunk_table_offset)
	end

	return chunks
end

function cgf.ReadChunkEmbeddedHeader(file, chunk)
	file:PushPosition(chunk.offset)
	local embedded = {
		type = file:ReadU32(),
		raw_version = file:ReadU32(),
		offset = file:ReadU32(),
		id = file:ReadU32(),
	}
	file:PopPosition()
	embedded.version = normalize_chunk_version(embedded.raw_version)
	return embedded
end

function cgf.Open(path)
	return cgf.Parse(assert(vfs.Open(path)))
end

function cgf.OpenData(data)
	return cgf.Parse(Buffer.New(data, #data))
end

function cgf.Parse(file)
	local header = cgf.ReadHeader(file)
	local chunks = cgf.ReadChunks(file, header)
	local chunks_by_id = {}

	for _, chunk in ipairs(chunks) do
		chunks_by_id[chunk.id] = chunk
	end

	return {
		file = file,
		header = header,
		chunks = chunks,
		chunks_by_id = chunks_by_id,
	}
end

function cgf.ReadMeshChunk(file, chunk)
	file:PushPosition(chunk_body_offset(chunk))
	local mesh = {
		chunk = chunk,
		flags = file:ReadI32(),
		flags2 = file:ReadI32(),
		num_vertices = file:ReadI32(),
		num_indices = file:ReadI32(),
		num_subsets = file:ReadI32(),
		subsets_chunk_id = file:ReadI32(),
		vertex_animation_chunk_id = file:ReadI32(),
		stream_chunk_ids = {},
		physics_data_chunk_ids = {},
	}

	for index = 1, 16 do
		mesh.stream_chunk_ids[index] = file:ReadI32()
	end

	for index = 1, 4 do
		mesh.physics_data_chunk_ids[index] = file:ReadI32()
	end

	mesh.bounds_min = read_vec3(file)
	mesh.bounds_max = read_vec3(file)
	mesh.tex_mapping_density = file:ReadFloat()
	file:PopPosition()
	return mesh
end

function cgf.ReadMeshSubsetsChunk(file, chunk)
	file:PushPosition(chunk_body_offset(chunk))
	local out = {
		chunk = chunk,
		flags = file:ReadI32(),
		count = file:ReadI32(),
		subsets = {},
	}
	file:Advance(8)

	for index = 1, out.count do
		out.subsets[index] = {
			first_index = file:ReadI32(),
			num_indices = file:ReadI32(),
			first_vertex = file:ReadI32(),
			num_vertices = file:ReadI32(),
			material_id = file:ReadI32(),
			radius = file:ReadFloat(),
			center = read_vec3(file),
		}
	end

	file:PopPosition()
	return out
end

local RIGID_COLOR = {r = 0, g = 0, b = 1, a = 1}

function cgf.ReadDataStreamChunk(file, chunk)
	file:PushPosition(chunk_body_offset(chunk))
	local stream = {
		chunk = chunk,
		flags = file:ReadI32(),
		stream_type = file:ReadI32(),
		count = file:ReadI32(),
		element_size = file:ReadI32(),
	}
	file:Advance(8)

	if stream.stream_type == 0 or stream.stream_type == 1 then
		stream.values = {}

		for index = 1, stream.count do
			stream.values[index] = read_vec3(file)
		end
	elseif stream.stream_type == 6 and stream.element_size == 16 then
		stream.values = {}

		for index = 1, stream.count do
			local tx, ty, tz, tw = file:ReadI16(), file:ReadI16(), file:ReadI16(), file:ReadI16()
			local bx, by, bz = file:ReadI16(), file:ReadI16(), file:ReadI16()
			file:Advance(2)
			local normal = Vec3(ty * bz - tz * by, tz * bx - tx * bz, tx * by - ty * bx)

			if tw < 0 then normal = -normal end

			stream.values[index] = normal:GetNormalized()
		end
	elseif stream.stream_type == 2 then
		stream.values = {}

		for index = 1, stream.count do
			stream.values[index] = read_vec2(file)
		end
	elseif stream.stream_type == 3 then
		stream.values = {}

		for index = 1, stream.count do
			stream.values[index] = {
				r = file:ReadByte() / 255,
				g = file:ReadByte() / 255,
				b = file:ReadByte() / 255,
				a = file:ReadByte() / 255,
			}
		end
	elseif stream.stream_type == 5 then
		stream.values = {}

		for index = 1, stream.count do
			stream.values[index] = file:ReadU16() + 1
		end
	else
		stream.values = false
	end

	file:PopPosition()
	return stream
end

function cgf.ReadPhysicsDataChunk(file, chunk)
	file:PushPosition(chunk_body_offset(chunk))
	local size = file:ReadI32()
	file:Advance(20)
	local data = file:ReadBytes(size)
	file:PopPosition()
	return data
end

function cgf.ReadMaterialNameChunk(file, chunk)
	file:PushPosition(chunk_body_offset(chunk))
	local material = {
		chunk = chunk,
		kind = file:ReadI32(),
		flags = file:ReadI32(),
		name = file:ReadString(128):remove_padding(),
	}
	file:PopPosition()
	return material
end

function cgf.ReadNodeChunk(file, chunk)
	file:PushPosition(chunk_body_offset(chunk))
	local node = {
		id = chunk.id,
		chunk = chunk,
		name = file:ReadString(64):remove_padding(),
		object_id = file:ReadI32(),
		parent_id = file:ReadI32(),
		num_children = file:ReadI32(),
		material_chunk_id = file:ReadI32(),
		is_group_head = file:ReadByte() ~= 0,
		is_group_member = file:ReadByte() ~= 0,
	}
	file:Advance(2)
	local tm = {}

	for i = 1, 16 do
		tm[i] = file:ReadFloat()
	end

	tm[4] = 0
	tm[8] = 0
	tm[12] = 0
	tm[13] = tm[13] * 0.01
	tm[14] = tm[14] * 0.01
	tm[15] = tm[15] * 0.01
	tm[16] = 1
	node.local_transform = Matrix44(unpack(tm))
	file:Advance((3 + 4 + 3) * 4)
	node.position_controller_id = file:ReadI32()
	node.rotation_controller_id = file:ReadI32()
	node.scale_controller_id = file:ReadI32()
	file:PopPosition()
	return node
end

do
	local BONE_SIZE = 584
	local BONES_OFFSET = 48

	function cgf.ReadCompiledBones(file, chunk)
		local bones = {}

		for index = 1, math.floor((chunk.size - BONES_OFFSET) / BONE_SIZE) do
			file:PushPosition(chunk.offset + BONES_OFFSET + (index - 1) * BONE_SIZE)
			local controller_id = file:ReadU32()
			-- the stored world to bone matrix is stale in some models (turtle.chr), it is derived from bone to world instead
			file:Advance(212 + 48)
			local bone_to_world = {}

			for i = 1, 12 do
				bone_to_world[i] = file:ReadFloat()
			end

			local name = file:ReadString(256):match("^[^%z]*")
			file:Advance(4)
			local parent_offset = file:ReadI32()
			file:PopPosition()
			local parent = parent_offset ~= 0 and index + parent_offset or nil
			assert(not parent or (parent >= 1 and parent < index), "cgf bone parent after child")
			bones[index] = {
				name = name,
				controller_id = controller_id,
				parent = parent,
				bone_to_world = bone_to_world,
			}
		end

		return bones
	end
end

function cgf.ReadSkin(parsed)
	local file = parsed.file
	local vertices_chunk, map_chunk

	for _, chunk in ipairs(parsed.chunks) do
		if chunk.type == cgf.CHUNK_COMPILED_INT_SKIN_VERTICES then
			vertices_chunk = chunk
		elseif chunk.type == cgf.CHUNK_COMPILED_EXT_TO_INT_MAP then
			map_chunk = chunk
		end
	end

	if not vertices_chunk or not map_chunk then return nil end

	local internal = {}
	file:PushPosition(vertices_chunk.offset + 48)

	for index = 1, math.floor((vertices_chunk.size - 48) / 64) do
		file:Advance(36)
		local b1, b2, b3, b4 = file:ReadU16(), file:ReadU16(), file:ReadU16(), file:ReadU16()
		internal[index] = {
			b1 + 1,
			b2 + 1,
			b3 + 1,
			b4 + 1,
			file:ReadFloat(),
			file:ReadFloat(),
			file:ReadFloat(),
			file:ReadFloat(),
		}
		file:Advance(4)
	end

	file:PopPosition()
	local skin = {}
	file:PushPosition(chunk_body_offset(map_chunk))

	for index = 1, math.floor((map_chunk.size - 16) / 2) do
		skin[index] = internal[file:ReadU16() + 1]
	end

	file:PopPosition()
	return skin
end

function cgf.GetNodeWorldTransform(nodes_by_id, node_id, cache, visiting)
	cache = cache or {}

	if cache[node_id] then return cache[node_id] end

	visiting = visiting or {}

	if visiting[node_id] then error("cgf node cycle at " .. tostring(node_id)) end

	local node = assert(nodes_by_id[node_id], "unknown cgf node " .. tostring(node_id))
	local local_transform = node.local_transform
	visiting[node_id] = true

	if node.parent_id and node.parent_id > -1 and nodes_by_id[node.parent_id] then
		cache[node_id] = cgf.GetNodeWorldTransform(nodes_by_id, node.parent_id, cache, visiting) * local_transform
	else
		cache[node_id] = local_transform
	end

	visiting[node_id] = nil
	return cache[node_id]
end

local function is_physics_proxy(name)
	name = name:lower()
	return name:find("physicsproxy", 1, true) or
		name:find("$collision", 1, true) or
		name:find("$physics_proxy", 1, true)
end

do
	local CAP_LATITUDES = {math.rad(30), math.rad(60)}
	local RING_SEGMENTS = 16
	local SIGNS = {-1, 1}

	local function to_engine(world_transform, x, y, z)
		return cry_units.ToEngine(Vec3(world_transform:TransformVectorUnpacked(x, y, z)))
	end

	local function add_hull(out, points)
		local min = Vec3(math.huge, math.huge, math.huge)
		local max = Vec3(-math.huge, -math.huge, -math.huge)

		for _, point in ipairs(points) do
			min.x, min.y, min.z = math.min(min.x, point.x), math.min(min.y, point.y), math.min(min.z, point.z)
			max.x, max.y, max.z = math.max(max.x, point.x), math.max(max.y, point.y), math.max(max.z, point.z)
		end

		local center = (min + max) * 0.5

		for i, point in ipairs(points) do
			points[i] = point - center
		end

		local hull = convex_hull.Normalize(points)

		if hull then out[#out + 1] = {ConvexHull = hull, Position = center} end
	end

	local function add_ring(points, world_transform, center, axis, u, v, offset, radius)
		for i = 0, RING_SEGMENTS - 1 do
			local angle = i / RING_SEGMENTS * math.pi * 2
			local c, s = math.cos(angle) * radius, math.sin(angle) * radius
			points[#points + 1] = to_engine(
				world_transform,
				center.x + axis.x * offset + u.x * c + v.x * s,
				center.y + axis.y * offset + u.y * c + v.y * s,
				center.z + axis.z * offset + u.z * c + v.z * s
			)
		end
	end

	function cgf.AddPhysicsGeometry(file, chunk, positions, indices, world_transform, out)
		local geometry = cry_physics.Decode(cgf.ReadPhysicsDataChunk(file, chunk), positions, indices)
		local kind = geometry.type
		local points = {}

		if kind == "box" then
			local b, size, center = geometry.basis, geometry.size, geometry.center

			for _, sx in ipairs(SIGNS) do
				for _, sy in ipairs(SIGNS) do
					for _, sz in ipairs(SIGNS) do
						local lx, ly, lz = sx * size.x, sy * size.y, sz * size.z
						local x, y, z = center.x + lx, center.y + ly, center.z + lz

						if geometry.oriented then
							x = center.x + b[1] * lx + b[4] * ly + b[7] * lz
							y = center.y + b[2] * lx + b[5] * ly + b[8] * lz
							z = center.z + b[3] * lx + b[6] * ly + b[9] * lz
						end

						points[#points + 1] = to_engine(world_transform, x, y, z)
					end
				end
			end

			add_hull(out, points)
		elseif kind == "sphere" then
			local center = geometry.center
			local position = to_engine(world_transform, center.x, center.y, center.z)
			local edge = to_engine(world_transform, center.x + geometry.radius, center.y, center.z)
			out[#out + 1] = {Shape = SphereShape.New(position:Distance(edge)), Position = position}
		elseif kind == "cylinder" or kind == "capsule" then
			local center, axis, radius = geometry.center, geometry.axis, geometry.radius
			local length = math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z)
			axis = {x = axis.x / length, y = axis.y / length, z = axis.z / length}
			local helper = math.abs(axis.x) < 0.9 and Vec3(1, 0, 0) or Vec3(0, 1, 0)
			local u = Vec3(axis.x, axis.y, axis.z):GetCross(helper):GetNormalized()
			local v = Vec3(axis.x, axis.y, axis.z):GetCross(u)

			for _, sign in ipairs(SIGNS) do
				local offset = geometry.half_height * sign
				add_ring(points, world_transform, center, axis, u, v, offset, radius)

				if kind == "capsule" then
					for _, latitude in ipairs(CAP_LATITUDES) do
						add_ring(
							points,
							world_transform,
							center,
							axis,
							u,
							v,
							offset + sign * radius * math.sin(latitude),
							radius * math.cos(latitude)
						)
					end

					points[#points + 1] = to_engine(
						world_transform,
						center.x + axis.x * (offset + sign * radius),
						center.y + axis.y * (offset + sign * radius),
						center.z + axis.z * (offset + sign * radius)
					)
				end
			end

			add_hull(out, points)
		else
			local vertices, source_indices = geometry.vertices, geometry.indices
			local remap = {}
			local polygon = not geometry.convex and Polygon3D.New() or nil
			local polygon_indices = {}

			for i = 1, #source_indices do
				local index = source_indices[i]
				local new_index = remap[index]

				if not new_index then
					local vertex = vertices[index]
					local point = to_engine(world_transform, vertex.x, vertex.y, vertex.z)
					points[#points + 1] = point
					new_index = #points
					remap[index] = new_index

					if polygon then polygon.Vertices[new_index] = {pos = point} end
				end

				polygon_indices[i] = new_index - 1
			end

			if not points[1] then return end

			if polygon then
				polygon.indices = polygon_indices
				polygon:BuildBoundingBox()
				out[#out + 1] = {Polygon3D = polygon}
			else
				add_hull(out, points)
			end
		end
	end
end

do
	local function count_facing(normals, face_normals, indices)
		local count = 0

		for index, face_normal in pairs(face_normals) do
			for corner = index, index + 2 do
				local normal = normals[indices[corner]]

				if normal and normal:Dot(face_normal) > 0.5 then count = count + 1 end
			end
		end

		return count
	end

	-- some compiled cgfs (cafe.cgf) carry a stream 1 that is rotated off its faces, others a tangent stream that is; keep whichever follows the geometry
	function cgf.PickVertexNormals(positions, indices, normals, tangent_normals)
		local face_normals = {}
		local corners = 0

		for index = 1, #indices - 2, 3 do
			local a = positions[indices[index]]
			local face_normal = (positions[indices[index + 1]] - a):Cross(positions[indices[index + 2]] - a)

			if face_normal:GetLength() > 1e-12 then
				face_normals[index] = face_normal:GetNormalized()
				corners = corners + 3
			end
		end

		local best, best_count = normals, count_facing(normals, face_normals, indices)
		local normals_bad = best_count * 2 < corners

		if tangent_normals then
			local count = count_facing(tangent_normals, face_normals, indices)

			if count > best_count then best, best_count = tangent_normals, count end
		end

		if best_count * 2 >= corners then return best, normals_bad end

		local accumulated = {}

		for index = 1, #indices - 2, 3 do
			local a = positions[indices[index]]
			local area_normal = (positions[indices[index + 1]] - a):Cross(positions[indices[index + 2]] - a)

			for corner = index, index + 2 do
				local vertex_index = indices[corner]
				accumulated[vertex_index] = (accumulated[vertex_index] or Vec3(0, 0, 0)) + area_normal
			end
		end

		for vertex_index, normal in pairs(accumulated) do
			accumulated[vertex_index] = normal:GetNormalized()
		end

		return accumulated, normals_bad
	end
end

function cgf.ExtractStaticMeshData(parsed, skip_physics, skip_visuals)
	local entries = {}
	local bad_normal_nodes = {}
	local physics = {}
	local has_physics = false
	local file = parsed.file
	local nodes_by_id = {}
	local materials_by_id = {}
	local node_order = {}

	for _, chunk in ipairs(parsed.chunks) do
		if chunk.type == cgf.CHUNK_NODE then
			local node = cgf.ReadNodeChunk(file, chunk)
			nodes_by_id[node.id] = node
			node_order[#node_order + 1] = node.id
		elseif chunk.type == cgf.CHUNK_MTL_NAME then
			materials_by_id[chunk.id] = cgf.ReadMaterialNameChunk(file, chunk)
		end
	end

	local skin = cgf.ReadSkin(parsed)
	local world_transforms = {}
	local base_nodes_by_name = {}
	local first_base_node

	for _, node_id in ipairs(node_order) do
		local node = nodes_by_id[node_id]

		if node.object_id > 0 and not node.name:starts_with("$") then
			base_nodes_by_name[node.name] = node_id
			first_base_node = first_base_node or node_id
		end
	end

	for _, node_id in ipairs(node_order) do
		local node = nodes_by_id[node_id]
		local lod_level = tonumber(node.name:match("^%$[lL][oO][dD](%d+)_"))
		local is_proxy = is_physics_proxy(node.name)

		if node.object_id > 0 and (lod_level or is_proxy or not node.name:starts_with("$")) then
			local mesh_chunk = parsed.chunks_by_id[node.object_id]

			if mesh_chunk and mesh_chunk.type == cgf.CHUNK_MESH then
				local transform_node_id = node.id

				if lod_level then
					local base_name = node.name:gsub("^%$[lL][oO][dD]%d+_", "")
					transform_node_id = base_nodes_by_name[base_name] or first_base_node or node.id
				end

				local world_transform = cgf.GetNodeWorldTransform(nodes_by_id, transform_node_id, world_transforms)

				if mesh_chunk.version ~= cgf.VERSION_MESH_COMPILED then
					error(
						string.format(
							"unsupported cgf mesh chunk version 0x%X in node %q",
							mesh_chunk.version,
							node.name
						)
					)
				end

				local mesh = cgf.ReadMeshChunk(file, mesh_chunk)
				local subsets_chunk = parsed.chunks_by_id[mesh.subsets_chunk_id]

				if subsets_chunk and subsets_chunk.type ~= cgf.CHUNK_MESH_SUBSETS then
					error(
						string.format(
							"cgf mesh subsets chunk %d has type 0x%X",
							mesh.subsets_chunk_id,
							subsets_chunk.type
						)
					)
				end

				local subsets = subsets_chunk and cgf.ReadMeshSubsetsChunk(file, subsets_chunk) or {subsets = {}}
				local streams_by_type = {}
				local material = materials_by_id[node.material_chunk_id]

				for _, stream_chunk_id in ipairs(mesh.stream_chunk_ids) do
					if stream_chunk_id and stream_chunk_id > 0 then
						local stream_chunk = parsed.chunks_by_id[stream_chunk_id]

						if stream_chunk and stream_chunk.type == cgf.CHUNK_DATA_STREAM then
							local stream = cgf.ReadDataStreamChunk(file, stream_chunk)
							streams_by_type[stream.stream_type] = stream
						end
					end
				end

				local positions = streams_by_type[0] and streams_by_type[0].values or {}
				local uvs = streams_by_type[2] and streams_by_type[2].values or {}
				local colors = not skin and streams_by_type[3] and streams_by_type[3].values or {}
				local indices = streams_by_type[5] and streams_by_type[5].values or {}
				local normals = {}

				if not skip_visuals then
					local normals_bad
					normals, normals_bad = cgf.PickVertexNormals(
						positions,
						indices,
						streams_by_type[1] and streams_by_type[1].values or {},
						streams_by_type[6] and streams_by_type[6].values or nil
					)

					if normals_bad and not is_proxy then
						bad_normal_nodes[#bad_normal_nodes + 1] = node.name
					end
				end

				local base_vertices = {}
				local physics_chunk_id = mesh.physics_data_chunk_ids[1]
				local physics_chunk = physics_chunk_id > 0 and parsed.chunks_by_id[physics_chunk_id]

				if physics_chunk and not lod_level then has_physics = true end

				if physics_chunk and not lod_level and not skip_physics then
					if physics_chunk.type ~= cgf.CHUNK_MESH_PHYSICS_DATA then
						error(
							string.format(
								"cgf mesh physics chunk %d has type 0x%X",
								physics_chunk.id,
								physics_chunk.type
							)
						)
					end

					local ok, err = pcall(
						cgf.AddPhysicsGeometry,
						file,
						physics_chunk,
						positions,
						indices,
						world_transform,
						physics
					)

					if not ok then
						wlog("failed to read cgf physics of node %q: %s", node.name, tostring(err))
					end
				end

				if skip_visuals then goto continue_node end

				if is_proxy then positions, indices, subsets = {}, {}, {subsets = {}} end

				local has_color_stream = colors[1] ~= nil

				if not colors[1] then
					for index = 1, #positions do
						colors[index] = RIGID_COLOR
					end
				end

				for index, pos in ipairs(positions) do
					local transformed_position = cry_units.ToEngine(world_transform:TransformVector(pos))
					local transformed_normal = normals[index] and
						cry_units.ToEngine(transform_direction(world_transform, normals[index])) or
						nil
					base_vertices[index] = {
						pos = transformed_position,
						normal = transformed_normal,
						uv = uvs[index] and uvs[index]:Copy() or nil,
						texture_blend = colors[index] == RIGID_COLOR and 0 or colors[index].a,
						vertex_color = colors[index],
						skin = skin and skin[index],
					}
				end

				local first_entry = #entries + 1

				if subsets.subsets[1] then
					local claimed = {}

					for _, subset in ipairs(subsets.subsets) do
						if subset.num_indices <= 0 then goto continue_subset end

						local subset_indices = {}
						local subset_vertices = {}
						local remap = {}

						for index = subset.first_index + 1, subset.first_index + subset.num_indices do
							local vertex_index = indices[index]
							local new_index = remap[vertex_index]

							if not new_index then
								local vertex = base_vertices[vertex_index]
								new_index = #subset_vertices + 1
								remap[vertex_index] = new_index

								if claimed[vertex_index] then
									vertex = {
										pos = vertex.pos,
										normal = vertex.normal,
										uv = vertex.uv,
										texture_blend = vertex.texture_blend,
										vertex_color = vertex.vertex_color,
										skin = vertex.skin,
									}
								else
									claimed[vertex_index] = true
								end

								subset_vertices[new_index] = vertex
							end

							subset_indices[#subset_indices + 1] = new_index
						end

						for index = 1, #subset_indices - 2, 3 do
							subset_indices[index + 1], subset_indices[index + 2] = subset_indices[index + 2], subset_indices[index + 1]
						end

						if not subset_indices[1] then goto continue_subset end

						entries[#entries + 1] = {
							name = node.name,
							material_chunk_id = node.material_chunk_id,
							material_name = material and material.name or nil,
							subset_material_id = subset.material_id,
							vertices = subset_vertices,
							indices = subset_indices,
							lod_level = lod_level or 0,
						}

						::continue_subset::
					end
				elseif indices[1] then
					local fixed_indices = {}

					for index = 1, #indices do
						fixed_indices[index] = indices[index]
					end

					for index = 1, #fixed_indices - 2, 3 do
						fixed_indices[index + 1], fixed_indices[index + 2] = fixed_indices[index + 2], fixed_indices[index + 1]
					end

					entries[#entries + 1] = {
						name = node.name,
						material_chunk_id = node.material_chunk_id,
						material_name = material and material.name or nil,
						vertices = base_vertices,
						indices = fixed_indices,
						lod_level = lod_level or 0,
					}
				end

				if has_color_stream then
					for entry_index = first_entry, #entries do
						local entry = entries[entry_index]
						vegetation_pivots.ComputeTables(entry.vertices, entry.indices)
					end
				end
			end
		end

		::continue_node::
	end

	return entries, physics, has_physics, bad_normal_nodes
end

function cgf.ResolveMaterialPath(model_path, material_name)
	local material_root = file_path.GetFolderFromPath(model_path)
	local name = file_path.FixPathSlashes(material_name):gsub("%.[mM][tT][lL]$", "")

	if name:find("/", 1, true) then
		material_root = material_root:sub(1, (material_root:lower():find("/objects/", 1, true) or 0))
	end

	local material_path = material_root .. name .. ".mtl"
	local found = vfs.FindMixedCasePath(material_path)

	if found then return found end

	local pak_relative_root = material_root:match("%.[pP][aA][kK]/(.*)$")
	local mounted = pak_relative_root and vfs.FindMixedCasePath(pak_relative_root .. name .. ".mtl")
	return mounted or material_path
end

function cgf.HasPhysics(path)
	local parsed = cgf.Open(path)
	local found = false

	for _, chunk in ipairs(parsed.chunks) do
		if chunk.type == cgf.CHUNK_NODE then
			local node = cgf.ReadNodeChunk(parsed.file, chunk)
			local mesh_chunk = node.object_id > 0 and parsed.chunks_by_id[node.object_id]

			if
				mesh_chunk and
				mesh_chunk.type == cgf.CHUNK_MESH and
				not node.name:starts_with("$LOD")
				and
				cgf.ReadMeshChunk(parsed.file, mesh_chunk).physics_data_chunk_ids[1] > 0
			then
				found = true

				break
			end
		end
	end

	parsed.file:Close()
	return found
end

function cgf.GetMaterialPaths(path)
	local parsed = cgf.Open(path)
	local model_path = parsed.file.path_used or path
	local out = {}
	local seen = {}

	for _, chunk in ipairs(parsed.chunks) do
		local material_chunk = chunk.type == cgf.CHUNK_NODE and
			parsed.chunks_by_id[cgf.ReadNodeChunk(parsed.file, chunk).material_chunk_id]

		if material_chunk and material_chunk.type == cgf.CHUNK_MTL_NAME then
			local name = cgf.ReadMaterialNameChunk(parsed.file, material_chunk).name

			if name ~= "" then
				local material_path = cgf.ResolveMaterialPath(model_path, name)

				if not seen[material_path] then
					seen[material_path] = true
					out[#out + 1] = material_path
				end
			end
		end
	end

	parsed.file:Close()
	return out
end

function cgf.LoadMaterial(model_path, material_name, subset_material_id, resolved_paths)
	local material_path = resolved_paths[material_name]

	if not material_path then
		material_path = cgf.ResolveMaterialPath(model_path, material_name)
		resolved_paths[material_name] = material_path
	end

	if vfs.IsFile(material_path) then
		return mtl_material.FromCryMTL(material_path, subset_material_id)
	end

	logf(
		"crytek material not found for %q referenced by model %q\n",
		tostring(material_path),
		tostring(model_path)
	)
	local material = Material.New()
	material:SetAlbedoTexture(Texture.GetFallback())
	return material
end

cgf.Decoder = {job_reads_files = true}
cgf.Decoder.job = [=[
	local input = ...
	return import("lua/crysis_loader/cgf.lua").PackModel(input)
]=]

function cgf.Decoder.Gather(path, full_path, collision)
	local file, err = vfs.Open(full_path)

	if not file then
		error(("failed to open cgf %q from %q: %s"):format(path, full_path, err), 0)
	end

	local input = {
		source = file_source.Get(full_path),
		model_path = file.path_used or full_path,
		meshes = render.IsInitialized(),
		collision = collision,
	}
	file:Close()
	local size = input.source.size

	if input.meshes then
		local base = input.model_path:gsub("%.[cC][gG][fF]$", "")
		input.lods = {}

		for level = 1, cgf.MAX_SIBLING_LODS do
			local lod_path = vfs.FindMixedCasePath(base .. "_lod" .. level .. ".cgf")

			if not lod_path then break end

			input.lods[level] = file_source.Get(lod_path)
			size = size + input.lods[level].size
		end
	end

	return input, size
end

-- physics children as plain data, for other threads
local function pack_physics(children)
	local out = {}

	for i, child in ipairs(children) do
		local position = child.Position and {child.Position.x, child.Position.y, child.Position.z}

		if child.ConvexHull then
			out[i] = {position = position, hull = convex_hull.Serialize(child.ConvexHull)}
		elseif child.Shape then
			out[i] = {position = position, radius = child.Shape:GetRadius()}
		else
			local vertices = {}

			for j, vertex in ipairs(child.Polygon3D.Vertices) do
				vertices[j * 3 - 2], vertices[j * 3 - 1], vertices[j * 3] = vertex.pos.x, vertex.pos.y, vertex.pos.z
			end

			out[i] = {vertices = vertices, indices = child.Polygon3D.indices}
		end
	end

	return out
end

local function unpack_physics(children)
	local out = {}

	for i, child in ipairs(children) do
		local position = child.position and Vec3(child.position[1], child.position[2], child.position[3])

		if child.hull then
			out[i] = {ConvexHull = convex_hull.Deserialize(child.hull), Position = position}
		elseif child.radius then
			out[i] = {Shape = SphereShape.New(child.radius), Position = position}
		else
			local polygon = Polygon3D.New()

			for j = 1, #child.vertices, 3 do
				polygon.Vertices[#polygon.Vertices + 1] = {pos = Vec3(child.vertices[j], child.vertices[j + 1], child.vertices[j + 2])}
			end

			polygon.indices = child.indices
			polygon:BuildBoundingBox()
			out[i] = {Polygon3D = polygon}
		end
	end

	return out
end

function cgf.PackModel(input)
	local data = file_source.Read(input.source)
	local entries, _, has_physics, bad_normal_nodes = cgf.ExtractStaticMeshData(cgf.OpenData(data), true, not input.meshes)
	local meta = {has_physics = has_physics}

	if has_physics and input.collision then
		local _, children = cgf.ExtractStaticMeshData(cgf.OpenData(data), false, true)
		meta.physics = pack_physics(children)
	end

	if bad_normal_nodes[1] then
		wlog(
			"%s: the normals stream of %s does not follow the faces, using the tangent stream or face normals",
			input.model_path,
			table.concat(bad_normal_nodes, ", ")
		)
	end

	if not input.meshes then return meta end

	local has_lod_nodes = false

	for _, entry in ipairs(entries) do
		if entry.lod_level > 0 then has_lod_nodes = true end
	end

	if not has_lod_nodes then
		for level, source in ipairs(input.lods) do
			local ok, lod_entries = pcall(cgf.ExtractStaticMeshData, cgf.OpenData(file_source.Read(source)), true)

			if not ok then error(lod_entries, 0) end

			for _, entry in ipairs(lod_entries) do
				entry.lod_level = level
				entries[#entries + 1] = entry
			end
		end
	end

	local bend_height = 0
	local bounds = {math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge}

	for _, entry in ipairs(entries) do
		if entry.lod_level == 0 then
			for _, vertex in ipairs(entry.vertices) do
				local pos = vertex.pos
				bend_height = math.max(bend_height, pos.y)
				bounds[1] = math.min(bounds[1], pos.x)
				bounds[2] = math.min(bounds[2], pos.y)
				bounds[3] = math.min(bounds[3], pos.z)
				bounds[4] = math.max(bounds[4], pos.x)
				bounds[5] = math.max(bounds[5], pos.y)
				bounds[6] = math.max(bounds[6], pos.z)
			end
		end
	end

	local builder = blob.New()
	meta.bend_height = bend_height
	meta.bounds = bounds
	meta.root_chains = {}

	for _, entry in ipairs(entries) do
		if meta.root_chains[entry.lod_level] == nil then
			meta.root_chains[entry.lod_level] = vegetation_pivots.FindRoot(entries, entry.lod_level) or false
		end
	end

	meta.entries = {}

	for _, entry in ipairs(entries) do
		local polygon = Polygon3D.New()
		polygon:SetVertices(entry.vertices)
		polygon.indices = entry.indices
		local info = packed_mesh.PackPolygon(builder, polygon)

		if info then
			info.material_name = entry.material_name
			info.subset_material_id = entry.subset_material_id
			info.lod_level = entry.lod_level
			meta.entries[#meta.entries + 1] = info
		end
	end

	return meta, builder:Finish()
end

function cgf.Decoder.Finish(
	path,
	full_path,
	input,
	meta,
	blob_table,
	mesh_callback,
	physics_callback,
	skeleton_callback,
	bounds_callback
)
	if meta.bounds then
		local bounds = meta.bounds
		bounds_callback(Vec3(bounds[1], bounds[2], bounds[3]), Vec3(bounds[4], bounds[5], bounds[6]))
	end

	if meta.has_physics then
		physics_callback(
			setmetatable(
				{},
				{
					__index = function(physics, key)
						setmetatable(physics, nil)

						if meta.physics then
							physics.children = unpack_physics(meta.physics)
						else
							local file = cgf.OpenData(file_source.Read(input.source))
							physics.children = select(2, cgf.ExtractStaticMeshData(file, false, true))
						end

						return physics[key]
					end,
				}
			)
		)
	end

	if not meta.entries then return end

	local resolved_material_paths = {}

	for _, info in ipairs(meta.entries) do
		local material = info.material_name and
			cgf.LoadMaterial(
				input.model_path,
				info.material_name,
				info.subset_material_id,
				resolved_material_paths
			)
		local vertices, indices = packed_mesh.Unpack(info, blob_table)
		local diffuse = material and material.cry_texture_maps and material.cry_texture_maps.Diffuse

		if
			diffuse and
			(
				diffuse.tile_u ~= 1 or
				diffuse.tile_v ~= 1 or
				diffuse.offset_u ~= 0 or
				diffuse.offset_v ~= 0
			)
		then
			for i = 0, info.vertex_count - 1 do
				local uv = vertices[i].uv
				uv[0] = uv[0] * diffuse.tile_u + diffuse.offset_u
				uv[1] = uv[1] * diffuse.tile_v + diffuse.offset_v
			end

			vertex_math.BuildTangents(vertices, info.vertex_count, indices, info.index_count)
		end

		local mesh = Polygon3D.New()
		mesh:UploadVertexArray(vertices, info.vertex_count, indices, info.index_count, true)
		mesh:SetBendHeight(meta.bend_height)
		mesh:SetRootChain(meta.root_chains[info.lod_level] or nil)
		mesh:SetMaterialSlot(info.subset_material_id)
		mesh:SetLODLevel(info.lod_level)
		mesh:SetLODDistance(info.lod_level * lod.CRY_RADII_PER_LEVEL)
		mesh:SetName(path)
		mesh_callback(mesh, material)
	end
end

return cgf
