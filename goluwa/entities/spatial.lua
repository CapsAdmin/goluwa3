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

return spatial
