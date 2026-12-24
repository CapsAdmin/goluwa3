-- boxes filed in the cells of a grid they touch, to find those along a ray or in a box while they come, go and move. a box that
-- moves is taken out and filed again, which costs little, where a tree would have to be built anew
local box_grid = {}
local Grid = {}
Grid.__index = Grid
local floor = math.floor
local huge = math.huge
-- a box over more cells than this goes to the next coarser level, and past the last one it is looked at by every ray
local MAX_BOX_CELLS = 64
local LEVEL_COUNT = 2
local LEVEL_SCALE = 8
-- keeps a box that only just touches a cell or a ray on the safe side of rounding
local MARGIN = 0.01
local CELL_RANGE = 65535
local KEY_STRIDE = 131072
-- stands in for the inverse of a direction of 0: endless times nothing would not be a number
local PARALLEL = 1e30

local function get_cell_key(x, y, z)
	return ((x + CELL_RANGE) * KEY_STRIDE + y + CELL_RANGE) * KEY_STRIDE + z + CELL_RANGE
end

-- the range of cells ever used, so an endless ray knows where to stop
function box_grid.CreateCellBounds()
	return {
		low_x = huge,
		low_y = huge,
		low_z = huge,
		high_x = -huge,
		high_y = -huge,
		high_z = -huge,
	}
end

function box_grid.ExpandCellBounds(bounds, min_x, min_y, min_z, max_x, max_y, max_z)
	bounds.low_x = math.min(bounds.low_x, min_x)
	bounds.low_y = math.min(bounds.low_y, min_y)
	bounds.low_z = math.min(bounds.low_z, min_z)
	bounds.high_x = math.max(bounds.high_x, max_x)
	bounds.high_y = math.max(bounds.high_y, max_y)
	bounds.high_z = math.max(bounds.high_z, max_z)
end

local function get_inverse(direction)
	return direction ~= 0 and 1 / direction or PARALLEL
end

local function get_first_cell(position, size, low, high)
	return math.min(math.max(floor(position / size), low), high)
end

-- how far along the ray the next cell on one axis starts
local function get_next_edge(cell, size, origin, direction)
	if direction > 0 then return ((cell + 1) * size - origin) / direction end

	if direction < 0 then return (cell * size - origin) / direction end

	return huge
end

-- calls visit_cell(context, x, y, z, limit) for the cells of a grid along the ray, nearest first, until the ray is
-- past limit. visit_cell returns the limit to go on with, so the nearest hit ends the walk early. returns the limit
-- it ended with, or nil without visiting anything if the ray crosses more than max_cells: whoever has fewer boxes
-- than that is better off looking at each
function box_grid.WalkCells(ray, limit, size, bounds, max_cells, visit_cell, context)
	local low_x, low_y, low_z = bounds.low_x, bounds.low_y, bounds.low_z
	local high_x, high_y, high_z = bounds.high_x, bounds.high_y, bounds.high_z

	if low_x > high_x then return limit end

	local origin, direction = ray.origin, ray.direction
	local ox, oy, oz = origin.x, origin.y, origin.z
	local dx, dy, dz = direction.x, direction.y, direction.z
	local inverse_x, inverse_y, inverse_z = get_inverse(dx), get_inverse(dy), get_inverse(dz)
	local x1, x2 = (low_x * size - ox) * inverse_x, ((high_x + 1) * size - ox) * inverse_x
	local y1, y2 = (low_y * size - oy) * inverse_y, ((high_y + 1) * size - oy) * inverse_y
	local z1, z2 = (low_z * size - oz) * inverse_z, ((high_z + 1) * size - oz) * inverse_z
	local t = math.max(math.min(x1, x2), math.min(y1, y2), math.min(z1, z2), 0)
	local last = math.min(math.max(x1, x2), math.max(y1, y2), math.max(z1, z2), limit)

	if t > last then return limit end

	local x = get_first_cell(ox + dx * t, size, low_x, high_x)
	local y = get_first_cell(oy + dy * t, size, low_y, high_y)
	local z = get_first_cell(oz + dz * t, size, low_z, high_z)
	local crossed = math.abs(get_first_cell(ox + dx * last, size, low_x, high_x) - x) + math.abs(get_first_cell(oy + dy * last, size, low_y, high_y) - y) + math.abs(get_first_cell(oz + dz * last, size, low_z, high_z) - z)

	if crossed > max_cells then return nil end

	local step_x, step_y, step_z = dx > 0 and 1 or -1, dy > 0 and 1 or -1, dz > 0 and 1 or -1
	local next_x = get_next_edge(x, size, ox, dx)
	local next_y = get_next_edge(y, size, oy, dy)
	local next_z = get_next_edge(z, size, oz, dz)
	local across_x = size * math.abs(inverse_x)
	local across_y = size * math.abs(inverse_y)
	local across_z = size * math.abs(inverse_z)

	while true do
		limit = visit_cell(context, x, y, z, limit)

		if next_x <= next_y and next_x <= next_z then
			t = next_x
			x = x + step_x
			next_x = next_x + across_x

			if x < low_x or x > high_x then return limit end
		elseif next_y <= next_z then
			t = next_y
			y = y + step_y
			next_y = next_y + across_y

			if y < low_y or y > high_y then return limit end
		else
			t = next_z
			z = z + step_z
			next_z = next_z + across_z

			if z < low_z or z > high_z then return limit end
		end

		if t > limit then return limit end
	end
end

function box_grid.New(cell_size)
	local self = setmetatable({levels = {}, wide = {}, serial = 0}, Grid)

	for i = 1, LEVEL_COUNT do
		self.levels[i] = {
			size = cell_size * LEVEL_SCALE ^ (i - 1),
			cells = {},
			boxes = {},
			bounds = box_grid.CreateCellBounds(),
		}
	end

	return self
end

local function put_in_list(box, list)
	local index = #list + 1
	list[index] = box
	box.list = list
	box.list_index = index
end

local function put_in_level(box, level)
	local size = level.size
	local min_x, min_y, min_z = floor(box.min_x / size), floor(box.min_y / size), floor(box.min_z / size)
	local max_x, max_y, max_z = floor(box.max_x / size), floor(box.max_y / size), floor(box.max_z / size)
	local count = (max_x - min_x + 1) * (max_y - min_y + 1) * (max_z - min_z + 1)

	-- written so that a box without a finite size does not fit either
	if
		not (
			count <= MAX_BOX_CELLS and
			math.min(min_x, min_y, min_z) >= -CELL_RANGE and
			math.max(max_x, max_y, max_z) <= CELL_RANGE
		)
	then
		return false
	end

	box_grid.ExpandCellBounds(level.bounds, min_x, min_y, min_z, max_x, max_y, max_z)
	put_in_list(box, level.boxes)
	box.level = level
	local cells = level.cells
	local keys = {}
	box.keys = keys

	for x = min_x, max_x do
		for y = min_y, max_y do
			for z = min_z, max_z do
				local key = get_cell_key(x, y, z)
				local cell = cells[key]

				if cell then cell[#cell + 1] = box else cells[key] = {box} end

				keys[#keys + 1] = key
			end
		end
	end

	return true
end

-- returns what Remove takes, nil if there is nothing to bound
function Grid:Add(item, bounds)
	if not (bounds.min_x <= bounds.max_x) then return nil end

	local box = {
		item = item,
		min_x = bounds.min_x - MARGIN,
		min_y = bounds.min_y - MARGIN,
		min_z = bounds.min_z - MARGIN,
		max_x = bounds.max_x + MARGIN,
		max_y = bounds.max_y + MARGIN,
		max_z = bounds.max_z + MARGIN,
		serial = 0,
	}

	for _, level in ipairs(self.levels) do
		if put_in_level(box, level) then return box end
	end

	put_in_list(box, self.wide)
	return box
end

function Grid:Remove(box)
	local list = box.list
	local last = list[#list]
	list[box.list_index] = last
	last.list_index = box.list_index
	list[#list] = nil

	if not box.level then return end

	local cells = box.level.cells

	for _, key in ipairs(box.keys) do
		local cell = cells[key]
		local count = #cell

		if count == 1 then
			cells[key] = nil
		else
			for i = 1, count do
				if cell[i] == box then
					cell[i] = cell[count]
					cell[count] = nil

					break
				end
			end
		end
	end
end

local function visit_boxes(boxes, context, limit)
	local ox, oy, oz = context.ox, context.oy, context.oz
	local ix, iy, iz = context.ix, context.iy, context.iz
	local serial = context.serial

	-- backwards, as taking one out puts the last one in its place
	for i = #boxes, 1, -1 do
		local box = boxes[i]

		if box and box.serial ~= serial then
			box.serial = serial
			local x1, x2 = (box.min_x - ox) * ix, (box.max_x - ox) * ix
			local y1, y2 = (box.min_y - oy) * iy, (box.max_y - oy) * iy
			local z1, z2 = (box.min_z - oz) * iz, (box.max_z - oz) * iz
			local near = math.max(math.min(x1, x2), math.min(y1, y2), math.min(z1, z2), 0)
			local far = math.min(math.max(x1, x2), math.max(y1, y2), math.max(z1, z2))

			if far >= near and near <= limit then
				limit = context.visit(box.item, context.context, limit)
			end
		end
	end

	return limit
end

local function visit_cell(context, x, y, z, limit)
	local cell = context.cells[get_cell_key(x, y, z)]

	if cell then return visit_boxes(cell, context, limit) end

	return limit
end

local walk = {}

-- calls visit(item, context, limit) once for every box the ray touches within limit, the big ones first and then in
-- the order of the cells along it. visit returns the limit to go on with. ray.direction is of length 1. visit may
-- take boxes out, but not walk another ray
function Grid:WalkRay(ray, limit, visit, context)
	self.serial = self.serial + 1
	local origin, direction = ray.origin, ray.direction
	walk.ox, walk.oy, walk.oz = origin.x, origin.y, origin.z
	walk.ix, walk.iy, walk.iz = get_inverse(direction.x), get_inverse(direction.y), get_inverse(direction.z)
	walk.serial = self.serial
	walk.visit = visit
	walk.context = context
	limit = visit_boxes(self.wide, walk, limit)

	for i = LEVEL_COUNT, 1, -1 do
		local level = self.levels[i]
		walk.cells = level.cells
		limit = box_grid.WalkCells(ray, limit, level.size, level.bounds, #level.boxes, visit_cell, walk) or
			visit_boxes(level.boxes, walk, limit)
	end

	return limit
end

local function visit_touching(boxes, bounds, serial, visit, context)
	for i = #boxes, 1, -1 do
		local box = boxes[i]

		if
			box and
			box.serial ~= serial and
			box.min_x <= bounds.max_x and
			box.max_x >= bounds.min_x and
			box.min_y <= bounds.max_y and
			box.max_y >= bounds.min_y and
			box.min_z <= bounds.max_z and
			box.max_z >= bounds.min_z
		then
			box.serial = serial
			visit(box.item, context)
		end
	end
end

-- calls visit(item, context) once for every box that touches bounds, in no particular order. visit may take boxes
-- out, but not walk the grid again
function Grid:WalkBox(bounds, visit, context)
	self.serial = self.serial + 1
	local serial = self.serial
	visit_touching(self.wide, bounds, serial, visit, context)

	for _, level in ipairs(self.levels) do
		local size, used, cells = level.size, level.bounds, level.cells
		local min_x = math.max(floor(bounds.min_x / size), used.low_x)
		local min_y = math.max(floor(bounds.min_y / size), used.low_y)
		local min_z = math.max(floor(bounds.min_z / size), used.low_z)
		local max_x = math.min(floor(bounds.max_x / size), used.high_x)
		local max_y = math.min(floor(bounds.max_y / size), used.high_y)
		local max_z = math.min(floor(bounds.max_z / size), used.high_z)

		if min_x <= max_x and min_y <= max_y and min_z <= max_z then
			if (max_x - min_x + 1) * (max_y - min_y + 1) * (max_z - min_z + 1) > #level.boxes then
				visit_touching(level.boxes, bounds, serial, visit, context)
			else
				for x = min_x, max_x do
					for y = min_y, max_y do
						for z = min_z, max_z do
							local cell = cells[get_cell_key(x, y, z)]

							if cell then visit_touching(cell, bounds, serial, visit, context) end
						end
					end
				end
			end
		end
	end
end

return box_grid
