local ffi = require("ffi")
local dae = import("lua/codecs/dae.lua")
local vfs = import("goluwa/vfs.lua")
local codec = import("goluwa/codec.lua")
local Texture = import("goluwa/render/texture.lua")
local file_path = import("goluwa/filesystem/path.lua")
local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
local model_loader = import("goluwa/render3d/model/loader.lua")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local double_array_t = ffi.typeof("double[?]")
local float_array_t = ffi.typeof("float[?]")
local int_array_t = ffi.typeof("int32_t[?]")
local uint32_array_t = ffi.typeof("uint32_t[?]")
local uint8_array_t = ffi.typeof("uint8_t[?]")
local uint16_array_t = ffi.typeof("uint16_t[?]")
local UP_AXES = {
	X_UP = {0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1},
	Y_UP = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1},
	Z_UP = {1, 0, 0, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 0, 0, 1},
}

local function get_determinant(m)
	return m[1] * (
			m[6] * m[11] - m[7] * m[10]
		) - m[2] * (
			m[5] * m[11] - m[7] * m[9]
		) + m[3] * (
			m[5] * m[10] - m[6] * m[9]
		)
end

-- a matrix without its scale and shear, as bones only turn and move
local function get_rigid(m)
	local xx, xy, xz = m[1], m[5], m[9]
	local length = math.sqrt(xx * xx + xy * xy + xz * xz)
	xx, xy, xz = xx / length, xy / length, xz / length
	local yx, yy, yz = m[2], m[6], m[10]
	local dot = xx * yx + xy * yy + xz * yz
	yx, yy, yz = yx - xx * dot, yy - xy * dot, yz - xz * dot
	length = math.sqrt(yx * yx + yy * yy + yz * yz)
	yx, yy, yz = yx / length, yy / length, yz / length
	return {
		xx,
		yx,
		xy * yz - xz * yy,
		m[4],
		xy,
		yy,
		xz * yx - xx * yz,
		m[8],
		xz,
		yz,
		xx * yy - xy * yx,
		m[12],
		0,
		0,
		0,
		1,
	}
end

local function invert_rigid(m)
	return {
		m[1],
		m[5],
		m[9],
		-(
			m[1] * m[4] + m[5] * m[8] + m[9] * m[12]
		),
		m[2],
		m[6],
		m[10],
		-(
			m[2] * m[4] + m[6] * m[8] + m[10] * m[12]
		),
		m[3],
		m[7],
		m[11],
		-(
			m[3] * m[4] + m[7] * m[8] + m[11] * m[12]
		),
		0,
		0,
		0,
		1,
	}
end

local function write_pose(m, out, o)
	local trace = m[1] + m[6] + m[11]
	local x, y, z, w

	if trace > 0 then
		local s = math.sqrt(trace + 1) * 2
		x, y, z, w = (m[10] - m[7]) / s, (m[3] - m[9]) / s, (m[5] - m[2]) / s, s / 4
	elseif m[1] > m[6] and m[1] > m[11] then
		local s = math.sqrt(1 + m[1] - m[6] - m[11]) * 2
		x, y, z, w = s / 4, (m[2] + m[5]) / s, (m[3] + m[9]) / s, (m[10] - m[7]) / s
	elseif m[6] > m[11] then
		local s = math.sqrt(1 + m[6] - m[1] - m[11]) * 2
		x, y, z, w = (m[2] + m[5]) / s, s / 4, (m[7] + m[10]) / s, (m[3] - m[9]) / s
	else
		local s = math.sqrt(1 + m[11] - m[1] - m[6]) * 2
		x, y, z, w = (m[3] + m[9]) / s, (m[7] + m[10]) / s, s / 4, (m[5] - m[2]) / s
	end

	out[o], out[o + 1], out[o + 2] = m[4], m[8], m[12]
	out[o + 3], out[o + 4], out[o + 5], out[o + 6] = x, y, z, w
end

local function resolve_image(directory, source)
	source = source:gsub("^file:/*", "/"):gsub("%%(%x%x)", function(hex)
		return string.char(tonumber(hex, 16))
	end)
	source = file_path.FixPathSlashes(source)

	-- exporters often write the absolute path of the machine they ran on
	for _, path in ipairs{
		directory .. source:gsub("^%./", ""),
		source,
		directory .. file_path.GetFileNameFromPath(source),
	} do
		if vfs.IsFile(path) then return path end
	end

	logf("collada image %q not found\n", source)
end

-- what belongs to the diffuse texture of games made with unreal, which collada has no place for: hair_C.png is next to hair_A.png with how opaque it is,
-- hair_N.png with the normals and hair_M_Roughness.png
local function get_companion(texture, suffix)
	local start, extension = texture:match("^(.*)_C(%.%w+)$")
	local path = start and start .. suffix .. extension
	return path and vfs.IsFile(path) and path or nil
end

-- the colors of one picture with the first channel of another as alpha, and whether any of it is see-through. nil if they do not fit together
local function get_cutout(color_path, alpha_path)
	local color, alpha = codec.DecodeFile(color_path), codec.DecodeFile(alpha_path)

	if
		not color or
		not alpha or
		color.width ~= alpha.width or
		color.height ~= alpha.height
	then
		return
	end

	local count = color.width * color.height
	local color_size, alpha_size = color.buffer:GetSize() / count, alpha.buffer:GetSize() / count

	-- only 8 bits for each channel
	if color_size < 3 or color_size > 4 or alpha_size > 4 then return end

	local from, mask = color.buffer:GetBuffer(), alpha.buffer:GetBuffer()
	local pixels, is_cut = uint8_array_t(count * 4), false

	for i = 0, count - 1 do
		pixels[i * 4] = from[i * color_size]
		pixels[i * 4 + 1] = from[i * color_size + 1]
		pixels[i * 4 + 2] = from[i * color_size + 2]
		pixels[i * 4 + 3] = mask[i * alpha_size]
		is_cut = is_cut or mask[i * alpha_size] < 128
	end

	if not is_cut then return end

	return Texture.New{
		width = color.width,
		height = color.height,
		format = "r8g8b8a8_srgb",
		buffer = pixels,
		srgb = true,
		mip_map_levels = "auto",
	}
end

local to_float

do
	local scratch = float_array_t(1)

	function to_float(x)
		scratch[0] = x
		return scratch[0]
	end
end

-- one vertex for each combination of position, normal and texture coordinate, with the index of the position it was made
-- from, which is what skin weights go by
local function build_vertices(primitive, flip_v)
	local position = primitive.Inputs.POSITION
	local normal = primitive.Inputs.NORMAL
	local texcoord = primitive.Inputs.TEXCOORD
	local count, stride = primitive.CornerCount, primitive.Stride
	local vertices = vertex_math.VertexType(count)
	local indices = uint32_array_t(count)
	local origins = int_array_t(count)
	local first, next_vertex = int_array_t(position.Source.Count), int_array_t(count)
	ffi.fill(first, ffi.sizeof(first), 0xff)
	local vertex_count = 0

	local function get_offset(input, corner)
		return input.Source.Offset + primitive.Indices[corner * stride + input.Offset] * input.Source.Stride
	end

	for i = 0, count - 1 do
		local corner = primitive.Corners[i]
		local origin = primitive.Indices[corner * stride + position.Offset]
		local nx, ny, nz, u, v = 0, 0, 0, 0, 0

		if normal then
			local data, o = normal.Source.Data, get_offset(normal, corner)
			nx, ny, nz = data[o], data[o + 1], data[o + 2]
		end

		if texcoord then
			local data, o = texcoord.Source.Data, get_offset(texcoord, corner)
			u, v = data[o], flip_v and 1 - data[o + 1] or data[o + 1]
		end

		nx, ny, nz = to_float(nx), to_float(ny), to_float(nz)
		u, v = to_float(u), to_float(v)
		local found = first[origin]

		while found >= 0 do
			local n, uv = vertices[found].normal, vertices[found].uv

			if n[0] == nx and n[1] == ny and n[2] == nz and uv[0] == u and uv[1] == v then
				break
			end

			found = next_vertex[found]
		end

		if found < 0 then
			found = vertex_count
			vertex_count = vertex_count + 1
			next_vertex[found] = first[origin]
			first[origin] = found
			origins[found] = origin
			local vertex = vertices[found]
			local data, o = position.Source.Data, get_offset(position, corner)
			vertex.position[0], vertex.position[1], vertex.position[2] = data[o], data[o + 1], data[o + 2]
			vertex.normal[0], vertex.normal[1], vertex.normal[2] = nx, ny, nz
			vertex.uv[0], vertex.uv[1] = u, v
			vertex.vertex_color[0], vertex.vertex_color[1], vertex.vertex_color[2], vertex.vertex_color[3] = 1, 1, 1, 1
		end

		indices[i] = found
	end

	return vertices, vertex_count, indices, count, origins
end

local function build_normals(vertices, vertex_count, indices, index_count)
	local normals = double_array_t(vertex_count * 3)

	for i = 0, index_count - 3, 3 do
		local a, b, c = vertices[indices[i]].position, vertices[indices[i + 1]].position, vertices[indices[i + 2]].position
		local ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
		local vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]

		for k = 0, 2 do
			local o = indices[i + k] * 3
			normals[o] = normals[o] + uy * vz - uz * vy
			normals[o + 1] = normals[o + 1] + uz * vx - ux * vz
			normals[o + 2] = normals[o + 2] + ux * vy - uy * vx
		end
	end

	for i = 0, vertex_count - 1 do
		local n = vertices[i].normal
		n[0], n[1], n[2] = normals[i * 3], normals[i * 3 + 1], normals[i * 3 + 2]
	end
end

local function transform_vertex(vertex, m)
	local p, n = vertex.position, vertex.normal
	local x, y, z = p[0], p[1], p[2]
	p[0] = m[1] * x + m[2] * y + m[3] * z + m[4]
	p[1] = m[5] * x + m[6] * y + m[7] * z + m[8]
	p[2] = m[9] * x + m[10] * y + m[11] * z + m[12]
	-- by the cofactors, which keeps normals upright on a surface that is scaled unevenly
	x, y, z = n[0], n[1], n[2]
	local nx = (
			m[6] * m[11] - m[7] * m[10]
		) * x + (
			m[7] * m[9] - m[5] * m[11]
		) * y + (
			m[5] * m[10] - m[6] * m[9]
		) * z
	local ny = (
			m[3] * m[10] - m[2] * m[11]
		) * x + (
			m[1] * m[11] - m[3] * m[9]
		) * y + (
			m[2] * m[9] - m[1] * m[10]
		) * z
	local nz = (
			m[2] * m[7] - m[3] * m[6]
		) * x + (
			m[3] * m[5] - m[1] * m[7]
		) * y + (
			m[1] * m[6] - m[2] * m[5]
		) * z
	local length = math.sqrt(nx * nx + ny * ny + nz * nz)

	if length > 0 then
		if get_determinant(m) < 0 then length = -length end

		n[0], n[1], n[2] = nx / length, ny / length, nz / length
	else
		n[0], n[1], n[2] = 0, 1, 0
	end
end

-- the four strongest influences of each vertex. The mesh is also moved from the pose it was bound in to the one the nodes
-- are in, as controllers of one skeleton may be bound in different ones but a skeleton only has one
local function bind_vertices(vertices, vertex_count, origins, controller, joint_bones, joint_matrices)
	local bone_indices = uint16_array_t(vertex_count * 4)
	local bone_weights = float_array_t(vertex_count * 4)
	local blended = {}

	for i = 0, vertex_count - 1 do
		local o = i * 4

		for k = controller.Offsets[origins[i]], controller.Offsets[origins[i] + 1] - 1 do
			local joint, weight = controller.JointIndices[k], controller.Weights[k]

			if joint >= 0 and weight > bone_weights[o + 3] then
				local slot = o + 3

				while slot > o and weight > bone_weights[slot - 1] do
					bone_weights[slot], bone_indices[slot] = bone_weights[slot - 1], bone_indices[slot - 1]
					slot = slot - 1
				end

				bone_weights[slot], bone_indices[slot] = weight, joint
			end
		end

		local total = bone_weights[o] + bone_weights[o + 1] + bone_weights[o + 2] + bone_weights[o + 3]

		if total == 0 then bone_weights[o], total = 1, 1 end

		for k = 1, 12 do
			blended[k] = 0
		end

		for slot = o, o + 3 do
			local weight = bone_weights[slot] / total
			local joint = bone_indices[slot] + 1
			bone_weights[slot] = weight

			if weight > 0 then
				for k = 1, 12 do
					blended[k] = blended[k] + joint_matrices[joint][k] * weight
				end
			end

			bone_indices[slot] = joint_bones[joint]
		end

		transform_vertex(vertices[i], blended)
	end

	return {BoneIndices = bone_indices, BoneWeights = bone_weights, Flexes = {}}
end

local function decode(path, full_path, mesh_callback, physics_callback, skeleton_callback)
	local data = dae.Load(full_path)
	local directory = file_path.GetFolderFromPath(full_path) or ""
	local nodes = data.Nodes
	local unit = data.Unit
	local axes = assert(UP_AXES[data.UpAxis], "unknown up axis " .. data.UpAxis)
	local to_engine = dae.Multiply(axes, {unit, 0, 0, 0, 0, unit, 0, 0, 0, 0, unit, 0, 0, 0, 0, 1})
	local worlds, is_bone, skins = {}, {}, {}

	if data.HasAnimations then
		logf("the animations of collada file %q are not loaded\n", path)
	end

	for i, node in ipairs(nodes) do
		worlds[i] = dae.Multiply(node.Parent and worlds[node.Parent] or to_engine, node.Matrix)
		is_bone[i] = node.IsJoint
	end

	local function is_below(index, ids)
		if not ids[1] then return true end

		while index do
			for _, id in ipairs(ids) do
				if nodes[index].Id == id then return true end
			end

			index = nodes[index].Parent
		end

		return false
	end

	for _, node in ipairs(nodes) do
		for _, instance in ipairs(node.Instances) do
			local controller = instance.Controller and
				assert(data.Controllers[instance.Controller], "missing controller " .. instance.Controller)

			if controller and controller.Joints then
				local by_name = {Sid = {}, Id = {}, Name = {}}

				for i, other in ipairs(nodes) do
					if is_below(i, instance.Skeletons) then
						for key, map in pairs(by_name) do
							if other[key] then map[other[key]] = map[other[key]] or i end
						end
					end
				end

				local joints = {}

				for i, name in ipairs(controller.Joints) do
					joints[i] = assert(by_name.Sid[name] or by_name.Id[name] or by_name.Name[name], "missing joint " .. name)
					is_bone[joints[i]] = true
				end

				skins[instance] = joints
			end
		end
	end

	local bones, bone_nodes, parent_bones = {}, {}, {}

	for i, node in ipairs(nodes) do
		parent_bones[i] = node.Parent and (bones[node.Parent] or parent_bones[node.Parent]) or -1

		if is_bone[i] then
			bones[i] = #bone_nodes
			bone_nodes[#bone_nodes + 1] = i
		end
	end

	if bone_nodes[1] then
		local names, parents, rigid = {}, {}, {}
		local bind = float_array_t(#bone_nodes * Skeleton.PoseSize)
		local inverse_bind = float_array_t(#bone_nodes * Skeleton.MatrixSize)

		for i, node in ipairs(bone_nodes) do
			local parent = parent_bones[node]
			names[i] = nodes[node].Name
			parents[i] = parent
			rigid[i] = get_rigid(worlds[node])
			local inverse = invert_rigid(rigid[i])

			for k = 1, 12 do
				inverse_bind[(i - 1) * 12 + k - 1] = inverse[k]
			end

			write_pose(
				parent >= 0 and
					dae.Multiply(invert_rigid(rigid[parent + 1]), rigid[i]) or
					rigid[i],
				bind,
				(i - 1) * 7
			)
		end

		skeleton_callback(
			Skeleton.New{
				BoneNames = names,
				Parents = parents,
				BindLocal = bind,
				InverseBind = inverse_bind,
			}
		)
	end

	local materials, flips = {}, {}

	local function get_material(id)
		id = id or ""

		if not materials[id] then
			local info = data.Materials[id] or {}
			local color = info.Color or {1, 1, 1, 1}
			local texture = info.Texture and resolve_image(directory, info.Texture)
			local extension = texture and texture:lower():match("%.(%w+)$")
			-- the first row of a texture is the top of the picture, but these are loaded from the bottom up like in the file
			flips[id] = extension ~= "png" and extension ~= "bmp"
			local alpha = texture and get_companion(texture, "_A")
			local cutout = alpha and get_cutout(texture, alpha)
			local normal = texture and get_companion(texture, "_N")
			local roughness = texture and get_companion(texture, "_M_Roughness")
			materials[id] = Material.New{
				Name = info.Name or path,
				ColorMultiplier = Color(color[1], color[2], color[3], 1),
				MetallicMultiplier = 0,
				RoughnessMultiplier = roughness and 1 or 0.6,
				RoughnessTexture = roughness and Material.LinearTexture(roughness),
				NormalTexture = normal and Material.LinearTexture(normal),
				AlbedoTexture = cutout or texture and Material.SRGBTexture(texture),
				-- hair and lace are single sheets
				AlphaTest = cutout ~= nil,
				AlphaCoverage = cutout ~= nil,
				AlphaCutoff = cutout and 0.33 or nil,
				DoubleSided = cutout ~= nil,
			}
		end

		return materials[id], flips[id]
	end

	for node_index, node in ipairs(nodes) do
		for _, instance in ipairs(node.Instances) do
			local controller = instance.Controller and data.Controllers[instance.Controller]
			local geometry_id = controller and controller.Geometry or instance.Geometry
			local geometry = assert(data.Geometries[geometry_id], "missing geometry " .. tostring(geometry_id))
			local joints = skins[instance]
			local joint_bones, joint_matrices = {}, {}

			if joints then
				for i, joint in ipairs(joints) do
					joint_bones[i] = bones[joint]
					joint_matrices[i] = dae.Multiply(dae.Multiply(worlds[joint], controller.InverseBind[i]), controller.BindShape)
				end
			end

			for _, primitive in ipairs(geometry.Primitives) do
				if primitive.CornerCount > 0 then
					local material, flip_v = get_material(instance.Materials[primitive.Material] or primitive.Material)
					local vertices, vertex_count, indices, index_count, origins = build_vertices(primitive, flip_v)

					if not primitive.Inputs.NORMAL then
						build_normals(vertices, vertex_count, indices, index_count)
					end

					local skin

					if joints then
						skin = bind_vertices(vertices, vertex_count, origins, controller, joint_bones, joint_matrices)
					else
						for i = 0, vertex_count - 1 do
							transform_vertex(vertices[i], worlds[node_index])
						end

						local bone = bones[node_index] or parent_bones[node_index]

						if bone >= 0 then
							skin = {
								BoneIndices = uint16_array_t(vertex_count * 4),
								BoneWeights = float_array_t(vertex_count * 4),
								Flexes = {},
							}

							for i = 0, vertex_count - 1 do
								skin.BoneIndices[i * 4] = bone
								skin.BoneWeights[i * 4] = 1
							end
						end
					end

					-- triangles are counter clockwise seen from their front in the file and the other way around here
					if get_determinant(joints and joint_matrices[1] or worlds[node_index]) > 0 then
						for i = 0, index_count - 3, 3 do
							indices[i + 1], indices[i + 2] = indices[i + 2], indices[i + 1]
						end
					end

					vertex_math.BuildTangents(vertices, vertex_count, indices, index_count)
					local polygon = Polygon3D.New()
					polygon:SetName(path)
					polygon:UploadVertexArray(vertices, vertex_count, indices, index_count, false, nil, nil, "uint32_t")
					polygon.Skin = skin
					mesh_callback(polygon, material)
				end
			end
		end
	end
end

model_loader.AddModelDecoder("dae", decode)
return {Decode = decode}
