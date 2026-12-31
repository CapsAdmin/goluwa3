local ffi = require("ffi")
-- keeps the lips and the cheeks of somebody in front of the teeth: the shapes of an expression only move the skin, and pull it through them on many
-- faces. All sizes are in meters
local teeth_contact = {}
-- a surface around the rows of teeth and their gums, as how far out it is by the way around them and the height. The way around is an angle
-- in front of the middle of the rows, and goes straight back from there on
local AROUND, HEIGHT, BACK = 0.06, 0.0015, 0.0018
-- the middle is this far behind the front teeth, and the rows end this far behind it
local MIDDLE, LENGTH = 0.03, 0.01
-- how high the surface is, from the middle of the teeth
local TALL = 0.045
-- samples of a quad along each side
local SAMPLES = 4
-- skin that is this far in front of the surface at rest has to stay there, the least room it keeps, and how far behind it at rest is still a lip
local REACH, ROOM, BEHIND = 0.009, 0.0004, 0.0012
local FACING = -0.2
-- what is higher or lower than this from the middle of the teeth is not seen, and folded around the gums
local SEEN = 0.014
-- all skin this close to a place that is pushed out goes along as much, and what is further away less and less up to the second
local WHOLE, NONE = 0.004, 0.016
local HALF_AROUND = math.ceil((math.pi / 2) / AROUND)
local HALF = HALF_AROUND + math.ceil(LENGTH / BACK)
local WIDTH, ROWS = HALF * 2 + 1, math.ceil(TALL * 2 / HEIGHT)
local SIZE = WIDTH * ROWS
local floor, min, max, sqrt, abs, atan2 = math.floor, math.min, math.max, math.sqrt, math.abs, math.atan2
local META = {}
META.__index = META

-- the column, how far out, and which way out is
function META:GetPlace(x, z)
	x, z = x - self.x, z - self.z
	local side = x < 0 and -1 or 1

	if z < 0 then
		return HALF + side * (HALF_AROUND - z / BACK), abs(x), side, 0
	end

	local out = max(sqrt(x * x + z * z), 1e-6)
	return HALF + atan2(x, z) / AROUND, out, x / out, z / out
end

local scratch = ffi.new("float[?]", SIZE)

function META:MakeSurface(points, grid)
	local quads, kinds = self.model.mouth.quads, self.model.mouth.kinds
	ffi.fill(scratch, ffi.sizeof(scratch))

	for quad = 0, self.model.mouth.count - 1 do
		if kinds[quad] ~= 2 then
			local a, b, c, d = quads[quad * 4] * 3,
			quads[quad * 4 + 1] * 3,
			quads[quad * 4 + 2] * 3,
			quads[quad * 4 + 3] * 3

			for i = 0, SAMPLES - 1 do
				for j = 0, SAMPLES - 1 do
					local u, v = i / (SAMPLES - 1), j / (SAMPLES - 1)
					local wa, wb, wc, wd = (1 - u) * (1 - v), u * (1 - v), u * v, (1 - u) * v
					local column, out = self:GetPlace(
						points[a] * wa + points[b] * wb + points[c] * wc + points[d] * wd,
						points[a + 2] * wa + points[b + 2] * wb + points[c + 2] * wc + points[d + 2] * wd
					)
					local y = points[a + 1] * wa + points[b + 1] * wb + points[c + 1] * wc + points[d + 1] * wd
					local row = floor((y - self.y) / HEIGHT + 0.5)
					column = floor(column + 0.5)

					if column >= 0 and column < WIDTH and row >= 0 and row < ROWS then
						local o = row * WIDTH + column

						if out > scratch[o] then scratch[o] = out end
					end
				end
			end
		end
	end

	-- the skin does not go into the gaps between teeth
	for row = 0, ROWS - 1 do
		for column = 0, WIDTH - 1 do
			local most, sum, total = 0, 0, 0

			for r = max(row - 1, 0), min(row + 1, ROWS - 1) do
				for c = max(column - 2, 0), min(column + 2, WIDTH - 1) do
					local out = scratch[r * WIDTH + c]
					most = max(most, out)

					if out > 0 then sum, total = sum + out, total + 1 end
				end
			end

			grid[row * WIDTH + column] = total > 0 and (most + sum / total) / 2 or 0
		end
	end

	return grid
end

-- how far a place is in front of the surface and which way that is, nil where there is none. is_near takes the closest one above or below then
function META:GetGap(grid, x, y, z, is_near)
	local column, out, nx, nz = self:GetPlace(x, z)
	local row = (y - self.y) / HEIGHT

	if column < 0 or column >= WIDTH - 1 then return end

	row = max(min(row, ROWS - 1.001), 0)
	local c, r = floor(column), floor(row)
	local fc, fr = column - c, row - r
	local sum, total = 0, 0

	for i = 0, 1 do
		for j = 0, 1 do
			local surface = grid[(r + i) * WIDTH + c + j]

			if surface > 0 then
				local weight = (i == 0 and 1 - fr or fr) * (j == 0 and 1 - fc or fc) + 1e-6
				sum, total = sum + surface * weight, total + weight
			end
		end
	end

	if total > 0 then return out - sum / total, nx, nz end

	if not is_near then return end

	for off = 2, ROWS do
		for side = -1, 1, 2 do
			local other = r + off * side

			if other >= 0 and other < ROWS and grid[other * WIDTH + c] > 0 then
				return out - grid[other * WIDTH + c], nx, nz
			end
		end
	end
end

-- points and normals are those of somebody at rest
function teeth_contact.New(model, points, normals)
	local self = setmetatable({model = model, rest = points}, META)
	local mouth = model.mouth
	local front, low, high, sum = -math.huge, math.huge, -math.huge, 0

	for quad = 0, mouth.count - 1 do
		if mouth.kinds[quad] == 0 then
			for i = quad * 4, quad * 4 + 3 do
				local o = mouth.quads[i] * 3
				front, low, high = max(front, points[o + 2]), min(low, points[o + 1]), max(high, points[o + 1])
			end
		end
	end

	for point = mouth.first, mouth.last do
		sum = sum + points[point * 3]
	end

	self.x, self.z = sum / (mouth.last - mouth.first + 1), front - MIDDLE
	self.y = (low + high) / 2 - TALL
	self.surface = self:MakeSurface(points, ffi.new("float[?]", SIZE))
	self.moved_surface = ffi.new("float[?]", SIZE)
	-- the skin in front of the teeth, how much room each point has to keep, and what else is around the mouth
	self.held, self.around = {}, {}

	for point = 0, model.skin_count - 1 do
		local x, y, z = points[point * 3], points[point * 3 + 1], points[point * 3 + 2]

		if
			abs(y - self.y - TALL) < TALL + NONE and
			abs(x - self.x) < 0.07 and
			z > self.z - LENGTH and
			z < front + 0.05
		then
			local gap, nx, nz = self:GetGap(self.surface, x, y, z, true)

			if gap and gap > -BEHIND then
				self.around[#self.around + 1] = point

				-- what faces the teeth
				if
					gap < REACH and
					abs(y - self.y - TALL) < SEEN and
					normals[point * 3] * nx + normals[point * 3 + 2] * nz < FACING
				then
					self.held[#self.held + 1] = {point = point, room = min(gap, ROOM)}
				end
			end
		end
	end

	self.pushes = ffi.new("float[?]", #self.around)
	return self
end

-- moved is where all points are in an expression, has_moved_teeth whether that is so for the teeth. Returns the points that have to go out, and by how much:
-- count, points and moves, and how far the most of it is, or nil
function META:GetPush(moved, has_moved_teeth)
	local surface = has_moved_teeth and self:MakeSurface(moved, self.moved_surface) or self.surface
	local pushed, most, worst = {}, 0

	for _, held in ipairs(self.held) do
		local o = held.point * 3
		local gap = self:GetGap(surface, moved[o], moved[o + 1], moved[o + 2])

		if gap and gap < held.room - 0.00002 then
			pushed[#pushed + 1] = {moved[o], moved[o + 1], moved[o + 2], held.room - gap}

			if held.room - gap > most then most, worst = held.room - gap, held.point end
		end
	end

	if #pushed == 0 then return nil, 0 end

	local points, moves, count = ffi.new("uint16_t[?]", #self.around),
	ffi.new("float[?]", #self.around * 3),
	0

	for _, point in ipairs(self.around) do
		local o = point * 3
		local x, y, z, push = moved[o], moved[o + 1], moved[o + 2], 0

		for _, other in ipairs(pushed) do
			local by = other[4]

			if by > push then
				local squared = (x - other[1]) ^ 2 + (y - other[2]) ^ 2 + (z - other[3]) ^ 2

				if squared < NONE * NONE then
					local t = max(min((sqrt(squared) - WHOLE) / (NONE - WHOLE), 1), 0)
					push = max(push, by * (1 - t * t * (3 - 2 * t)))
				end
			end
		end

		if push > 0.00002 then
			local _, _, nx, nz = self:GetPlace(x, z)
			points[count] = point
			moves[count * 3], moves[count * 3 + 2] = nx * push, nz * push
			count = count + 1
		end
	end

	return {count = count, points = points, moves = moves}, most, worst
end

return teeth_contact
