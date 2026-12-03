local startup = import("goluwa/startup.lua")
local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local render = import("goluwa/render/render.lua")
local Buffer = import("goluwa/render/vulkan/internal/buffer.lua")
local Texture = import("goluwa/render/texture.lua")
local memory = import("goluwa/bindings/memory.lua")
local render_stats = import("goluwa/render/stats.lua")
local BatchTable = objects.CreateTemplate("render3d_batch_table")
local UInt64Ptr = ffi.typeof("uint64_t *")
local REFRESH_WINDOW = 4
local WEAK_VALUES = {__mode = "v"}
local WEAK_KEYS = {__mode = "k"}
-- a mesh's addresses as of a release serial, shared by every table checking its records after the same release
local mesh_addresses = setmetatable({}, WEAK_KEYS)

local function get_mesh_addresses(mesh, release_serial)
	local entry = mesh_addresses[mesh]

	if not entry then
		entry = {}
		mesh_addresses[mesh] = entry
	end

	if entry.serial ~= release_serial then
		entry.serial = release_serial

		if mesh:IsValid() then
			entry[1], entry[2], entry[3] = mesh:GetVertexBufferAddress(),
			mesh:GetIndexBufferAddress(),
			mesh:GetExtrasBufferAddress()
		else
			entry[1], entry[2], entry[3] = 0, 0, 0
		end
	end

	return entry
end

function BatchTable.New(config)
	return BatchTable:CreateObject{
		label = config.label,
		record_type = config.record_type,
		record_size = ffi.sizeof(config.record_type),
		write_record = config.write_record,
		shared_records = config.shared_records,
		back_records = config.back_records,
		back_slots = {},
		back_list = {},
		changes = config.changes,
		per_frame = config.per_frame,
		capacity = 0,
		buffers = {},
		synced = {},
		written = {},
		write_serial = 0,
		latest_written = 0,
		texture_serial = false,
		refresh_left = 0,
		write_animated = config.write_animated,
		animation_version = config.animation_version,
		versions = {},
		batch_at = setmetatable({}, WEAK_VALUES),
		material_at = setmetatable({}, WEAK_VALUES),
		written_count = 0,
		material_batches = setmetatable({}, WEAK_KEYS),
		copy_sources = setmetatable({}, WEAK_KEYS),
		animated_batches = {},
		material_version = objects.version_counter,
		cursor = 1,
	}
end

function BatchTable:RemoveBuffers()
	for i, buffer in pairs(self.buffers) do
		buffer:Remove()
		self.buffers[i] = nil
		self.synced[i] = nil
	end
end

function BatchTable:OnRemove()
	self:RemoveBuffers()
end

local function write_batch_record(self, pipeline, context, index, batch, serial)
	local record = self.records[index - 1]
	local addresses = ffi.cast(UInt64Ptr, record.addresses)
	local mesh = batch.mesh
	local material = batch.material

	if mesh:IsValid() then
		local sources = self.shared_records and material and self.copy_sources[material]
		local source = sources and sources[mesh]

		if
			source and
			self.batch_at[source] and
			self.batch_at[source].first_polygon3d == batch.first_polygon3d and
			self.versions[source] == (
				material.property_version or
				-1
			)
			and
			source ~= index
		then
			ffi.copy(record, self.records[source - 1], self.record_size)
			addresses = ffi.cast(UInt64Ptr, record.addresses)
		else
			self.write_record(context, pipeline, record, batch)

			if self.shared_records and material then
				if not sources then
					sources = setmetatable({}, WEAK_KEYS)
					self.copy_sources[material] = sources
				end

				sources[mesh] = index
			end
		end

		addresses[0] = mesh:GetVertexBufferAddress()
		addresses[1] = mesh:GetIndexBufferAddress()
		addresses[2] = mesh:GetExtrasBufferAddress()
		record.index_is_32 = mesh.index_buffer and mesh.index_buffer:GetIndexType() == "uint32" and 1 or 0

		if self.back_records then
			local slot = material and material.BackMaterial and self.back_slots[material.BackMaterial]
			record.back_index = slot and slot - 1 or 0
		end
	else
		addresses[0] = 0
		addresses[1] = 0
		addresses[2] = 0
	end

	local old_material = self.material_at[index]

	if old_material ~= material then
		local material_batches = self.material_batches
		local set = old_material and material_batches[old_material]

		if set then set[index] = nil end

		if material then
			set = material_batches[material]

			if not set then
				set = {}
				material_batches[material] = set
			end

			set[index] = true
		end

		self.material_at[index] = material
	end

	self.batch_at[index] = batch
	self.versions[index] = material and material.property_version or -1
	self.written[index] = serial
	self.latest_written = serial
	self.animated_batches[index] = material ~= nil and material:HasVertexAnimation() or nil
end

local function forget_batch_record(self, index)
	local old_material = self.material_at[index]
	local set = old_material and self.material_batches[old_material]

	if set then set[index] = nil end

	self.material_at[index] = nil
	self.batch_at[index] = nil
	self.versions[index] = nil
	self.animated_batches[index] = nil
end

-- a front material's back material gets a record of its own after the batches, which no draw uses; the front record points at it
local function collect_back_batches(self, batches, count)
	local slots, list = {}, {}

	for i = 1, count do
		local batch = batches[i]
		local material = batch.material
		local back = material and material.BackMaterial

		if back and not slots[back] then
			list[#list + 1] = {
				mesh = batch.mesh,
				material = back,
				first_polygon3d = batch.first_polygon3d,
			}
			slots[back] = count + #list
		end
	end

	local old = self.back_slots
	local moved = #list ~= #self.back_list

	for back, index in pairs(slots) do
		if old[back] ~= index then moved = true end
	end

	self.back_slots = slots
	self.back_list = list
	return moved
end

function BatchTable:Update(pipeline, batches, batch_serial, context)
	local slot = self.per_frame and render.GetCurrentFrame() or 1
	local version = objects.version_counter
	local animation_version = self.animation_version()
	local release_serial = Buffer.mesh_address_release_serial
	local resync = self.batch_serial ~= batch_serial or
		self.address_release_serial ~= release_serial

	-- records hold texture indices that can change as textures become ready, a change sweeps every record once
	if self.texture_serial ~= Texture.binding_serial then
		if self.texture_serial then self.refresh_left = #batches end

		self.texture_serial = Texture.binding_serial
	end

	if
		not resync and
		self.material_version == version and
		self.written_animation_version == animation_version and
		self.refresh_left <= 0 and
		self.buffers[slot] and
		self.synced[slot] >= self.latest_written
	then
		return self.buffers[slot]:GetDeviceAddress()
	end

	local count = #batches
	local back_moved = self.back_records and
		(
			resync or
			self.material_version ~= version
		)
		and
		collect_back_batches(self, batches, count)
	local back_list = self.back_list
	local total = count + #back_list
	local grown = false

	if self.capacity < total then
		self:RemoveBuffers()
		local capacity = math.max(math.ceil(total * 1.5), 1)
		local records = memory.NewArray(self.record_type, capacity)

		if self.records then
			ffi.copy(records, self.records, self.written_count * self.record_size)
		end

		self.capacity = capacity
		self.records = records
		grown = true
		resync = true
	end

	local serial = self.write_serial + 1
	self.write_serial = serial

	if
		resync and
		self.changes and
		not grown and
		self.address_release_serial == release_serial and
		self.written_count > 0 and
		batch_serial - self.batch_serial < self.changes.size
	then
		local batch_at = self.batch_at
		local log = self.changes.log
		local size = self.changes.size

		for change = self.batch_serial + 1, batch_serial do
			local i = log[change % size]
			local batch = batches[i]

			if batch_at[i] ~= batch then
				write_batch_record(self, pipeline, context, i, batch, serial)
			end
		end

		self.written_count = total
	elseif resync then
		local started = startup.Start()
		local batch_at = self.batch_at
		local check_addresses = self.address_release_serial ~= release_serial
		local records = self.records

		for i = 1, count do
			local batch = batches[i]
			local stale = batch_at[i] ~= batch

			if not stale and check_addresses then
				local pair = get_mesh_addresses(batch.mesh, release_serial)
				-- records are not a multiple of 8 bytes, so each one's addresses are read through its own field
				local addresses = ffi.cast(UInt64Ptr, records[i - 1].addresses)
				stale = addresses[0] ~= pair[1] or addresses[1] ~= pair[2] or addresses[2] ~= pair[3]
			end

			if stale then write_batch_record(self, pipeline, context, i, batch, serial) end
		end

		for i = total + 1, self.written_count do
			forget_batch_record(self, i)
		end

		self.written_count = total

		if grown and not startup.ready_time then
			startup.Add("render pass: gbuffer batch rewrite", started)
		end
	end

	if version - self.material_version >= objects.VERSION_LOG_SIZE then
		for i = 1, count do
			local batch = batches[i]
			local material = batch.material

			if self.versions[i] ~= (material and material.property_version or -1) then
				write_batch_record(self, pipeline, context, i, batch, serial)
			end
		end
	else
		local log = objects.version_log
		local log_size = objects.VERSION_LOG_SIZE

		for log_version = self.material_version + 1, version do
			local material = log[log_version % log_size]
			local set = material and self.material_batches[material]

			if set then
				for i in pairs(set) do
					if i <= count and self.versions[i] ~= material.property_version then
						write_batch_record(self, pipeline, context, i, batches[i], serial)
					end
				end
			end
		end
	end

	for j, back in ipairs(back_list) do
		local i = count + j

		if
			self.material_at[i] ~= back.material or
			self.versions[i] ~= back.material.property_version or
			grown or
			resync
		then
			write_batch_record(self, pipeline, context, i, back, serial)
		end
	end

	if back_moved then
		for i = 1, count do
			local material = batches[i].material

			if material and material.BackMaterial then
				write_batch_record(self, pipeline, context, i, batches[i], serial)
			end
		end
	end

	if not grown and self.refresh_left > 0 then
		local cursor = self.cursor

		if cursor > count then cursor = 1 end

		for i = cursor, math.min(cursor + REFRESH_WINDOW - 1, count) do
			write_batch_record(self, pipeline, context, i, batches[i], serial)
		end

		self.cursor = cursor + REFRESH_WINDOW
		self.refresh_left = self.refresh_left - REFRESH_WINDOW
	end

	if self.written_animation_version ~= animation_version then
		local write_animated = self.write_animated

		for i in pairs(self.animated_batches) do
			if i <= count then
				if write_animated then
					write_animated(context, pipeline, self.records[i - 1], batches[i])
				else
					write_batch_record(self, pipeline, context, i, batches[i], serial)
				end

				self.written[i] = serial
			end
		end

		self.written_animation_version = animation_version
	end

	local buffer = self.buffers[slot]
	local synced = self.synced[slot]

	if not buffer then
		buffer = render.CreateBuffer{
			byte_size = self.capacity * self.record_size,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = self.label,
		}
		self.buffers[slot] = buffer
		synced = 0
	end

	local written = self.written
	local record_size = self.record_size
	local mapped = buffer:Map()
	local bytes = ffi.cast("uint8_t *", self.records)
	local run_start = nil
	local uploaded = 0

	for i = 1, total + 1 do
		if i <= total and (written[i] or 0) > synced then
			run_start = run_start or i
		elseif run_start then
			local offset = (run_start - 1) * record_size
			local size = (i - run_start) * record_size
			ffi.copy(mapped + offset, bytes + offset, size)
			uploaded = uploaded + size
			run_start = nil
		end
	end

	if render.stats and uploaded > 0 then render_stats.AddUploadedBytes(uploaded) end

	self.synced[slot] = serial
	self.material_version = version
	self.batch_serial = batch_serial
	self.address_release_serial = release_serial
	return buffer:GetDeviceAddress()
end

return BatchTable:Register()
