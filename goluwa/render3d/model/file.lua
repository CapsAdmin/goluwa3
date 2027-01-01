local ffi = require("ffi")
local u16_array_t = ffi.typeof("uint16_t[?]")
local codec = import("goluwa/codec.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local convex_hull = import("goluwa/physics/convex_hull.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local triangle_mesh = import("goluwa/physics/triangle_mesh.lua")
local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
local AABB = import("goluwa/structs/aabb.lua")
local flex_rules = import("goluwa/render3d/animation/flex_rules.lua")
local cluster_lod = import("goluwa/render3d/model/cluster_lod/cluster_lod.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local morph_data = import("goluwa/render3d/animation/morph_data.lua")
local model_file = {}
model_file.Extension = ".mesh"
model_file.FileName = "model.mesh"
local MAGIC = "GLWM"
local VERSION = 4
local SHEET_ARRAYS = {
	{"Vertices", "uint16_t"},
	{"Triangles", "uint16_t"},
	{"Anchors", "uint32_t"},
	{"Behind", "float"},
}

local function u32(value)
	return string.char(
		value % 256,
		math.floor(value / 256) % 256,
		math.floor(value / 65536) % 256,
		math.floor(value / 16777216) % 256
	)
end

function model_file.GetGeometry(polygon)
	local packed = polygon.packed

	if packed then
		return {
			vertices = packed.vertices,
			vertex_count = packed.vertex_count,
			indices = packed.indices,
			index_count = packed.index_count,
			index_type = packed.index_count > 0 and
				(
					ffi.sizeof(packed.indices) / packed.index_count == 2 and
					"uint16_t" or
					"uint32_t"
				)
				or
				nil,
		}
	end

	local mesh = polygon.mesh

	if not mesh or not mesh:IsValid() then return nil, "no mesh" end

	local vertex_buffer = mesh.vertex_buffer

	if not vertex_buffer or not vertex_buffer.data then
		return nil, "no vertex data"
	end

	local count = vertex_buffer:GetVertexCount()
	local extras = mesh.extras

	if not extras or vertex_buffer.byte_size ~= count * vertex_layout.CoreStride then
		return nil, "unexpected vertex layout"
	end

	local index_buffer = mesh.index_buffer
	local indices, index_count, index_type = nil, 0, nil

	if index_buffer then
		indices = index_buffer:GetData()
		index_count = index_buffer:GetIndexCount()
		index_type = index_buffer:GetIndexTypeFFI()
	end

	return {
		vertices = vertex_layout.Join(vertex_buffer.data, extras.data or extras.value, count),
		vertex_count = count,
		indices = indices,
		index_count = index_count,
		index_type = index_type,
	}
end

function model_file.GetDropped(loaded)
	local dropped = {}
	local skeleton = loaded.skeleton

	if skeleton then
		if skeleton.Clips and skeleton.Clips[1] then
			dropped[#dropped + 1] = "animations"
		end

		if skeleton.PoseParameterNames and skeleton.PoseParameterNames[1] then
			dropped[#dropped + 1] = "pose parameters"
		end

		-- only what is computed by rules can be written
		if skeleton.Flex and not skeleton.Flex.rules then
			dropped[#dropped + 1] = "flexes"
		end
	end

	if loaded.physics and loaded.physics.ragdoll then
		dropped[#dropped + 1] = "ragdoll"
	end

	return dropped
end

-- with has_morphs the flexes are there a second time as the gpu has them (reader.Morph), for a model that is not kept but handed to another thread
function model_file.Serialize(model, has_morphs)
	local header = {
		version = VERSION,
		vertex_stride = vertex_layout.Stride,
		source = model.source,
		extra = model.extra,
		meshes = {},
	}
	local blobs, size = {}, 0

	local function add(pointer, bytes)
		local offset = size
		blobs[#blobs + 1] = ffi.string(pointer, bytes)
		size = size + bytes
		return offset
	end

	local skin_ids = {}
	local has_flex = model.skeleton and model.skeleton.Flex and model.skeleton.Flex.rules

	-- the shapes of a face. They are only of use with the rules of the skeleton
	local function add_flexes(flexes)
		if not has_flex or not flexes or not flexes[1] then return end

		local out = {}

		for i, flex in ipairs(flexes) do
			out[i] = {
				desc = flex.Desc,
				pair = flex.Pair,
				targets = {flex.Targets[1], flex.Targets[2], flex.Targets[3], flex.Targets[4]},
				count = flex.Count,
				indices_offset = add(flex.Indices, flex.Count * 4),
				deltas_offset = add(flex.Deltas, flex.Count * 24),
				sides_offset = add(flex.Sides, flex.Count),
				wrinkles_offset = flex.Wrinkles and add(flex.Wrinkles, flex.Count * 4),
			}
		end

		return out
	end

	-- see render3d/animation/worn_sheet.lua
	local function add_sheet(sheet)
		local out = {
			id = sheet.Id,
			count = sheet.Count,
			damping = sheet.Damping,
			bend = sheet.Bend,
			arrays = {},
		}

		for _, name in ipairs(SHEET_ARRAYS) do
			local array = sheet[name[1]]
			out.arrays[name[1]] = {add(array, ffi.sizeof(array)), ffi.sizeof(array) / ffi.sizeof(name[2])}
		end

		return out
	end

	for i, entry in ipairs(model.meshes) do
		local polygon = entry.polygon
		local geometry = assert(model_file.GetGeometry(polygon))
		local aabb = polygon.AABB
		local info = {
			name = polygon:GetName() ~= "" and polygon:GetName() or nil,
			material = entry.material,
			vertex_count = geometry.vertex_count,
			vertex_offset = add(geometry.vertices, geometry.vertex_count * vertex_layout.Stride),
			index_count = geometry.index_count,
			index_type = geometry.index_type,
			aabb = {aabb.min_x, aabb.min_y, aabb.min_z, aabb.max_x, aabb.max_y, aabb.max_z},
			bend_height = polygon.BendHeight,
			root_chain = polygon.RootChain,
			material_slot = polygon.MaterialSlot,
			lod_level = polygon.LODLevel,
			lod_distance = polygon.LODDistance,
			lod_billboard = polygon.LODBillboard,
			lod_keep = polygon.LODKeep,
			keep_detail = polygon.KeepDetail or nil,
		}

		if geometry.index_count > 0 then
			info.index_offset = add(geometry.indices, geometry.index_count * ffi.sizeof(geometry.index_type))
		end

		local clusters = polygon.ClusterHierarchy

		if clusters then
			info.clusters = {
				version = clusters.version,
				grow_pieces = clusters.grow_pieces,
				meta = clusters.meta,
				offset = add(clusters.data, #clusters.data),
				bytes = #clusters.data,
			}
		end

		local skin = polygon.Skin

		if skin then
			if not skin_ids[skin] then
				header.skins = header.skins or {}
				header.skins[#header.skins + 1] = {
					indices_offset = add(skin.BoneIndices, ffi.sizeof(skin.BoneIndices)),
					indices_bytes = ffi.sizeof(skin.BoneIndices),
					indices_type = ffi.istype(u16_array_t, skin.BoneIndices) and "uint16_t" or "uint8_t",
					weights_offset = add(skin.BoneWeights, ffi.sizeof(skin.BoneWeights)),
					weights_bytes = ffi.sizeof(skin.BoneWeights),
					slopes_offset = skin.WeightSlopes and add(skin.WeightSlopes, ffi.sizeof(skin.WeightSlopes)),
					slopes_bytes = skin.WeightSlopes and ffi.sizeof(skin.WeightSlopes),
					flexes = add_flexes(skin.Flexes),
					sheet = skin.Sheet and add_sheet(skin.Sheet) or nil,
				}
				skin_ids[skin] = #header.skins

				if has_morphs and header.skins[#header.skins].flexes then
					local ranges, entries, total = morph_data.Build(skin.Flexes, geometry.vertex_count)
					header.skins[#header.skins].morph = {
						vertex_count = geometry.vertex_count,
						total = total,
						ranges_offset = add(ranges, geometry.vertex_count * morph_data.RangeSize),
						entries_offset = add(entries, total * morph_data.EntrySize),
					}
				end
			end

			info.skin = skin_ids[skin]
		end

		if polygon.Strands then
			info.strands = strands.Serialize(polygon.Strands, add)
		end

		header.meshes[i] = info
	end

	if model.bounds then header.bounds = {model.bounds.min, model.bounds.max} end

	local skeleton = model.skeleton

	if skeleton then
		local parents = {}

		for bone = 1, skeleton.BoneCount do
			parents[bone] = skeleton.parents[bone - 1]
		end

		header.skeleton = {
			bone_names = skeleton.BoneNames,
			parents = parents,
			bind_offset = add(skeleton.BindLocal, skeleton.BoneCount * Skeleton.PoseSize * 4),
			inverse_bind_offset = add(skeleton.InverseBind, skeleton.BoneCount * Skeleton.MatrixSize * 4),
			eyes = skeleton.Eyes,
		}

		if has_flex then
			local flex = skeleton.Flex
			header.skeleton.flex = {
				ControllerNames = flex.ControllerNames,
				ControllerMin = flex.ControllerMin,
				ControllerMax = flex.ControllerMax,
				DescNames = flex.DescNames,
				DescCount = flex.DescCount,
				rules = flex.rules,
				scalp = flex.scalp,
			}
			local contact = flex.contact

			-- see animation/flex_contact.lua
			if contact then
				local info = {arrays = {}}

				for key, value in pairs(contact) do
					if key ~= "arrays" then info[key] = value end
				end

				for name, values in pairs(contact.arrays) do
					info.arrays[name] = {add(values, ffi.sizeof(values)), ffi.sizeof(values) / 4}
				end

				header.skeleton.flex.contact = info
			end
		end
	end

	local physics = model.physics

	if physics then
		local out = {
			body = physics.body,
			mass = physics.mass,
			surface_property = physics.surface_property,
			center_of_mass = physics.center_of_mass,
			damping = physics.damping,
			rotation_damping = physics.rotation_damping,
			inertia = physics.inertia,
			children = {},
		}

		for i, child in ipairs(physics.children) do
			if child.ConvexHull then
				out.children[i] = {hull = convex_hull.ToPlain(child.ConvexHull), position = child.Position}
			else
				local polygon = child.Polygon3D
				local count = #polygon.Vertices
				local positions = ffi.new("float[?]", count * 3)

				for v = 1, count do
					local pos = polygon.Vertices[v].pos
					positions[(v - 1) * 3], positions[(v - 1) * 3 + 1], positions[(v - 1) * 3 + 2] = pos.x, pos.y, pos.z
				end

				local source = triangle_mesh.GetPolygonIndexBuffer(polygon)
				local indices = ffi.new("uint32_t[?]", #source)

				for k = 1, #source do
					indices[k - 1] = source[k]
				end

				out.children[i] = {
					vertex_count = count,
					positions_offset = add(positions, count * 12),
					index_count = #source,
					indices_offset = add(indices, #source * 4),
				}
			end
		end

		header.physics = out
	end

	local text = codec.Encode("luadata", header, true)
	return MAGIC .. u32(#text) .. text .. table.concat(blobs)
end

-- how long the header is, from the first 8 bytes
local function get_header_length(data)
	assert(data:sub(1, 4) == MAGIC, "not a model file")
	local b1, b2, b3, b4 = data:byte(5, 8)
	return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

-- data is a string, or a blob of another thread: {ptr, len}
local function read_header(data)
	if type(data) == "table" then
		local pointer = ffi.cast("const char *", data.ptr)
		local length = get_header_length(ffi.string(pointer, 8))
		return assert(codec.Decode("luadata", ffi.string(pointer + 8, length))), length
	end

	local length = get_header_length(data)
	return assert(codec.Decode("luadata", data:sub(9, 8 + length))), length
end

-- only the header of a file, without the rest of it, which can be large. nil if there is none that this engine can read
function model_file.ReadFileHeader(path)
	local file = io.open(path, "rb")

	if not file then return end

	local start = file:read(8)
	local text = start and
		#start == 8 and
		start:sub(1, 4) == MAGIC and
		file:read(get_header_length(start))
	file:close()
	local header = text and codec.Decode("luadata", text)

	if
		header and
		header.version == VERSION and
		header.vertex_stride == vertex_layout.Stride
	then
		return header
	end
end

-- returns the header and its length for Read too, large ones take a while to decode
function model_file.IsCompatible(data)
	local header, header_length = read_header(data)
	return header.version == VERSION and header.vertex_stride == vertex_layout.Stride,
	header,
	header_length
end

-- data is a string, or a blob of another thread as {ptr, len}, which has to stay until all is read
function model_file.Read(data, header, header_length)
	if not header then header, header_length = read_header(data) end

	assert(
		header.version == VERSION,
		"unsupported model file version " .. tostring(header.version)
	)
	assert(
		header.vertex_stride == vertex_layout.Stride,
		"model file vertex layout does not match the engine"
	)
	local blob = ffi.cast("const char*", type(data) == "table" and data.ptr or data) + 8 + header_length
	-- blob points into the string, the reader keeps the string alive
	local reader = {data = data}

	local function copy(ctype, offset, count)
		local array = ffi.new(ctype .. "[?]", count)
		ffi.copy(array, blob + offset, count * ffi.sizeof(ctype))
		return array
	end

	function reader.Mesh(mesh)
		local vertices = vertex_layout.ArrayType(mesh.vertex_count)
		ffi.copy(vertices, blob + mesh.vertex_offset, mesh.vertex_count * vertex_layout.Stride)
		local indices

		if mesh.index_count > 0 then
			indices = copy(mesh.index_type, mesh.index_offset, mesh.index_count)
		end

		return vertices, indices
	end

	function reader.Polygon(info)
		local vertices, indices = reader.Mesh(info)
		local polygon = Polygon3D.New()
		local aabb = info.aabb
		polygon:UploadVertexArray(
			vertices,
			info.vertex_count,
			indices,
			info.index_count,
			true,
			nil,
			AABB(aabb[1], aabb[2], aabb[3], aabb[4], aabb[5], aabb[6])
		)
		polygon:SetBendHeight(info.bend_height)
		polygon:SetRootChain(info.root_chain)
		polygon:SetMaterialSlot(info.material_slot)
		polygon:SetLODLevel(info.lod_level)
		polygon:SetLODDistance(info.lod_distance)
		polygon:SetLODBillboard(info.lod_billboard)
		polygon:SetLODKeep(info.lod_keep)
		polygon:SetKeepDetail(info.keep_detail or false)

		if info.name then polygon:SetName(info.name) end

		if info.strands then
			polygon.Strands = strands.Deserialize(info.strands, blob)
		end

		local clusters = info.clusters

		if clusters and clusters.version == cluster_lod.GetBuildVersion() then
			polygon.ClusterHierarchy = {
				version = clusters.version,
				grow_pieces = clusters.grow_pieces,
				meta = clusters.meta,
				data = ffi.string(blob + clusters.offset, clusters.bytes),
			}
		end

		return polygon
	end

	-- wait is called now and then if there is one, and can let the game go on
	function reader.Skin(info, wait)
		local flexes = {}

		for i, flex in ipairs(info.flexes or {}) do
			flexes[i] = {
				Desc = flex.desc,
				Pair = flex.pair,
				Targets = flex.targets,
				Count = flex.count,
				Indices = copy("uint32_t", flex.indices_offset, flex.count),
				Deltas = copy("float", flex.deltas_offset, flex.count * 6),
				Sides = copy("uint8_t", flex.sides_offset, flex.count),
				Wrinkles = flex.wrinkles_offset and copy("float", flex.wrinkles_offset, flex.count),
			}

			if wait then wait() end
		end

		local sheet

		if info.sheet then
			sheet = {
				Id = info.sheet.id,
				Count = info.sheet.count,
				Damping = info.sheet.damping,
				Bend = info.sheet.bend,
			}

			for _, name in ipairs(SHEET_ARRAYS) do
				local array = info.sheet.arrays[name[1]]
				sheet[name[1]] = copy(name[2], array[1], array[2])
			end
		end

		return {
			Sheet = sheet,
			BoneIndices = copy(
				info.indices_type,
				info.indices_offset,
				info.indices_bytes / ffi.sizeof(info.indices_type)
			),
			BoneWeights = copy("float", info.weights_offset, info.weights_bytes / 4),
			WeightSlopes = info.slopes_offset and
				copy("uint16_t", info.slopes_offset, info.slopes_bytes / 2),
			Flexes = flexes,
		}
	end

	-- what morph_data.Build returned for a skin, inside of data, nil if it is not in there
	function reader.Morph(info)
		local morph = info.morph

		if not morph then return end

		return blob + morph.ranges_offset,
		blob + morph.entries_offset,
		morph.total,
		morph.vertex_count
	end

	function reader.Skeleton(info)
		local count = #info.bone_names
		local skeleton = Skeleton.New{
			BoneNames = info.bone_names,
			Parents = info.parents,
			BindLocal = copy("float", info.bind_offset, count * Skeleton.PoseSize),
			InverseBind = copy("float", info.inverse_bind_offset, count * Skeleton.MatrixSize),
		}
		skeleton.Eyes = info.eyes

		if info.flex then
			skeleton.Flex = info.flex
			skeleton.Flex.Compute = flex_rules.Run

			if info.flex.contact then
				local arrays = info.flex.contact.arrays

				for name, place in pairs(arrays) do
					arrays[name] = copy("float", place[1], place[2])
				end
			end
		end

		return skeleton
	end

	function reader.Physics(info)
		local children = {}

		for i, child in ipairs(info.children) do
			if child.hull then
				children[i] = {ConvexHull = convex_hull.FromPlain(child.hull), Position = child.position}
			else
				local positions = copy("float", child.positions_offset, child.vertex_count * 3)
				local indices = copy("uint32_t", child.indices_offset, child.index_count)
				local polygon = Polygon3D.New()

				for v = 1, child.vertex_count do
					polygon.Vertices[v] = {
						pos = Vec3(positions[(v - 1) * 3], positions[(v - 1) * 3 + 1], positions[(v - 1) * 3 + 2]),
					}
				end

				polygon.indices = {}

				for k = 1, child.index_count do
					polygon.indices[k] = indices[k - 1]
				end

				polygon:BuildBoundingBox()
				children[i] = {Polygon3D = polygon}
			end
		end

		return {
			children = children,
			body = info.body,
			mass = info.mass,
			surface_property = info.surface_property,
			center_of_mass = info.center_of_mass,
			damping = info.damping,
			rotation_damping = info.rotation_damping,
			inertia = info.inertia,
		}
	end

	return header, reader
end

return model_file
