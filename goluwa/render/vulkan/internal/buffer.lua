local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local render = import("goluwa/render/render.lua")
local render_stats = import("goluwa/render/stats.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local Memory = import("goluwa/render/vulkan/internal/memory.lua")
local buffer_pool = import("goluwa/render/vulkan/internal/buffer_pool.lua")
local Buffer = objects.CreateTemplate("vulkan_buffer")
local VkBufferBox = ffi.typeof("$[1]", vulkan.vk.VkBuffer)
Buffer.mesh_address_release_serial = 0

local function build_buffer_memory_name(name)
	if not name or name == "" then return nil end

	return name .. " memory"
end

vulkan.SetupDebugFunctions(
	Buffer,
	vulkan.vk.VkObjectType.VK_OBJECT_TYPE_BUFFER,
	{
		onSetDebugName = function(self, name)
			if self.memory and self.memory.SetDebugName then
				self.memory:SetDebugName(build_buffer_memory_name(name))
			end
		end,
		onSetObjectTag = function(self, key, value)
			if self.memory and self.memory.SetObjectTag then
				self.memory:SetObjectTag(key, value)
			end
		end,
	}
)
local MIN_FAST_HEAP_SIZE = 2 ^ 30

local function is_plain_host_memory(properties)
	if not properties then return true end

	if type(properties) ~= "table" or #properties ~= 2 then return false end

	local visible, coherent

	for _, name in ipairs(properties) do
		visible = visible or name == "host_visible"
		coherent = coherent or name == "host_coherent"
	end

	return visible and coherent
end

function Buffer.New(config)
	local device = config.device
	local size = config.size
	assert(size > 0, "buffer size must be greater than 0")
	local usage = config.usage
	local properties = config.properties
	local mesh_storage = false

	if type(usage) == "table" then
		for _, u in ipairs(usage) do
			if u == "vertex_buffer" or u == "index_buffer" then
				mesh_storage = true

				break
			end
		end
	end

	if mesh_storage and device.ray_tracing_supported then
		usage = {unpack(usage)}
		table.insert(usage, "acceleration_structure_build_input_read_only_khr")
	elseif device.ray_query_emulated and type(usage) == "table" then
		local kept = {}

		for _, u in ipairs(usage) do
			if not u:starts_with("acceleration_structure_") then kept[#kept + 1] = u end
		end

		usage = kept
	end

	local ptr = VkBufferBox()
	vulkan.assert(
		vulkan.lib.vkCreateBuffer(
			device.ptr[0],
			vulkan.vk.s.BufferCreateInfo{
				flags = 0,
				size = size,
				usage = usage,
				sharingMode = device.queue_family_count > 1 and "concurrent" or "exclusive",
				queueFamilyIndexCount = device.queue_family_count > 1 and device.queue_family_count or 0,
				pQueueFamilyIndices = device.queue_family_count > 1 and device.queue_family_indices or nil,
			},
			nil,
			ptr
		),
		"failed to create buffer"
	)
	local self = Buffer:CreateObject{
		ptr = ptr,
		size = size,
		device = device,
		mapped_data = nil,
		mesh_storage = mesh_storage,
		keep_mapped = config.keep_mapped,
	}
	local requirements = device:GetBufferMemoryRequirements(self)
	local allocate_flags

	if type(usage) == "table" then
		for _, u in ipairs(usage) do
			if u == "shader_device_address" then
				allocate_flags = allocate_flags or {}
				table.insert(allocate_flags, "device_address")

				break
			end
		end
	end

	local memory_label = string.format("buffer %s size=%d", config.label or "unnamed", requirements.size)
	self.label = config.label
	local fast_type
	local default_type = device.physical_device:FindMemoryType(requirements.memoryTypeBits, properties or {"host_visible", "host_coherent"})

	if is_plain_host_memory(properties) then
		fast_type = device.physical_device:FindFastHostMemoryType(requirements.memoryTypeBits, MIN_FAST_HEAP_SIZE)
	end

	self.pool_allocation = buffer_pool.Allocate(
		device,
		fast_type or default_type,
		allocate_flags,
		requirements.size,
		requirements.alignment
	)

	if not self.pool_allocation then
		if fast_type then
			local ok, memory = pcall(
				Memory.New,
				device,
				{
					size = requirements.size,
					type_index = fast_type,
					flags = allocate_flags,
					label = memory_label,
				}
			)

			if ok then self.memory = memory end
		end

		if not self.memory then
			self.memory = Memory.New(
				device,
				{
					size = requirements.size,
					type_index = default_type,
					flags = allocate_flags,
					label = memory_label,
				}
			)
		end
	end

	self:BindMemory()
	return self
end

function Buffer:GetSize()
	return self.size
end

function Buffer:OnRemove()
	if self.device_address and self.mesh_storage then
		Buffer.mesh_address_release_serial = Buffer.mesh_address_release_serial + 1
	end

	Buffer.addressed[self] = nil

	if
		self.mapped_data and
		not self.pool_allocation and
		self.device:IsValid() and
		self.memory and
		self.memory:IsValid()
	then
		vulkan.lib.vkUnmapMemory(self.device.ptr[0], self.memory.ptr[0])
		self.mapped_data = nil
	end

	if self.device:IsValid() then
		local device = self.device
		local device_ptr = device.ptr[0]
		local buffer_ptr = self.ptr[0]
		self.ptr[0] = nil
		local pool_allocation = self.pool_allocation

		device:DeferRelease(function()
			vulkan.lib.vkDestroyBuffer(device_ptr, buffer_ptr, nil)

			if pool_allocation then buffer_pool.Free(pool_allocation) end
		end)
	end

	if self.memory and self.memory:IsValid() then
		self.memory:Remove()
		self.memory = nil
	end
end

function Buffer:BindMemory()
	local allocation = self.pool_allocation
	vulkan.assert(
		vulkan.lib.vkBindBufferMemory(
			self.device.ptr[0],
			self.ptr[0],
			(allocation and allocation.block.memory or self.memory).ptr[0],
			allocation and allocation.offset or 0
		),
		"failed to bind image memory"
	)
end

function Buffer:GetDeviceAddress()
	local address = self.device_address

	if address then return address end

	if not vulkan.lib.vkGetBufferDeviceAddress then return 0 end

	local info = vulkan.vk.VkBufferDeviceAddressInfo{
		sType = vulkan.vk.VkStructureType.VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO,
		buffer = self.ptr[0],
	}
	address = vulkan.lib.vkGetBufferDeviceAddress(self.device.ptr[0], info)
	self.device_address = address
	Buffer.addressed[self] = true
	return address
end

Buffer.addressed = setmetatable({}, {__mode = "k"})
local DESCRIBE_RANGE = 64 * 1024 * 1024

table.insert(import("goluwa/render/vulkan/internal/checkpoints.lua").address_describers, function(address)
	local best = {}

	for buffer in pairs(Buffer.addressed) do
		local first = tonumber(buffer.device_address)
		local size = buffer.size or 0
		local distance = address < first and
			first - address or
			(
				address >= first + size and
				address - (
					first + size
				) + 1 or
				0
			)

		if distance <= DESCRIBE_RANGE then
			best[#best + 1] = {
				distance = distance,
				first = first,
				size = size,
				label = buffer.label or "unnamed",
			}
		end
	end

	table.sort(best, function(a, b)
		return a.distance < b.distance
	end)

	local lines = {}

	for i = 1, math.min(#best, 3) do
		local b = best[i]
		lines[#lines + 1] = string.format(
			"buffer %q 0x%x size %d: %s",
			b.label,
			b.first,
			b.size,
			b.distance == 0 and
				"contains it" or
				string.format("%d bytes %s", b.distance, address < b.first and "before it" or "past its end")
		)
	end

	return #lines > 0 and table.concat(lines, "\n    ") or nil
end)

function Buffer:Map(offset, size)
	if not self.mapped_data then
		local allocation = self.pool_allocation

		if allocation then
			local block = allocation.block

			if not block.mapped then
				local data = ffi.new("void*[1]")
				vulkan.lib.vkMapMemory(self.device.ptr[0], block.memory.ptr[0], 0, block.memory.size, 0, data)
				block.mapped = ffi.cast("uint8_t *", data[0])
			end

			self.mapped_data = block.mapped + allocation.offset
		else
			local data = ffi.new("void*[1]")
			vulkan.lib.vkMapMemory(self.device.ptr[0], self.memory.ptr[0], 0, self.size, 0, data)
			self.mapped_data = ffi.cast("uint8_t *", data[0])
		end
	end

	if offset and offset ~= 0 then return self.mapped_data + offset end

	return self.mapped_data
end

function Buffer:Unmap()
	if self.pool_allocation then
		self.mapped_data = nil
	elseif self.mapped_data and not self.keep_mapped then
		vulkan.lib.vkUnmapMemory(self.device.ptr[0], self.memory.ptr[0])
		self.mapped_data = nil
	end
end

function Buffer:CopyData(src_data, size, offset)
	size = size or self.size
	local data = self:Map(offset or 0, size)
	ffi.copy(data, src_data, size)
	self:Unmap()

	if render.stats then render_stats.AddUploadedBytes(size) end
end

return Buffer:Register()
