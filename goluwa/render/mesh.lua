local ffi = require("ffi")
local VertexBuffer = import("goluwa/render/vertex_buffer.lua")
local IndexBuffer = import("goluwa/render/index_buffer.lua")
local render = import("goluwa/render/render.lua")
local objects = import("goluwa/objects/objects.lua")
local memcmp = import("goluwa/bindings/memory.lua").memcmp
local Mesh = objects.CreateTemplate("render_mesh")

local function get_attribute_component_count(attribute)
	if attribute.lua_type then
		return math.max(1, ffi.sizeof(attribute.lua_type) / ffi.sizeof("float"))
	end

	if attribute.format then
		if attribute.format:find("r32g32b32a32", 1, true) then return 4 end

		if attribute.format:find("r32g32b32", 1, true) then return 3 end

		if attribute.format:find("r32g32", 1, true) then return 2 end
	end

	return 1
end

local function normalize_vertex_index(index)
	if index == 0 then return 0 end

	return index - 1
end

local function get_vertex_field(vertex_buffer, attribute, index)
	local normalized_index = normalize_vertex_index(index)
	local vertex = vertex_buffer:GetVertices()[normalized_index]

	if type(vertex) == "number" then
		local base_offset = normalized_index * vertex_buffer.stride + attribute.offset
		return ffi.cast("float*", vertex_buffer.data + base_offset)
	end

	return vertex[attribute.lua_name]
end

local function is_command_buffer(obj)
	return type(obj) == "table" and obj.BindVertexBuffer and obj.Draw
end

local function is_index_buffer(obj)
	return type(obj) == "table" and obj.GetBuffer and obj.GetIndexType and obj.GetIndexCount
end

local function get_active_command_buffer(level)
	local cmd = render.GetCommandBuffer()

	if not cmd then
		error(
			"Cannot draw without active command buffer. Must be called during Draw2D event.",
			level or 2
		)
	end

	return cmd
end

local function normalize_primitive_topology(mode)
	local tr = {
		triangles = "triangle_list",
		triangle = "triangle_list",
		triangle_list = "triangle_list",
		strip = "triangle_strip",
		triangle_strip = "triangle_strip",
		fan = "triangle_fan",
		triangle_fan = "triangle_fan",
		lines = "line_list",
		line = "line_list",
		line_list = "line_list",
		line_strip = "line_strip",
		points = "point_list",
		point = "point_list",
		point_list = "point_list",
	}
	return tr[mode] or mode or "triangle_list"
end

local function build_mesh_buffer_name(name, suffix)
	if not name or name == "" then return "mesh " .. suffix end

	return name .. " " .. suffix
end

function Mesh:GetVertexAttributeInfo(name)
	if not self.vertex_attribute_lookup then
		self.vertex_attribute_lookup = {}

		for _, attribute in ipairs(self.vertex_buffer.vertex_attributes) do
			self.vertex_attribute_lookup[attribute.lua_name] = attribute
		end
	end

	local attribute = self.vertex_attribute_lookup[name]

	if not attribute then
		error("unknown vertex attribute: " .. tostring(name), 2)
	end

	return attribute
end

local function assert_indices_reach_vertices(self)
	local index_buffer = self.index_buffer

	if
		index_buffer:GetIndexType() == "uint16" and
		self.vertex_buffer:GetVertexCount() > 65536
	then
		error(
			"mesh " .. tostring(self.debug_name) .. " has " .. self.vertex_buffer:GetVertexCount() .. " vertices but 16 bit indices",
			3
		)
	end
end

function Mesh.New(vertex_attributes, vertices, indices, index_type, index_count, name, mode)
	local self = Mesh:CreateObject()
	self.debug_name = name
	self.vertex_buffer = VertexBuffer.New(vertices, vertex_attributes, build_mesh_buffer_name(name, "vertices"), mode)
	self.mode = "triangle_list"

	if indices then
		if is_index_buffer(indices) then
			self.index_buffer = indices
		elseif type(indices) == "cdata" and index_count then
			self.index_buffer = IndexBuffer.FromPointer(
				indices,
				index_count,
				index_type,
				build_mesh_buffer_name(name, "indices"),
				mode == "host"
			)
		else
			self.index_buffer = IndexBuffer.New(indices, index_type, build_mesh_buffer_name(name, "indices"))
		end

		assert_indices_reach_vertices(self)
	end

	return self
end

-- a mesh over a vertex buffer that is kept by the caller (removing the mesh leaves it)
function Mesh.FromVertexBuffer(vertex_buffer, index_buffer, name)
	local self = Mesh:CreateObject()
	self.debug_name = name
	self.vertex_buffer = vertex_buffer
	self.index_buffer = index_buffer
	self.mode = "triangle_list"
	assert_indices_reach_vertices(self)
	return self
end

local mesh_content_cache = table.weak("v")

local function sample_bytes(ptr, size)
	local words = ffi.cast("const uint32_t *", ptr)
	local count = math.floor(size / 4)
	local hash = size

	for i = 0, count - 1, math.max(1, math.floor(count / 256)) do
		hash = bit.bxor(bit.rol(hash, 7), words[i])
	end

	return hash
end

local function index_byte_size(index_type, index_count)
	return ffi.sizeof(index_type == "uint32_t" and "uint32_t" or "uint16_t") * index_count
end

-- the key only samples the content, a cached mesh is reused when its bytes compare equal
local function mesh_content_key(vertex_attributes, vertices, indices, index_type, index_count, extras)
	if type(vertices) ~= "cdata" then return nil end

	local index_part = ""

	if indices ~= nil then
		if type(indices) ~= "cdata" or not index_count then return nil end

		local size = index_byte_size(index_type, index_count)
		index_part = size .. ":" .. sample_bytes(indices, size)
	end

	return tostring(vertex_attributes) .. "\1" .. tostring(index_type) .. "\1" .. sample_bytes(vertices, ffi.sizeof(vertices)) .. "\1" .. index_part .. "\1" .. (
			type(extras) == "string" and
			extras or
			sample_bytes(extras, ffi.sizeof(extras))
		)
end

local function has_content(mesh, vertices, indices, index_type, index_count, extras)
	local vertex_buffer = mesh.vertex_buffer

	if
		vertex_buffer.byte_size ~= ffi.sizeof(vertices) or
		memcmp(vertex_buffer.data, vertices, vertex_buffer.byte_size) ~= 0
	then
		return false
	end

	if
		indices ~= nil and
		memcmp(mesh.index_buffer.indices, indices, index_byte_size(index_type, index_count)) ~= 0
	then
		return false
	end

	return type(extras) == "string" or
		memcmp(mesh.extras.data, extras, ffi.sizeof(extras)) == 0
end

function Mesh:SetExtras(vertex_buffer, binding, owned)
	self.extras = vertex_buffer
	self.extras_binding = binding
	self.extras_owned = owned
end

-- keeps the vertices, which may not change anymore
function Mesh.NewDeduped(
	vertex_attributes,
	vertices,
	indices,
	index_type,
	index_count,
	name,
	extras,
	create_extras
)
	local key = mesh_content_key(vertex_attributes, vertices, indices, index_type, index_count, extras)

	if key then
		local cached = mesh_content_cache[key]

		if
			cached and
			not cached.IsNull and
			has_content(cached, vertices, indices, index_type, index_count, extras)
		then
			cached.reclaimed = true
			return cached
		end
	end

	local self = Mesh.New(vertex_attributes, vertices, indices, index_type, index_count, name, "owned")

	if create_extras then self:SetExtras(create_extras()) end

	if key then
		self.content_key = key
		mesh_content_cache[key] = self
		self.owns_buffers = true
		objects.DisableFinalizer(self.vertex_buffer)

		if self.vertex_buffer.buffer then
			objects.DisableFinalizer(self.vertex_buffer.buffer)
		end

		if self.extras and self.extras_owned then
			objects.DisableFinalizer(self.extras)

			if self.extras.buffer then objects.DisableFinalizer(self.extras.buffer) end
		end

		if self.index_buffer then
			objects.DisableFinalizer(self.index_buffer)

			if self.index_buffer.buffer then
				objects.DisableFinalizer(self.index_buffer.buffer)
			end
		end
	end

	return self
end

function Mesh:CloneDynamic(vertex_buffer)
	local clone = Mesh:CreateObject()
	clone.source = self
	clone.debug_name = self.debug_name
	clone.mode = self.mode
	clone.index_buffer = self.index_buffer
	clone.vertex_buffer = vertex_buffer or
		VertexBuffer.New(
			-- the data of one that owns its vertices is only a pointer, which does not say how many there are
			self.vertex_buffer.owner or self.vertex_buffer.data,
			self.vertex_buffer.vertex_attributes,
			build_mesh_buffer_name(self.debug_name, "dynamic vertices")
		)
	clone.extras = self.extras
	clone.extras_binding = self.extras_binding
	clone.extras_owned = false
	return clone
end

function Mesh:ForgetContent()
	if self.content_key then
		if mesh_content_cache[self.content_key] == self then
			mesh_content_cache[self.content_key] = nil
		end

		self.content_key = nil
	end
end

-- The weak content cache can hand out a mesh whose finalizer is already queued. A deduped mesh is the only
-- finalizer in its tree (it removes its buffers itself), so a cache hit only has to cancel that one removal.
function Mesh.__gc(self)
	if self.reclaimed then
		self.reclaimed = nil
		setmetatable(self, getmetatable(self))
		return
	end

	if self:IsValid() then self:Remove() end

	objects.created_objects[self] = nil
end

function Mesh:OnRemove()
	local content_key = self.content_key

	if content_key then
		if mesh_content_cache[content_key] == self then
			mesh_content_cache[content_key] = nil
		end

		self.content_key = nil
	end

	if self.owns_buffers then
		if self.vertex_buffer.buffer then self.vertex_buffer.buffer:Remove() end

		self.vertex_buffer:Remove()

		if self.extras and self.extras_owned then
			if self.extras.buffer then self.extras.buffer:Remove() end

			self.extras:Remove()
		end

		if self.index_buffer then
			if self.index_buffer.buffer then self.index_buffer.buffer:Remove() end

			self.index_buffer:Remove()
		end
	end
end

function Mesh:Bind(cmd, binding_position)
	if not is_command_buffer(cmd) then
		binding_position = cmd
		cmd = get_active_command_buffer(2)
	end

	binding_position = binding_position or 0
	cmd:BindVertexBuffer(self.vertex_buffer:GetBuffer(), binding_position)

	if self.extras then
		cmd:BindVertexBuffer(self.extras:GetBuffer(), self.extras_binding)
	end

	if self.index_buffer then
		cmd:BindIndexBuffer(self.index_buffer:GetBuffer(), 0, self.index_buffer:GetIndexType())
	end
end

function Mesh:BindInstanced(cmd, extra_vertex_buffers, binding_position)
	if not is_command_buffer(cmd) then
		binding_position = extra_vertex_buffers
		extra_vertex_buffers = cmd
		cmd = get_active_command_buffer(2)
	end

	binding_position = binding_position or 0

	if not extra_vertex_buffers or #extra_vertex_buffers == 0 then
		return self:Bind(cmd, binding_position)
	end

	local buffers = self.bind_instanced_buffers_cache or {}
	self.bind_instanced_buffers_cache = buffers
	buffers[1] = self.vertex_buffer:GetBuffer()
	local count = 1

	for _, extra in ipairs(extra_vertex_buffers) do
		if extra and extra.vertex_buffer then extra = extra.vertex_buffer end

		if extra and extra.GetBuffer then extra = extra:GetBuffer() end

		count = count + 1
		buffers[count] = extra
	end

	for i = #buffers, count + 1, -1 do
		buffers[i] = nil
	end

	cmd:BindVertexBuffers(binding_position, buffers)

	if self.extras then
		cmd:BindVertexBuffer(self.extras:GetBuffer(), self.extras_binding)
	end

	if self.index_buffer then
		cmd:BindIndexBuffer(self.index_buffer:GetBuffer(), 0, self.index_buffer:GetIndexType())
	end
end

function Mesh:DrawIndexed(cmd, index_count, instance_count, first_index, vertex_offset, first_instance)
	if not is_command_buffer(cmd) then
		first_instance = vertex_offset
		vertex_offset = first_index
		first_index = instance_count
		instance_count = index_count
		index_count = cmd
		cmd = get_active_command_buffer(2)
	end

	cmd:DrawIndexed(
		index_count or self.index_buffer:GetIndexCount(),
		instance_count or 1,
		first_index or 0,
		vertex_offset or 0,
		first_instance or 0
	)
end

function Mesh:Draw(cmd, vertex_count, instance_count, first_vertex, first_instance)
	if not is_command_buffer(cmd) then
		local index_buffer = is_index_buffer(cmd) and cmd or self.index_buffer
		local count = is_index_buffer(cmd) and vertex_count or cmd
		local active_cmd = get_active_command_buffer(2)
		self:Bind(active_cmd, 0)

		if index_buffer then
			active_cmd:BindIndexBuffer(index_buffer:GetBuffer(), 0, index_buffer:GetIndexType())
			active_cmd:DrawIndexed(count or index_buffer:GetIndexCount(), 1, 0, 0, 0)
		else
			active_cmd:Draw(count or self.vertex_buffer:GetVertexCount(), 1, 0, 0)
		end

		return
	end

	cmd:Draw(
		vertex_count or self.vertex_buffer:GetVertexCount(),
		instance_count or 1,
		first_vertex or 0,
		first_instance or 0
	)
end

function Mesh:DrawInstanced(
	cmd,
	instance_count,
	extra_vertex_buffers,
	index_count,
	first_index,
	vertex_offset,
	first_instance
)
	if not is_command_buffer(cmd) then
		first_instance = vertex_offset
		vertex_offset = first_index
		first_index = index_count
		index_count = extra_vertex_buffers
		extra_vertex_buffers = instance_count
		instance_count = cmd
		cmd = get_active_command_buffer(2)
	end

	self:BindInstanced(cmd, extra_vertex_buffers, 0)

	if self.index_buffer then
		cmd:DrawIndexed(
			index_count or self.index_buffer:GetIndexCount(),
			instance_count or 1,
			first_index or 0,
			vertex_offset or 0,
			first_instance or 0
		)
		return
	end

	cmd:Draw(
		self.vertex_buffer:GetVertexCount(),
		instance_count or 1,
		0,
		first_instance or 0
	)
end

function Mesh:DrawInstancedIndirect(cmd, indirect_buffer, indirect_offset, extra_vertex_buffers, draw_count, stride)
	if not is_command_buffer(cmd) then
		stride = draw_count
		draw_count = extra_vertex_buffers
		extra_vertex_buffers = indirect_offset
		indirect_offset = indirect_buffer
		indirect_buffer = cmd
		cmd = get_active_command_buffer(2)
	end

	self:BindInstanced(cmd, extra_vertex_buffers, 0)

	if self.index_buffer then
		cmd:DrawIndexedIndirect(indirect_buffer, indirect_offset or 0, draw_count or 1, stride)
		return
	end

	cmd:DrawIndirect(indirect_buffer, indirect_offset or 0, draw_count or 1, stride)
end

function Mesh:GetVertices()
	return self.vertex_buffer:GetVertices()
end

function Mesh:GetVertexCount()
	return self.vertex_buffer:GetVertexCount()
end

function Mesh:SetVertex(index, name, ...)
	local attribute = self:GetVertexAttributeInfo(name)
	local field = get_vertex_field(self.vertex_buffer, attribute, index)
	local argc = select("#", ...)

	if argc == 1 then
		local value = ...

		if type(value) == "table" then
			for i = 0, get_attribute_component_count(attribute) - 1 do
				field[i] = value[i + 1] or 0
			end
		else
			field[0] = value

			for i = 1, get_attribute_component_count(attribute) - 1 do
				field[i] = 0
			end
		end

		return
	end

	for i = 0, get_attribute_component_count(attribute) - 1 do
		field[i] = select(i + 1, ...) or 0
	end
end

function Mesh:GetVertex(index, name)
	local attribute = self:GetVertexAttributeInfo(name)
	local field = get_vertex_field(self.vertex_buffer, attribute, index)
	local component_count = get_attribute_component_count(attribute)
	local out = {}

	for i = 0, component_count - 1 do
		out[i + 1] = field[i]
	end

	return unpack(out, 1, component_count)
end

function Mesh:GetVertexBufferAddress()
	return self.vertex_buffer:GetBuffer():GetDeviceAddress()
end

function Mesh:GetExtrasBufferAddress()
	if not self.extras then return 0 end

	return self.extras:GetBuffer():GetDeviceAddress()
end

function Mesh:GetIndexBufferAddress()
	if not self.index_buffer then return 0 end

	return self.index_buffer:GetBuffer():GetDeviceAddress()
end

function Mesh:Upload()
	self.vertex_buffer:Upload()
end

function Mesh:UpdateBuffer()
	return self:Upload()
end

function Mesh:SetMode(mode)
	self.mode = normalize_primitive_topology(mode)
end

function Mesh:GetMode()
	return normalize_primitive_topology(self.mode)
end

function Mesh:SetDrawHint(usage)
	self.draw_hint = usage
end

function Mesh:GetDrawHint()
	return self.draw_hint
end

function Mesh:ComputeAABB()
	local AABB = import("goluwa/structs/aabb.lua")
	local vertices = self:GetVertices()

	if not vertices or self.vertex_buffer.vertex_count == 0 then
		return AABB(0, 0, 0, 0, 0, 0)
	end

	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge
	local attrs = self.vertex_buffer.vertex_attributes
	local has_lua_type = attrs[1] and attrs[1].lua_type

	if has_lua_type then
		for i = 0, self.vertex_buffer.vertex_count - 1 do
			local v = vertices[i]
			local x, y, z = v.position[0], v.position[1], v.position[2]

			if x < min_x then min_x = x end

			if y < min_y then min_y = y end

			if z < min_z then min_z = z end

			if x > max_x then max_x = x end

			if y > max_y then max_y = y end

			if z > max_z then max_z = z end
		end
	else
		local stride_floats = self.vertex_buffer.stride / require("ffi").sizeof("float")

		for i = 0, self.vertex_buffer.vertex_count - 1 do
			local base = i * stride_floats
			local x, y, z = vertices[base + 0], vertices[base + 1], vertices[base + 2]

			if x < min_x then min_x = x end

			if y < min_y then min_y = y end

			if z < min_z then min_z = z end

			if x > max_x then max_x = x end

			if y > max_y then max_y = y end

			if z > max_z then max_z = z end
		end
	end

	return AABB(min_x, min_y, min_z, max_x, max_y, max_z)
end

function Mesh:UploadIndices(indices, index_type)
	if not self.index_buffer then
		self.index_buffer = IndexBuffer.New(indices, index_type, build_mesh_buffer_name(self.debug_name, "indices"))

		-- see Mesh.__gc: a deduped mesh removes its buffers itself, one with a finalizer of its own would be removed
		-- under a mesh that the cache hands out again
		if self.owns_buffers then
			objects.DisableFinalizer(self.index_buffer)

			if self.index_buffer.buffer then
				objects.DisableFinalizer(self.index_buffer.buffer)
			end
		end

		assert_indices_reach_vertices(self)
	else
		self.index_buffer.indices = indices
		self.index_buffer.index_count = #indices
		local index_data = ffi.new(self.index_buffer.index_type .. "[?]", #indices)

		for i, idx in ipairs(indices) do
			index_data[i - 1] = idx
		end

		local byte_size = ffi.sizeof(self.index_buffer.index_type) * #indices
		self.index_buffer.byte_size = byte_size

		if not self.index_buffer.buffer or self.index_buffer.buffer_size ~= byte_size then
			self.index_buffer.buffer = render.CreateBuffer{
				buffer_usage = "index_buffer",
				data_type = self.index_buffer.index_type,
				data = index_data,
				byte_size = byte_size,
				name = build_mesh_buffer_name(self.debug_name, "indices"),
			}
			self.index_buffer.buffer_size = byte_size
		else
			self.index_buffer.buffer:CopyData(index_data, byte_size)
		end
	end
end

return Mesh:Register()
