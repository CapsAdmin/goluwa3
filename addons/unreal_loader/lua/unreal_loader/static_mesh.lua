local ffi = require("ffi")
local Buffer = import("goluwa/structs/buffer.lua")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local units = import("lua/unreal_loader/units.lua")
local package = import("lua/unreal_loader/package.lua")
local mesh_description = import("lua/unreal_loader/mesh_description.lua")
local static_mesh = {}
local MAX_TEXCOORDS = 8
local float_array_t = ffi.typeof("float[?]")
local int32_array_t = ffi.typeof("int32_t[?]")
local uint32_array_t = ffi.typeof("uint32_t[?]")
local uint8_array_t = ffi.typeof("uint8_t[?]")

local function read_array(buf, element_size, ctype, components)
	local count = buf:ReadI32()

	if count < 0 or count * element_size > buf:GetSize() - buf:GetPosition() then
		error("raw mesh array out of bounds")
	end

	local out = ctype(math.max(count * components, 1))
	ffi.copy(out, buf:GetBuffer() + buf:GetPosition(), count * element_size)
	buf:Advance(count * element_size)
	return out, count
end

function static_mesh.ReadRawMesh(bytes)
	local buf = Buffer.New(bytes, #bytes)
	local raw = {}
	raw.version = buf:ReadI32()
	raw.licensee_version = buf:ReadI32()
	raw.face_materials, raw.face_count = read_array(buf, 4, int32_array_t, 1)
	raw.face_smoothing = read_array(buf, 4, uint32_array_t, 1)
	raw.positions, raw.position_count = read_array(buf, 12, float_array_t, 3)
	raw.wedge_indices, raw.wedge_count = read_array(buf, 4, uint32_array_t, 1)
	raw.tangent_x, raw.tangent_x_count = read_array(buf, 12, float_array_t, 3)
	raw.tangent_y, raw.tangent_y_count = read_array(buf, 12, float_array_t, 3)
	raw.tangent_z, raw.tangent_z_count = read_array(buf, 12, float_array_t, 3)
	raw.texcoords = {}
	raw.texcoord_counts = {}

	for i = 1, MAX_TEXCOORDS do
		raw.texcoords[i], raw.texcoord_counts[i] = read_array(buf, 8, float_array_t, 2)
	end

	raw.colors, raw.color_count = read_array(buf, 4, uint8_array_t, 4)
	return raw
end

do
	local function swap_wedges(array, components, a, b)
		for c = 0, components - 1 do
			array[a * components + c], array[b * components + c] = array[b * components + c], array[a * components + c]
		end
	end

	-- the source mesh is stored as imported; unreal scales it by the source model's BuildScale3D when it builds
	local function apply_build_scale(raw, scale)
		local sx, sy, sz = scale.x or scale[1] or 1, scale.y or scale[2] or 1, scale.z or scale[3] or 1

		if sx == 1 and sy == 1 and sz == 1 then return raw end

		local p = raw.positions

		for i = 0, raw.position_count - 1 do
			p[i * 3], p[i * 3 + 1], p[i * 3 + 2] = p[i * 3] * sx, p[i * 3 + 1] * sy, p[i * 3 + 2] * sz
		end

		local n = raw.tangent_z

		for i = 0, raw.tangent_z_count - 1 do
			local x, y, z = n[i * 3] / sx, n[i * 3 + 1] / sy, n[i * 3 + 2] / sz
			local length = math.sqrt(x * x + y * y + z * z)

			if length > 0 then x, y, z = x / length, y / length, z / length end

			n[i * 3], n[i * 3 + 1], n[i * 3 + 2] = x, y, z
		end

		if sx * sy * sz < 0 then
			for face = 0, raw.face_count - 1 do
				local a, b = face * 3 + 1, face * 3 + 2
				swap_wedges(raw.wedge_indices, 1, a, b)

				if raw.tangent_z_count == raw.wedge_count then
					for _, key in ipairs({"tangent_x", "tangent_y", "tangent_z"}) do
						if raw[key .. "_count"] == raw.wedge_count then
							swap_wedges(raw[key], 3, a, b)
						end
					end
				end

				for i = 1, MAX_TEXCOORDS do
					if raw.texcoord_counts[i] == raw.wedge_count then
						swap_wedges(raw.texcoords[i], 2, a, b)
					end
				end

				if raw.color_count == raw.wedge_count then swap_wedges(raw.colors, 4, a, b) end
			end
		end

		return raw
	end

	local function get_build_scale(props)
		local model = type(props.SourceModels) == "table" and props.SourceModels[1]
		local settings = type(model) == "table" and model.BuildSettings
		return type(settings) == "table" and
			type(settings.BuildScale3D) == "table" and
			settings.BuildScale3D or
			{}
	end

	function static_mesh.ReadRaw(pkg, export)
		if pkg.ue5_version > 0 then
			local largest

			for _, payload in ipairs(pkg:GetPayloads()) do
				if not largest or payload.raw_size > largest.raw_size then largest = payload end
			end

			if not largest then return nil, "static mesh has no mesh description payload" end

			return apply_build_scale(
				mesh_description.ToRawMesh(package.DecompressBuffer(pkg:GetPayloadBytes(largest))),
				get_build_scale(pkg:ReadExport(export))
			)
		end

		local models, props = static_mesh.ReadSourceModels(pkg, export)
		local model = models[1]

		if not model or not model.raw_bulk or model.raw_bulk.empty then
			return nil, "static mesh has no raw mesh source"
		end

		return apply_build_scale(static_mesh.ReadRawMesh(pkg:GetBulkDataBytes(model.raw_bulk)), get_build_scale(props))
	end
end

function static_mesh.ReadSourceModels(pkg, export)
	local props = pkg:ReadExport(export)
	local buf, stop = pkg:GetExportReader(export)
	buf:ReadU16()
	local cooked = buf:ReadU32() ~= 0

	if cooked then error(pkg.path .. ": cooked static meshes are not supported") end

	buf:ReadI32()

	if pkg.ue4_version >= 216 then buf:ReadI32() end

	if pkg.ue4_version < 242 then buf:Advance(16) end

	package.ReadFString(buf)
	buf:ReadU32()
	buf:Advance(16)

	for _ = 1, buf:ReadI32() do
		buf:ReadI32()
	end

	local models = {}
	local deprecated_raw_mesh = pkg:CustomVersion("editor") >= 28

	for i = 1, math.max(#(props.SourceModels or {}), 1) do
		local bulk = pkg:ReadBulkData(buf)
		buf:Advance(16)
		buf:ReadU32()
		local model = {raw_bulk = bulk}

		if deprecated_raw_mesh then
			if buf:ReadU32() ~= 0 then
				model.mesh_description_bulk = pkg:ReadBulkData(buf)
				buf:Advance(16)
				buf:ReadU32()
			end
		end

		models[i] = model
	end

	return models, props
end

-- mirror flips the engine local x axis, for components whose transform has a negative determinant
function static_mesh.BuildSubmeshes(raw, mirror)
	local face_count = raw.face_count
	local has_normals = raw.tangent_z_count == raw.wedge_count
	local has_uv = raw.texcoord_counts[1] == raw.wedge_count
	local uv1 = raw.texcoord_counts[2] == raw.wedge_count and raw.texcoords[2]
	local uv2 = raw.texcoord_counts[3] == raw.wedge_count and raw.texcoords[3]
	local has_color = raw.color_count == raw.wedge_count
	local by_material = {}
	local material_order = {}

	for face = 0, face_count - 1 do
		local material = raw.face_materials[face]
		local list = by_material[material]

		if not list then
			list = {}
			by_material[material] = list
			material_order[#material_order + 1] = material
		end

		list[#list + 1] = face
	end

	table.sort(material_order)
	local submeshes = {}
	local scale = units.SCALE
	local mirror_sign = mirror and -1 or 1

	for _, material in ipairs(material_order) do
		local faces = by_material[material]
		local index_count = #faces * 3
		local vertices = vertex_math.VertexType(index_count)
		local indices = uint32_array_t(index_count)
		local lookup = {}
		local vertex_count = 0
		local min_x, min_y, min_z = math.huge, math.huge, math.huge
		local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

		for f = 1, #faces do
			local face = faces[f]

			for corner = 0, 2 do
				local wedge = face * 3 + corner
				local position_index = raw.wedge_indices[wedge]
				local key

				if has_uv then
					local uv = raw.texcoords[1]

					if has_normals then
						local n = raw.tangent_z
						key = string.format(
							"%d %a %a %a %a %a",
							position_index,
							uv[wedge * 2],
							uv[wedge * 2 + 1],
							n[wedge * 3],
							n[wedge * 3 + 1],
							n[wedge * 3 + 2]
						)
					else
						key = string.format("%d %a %a", position_index, uv[wedge * 2], uv[wedge * 2 + 1])
					end
				else
					key = wedge
				end

				if uv1 and type(key) == "string" then
					key = key .. string.format(" %a %a", uv1[wedge * 2], uv1[wedge * 2 + 1])

					if uv2 then
						key = key .. string.format(" %a %a", uv2[wedge * 2], uv2[wedge * 2 + 1])
					end
				end

				local index = lookup[key]

				if not index then
					index = vertex_count
					vertex_count = vertex_count + 1
					lookup[key] = index
					local vertex = vertices[index]
					local p = raw.positions
					local ux, uy, uz = p[position_index * 3], p[position_index * 3 + 1], p[position_index * 3 + 2]
					local x, y, z = uy * scale * mirror_sign, uz * scale, -ux * scale
					vertex.position[0], vertex.position[1], vertex.position[2] = x, y, z
					min_x, min_y, min_z = math.min(min_x, x), math.min(min_y, y), math.min(min_z, z)
					max_x, max_y, max_z = math.max(max_x, x), math.max(max_y, y), math.max(max_z, z)

					if has_uv then
						local uv = raw.texcoords[1]
						vertex.uv[0], vertex.uv[1] = uv[wedge * 2], uv[wedge * 2 + 1]
					end

					if uv1 then
						vertex.uv12[0], vertex.uv12[1] = uv1[wedge * 2], uv1[wedge * 2 + 1]
					end

					if uv2 then
						vertex.uv12[2], vertex.uv12[3] = uv2[wedge * 2], uv2[wedge * 2 + 1]
					end

					if has_normals then
						local n = raw.tangent_z
						local nx, ny, nz = n[wedge * 3 + 1] * mirror_sign, n[wedge * 3 + 2], -n[wedge * 3]
						vertex.normal[0], vertex.normal[1], vertex.normal[2] = nx, ny, nz
					end

					if has_color then
						local c = raw.colors
						vertex.vertex_color[0] = c[wedge * 4 + 2] / 255
						vertex.vertex_color[1] = c[wedge * 4 + 1] / 255
						vertex.vertex_color[2] = c[wedge * 4] / 255
						vertex.vertex_color[3] = c[wedge * 4 + 3] / 255
					else
						vertex.vertex_color[0], vertex.vertex_color[1], vertex.vertex_color[2], vertex.vertex_color[3] = 1, 1, 1, 1
					end
				end

				indices[(f - 1) * 3 + corner] = index
			end
		end

		if not mirror then
			for i = 0, index_count - 3, 3 do
				indices[i + 1], indices[i + 2] = indices[i + 2], indices[i + 1]
			end
		end

		if not has_normals then
			static_mesh.BuildFlatNormals(vertices, vertex_count, indices, index_count)
		end

		vertex_math.BuildTangents(vertices, vertex_count, indices, index_count)
		submeshes[#submeshes + 1] = {
			material_index = material,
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

-- unreal's triangles wind clockwise around their normal, and the engine space indices keep that
function static_mesh.BuildFlatNormals(vertices, vertex_count, indices, index_count)
	for i = 0, index_count - 3, 3 do
		local a, b, c = vertices[indices[i]], vertices[indices[i + 1]], vertices[indices[i + 2]]
		local ap, bp, cp = a.position, b.position, c.position
		local x1, y1, z1 = cp[0] - ap[0], cp[1] - ap[1], cp[2] - ap[2]
		local x2, y2, z2 = bp[0] - ap[0], bp[1] - ap[1], bp[2] - ap[2]
		local nx, ny, nz = y1 * z2 - z1 * y2, z1 * x2 - x1 * z2, x1 * y2 - y1 * x2

		for _, v in ipairs({a, b, c}) do
			v.normal[0], v.normal[1], v.normal[2] = v.normal[0] + nx, v.normal[1] + ny, v.normal[2] + nz
		end
	end

	for i = 0, vertex_count - 1 do
		local n = vertices[i].normal
		local length = math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2])

		if length > 0 then
			n[0], n[1], n[2] = n[0] / length, n[1] / length, n[2] / length
		end
	end
end

return static_mesh
