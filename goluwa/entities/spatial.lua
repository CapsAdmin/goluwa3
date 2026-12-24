-- one grid over the world of the entities something wants to find by where they are. an entity is in it while it
-- has a component whose class sets SpatialIndexed = true. a transform that changes marks its entity and those under
-- it, and they are filed again when anyone next asks, so a still entity costs nothing and a moving one a little per
-- frame asked
local spatial = {}
local CELL_SIZE = 8
local CELL_OFFSET = 32768
local floor = math.floor
local cells = {}
-- the cells with anything in them, walked instead when a question covers more cells than that
local occupied = {}
local occupied_count = 0
local moved = {}
local moved_count = 0
local gathered = {}

local function cell_key(ix, iz)
	return (ix + CELL_OFFSET) * 65536 + iz + CELL_OFFSET
end

local function take_out(entity)
	local cell = entity.spatial_cell

	if not cell then return end

	local count = cell.count
	local slot = entity.spatial_slot
	local last = cell[count]
	cell[slot] = last
	last.spatial_slot = slot
	cell[count] = nil
	cell.count = count - 1
	entity.spatial_cell = nil

	if count == 1 then
		local index = cell.occupied_index
		local tail = occupied[occupied_count]
		occupied[index] = tail
		tail.occupied_index = index
		occupied[occupied_count] = nil
		occupied_count = occupied_count - 1
	end
end

local function put_in(entity, cell)
	local count = cell.count + 1

	if count == 1 then
		occupied_count = occupied_count + 1
		occupied[occupied_count] = cell
		cell.occupied_index = occupied_count
	end

	cell[count] = entity
	cell.count = count
	entity.spatial_cell = cell
	entity.spatial_slot = count
end

local function file_moved()
	for i = 1, moved_count do
		local entity = moved[i]
		moved[i] = nil
		-- an entity removed or taken out since it moved is no longer indexed
		local indexed = entity.spatial_indexed
		local transform = indexed and entity.transform

		if indexed then entity.spatial_moved = false end

		if transform then
			local x, y, z = transform:GetWorldMatrix():GetTranslation()
			entity.spatial_x, entity.spatial_y, entity.spatial_z = x, y, z
			local key = cell_key(floor(x / CELL_SIZE), floor(z / CELL_SIZE))
			local cell = cells[key]

			if not cell then
				cell = {count = 0}
				cells[key] = cell
			end

			if entity.spatial_cell ~= cell then
				take_out(entity)
				put_in(entity, cell)
			end
		end
	end

	moved_count = 0
end

function spatial.NoteMoved(entity)
	if entity.spatial_moved then return end

	entity.spatial_moved = true
	moved_count = moved_count + 1
	moved[moved_count] = entity
end

-- an entity joins when a component of a SpatialIndexed class is added to it, and leaves when it is removed or loses
-- the last of them (entities/base.lua)
function spatial.Add(entity)
	if entity.spatial_indexed then return end

	entity.spatial_indexed = true
	entity.spatial_moved = false
	spatial.NoteMoved(entity)
end

function spatial.Remove(entity)
	entity.spatial_indexed = nil
	take_out(entity)
end

local function gather_cell(cell, name, x, z, radius2, count)
	for i = 1, cell.count do
		local entity = cell[i]
		local component = entity[name]

		if component then
			local ex, ez = entity.spatial_x, entity.spatial_z
			local dx, dz = ex - x, ez - z

			if dx * dx + dz * dz <= radius2 then
				gathered[count + 1] = component
				gathered[count + 2] = ex
				gathered[count + 3] = entity.spatial_y
				gathered[count + 4] = ez
				count = count + 4
			end
		end
	end

	return count
end

-- the named component of every entity within radius of (x, z) on the ground, at any height, each followed by where
-- its entity is: items[i] is the component and items[i + 1], items[i + 2], items[i + 3] its x, y and z. the list is
-- reused by the next call
function spatial.Gather(name, x, z, radius)
	if moved_count > 0 then file_moved() end

	local count = 0
	local radius2 = radius * radius
	local min_x, max_x = floor((x - radius) / CELL_SIZE), floor((x + radius) / CELL_SIZE)
	local min_z, max_z = floor((z - radius) / CELL_SIZE), floor((z + radius) / CELL_SIZE)

	if (max_x - min_x + 1) * (max_z - min_z + 1) > occupied_count then
		for i = 1, occupied_count do
			count = gather_cell(occupied[i], name, x, z, radius2, count)
		end
	else
		for ix = min_x, max_x do
			for iz = min_z, max_z do
				local cell = cells[cell_key(ix, iz)]

				if cell then count = gather_cell(cell, name, x, z, radius2, count) end
			end
		end
	end

	return gathered, count
end

-- boxes filed in every cell they touch, for rays. whoever files one takes it out again before what it bounds moves
do
	-- a box over more cells than this is looked at by every ray instead
	local MAX_BOX_CELLS = 64
	-- keeps a box that only just touches a cell or a ray on the safe side of rounding
	local MARGIN = 0.01
	local huge = math.huge
	local box_cells = {}
	local wide = {count = 0}
	-- the cells that ever had a box, so an endless ray knows where to stop
	local low_x, low_z, high_x, high_z = huge, huge, -huge, -huge
	local serial = 0

	local function put_box(box, cell)
		local count = cell.count + 1
		cell[count] = box
		cell.count = count
		local places = box.places
		places[#places + 1] = cell
	end

	-- returns the handle RemoveBox takes, nil if there is nothing to bound
	function spatial.AddBox(item, bounds)
		if not (bounds.min_x <= bounds.max_x) then return nil end

		local box = {
			item = item,
			min_x = bounds.min_x - MARGIN,
			min_y = bounds.min_y - MARGIN,
			min_z = bounds.min_z - MARGIN,
			max_x = bounds.max_x + MARGIN,
			max_y = bounds.max_y + MARGIN,
			max_z = bounds.max_z + MARGIN,
			places = {},
			serial = 0,
		}
		local min_x, max_x = floor(box.min_x / CELL_SIZE), floor(box.max_x / CELL_SIZE)
		local min_z, max_z = floor(box.min_z / CELL_SIZE), floor(box.max_z / CELL_SIZE)

		if (max_x - min_x + 1) * (max_z - min_z + 1) > MAX_BOX_CELLS then
			put_box(box, wide)
			return box
		end

		low_x, high_x = math.min(low_x, min_x), math.max(high_x, max_x)
		low_z, high_z = math.min(low_z, min_z), math.max(high_z, max_z)

		for ix = min_x, max_x do
			for iz = min_z, max_z do
				local key = cell_key(ix, iz)
				local cell = box_cells[key]

				if not cell then
					cell = {count = 0, key = key}
					box_cells[key] = cell
				end

				put_box(box, cell)
			end
		end

		return box
	end

	function spatial.RemoveBox(box)
		local places = box.places

		for i = 1, #places do
			local cell = places[i]
			local count = cell.count

			for slot = 1, count do
				if cell[slot] == box then
					cell[slot] = cell[count]
					cell[count] = nil
					cell.count = count - 1

					break
				end
			end

			if cell.count == 0 and cell.key then box_cells[cell.key] = nil end
		end

		box.places = {}
	end

	local function visit_cell(cell, ray, limit, visit, context, stamp)
		local origin, inverse = ray.origin, ray.inv_direction
		local ox, oy, oz = origin.x, origin.y, origin.z
		local ix, iy, iz = inverse.x, inverse.y, inverse.z

		for i = 1, cell.count do
			local box = cell[i]

			if box and box.serial ~= stamp then
				box.serial = stamp
				local x1, x2 = (box.min_x - ox) * ix, (box.max_x - ox) * ix
				local y1, y2 = (box.min_y - oy) * iy, (box.max_y - oy) * iy
				local z1, z2 = (box.min_z - oz) * iz, (box.max_z - oz) * iz
				local near = math.max(math.min(x1, x2), math.min(y1, y2), math.min(z1, z2))
				local far = math.min(math.max(x1, x2), math.max(y1, y2), math.max(z1, z2))

				if far >= near and far >= 0 and near <= limit then
					limit = visit(box.item, context, limit)
				end
			end
		end

		return limit
	end

	-- calls visit(item, context, limit) once for every filed box the ray touches within limit, in the order of the
	-- cells along it. visit returns the limit to go on with, so the nearest hit ends the walk early
	function spatial.WalkRay(ray, limit, visit, context)
		serial = serial + 1
		local stamp = serial
		limit = visit_cell(wide, ray, limit, visit, context, stamp)

		if low_x > high_x then return end

		local origin, direction, inverse = ray.origin, ray.direction, ray.inv_direction
		local ox, oz = origin.x, origin.z
		local dx, dz = direction.x, direction.z
		-- the stretch of the ray over the cells with boxes
		local x1, x2 = (low_x * CELL_SIZE - ox) * inverse.x, ((high_x + 1) * CELL_SIZE - ox) * inverse.x
		local z1, z2 = (low_z * CELL_SIZE - oz) * inverse.z, ((high_z + 1) * CELL_SIZE - oz) * inverse.z
		local t = math.max(math.min(x1, x2), math.min(z1, z2), 0)
		local last = math.min(math.max(x1, x2), math.max(z1, z2))

		if t > last or t > limit then return end

		local ix = math.min(math.max(floor((ox + dx * t) / CELL_SIZE), low_x), high_x)
		local iz = math.min(math.max(floor((oz + dz * t) / CELL_SIZE), low_z), high_z)
		local step_x, step_z = dx > 0 and 1 or -1, dz > 0 and 1 or -1
		local next_x = dx ~= 0 and ((ix + (dx > 0 and 1 or 0)) * CELL_SIZE - ox) / dx or huge
		local next_z = dz ~= 0 and ((iz + (dz > 0 and 1 or 0)) * CELL_SIZE - oz) / dz or huge
		local across_x = dx ~= 0 and CELL_SIZE / math.abs(dx) or huge
		local across_z = dz ~= 0 and CELL_SIZE / math.abs(dz) or huge

		while t <= limit and ix >= low_x and ix <= high_x and iz >= low_z and iz <= high_z do
			local cell = box_cells[cell_key(ix, iz)]

			if cell then limit = visit_cell(cell, ray, limit, visit, context, stamp) end

			if next_x < next_z then
				t = next_x
				ix = ix + step_x
				next_x = next_x + across_x
			else
				t = next_z

				-- straight up or down stays in its cell
				if t == huge then return end

				iz = iz + step_z
				next_z = next_z + across_z
			end
		end
	end
end

return spatial
