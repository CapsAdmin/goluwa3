local ffi = require("ffi")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local store = import("goluwa/render3d/scene/store.lua")
local projected_decals = import("goluwa/render3d/surfaces/projected_decals.lua")
local runtime_decals = {}
runtime_decals.CAPACITY = 2048
runtime_decals.CELL_SIZE = projected_decals.RUNTIME_CELL_SIZE
runtime_decals.MAX_SIZE = 4
runtime_decals.BUCKETS = projected_decals.RUNTIME_BUCKETS
runtime_decals.BUCKET_SLOTS = projected_decals.RUNTIME_BUCKET_SLOTS
local MIN_FACING = 0.2
local Bucket = ffi.typeof("struct { uint32_t count; uint32_t records[$]; }", runtime_decals.BUCKET_SLOTS)
local records_table
local buckets_table
local marks = {}
local buckets = {}
local next_slot = 0
local free_slots = {}
local live = 0
-- every live mark, linked from the oldest to the newest
local oldest, newest
local dirty_marks = {}
local dirty_buckets = {}
local timed = {}
local followers = {}
local releases
local LISTENER = "runtime_decals"

function runtime_decals.GetTime()
	return system.GetElapsedTime()
end

function runtime_decals.GetCount()
	return live
end

local function bucket_index(x, y, z)
	return bit.band(bit.bxor(x * 73856093, y * 19349663, z * 83492791), runtime_decals.BUCKETS - 1)
end

local function ensure_tables()
	if records_table then return end

	records_table = store.CreateTable{
		name = "runtime_decal_records",
		ctype = projected_decals.Record,
		capacity = runtime_decals.CAPACITY,
		staged = true,
	}
	buckets_table = store.CreateTable{
		name = "runtime_decal_buckets",
		ctype = Bucket,
		capacity = runtime_decals.BUCKETS,
		staged = true,
	}
	projected_decals.Invalidate()
end

local function unlink(mark)
	for _, index in ipairs(mark.buckets) do
		local bucket = buckets[index]

		for i = #bucket, 1, -1 do
			if bucket[i] == mark then table.remove(bucket, i) end
		end

		dirty_buckets[index] = true
	end

	list.clear(mark.buckets)
end

local function remove(mark)
	if marks[mark.slot] ~= mark then return end

	marks[mark.slot] = nil
	dirty_marks[mark] = nil
	timed[mark] = nil
	followers[mark] = nil
	free_slots[#free_slots + 1] = mark.slot
	live = live - 1

	if mark.older then mark.older.newer = mark.newer else oldest = mark.newer end

	if mark.newer then mark.newer.older = mark.older else newest = mark.older end

	unlink(mark)
end

function runtime_decals.Remove(mark)
	remove(mark)
end

function runtime_decals.Clear()
	for slot = 0, runtime_decals.CAPACITY - 1 do
		if marks[slot] then remove(marks[slot]) end
	end
end

local function get_fade(mark, now)
	if not mark.expires then return 1 end

	if mark.fade <= 0 then return now < mark.expires and 1 or 0 end

	return math.clamp((mark.expires - now) / mark.fade, 0, 1)
end

local function update()
	local now = runtime_decals.GetTime()

	for mark in pairs(timed) do
		if now >= mark.expires then
			remove(mark)
		elseif now > mark.expires - mark.fade then
			dirty_marks[mark] = true
		end
	end

	if not next(timed) then event.RemoveListener("Update", LISTENER) end
end

local function take_slot()
	local slot = table.remove(free_slots)

	if slot then return slot end

	if next_slot < runtime_decals.CAPACITY then
		next_slot = next_slot + 1
		return next_slot - 1
	end

	remove(oldest)
	return table.remove(free_slots)
end

local function place(mark)
	local extent = Vec3(0, 0, 0)

	for _, axis in ipairs(mark.axes) do
		extent = extent + Vec3(math.abs(axis.x), math.abs(axis.y), math.abs(axis.z))
	end

	mark.min, mark.max = mark.position - extent, mark.position + extent
	local cell = runtime_decals.CELL_SIZE
	local seen = {}

	for x = math.floor(mark.min.x / cell), math.floor(mark.max.x / cell) do
		for y = math.floor(mark.min.y / cell), math.floor(mark.max.y / cell) do
			for z = math.floor(mark.min.z / cell), math.floor(mark.max.z / cell) do
				seen[bucket_index(x, y, z)] = true
			end
		end
	end

	for index in pairs(seen) do
		local bucket = buckets[index]

		if not bucket then
			bucket = {}
			buckets[index] = bucket
		end

		if #bucket >= runtime_decals.BUCKET_SLOTS then remove(bucket[1]) end

		bucket[#bucket + 1] = mark
		mark.buckets[#mark.buckets + 1] = index
		dirty_buckets[index] = true
	end

	dirty_marks[mark] = true
end

local function transform_direction(m, v)
	return Vec3(
		v.x * m.m00 + v.y * m.m10 + v.z * m.m20,
		v.x * m.m01 + v.y * m.m11 + v.z * m.m21,
		v.x * m.m02 + v.y * m.m12 + v.z * m.m22
	)
end

local function follow()
	for mark in pairs(followers) do
		if not mark.parent:IsValid() then
			remove(mark)
		else
			local m = mark.parent.transform:GetWorldMatrix()
			local old = mark.matrix

			if
				m.m00 ~= old.m00 or
				m.m01 ~= old.m01 or
				m.m02 ~= old.m02 or
				m.m10 ~= old.m10 or
				m.m11 ~= old.m11 or
				m.m12 ~= old.m12 or
				m.m20 ~= old.m20 or
				m.m21 ~= old.m21 or
				m.m22 ~= old.m22 or
				m.m30 ~= old.m30 or
				m.m31 ~= old.m31 or
				m.m32 ~= old.m32
			then
				mark.matrix = m:Copy()
				local p = mark.local_position
				mark.position = Vec3(m:TransformVectorUnpacked(p.x, p.y, p.z))

				for i, axis in ipairs(mark.local_axes) do
					mark.axes[i] = transform_direction(m, axis)
				end

				unlink(mark)
				place(mark)
			end
		end
	end
end

local next_order = 0

-- Size is metres across, Depth how far it reaches to each side of the surface, Angle radians around Normal, Parent an
-- entity the mark stays on as it moves and goes away with
function runtime_decals.Add(config)
	local size = config.Size
	local half_x = math.min(size.x, runtime_decals.MAX_SIZE) / 2
	local half_y = math.min(size.y, runtime_decals.MAX_SIZE) / 2
	local half_z = math.min(config.Depth or math.min(half_x, half_y), runtime_decals.MAX_SIZE / 2)
	local back = config.Normal:GetNormalized()
	local reference = math.abs(back.y) < 0.99 and Vec3(0, 1, 0) or Vec3(0, 0, -1)
	local right = reference:GetCross(back):GetNormalized()
	local up = back:GetCross(right)
	local angle = config.Angle or 0
	local cos, sin = math.cos(angle), math.sin(angle)
	right, up = right * cos + up * sin, up * cos - right * sin
	ensure_tables()
	next_order = next_order + 1
	local position = config.Position:Copy()
	local mark = {
		position = position,
		axes = {right * half_x, up * half_y, back * half_z},
		material = config.Material,
		receivers = config.Receivers or
			(
				projected_decals.RECEIVE_TERRAIN + projected_decals.RECEIVE_STATIC
			),
		order = next_order,
		fade = 0,
		buckets = {},
		slot = take_slot(),
	}
	marks[mark.slot] = mark
	live = live + 1
	mark.older = newest

	if newest then newest.newer = mark else oldest = mark end

	newest = mark

	if config.Lifetime then
		mark.expires = runtime_decals.GetTime() + config.Lifetime
		mark.fade = math.min(config.Fade or 1, config.Lifetime)
		timed[mark] = true
		event.AddListener("Update", LISTENER, update)
	end

	if config.Parent then
		local inverse = config.Parent.transform:GetWorldMatrixInverse()
		mark.parent = config.Parent
		mark.local_position = Vec3(inverse:TransformVectorUnpacked(position.x, position.y, position.z))
		mark.local_axes = {}

		for i, axis in ipairs(mark.axes) do
			mark.local_axes[i] = transform_direction(inverse, axis)
		end

		mark.matrix = config.Parent.transform:GetWorldMatrix():Copy()
		followers[mark] = true
	end

	place(mark)
	return mark
end

function runtime_decals.IsAlive(mark)
	return marks[mark.slot] == mark
end

function runtime_decals.Query(position, radius)
	radius = radius or 0
	local cell = runtime_decals.CELL_SIZE
	local found, out = {}, {}
	local p = position

	for x = math.floor((p.x - radius) / cell), math.floor((p.x + radius) / cell) do
		for y = math.floor((p.y - radius) / cell), math.floor((p.y + radius) / cell) do
			for z = math.floor((p.z - radius) / cell), math.floor((p.z + radius) / cell) do
				for _, mark in ipairs(buckets[bucket_index(x, y, z)] or {}) do
					if not found[mark] then
						found[mark] = true
						local dx = math.max(mark.min.x - p.x, p.x - mark.max.x, 0)
						local dy = math.max(mark.min.y - p.y, p.y - mark.max.y, 0)
						local dz = math.max(mark.min.z - p.z, p.z - mark.max.z, 0)

						if dx * dx + dy * dy + dz * dz <= radius * radius then
							out[#out + 1] = mark
						end
					end
				end
			end
		end
	end

	table.sort(out, function(a, b)
		return a.order < b.order
	end)

	return out
end

local function write_record(mark, pipeline, now)
	local record = records_table.ptr[mark.slot]
	ffi.fill(record, ffi.sizeof(projected_decals.Record))
	record.kind = projected_decals.KIND_BOX
	record.receivers = mark.receivers
	projected_decals.WriteMaterial(record, mark.material, pipeline)
	record.height_tex = -1
	record.color[3] = record.color[3] * get_fade(mark, now)
	local p = mark.position
	record.a[0], record.a[1], record.a[2], record.a[3] = p.x, p.y, p.z, MIN_FACING

	for k, target in ipairs{record.b, record.c, record.d} do
		local axis = mark.axes[k]
		local length_squared = axis.x * axis.x + axis.y * axis.y + axis.z * axis.z
		target[0], target[1], target[2] = axis.x / length_squared, axis.y / length_squared, axis.z / length_squared
	end

	record.u[0], record.u[1], record.u[2], record.u[3] = 0, 1, 0, 1
	local material = mark.material
	local albedo = material:GetAlbedoTexture()
	local ready = not (material.vmt_path and not material.vmt) and (not albedo or albedo:IsReady())

	-- hidden and written again next time until it has loaded
	if not ready then record.color[3] = 0 end

	records_table:Touch(mark.slot)
	return ready
end

function runtime_decals.Prepare(pipeline)
	if not records_table then return end

	follow()
	local serial = pipeline.GetTextureIndexReleases and pipeline:GetTextureIndexReleases()

	if serial ~= releases then
		releases = serial

		for _, mark in pairs(marks) do
			dirty_marks[mark] = true
		end
	end

	local now = runtime_decals.GetTime()

	for mark in pairs(dirty_marks) do
		if write_record(mark, pipeline, now) then dirty_marks[mark] = nil end
	end

	for index in pairs(dirty_buckets) do
		local row = buckets_table.ptr[index]
		local bucket = buckets[index]
		row.count = #bucket

		for i, mark in ipairs(bucket) do
			row.records[i - 1] = mark.slot
		end

		buckets_table:Touch(index)
		dirty_buckets[index] = nil
	end
end

function runtime_decals.GetAddresses()
	if not records_table then return 0ULL, 0ULL end

	return buckets_table.buffer:GetDeviceAddress(),
	records_table.buffer:GetDeviceAddress()
end

projected_decals.SetRuntime(runtime_decals)
return runtime_decals
