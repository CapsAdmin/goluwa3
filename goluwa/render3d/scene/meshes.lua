local ffi = require("ffi")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local render = import("goluwa/render/render.lua")
local checkpoints = import("goluwa/render/vulkan/internal/checkpoints.lua")
local store = import("goluwa/render3d/scene/store.lua")
local accel = import("goluwa/render3d/scene/accel.lua")
local index_pool = import("goluwa/render3d/model/index_pool.lua")
local meshes = {}
local MeshRow = ffi.typeof([[struct {
	uint64_t vertex_address;
	uint64_t index_address;
	uint64_t blas_address;
	uint64_t extras_address;
	uint32_t triangle_count;
	uint32_t vertex_stride;
	uint32_t flags;
	uint32_t pool_first_index;
}]])
meshes.FLAG_INDEX_32 = 1
meshes.FLAG_HAS_INDICES = 2
meshes.TRIANGLES_PER_FRAME = 8 * 1024 * 1024
local table_rows
local by_mesh = setmetatable({}, {__mode = "k"})
local mesh_of_row = setmetatable({}, {__mode = "v"})
local records = {}
local dynamic_records = {}
local pending = {}
local sweep_cursor = 0
local triangle_total = 0
local SWEEP_ROWS = 256
meshes.TESSELLATION_ROW = 0

function meshes.GetTable()
	if not table_rows then
		-- staged: frames still in flight must not see a blas address built after them
		table_rows = store.CreateTable{name = "meshes", ctype = MeshRow, capacity = 16384, staged = true}
		assert(table_rows:Alloc() == meshes.TESSELLATION_ROW)
	end

	return table_rows
end

function meshes.SetTessellationRow(vertex_address, extras_address, index_address)
	local data = meshes.GetTable():Get() + meshes.TESSELLATION_ROW
	data.vertex_address = vertex_address
	data.extras_address = extras_address
	data.index_address = index_address
	data.blas_address = 0
	data.vertex_stride = vertex_layout.CoreStride
	data.flags = meshes.FLAG_HAS_INDICES + meshes.FLAG_INDEX_32
	meshes.GetTable():Touch(meshes.TESSELLATION_ROW)
end

function meshes.Get(mesh, dynamic)
	local row = by_mesh[mesh]

	if row then return row end

	local vertex_buffer = mesh.vertex_buffer

	if not (vertex_buffer.buffer and mesh.mode == "triangle_list") then
		return nil
	end

	local index_buffer = mesh.index_buffer
	local triangle_count = index_buffer and
		math.floor(index_buffer:GetIndexCount() / 3) or
		math.floor(vertex_buffer:GetVertexCount() / 3)

	if triangle_count == 0 then return nil end

	local rows = meshes.GetTable()
	row = rows:Alloc()
	local data = rows:Get() + row
	data.vertex_address = vertex_buffer:GetBuffer():GetDeviceAddress()
	data.vertex_stride = vertex_buffer.stride
	data.extras_address = mesh:GetExtrasBufferAddress()
	data.triangle_count = triangle_count
	data.flags = 0

	if index_buffer then
		data.index_address = index_buffer:GetBuffer():GetDeviceAddress()
		data.flags = meshes.FLAG_HAS_INDICES + (
				index_buffer:GetIndexType() == "uint32" and
				meshes.FLAG_INDEX_32 or
				0
			)
	end

	rows:Touch(row)
	by_mesh[mesh] = row
	mesh_of_row[row] = mesh
	local record = {
		row = row,
		vertex_address = tonumber(data.vertex_address),
		vertex_stride = data.vertex_stride,
		vertex_count = vertex_buffer:GetVertexCount(),
		index_address = tonumber(data.index_address),
		index_is_32 = index_buffer and index_buffer:GetIndexType() == "uint32",
		triangle_count = triangle_count,
		allow_update = dynamic,
		address = 0,
	}
	records[row] = record
	pending[#pending + 1] = record

	if dynamic then
		local list = dynamic_records[record.vertex_address]

		if not list then
			list = {}
			dynamic_records[record.vertex_address] = list
		end

		list[#list + 1] = record
	end

	triangle_total = triangle_total + triangle_count
	return row
end

function meshes.GetVariant(row)
	local source = records[row]
	local rows = meshes.GetTable()
	local variant = rows:Alloc()
	local data = rows:Get() + variant
	ffi.copy(data, rows:Get() + row, ffi.sizeof(MeshRow))
	data.blas_address = 0
	rows:Touch(variant)
	mesh_of_row[variant] = mesh_of_row[row]
	local record = {
		row = variant,
		vertex_address = source.vertex_address,
		vertex_stride = source.vertex_stride,
		vertex_count = source.vertex_count,
		index_address = source.index_address,
		index_is_32 = source.index_is_32,
		triangle_count = source.triangle_count,
		allow_update = false,
		address = 0,
	}
	records[variant] = record
	pending[#pending + 1] = record
	triangle_total = triangle_total + record.triangle_count
	return record
end

function meshes.GetCut(row, index_buffer, triangle_count)
	local source = records[row]
	local rows = meshes.GetTable()
	local cut = rows:Alloc()
	local data = rows:Get() + cut
	ffi.copy(data, rows:Get() + row, ffi.sizeof(MeshRow))
	data.blas_address = 0
	data.triangle_count = triangle_count
	data.index_address = index_buffer:GetBuffer():GetDeviceAddress()
	data.flags = meshes.FLAG_HAS_INDICES + meshes.FLAG_INDEX_32
	rows:Touch(cut)
	mesh_of_row[cut] = mesh_of_row[row]
	local record = {
		row = cut,
		vertex_address = source.vertex_address,
		vertex_stride = source.vertex_stride,
		vertex_count = source.vertex_count,
		index_address = tonumber(data.index_address),
		index_is_32 = true,
		triangle_count = triangle_count,
		allow_update = false,
		address = 0,
		index_buffer = index_buffer,
	}
	records[cut] = record
	pending[#pending + 1] = record
	triangle_total = triangle_total + triangle_count
	return cut
end

local cluster_rows = {}

do
	local cluster_index_address = 0

	function meshes.GetClusterRow(row, index_address)
		local cluster_row = cluster_rows[row]

		if cluster_row then return cluster_row end

		local rows = meshes.GetTable()
		cluster_row = rows:Alloc()
		local data = rows:Get() + cluster_row
		ffi.copy(data, rows:Get() + row, ffi.sizeof(MeshRow))
		data.blas_address = 0
		data.index_address = index_address
		data.flags = meshes.FLAG_HAS_INDICES + meshes.FLAG_INDEX_32
		rows:Touch(cluster_row)
		mesh_of_row[cluster_row] = mesh_of_row[row]
		cluster_rows[row] = cluster_row
		return cluster_row
	end

	function meshes.SetClusterIndexAddress(index_address)
		if index_address == cluster_index_address then return end

		cluster_index_address = index_address
		local rows = meshes.GetTable()

		for _, cluster_row in pairs(cluster_rows) do
			rows:Get()[cluster_row].index_address = index_address
			rows:Touch(cluster_row)
		end
	end
end

-- the row stops tracing until the rebuild lands: the old blas is freed after a few frames, and the rebuild waits behind the per frame budget
function meshes.RebuildBLAS(record)
	if record.blas then
		accel.ReleaseBLAS(record)
		meshes.GetTable():Get()[record.row].blas_address = 0
		meshes.GetTable():Touch(record.row)
		pending[#pending + 1] = record
	end
end

function meshes.EnsureRaster(row)
	local record = records[row]

	if record.raster_ready then return end

	local mesh = mesh_of_row[row]

	if not mesh.index_buffer then
		local vertex_count = mesh:GetVertexCount()
		local sequential = {}

		for i = 1, vertex_count do
			sequential[i] = i - 1
		end

		mesh:UploadIndices(sequential, vertex_count > 65535 and "uint32_t" or "uint16_t")
		local data = meshes.GetTable():Get() + row
		data.index_address = mesh:GetIndexBufferAddress()
		data.flags = meshes.FLAG_HAS_INDICES + (
				mesh.index_buffer:GetIndexType() == "uint32" and
				meshes.FLAG_INDEX_32 or
				0
			)
		record.index_address = tonumber(data.index_address)
		record.index_is_32 = mesh.index_buffer:GetIndexType() == "uint32"
	end

	local first_index = index_pool.GetFirstIndex(mesh.index_buffer)
	local data = meshes.GetTable():Get()
	data[row].pool_first_index = first_index
	meshes.GetTable():Touch(row)

	if cluster_rows[row] then
		data[cluster_rows[row]].pool_first_index = first_index
		meshes.GetTable():Touch(cluster_rows[row])
	end

	record.raster_ready = true
end

local DESCRIBE_RANGE = 64 * 1024 * 1024

function meshes.DescribeAddress(address, precision)
	local best = {}

	for row, record in pairs(records) do
		local index_size = record.index_is_32 and 4 or 2
		local ranges = {
			{"vertex", record.vertex_address, record.vertex_count * record.vertex_stride},
			{"index", record.index_address, record.triangle_count * 3 * index_size},
		}

		for _, range in ipairs(ranges) do
			local kind, first, size = range[1], range[2], range[3]

			if first ~= 0 then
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
					best[#best + 1] = {distance = distance, row = row, kind = kind, first = first, size = size}
				end
			end
		end
	end

	table.sort(best, function(a, b)
		return a.distance < b.distance
	end)

	local small = table.count(records) <= 8
	local listing = {}

	if small then
		local rows = meshes.GetTable():Get()

		for row, record in pairs(records) do
			listing[#listing + 1] = string.format(
				"row %d vertex 0x%x (%d x %d) index 0x%x (%d triangles, %s) blas 0x%x (record 0x%x) flags %d",
				row,
				record.vertex_address,
				record.vertex_count,
				record.vertex_stride,
				record.index_address,
				record.triangle_count,
				record.index_is_32 and "32 bit" or "16 bit",
				tonumber(rows[row].blas_address),
				record.address or 0,
				rows[row].flags
			)
		end
	end

	if #best == 0 then
		return (
				small and
				table.concat(listing, "\n    ") .. "\n    " or
				""
			) .. string.format(
				"no mesh buffer within %d MB of 0x%x (%d meshes)",
				DESCRIBE_RANGE / 1024 / 1024,
				address,
				table.count(records)
			)
	end

	local lines = {}

	for i = 1, math.min(#best, 3) do
		local b = best[i]
		local mesh = mesh_of_row[b.row]
		lines[#lines + 1] = string.format(
			"mesh row %d %s buffer 0x%x size %d: %s (%s)",
			b.row,
			b.kind,
			b.first,
			b.size,
			b.distance == 0 and
				"contains it" or
				string.format("%d bytes %s", b.distance, address < b.first and "before it" or "past its end"),
			mesh and tostring(mesh) or "mesh collected"
		)
	end

	return table.concat(lines, "\n    ")
end

table.insert(checkpoints.address_describers, meshes.DescribeAddress)

function meshes.GetRecord(row)
	return records[row]
end

-- a collected mesh stays in mesh_of_row until the collection after the one that finalizes it, and its buffers are finalized
-- on their own, before or after it
function meshes.IsLive(record)
	local mesh = mesh_of_row[record.row]
	return records[record.row] == record and
		mesh ~= nil and
		mesh:IsValid() and
		mesh.vertex_buffer.buffer:IsValid() and
		(
			not mesh.index_buffer or
			mesh.index_buffer.buffer:IsValid()
		)
end

-- vertex data a compute pass wrote to a device address since the last build, to be refit into its structures at the next.
-- Skinning's own table is cleared at the start of each frame, before the build, so a pass that runs after the build in the
-- frame has no use for it
local written = {}

function meshes.MarkWritten(address)
	written[address] = true
end

-- for a buffer that is about to be freed, which no structure may be refit to any more
function meshes.UnmarkWritten(address)
	written[address] = nil
end

-- a new buffer can get the address of a freed one, whose records are still listed until they are swept
local function queue_refits(address)
	local list = dynamic_records[address]
	local count = 0

	if list then
		for i = 1, #list do
			local record = list[i]

			if record.blas and meshes.IsLive(record) then
				count = count + 1
				accel.QueueRefit(record)
			end
		end
	end

	return count
end

function meshes.Build(cmd, updated)
	if not render.GetDevice().acceleration_structure_supported then
		table.clear(pending)
		return false
	end

	local refit_count = 0

	for address in pairs(written) do
		refit_count = refit_count + queue_refits(address)
		written[address] = nil
	end

	if updated then
		for address in pairs(updated) do
			refit_count = refit_count + queue_refits(address)
		end
	end

	local compacted, compacted_count = accel.CompactBLASes(cmd)

	if compacted_count > 0 then
		local rows = meshes.GetTable():Get()

		for i = 1, compacted_count do
			rows[compacted[i].row].blas_address = compacted[i].address
			meshes.GetTable():Touch(compacted[i].row)
		end
	end

	if not pending[1] then return refit_count > 0 or compacted_count > 0 end

	local jobs = {}
	local budget = meshes.TRIANGLES_PER_FRAME
	local count = 0
	local taken = 0

	for i = 1, #pending do
		local record = pending[i]

		if meshes.IsLive(record) then
			if count > 0 and budget < record.triangle_count then break end

			budget = budget - record.triangle_count
			count = count + 1
			jobs[count] = record
		end

		taken = i
	end

	local total = #pending
	table.move(pending, taken + 1, total, 1)

	for i = total - taken + 1, total do
		pending[i] = nil
	end

	if count == 0 then return false end

	accel.BuildBLASes(cmd, jobs, count)
	local rows = meshes.GetTable():Get()

	for i = 1, count do
		rows[jobs[i].row].blas_address = jobs[i].address
		meshes.GetTable():Touch(jobs[i].row)
	end

	return true
end

function meshes.GetTriangleCount()
	return triangle_total
end

function meshes.GetPendingCount()
	return #pending
end

function meshes.Update()
	local rows = meshes.GetTable()
	local top = rows.count

	if top == 0 then return end

	for _ = 1, math.min(SWEEP_ROWS, top) do
		sweep_cursor = sweep_cursor % top
		local row = sweep_cursor
		sweep_cursor = sweep_cursor + 1
		local record = records[row]

		if record and not mesh_of_row[row] then
			accel.ReleaseBLAS(record)

			if record.omm and record.omm.micromap then record.omm.micromap:Remove() end

			if record.index_buffer then record.index_buffer:Remove() end

			local list = dynamic_records[record.vertex_address]

			if list then
				for i = 1, #list do
					if list[i] == record then
						table.remove(list, i)

						break
					end
				end

				if not list[1] then dynamic_records[record.vertex_address] = nil end
			end

			triangle_total = triangle_total - record.triangle_count
			records[row] = nil
			rows:Free(row)
		end
	end
end

return meshes
