local ffi = require("ffi")
local Buffer = import("goluwa/structs/buffer.lua")
local package = import("lua/unreal_loader/package.lua")
local mesh_description = {}

local function read_attribute_set(buf)
	local attributes = {}
	local num_elements = buf:ReadI32()
	local attribute_count = buf:ReadI32()

	if attribute_count < 0 or attribute_count > 256 then return attributes, false end

	for _ = 1, attribute_count do
		if buf:GetSize() - buf:GetPosition() < 8 then return attributes, false end

		local name = package.ReadFString(buf)
		local type_index = buf:ReadU32()
		local extent = buf:ReadI32()
		local count = buf:ReadI32()
		local channels = {}

		for c = 1, buf:ReadI32() do
			buf:ReadI32()
			local element_size = buf:ReadI32()
			local n = buf:ReadI32()

			if
				element_size <= 0 or
				n < 0 or
				element_size * n > buf:GetSize() - buf:GetPosition()
			then
				return attributes, false
			end

			channels[c] = {data = buf:GetBuffer() + buf:GetPosition(), size = element_size, count = n}
			buf:Advance(element_size * n)
			channels[c].default_size = math.max(element_size, 4)
		end

		local default_size = channels[1] and channels[1].default_size

		if not default_size then return attributes, false end

		buf:Advance(default_size)
		buf:ReadU32()
		attributes[name] = {type = type_index, extent = extent, count = count, channels = channels}
	end

	return attributes, true, num_elements
end

-- reads the ue5 mesh description up to the triangles, the elements after it hold names
function mesh_description.Read(bytes)
	local buf = Buffer.New(bytes, #bytes)
	local elements = {}

	for _ = 1, buf:ReadI32() do
		local name = package.ReadFString(buf)
		local element = {channels = {}}
		local channel_count = buf:ReadI32()

		if channel_count < 0 or channel_count > 64 then break end

		for c = 1, channel_count do
			local bits = buf:ReadI32()
			buf:Advance(math.ceil(bits / 32) * 4)
			buf:ReadI32()
			local attributes, ok, count = read_attribute_set(buf)
			element.channels[c] = {attributes = attributes, count = count, allocated = bits}

			if not ok then
				elements[name] = element
				return elements
			end
		end

		elements[name] = element

		if name == "Triangles" then break end
	end

	return elements
end

local function attribute(element, name)
	local channel = element and element.channels[1]
	return channel and channel.attributes[name]
end

-- converts to the raw mesh layout static_mesh.BuildSubmeshes takes
function mesh_description.ToRawMesh(bytes)
	local elements = mesh_description.Read(bytes)
	local positions = assert(attribute(elements.Vertices, "Position "), "no vertex positions")
	local instance_vertex = assert(attribute(elements.VertexInstances, "VertexIndex"), "no vertex instance indices")
	local triangle_instances = assert(attribute(elements.Triangles, "VertexInstanceIndex"), "no triangle indices")
	local triangle_groups = attribute(elements.Triangles, "PolygonGroupIndex")
	local normals = attribute(elements.VertexInstances, "Normal")
	local uvs = attribute(elements.VertexInstances, "TextureCoordinate")
	local colors = attribute(elements.VertexInstances, "Color")
	local face_count = triangle_instances.count
	local wedge_count = face_count * 3
	local raw = {
		face_count = face_count,
		wedge_count = wedge_count,
		texcoords = {},
		texcoord_counts = {},
	}
	raw.face_materials = ffi.new("int32_t[?]", face_count)
	raw.wedge_indices = ffi.new("uint32_t[?]", wedge_count)
	raw.positions = ffi.cast("float *", positions.channels[1].data)
	raw.position_count = positions.channels[1].count
	raw.tangent_z = ffi.new("float[?]", wedge_count * 3)
	raw.tangent_z_count = normals and wedge_count or 0
	raw.texcoords[1] = ffi.new("float[?]", wedge_count * 2)
	raw.texcoord_counts[1] = uvs and wedge_count or 0

	for k = 2, 3 do
		local channel = uvs and uvs.channels[k]

		if channel and channel.count == uvs.count then
			raw.texcoords[k] = ffi.new("float[?]", wedge_count * 2)
			raw.texcoord_counts[k] = wedge_count
		end
	end

	raw.colors = ffi.new("uint8_t[?]", wedge_count * 4)
	raw.color_count = 0
	local tri = ffi.cast("int32_t *", triangle_instances.channels[1].data)
	local groups = triangle_groups and ffi.cast("int32_t *", triangle_groups.channels[1].data)
	local vertex_of = ffi.cast("int32_t *", instance_vertex.channels[1].data)
	local n = normals and ffi.cast("float *", normals.channels[1].data)
	local uv = uvs and ffi.cast("float *", uvs.channels[1].data)

	for f = 0, face_count - 1 do
		raw.face_materials[f] = groups and groups[f] or 0

		for c = 0, 2 do
			local w = f * 3 + c
			local instance = tri[w]
			raw.wedge_indices[w] = vertex_of[instance]

			if n then
				raw.tangent_z[w * 3], raw.tangent_z[w * 3 + 1], raw.tangent_z[w * 3 + 2] = n[instance * 3], n[instance * 3 + 1], n[instance * 3 + 2]
			end

			if uv then
				raw.texcoords[1][w * 2], raw.texcoords[1][w * 2 + 1] = uv[instance * 2], uv[instance * 2 + 1]

				for k = 2, 3 do
					if raw.texcoords[k] then
						local extra = ffi.cast("float *", uvs.channels[k].data)
						raw.texcoords[k][w * 2], raw.texcoords[k][w * 2 + 1] = extra[instance * 2], extra[instance * 2 + 1]
					end
				end
			end
		end
	end

	raw.keep_alive = bytes
	return raw
end

return mesh_description
