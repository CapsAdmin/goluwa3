local ffi = require("ffi")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local units = import("lua/ut2004_loader/units.lua")
local static_mesh = {}
local uint32_array_t = ffi.typeof("uint32_t[?]")
local float_ptr = ffi.typeof("const float *")
local uint16_ptr = ffi.typeof("const uint16_t *")

-- UStaticMesh render data: sections, the position/normal stream, the first uv stream and the index buffer
function static_mesh.Read(pkg, export)
	local props = pkg:ReadExport(export)
	local r = pkg:SeekData(export)
	local min = {r:Vector()}
	local max = {r:Vector()}
	r:Skip(1 + 16)
	local sections = {}

	for i = 1, r:Compact() do
		sections[i] = {
			is_strip = r:I32() ~= 0,
			first_index = r:U16(),
			min_vertex = r:U16(),
			max_vertex = r:U16(),
		}
		r:U16()
		sections[i].triangle_count = r:U16()
	end

	r:Skip(25)
	local vertex_count = r:Compact()
	local positions = ffi.cast(float_ptr, r:Pointer())
	r:Skip(vertex_count * 24 + 4)
	r:Skip(r:Compact() * 4 + 4)
	r:Skip(r:Compact() * 4 + 4)
	local uvs

	for i = 1, r:Compact() do
		local count = r:Compact()

		if i == 1 and count == vertex_count then
			uvs = ffi.cast(float_ptr, r:Pointer())
		end

		r:Skip(count * 8 + 8)
	end

	local index_count = r:Compact()
	local indices = ffi.cast(uint16_ptr, r:Pointer())
	r:Skip(index_count * 2)

	for _, section in ipairs(sections) do
		local last = section.first_index + section.triangle_count * (
				section.is_strip and
				1 or
				3
			) + (
				section.is_strip and
				2 or
				0
			)

		if last > index_count then
			error(
				string.format("%s: section indices end at %d of %d", export.object_name, last, index_count)
			)
		end
	end

	local materials = {}
	local collides = {}

	if props.Materials then
		for i, slot in ipairs(pkg:ReadStructArray(props.Materials)) do
			materials[i] = slot.Material or 0
			collides[i] = slot.EnableCollision == true
		end
	end

	return {
		name = export.object_name,
		pkg = pkg,
		min = min,
		max = max,
		sections = sections,
		vertex_count = vertex_count,
		vertices = positions,
		uvs = uvs,
		index_count = index_count,
		indices = indices,
		materials = materials,
		collides = collides,
	}
end

-- the vertex indices of a section's triangles, strips unrolled and their degenerate triangles dropped
function static_mesh.GetSectionTriangles(mesh, section)
	local src_indices = mesh.indices
	local triangles = {}

	if section.is_strip then
		for i = 0, section.triangle_count - 1 do
			local a = src_indices[section.first_index + i]
			local b = src_indices[section.first_index + i + 1]
			local c = src_indices[section.first_index + i + 2]

			if i % 2 == 1 then b, c = c, b end

			if a ~= b and b ~= c and a ~= c then
				triangles[#triangles + 1] = a
				triangles[#triangles + 1] = b
				triangles[#triangles + 1] = c
			end
		end
	else
		for i = 0, section.triangle_count * 3 - 1 do
			triangles[i + 1] = src_indices[section.first_index + i]
		end
	end

	return triangles
end

-- one submesh per section in engine space; mirror flips the local x axis for actors with a negative determinant
function static_mesh.BuildSubmeshes(mesh, mirror)
	local scale = units.SCALE
	local sign = mirror and -1 or 1
	local src, uvs = mesh.vertices, mesh.uvs
	local submeshes = {}

	for section_index, section in ipairs(mesh.sections) do
		local triangles = static_mesh.GetSectionTriangles(mesh, section)

		if triangles[1] then
			local base, last = math.huge, -1

			for _, index in ipairs(triangles) do
				base, last = math.min(base, index), math.max(last, index)
			end

			if last >= mesh.vertex_count then
				error(string.format("%s: index %d past %d vertices", mesh.name, last, mesh.vertex_count))
			end

			local count = last - base + 1
			local vertices = vertex_math.VertexType(count)
			local min_x, min_y, min_z = math.huge, math.huge, math.huge
			local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

			for i = 0, count - 1 do
				local s = (base + i) * 6
				local vertex = vertices[i]
				local x, y, z = src[s + 1] * scale * sign, src[s + 2] * scale, -src[s] * scale
				vertex.position[0], vertex.position[1], vertex.position[2] = x, y, z
				vertex.normal[0], vertex.normal[1], vertex.normal[2] = src[s + 4] * sign, src[s + 5], -src[s + 3]

				if uvs then
					vertex.uv[0], vertex.uv[1] = uvs[(base + i) * 2], uvs[(base + i) * 2 + 1]
				end

				vertex.vertex_color[0], vertex.vertex_color[1], vertex.vertex_color[2], vertex.vertex_color[3] = 1, 1, 1, 1
				min_x, min_y, min_z = math.min(min_x, x), math.min(min_y, y), math.min(min_z, z)
				max_x, max_y, max_z = math.max(max_x, x), math.max(max_y, y), math.max(max_z, z)
			end

			local index_count = #triangles
			local indices = uint32_array_t(index_count)

			for i = 0, index_count - 3, 3 do
				indices[i] = triangles[i + 1] - base

				if mirror then
					indices[i + 1], indices[i + 2] = triangles[i + 2] - base, triangles[i + 3] - base
				else
					indices[i + 1], indices[i + 2] = triangles[i + 3] - base, triangles[i + 2] - base
				end
			end

			vertex_math.BuildTangents(vertices, count, indices, index_count)
			submeshes[#submeshes + 1] = {
				material_index = section_index,
				vertices = vertices,
				vertex_count = count,
				indices = indices,
				index_count = index_count,
				min = {min_x, min_y, min_z},
				max = {max_x, max_y, max_z},
			}
		end
	end

	return submeshes
end

return static_mesh
