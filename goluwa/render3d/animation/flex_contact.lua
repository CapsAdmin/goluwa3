local ffi = require("ffi")
-- keeps the skin of a face in front of its teeth in any mix of flexes: the shapes of a face are added up, and each only knows its own way. After the
-- rules of the flexes, this looks where some points of the skin end up, and finds how much of a few shapes that only push skin outward it takes.
-- What it knows of a face (New) is numbers and arrays, that a model is written to a file with. The axes are x to their left, y up and z forward
local flex_contact = {}
-- the surface around a row of teeth is how far out it is by the way around and the height, in meters. The way around is an angle in front of the
-- middle of the row, and goes straight back from there on
local AROUND, HEIGHT, BACK, LENGTH, TALL = 0.06, 0.0015, 0.0018, 0.014, 0.045
local HALF_AROUND = math.ceil((math.pi / 2) / AROUND)
local HALF = HALF_AROUND + math.ceil(LENGTH / BACK)
local WIDTH, ROWS = HALF * 2 + 1, math.ceil(TALL * 2 / HEIGHT)
-- a push is less and less over so many columns at the ends in the back
local FADE = 5
-- how often it looks where the skin is after it was pushed, and goes over all points for that
local LOOKS, SWEEPS = 2, 10
-- a closer place than this is fine, in meters
local CLOSE = 0.00002
-- how far a shape that pushes goes, in meters
flex_contact.PushSize = 0.03
flex_contact.Width, flex_contact.Rows, flex_contact.Size = WIDTH, ROWS, WIDTH * ROWS
flex_contact.Height, flex_contact.Tall = HEIGHT, TALL
local floor, min, max, sqrt, atan2 = math.floor, math.min, math.max, math.sqrt, math.atan2

-- the column, how far out, and which way out is, for a place from the middle of the row
function flex_contact.GetPlace(x, z)
	local side = x < 0 and -1 or 1

	if z < 0 then
		return HALF + side * (HALF_AROUND - z / BACK), x * side, side, 0
	end

	local out = max(sqrt(x * x + z * z), 1e-6)
	return HALF + atan2(x, z) / AROUND, out, x / out, z / out
end

local get_place = flex_contact.GetPlace

-- how far a place is in front of a surface, which way out is, and how much that counts. y is from the lowest row
function flex_contact.GetGap(surface, x, y, z)
	local column, out, nx, nz = get_place(x, z)
	local row = y / HEIGHT

	if column < 0 or column >= WIDTH - 1 or row < 0 or row >= ROWS - 1 then
		return 1, 0, 0, 0
	end

	local c, r = floor(column), floor(row)
	local fc, fr = column - c, row - r
	local o = r * WIDTH + c
	local at = (
			surface[o] * (
				1 - fc
			) + surface[o + 1] * fc
		) * (
			1 - fr
		) + (
			surface[o + WIDTH] * (
				1 - fc
			) + surface[o + WIDTH + 1] * fc
		) * fr
	return out - at, nx, nz, min(min(column, WIDTH - 1 - column) / FADE, 1)
end

local get_gap = flex_contact.GetGap
local MOST_POINTS, MOST_PUSHES, PER_POINT = 1024, 64, 8
local STRIDE = PER_POINT * 2
-- the points that have to go somewhere
local found = ffi.new("int32_t[?]", MOST_POINTS)
local places, needs = ffi.new("float[?]", MOST_POINTS * 3), ffi.new("float[?]", MOST_POINTS * 3)
local pushes = ffi.new("float[?]", MOST_PUSHES * 2)
local jaw, back = ffi.new("double[12]"), ffi.new("double[12]")
-- contact has:
-- x, y, z: the middle of the rows of teeth, and the lowest row of the surfaces
-- points: how many it looks at, up to MostPoints
-- descs: the descriptor of each shape that moves them
-- pushes, first: how many places are pushed outward, up to MostPushes, and the first descriptor of those, two for each: to its side and forward
-- arrays, all of floats:
--   rest: the points when nothing moves, rooms: how far each has to stay from the upper and the lower row
--   upper, lower: the surfaces
--   moves: how each shape moves each point, jaws: how each moves the lower row, as 3 rows of 4 that are added to what stays
--   shares: how much each point goes along with pushes, and which: PerPoint pairs of the push and its share
--   sides: 1 or -1 for each push
flex_contact.MostPoints, flex_contact.MostPushes, flex_contact.PerPoint = MOST_POINTS, MOST_PUSHES, PER_POINT

local function invert()
	local a, b, c, d, e, f, g, h, i = jaw[0], jaw[1], jaw[2], jaw[4], jaw[5], jaw[6], jaw[8], jaw[9], jaw[10]
	local x, y, z = e * i - f * h, f * g - d * i, d * h - e * g
	local det = 1 / (a * x + b * y + c * z)
	back[0], back[1], back[2] = x * det, (c * h - b * i) * det, (b * f - c * e) * det
	back[4], back[5], back[6] = y * det, (a * i - c * g) * det, (c * d - a * f) * det
	back[8], back[9], back[10] = z * det, (b * g - a * h) * det, (a * e - b * d) * det

	for o = 0, 8, 4 do
		back[o + 3] = -(back[o] * jaw[3] + back[o + 1] * jaw[7] + back[o + 2] * jaw[11])
	end
end

-- needs gets how far each point has to go, and which way, for the points in found. Returns how many those are. is_pushed is whether there are pushes yet
local function look(contact, is_pushed)
	local arrays = contact.arrays
	local shares, sides, rooms = arrays.shares, arrays.sides, arrays.rooms
	local upper, lower = arrays.upper, arrays.lower
	local cx, cy, cz = contact.x, contact.y, contact.z
	local count = 0

	for point = 0, contact.points - 1 do
		local o = point * 3
		local x, y, z = places[o], places[o + 1], places[o + 2]
		local px, pz = 0, 0

		if is_pushed then
			for i = point * STRIDE, point * STRIDE + STRIDE - 1, 2 do
				local k, share = shares[i], shares[i + 1]
				px, pz = px + share * sides[k] * pushes[k * 2], pz + share * pushes[k * 2 + 1]
			end
		end

		x, z = x + px, z + pz
		local gap, nx, nz, counts = get_gap(upper, x - cx, y - cy, z - cz)
		local need = (rooms[point * 2] - gap) * counts
		local gap, lx, lz, counts = get_gap(
			lower,
			back[0] * x + back[1] * y + back[2] * z + back[3] - cx,
			back[4] * x + back[5] * y + back[6] * z + back[7] - cy,
			back[8] * x + back[9] * y + back[10] * z + back[11] - cz
		)
		local other = (rooms[point * 2 + 1] - gap) * counts

		if other > need then need, nx, nz = other, lx, lz end

		if need > CLOSE then
			-- all of the way from where it is without any push
			needs[o], needs[o + 1], needs[o + 2] = need + px * nx + pz * nz, nx, nz
			found[count] = point
			count = count + 1
		end
	end

	return count
end

-- brings each point that was found to where it has to be, one after the other. Returns whether any was not there
local function sweep(shares, sides, count)
	local any = false

	for i = 0, count - 1 do
		local point = found[i]
		local need, nx, nz = needs[point * 3], needs[point * 3 + 1], needs[point * 3 + 2]
		local first = point * STRIDE
		local has, squares = 0, 0

		for o = first, first + STRIDE - 1, 2 do
			local k, share = shares[o], shares[o + 1]
			local x = nx * sides[k] * share
			has = has + x * pushes[k * 2] + nz * share * pushes[k * 2 + 1]
			-- a push only goes outward
			x = max(x, 0)
			squares = squares + x * x + nz * nz * share * share
		end

		if need - has > CLOSE and squares > 1e-4 then
			any = true
			local by = (need - has) / squares

			for o = first, first + STRIDE - 1, 2 do
				local k, share = shares[o], shares[o + 1]
				pushes[k * 2] = pushes[k * 2] + by * max(nx * sides[k], 0) * share
				pushes[k * 2 + 1] = pushes[k * 2 + 1] + by * nz * share
			end
		end
	end

	return any
end

-- writes how much of each push there is to descriptors, which has all others
function flex_contact.Solve(contact, descriptors)
	local arrays, points, count = contact.arrays, contact.points, contact.pushes
	local rest, moves, jaws = arrays.rest, arrays.moves, arrays.jaws
	local shares, sides = arrays.shares, arrays.sides
	local any = false

	for i = 0, count * 2 - 1 do
		pushes[i] = 0
	end

	for index, desc in ipairs(contact.descs) do
		local amount = min(max(descriptors[desc], 0), 1)

		if amount > 0 then
			if not any then
				any = true
				ffi.copy(places, rest, points * 12)

				for i = 0, 11 do
					jaw[i] = i % 5 == 0 and 1 or 0
				end
			end

			local from = (index - 1) * points * 3

			for i = 0, points * 3 - 1 do
				places[i] = places[i] + moves[from + i] * amount
			end

			for i = 0, 11 do
				jaw[i] = jaw[i] + jaws[(index - 1) * 12 + i] * amount
			end
		end
	end

	if any then
		invert()

		for pass = 1, LOOKS do
			local found_count = look(contact, pass > 1)

			if found_count == 0 then break end

			for _ = 1, SWEEPS do
				if not sweep(shares, sides, found_count) then break end
			end
		end
	end

	for i = 0, count * 2 - 1 do
		descriptors[contact.first + i] = min(pushes[i] / flex_contact.PushSize, 1)
	end
end

return flex_contact
