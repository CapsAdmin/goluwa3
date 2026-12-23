local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local objects = import("goluwa/objects/objects.lua")
local VertexBuffer = objects.CreateTemplate("render_vertex_buffer")

local function calculate_stride(vertex_attributes)
	local max_offset = 0
	local last_size = 0

	for _, attr in ipairs(vertex_attributes) do
		if attr.offset >= max_offset then
			max_offset = attr.offset

			if attr.lua_type then
				last_size = ffi.sizeof(attr.lua_type)
			elseif attr.format then
				last_size = render.GetVulkanFormatSize(attr.format)
			else
				error("Attribute must have either lua_type or format", 2)
			end
		end
	end

	return max_offset + last_size
end

local function sort_offset(a, b)
	return a.offset < b.offset
end

local cached = {}

function VertexBuffer.New(vertices, vertex_attributes, name, mode)
	local self = VertexBuffer:CreateObject()
	self.debug_name = name

	if not vertex_attributes then
		error("vertex_attributes parameter is required", 2)
	end

	self.vertex_attributes = vertex_attributes
	self.stride = calculate_stride(vertex_attributes)

	if type(vertices) == "number" then
		local count = vertices
		self.vertex_count = count
		self.byte_size = self.stride * count

		-- "device": only the gpu has the vertices (a pass writes them), there is no cpu copy
		if mode ~= "device" then self.data = ffi.new("uint8_t[?]", self.byte_size) end
	elseif type(vertices) == "cdata" then
		local cdata_size = ffi.sizeof(vertices)
		self.vertex_count = cdata_size / self.stride
		self.byte_size = cdata_size

		if mode then
			self.owner = vertices
			self.data = ffi.cast("uint8_t*", vertices)
		else
			self.data = ffi.new("uint8_t[?]", self.byte_size)
			ffi.copy(self.data, vertices, self.byte_size)
		end
	elseif type(vertices) == "table" then
		local is_raw_floats = type(vertices[1]) == "number"

		if is_raw_floats then
			self.vertex_count = #vertices / (self.stride / ffi.sizeof("float"))
			self.byte_size = #vertices * ffi.sizeof("float")
			self.data = ffi.new("uint8_t[?]", self.byte_size)
			local float_ptr = ffi.cast("float*", self.data)

			for i, v in ipairs(vertices) do
				float_ptr[i - 1] = v
			end
		else
			local count = #vertices
			self.vertex_count = count
			self.byte_size = self.stride * count
			self.data = ffi.new("uint8_t[?]", self.byte_size)

			for i, vertex in ipairs(vertices) do
				local base_offset = (i - 1) * self.stride

				for _, attr in ipairs(vertex_attributes) do
					local dst_ptr = self.data + base_offset + attr.offset
					local src_value = vertex[attr.lua_name]

					if src_value then
						local val = src_value:GetFloatCopy()
						ffi.copy(dst_ptr, val, ffi.sizeof(val))
					end
				end
			end
		end
	else
		error("vertices must be a number, cdata, or table", 2)
	end

	do
		local sorted_attrs = {}

		for _, attr in ipairs(vertex_attributes) do
			table.insert(sorted_attrs, attr)
		end

		table.sort(sorted_attrs, sort_offset)

		if sorted_attrs[1] and sorted_attrs[1].lua_type then
			local fields = {}
			local types = {}

			for _, attr in ipairs(sorted_attrs) do
				table.insert(fields, string.format("$ %s;", attr.lua_name))
				table.insert(types, attr.lua_type)
			end

			local struct_def = "struct { " .. table.concat(fields, " ") .. " }"
			local vertex_type = cached[struct_def] or ffi.typeof(struct_def .. "*", unpack(types))
			cached[struct_def] = vertex_type
			self.vertices = ffi.cast(vertex_type, self.data)
		else
			self.vertices = ffi.cast("float*", self.data)
		end
	end

	if mode ~= "host" and render.IsReady() then
		self.buffer = render.CreateBuffer{
			buffer_usage = mode == "device" and
				{"vertex_buffer", "storage_buffer", "shader_device_address", "transfer_src"} or
				{"vertex_buffer", "storage_buffer", "shader_device_address"},
			data_type = "float",
			data = self.data,
			byte_size = self.byte_size,
			memory_property = mode == "device" and {"device_local"} or nil,
			name = name,
		}
	end

	return self
end

-- count: only that many vertices, from the first
function VertexBuffer:Upload(count)
	self.buffer:CopyData(self.data, count and self.byte_size / self.vertex_count * count or self.byte_size)
end

function VertexBuffer:GetBuffer()
	return self.buffer
end

function VertexBuffer:GetVertexCount()
	return self.vertex_count
end

function VertexBuffer:GetVertices()
	return self.vertices
end

function VertexBuffer:SetVertex(index, val)
	self.vertices[index] = val
end

function VertexBuffer:Draw(index_buffer, count)
	count = count or self.vertex_count
	local cmd = render.GetCommandBuffer()

	if not cmd then
		error(
			"Cannot draw without active command buffer. Must be called during Draw2D event.",
			2
		)
	end

	cmd:BindVertexBuffer(self.buffer, 0)

	if index_buffer then
		cmd:BindIndexBuffer(index_buffer:GetBuffer(), 0, index_buffer:GetIndexType())
		cmd:DrawIndexed(count, 1, 0, 0, 0)
	else
		cmd:Draw(count, 1, 0, 0)
	end
end

return VertexBuffer:Register()
