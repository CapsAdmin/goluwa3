local ffi = require("ffi")
local flex_contact = import("goluwa/render3d/animation/flex_contact.lua")
-- what keeps the lips, cheeks and chin of somebody in front of the teeth (goluwa/render3d/animation/flex_contact.lua): the surfaces around the two rows,
-- the points of the skin that are looked at, and the places it can be pushed out at. All sizes are in meters
local teeth_contact = {}
-- the middle is this far behind the front teeth
local MIDDLE = 0.03
-- samples of a quad along each side
local SAMPLES = 4
-- above and below a row the surface goes back by this much of the way there, so that skin that comes past its edge does not jump
local SLOPE = 2.5
-- what faces the teeth and is this far in front of them at rest is looked at, and has to stay so far off. Behind them by less than the last is still a lip
local LINING_REACH, LINING_ROOM, BEHIND = 0.009, 0.0004, 0.0012
-- the same for the outside of the face
local SKIN_REACH, SKIN_ROOM = 0.02, 0.0025
-- how much of the way out the normal of either goes
local FACING = 0.2
-- how far from the height of the middle of the teeth either is looked at. The lining is folded around the gums further away, and not seen
local LINING_TALL, SKIN_TALL = 0.014, 0.024
-- one point is looked at for each cell of this size
local CELL = 0.0045
-- how many places can be pushed on each side of the face
local PLACES = 11
-- what goes along with the jaw is this much further from what does not than it is, so that each lip is pushed by itself
local APART = 0.03
-- the skin that goes along with a place, for how far those are from each other
local REACH = 2.1
-- all shares of the pushes at a point are at least this before it goes along fully: more is a softer edge
local SOFT = 1.2
teeth_contact.PushCount = PLACES * 2
local min, max, sqrt, abs, floor = math.min, math.max, math.sqrt, math.abs, math.floor
local WIDTH, ROWS = flex_contact.Width, flex_contact.Rows

local function make_surface(self, points, is_lower)
	local quads, kinds = self.model.mouth.quads, self.model.mouth.kinds
	local far, grid = ffi.new("float[?]", flex_contact.Size), ffi.new("float[?]", flex_contact.Size)

	for quad = 0, self.model.mouth.count - 1 do
		if kinds[quad] ~= 2 and self.is_lower[quads[quad * 4]] == is_lower then
			local a, b, c, d = quads[quad * 4] * 3,
			quads[quad * 4 + 1] * 3,
			quads[quad * 4 + 2] * 3,
			quads[quad * 4 + 3] * 3

			for i = 0, SAMPLES - 1 do
				for j = 0, SAMPLES - 1 do
					local u, v = i / (SAMPLES - 1), j / (SAMPLES - 1)
					local wa, wb, wc, wd = (1 - u) * (1 - v), u * (1 - v), u * v, (1 - u) * v
					local column, out = flex_contact.GetPlace(
						points[a] * wa + points[b] * wb + points[c] * wc + points[d] * wd - self.x,
						points[a + 2] * wa + points[b + 2] * wb + points[c + 2] * wc + points[d + 2] * wd - self.z
					)
					local y = points[a + 1] * wa + points[b + 1] * wb + points[c + 1] * wc + points[d + 1] * wd
					local row = floor((y - self.y) / flex_contact.Height + 0.5)
					column = floor(column + 0.5)

					if column >= 0 and column < WIDTH and row >= 0 and row < ROWS then
						local o = row * WIDTH + column
						far[o] = max(far[o], out)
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
					local out = far[r * WIDTH + c]
					most = max(most, out)

					if out > 0 then sum, total = sum + out, total + 1 end
				end
			end

			grid[row * WIDTH + column] = total > 0 and (most + sum / total) / 2 or 0
		end
	end

	local step = SLOPE * flex_contact.Height

	for column = 0, WIDTH - 1 do
		for row = 1, ROWS - 1 do
			local o = row * WIDTH + column
			grid[o] = max(grid[o], grid[o - WIDTH] - step)
		end

		for row = ROWS - 2, 0, -1 do
			local o = row * WIDTH + column
			grid[o] = max(grid[o], grid[o + WIDTH] - step)
		end
	end

	return grid
end

-- how a shape moves the lower row, as 3 rows of 4 that give the move of a place: what fits its points best
local function add_jaw(self, points, ways, out)
	local m = {}

	for i = 1, 4 do
		m[i] = {0, 0, 0, 0, 0, 0, 0}
	end

	local count = 0

	for i = 0, ways.count - 1 do
		local p = ways.points[i]

		if self.is_lower[p] then
			local v = {
				points[p * 3] - self.x,
				points[p * 3 + 1] - self.y,
				points[p * 3 + 2] - self.z,
				1,
			}
			count = count + 1

			for r = 1, 4 do
				for c = 1, 4 do
					m[r][c] = m[r][c] + v[r] * v[c]
				end

				for axis = 0, 2 do
					m[r][5 + axis] = m[r][5 + axis] + v[r] * ways.moves[i * 3 + axis]
				end
			end
		end
	end

	if count < 10 then return end

	for i = 1, 4 do
		local best = i

		for r = i + 1, 4 do
			if abs(m[r][i]) > abs(m[best][i]) then best = r end
		end

		m[i], m[best] = m[best], m[i]

		for r = 1, 4 do
			if r ~= i then
				local by = m[r][i] / m[i][i]

				for c = i, 7 do
					m[r][c] = m[r][c] - m[i][c] * by
				end
			end
		end
	end

	for axis = 0, 2 do
		local a, b, c, d = m[1][5 + axis] / m[1][1],
		m[2][5 + axis] / m[2][2],
		m[3][5 + axis] / m[3][3],
		m[4][5 + axis] / m[4][4]
		out[axis * 4], out[axis * 4 + 1], out[axis * 4 + 2] = a, b, c
		-- places are not from the middle
		out[axis * 4 + 3] = d - a * self.x - b * self.y - c * self.z
	end
end

-- face is somebody at rest. shapes is a list of {desc, ways}, all that move the skin around the mouth, jaw the ways of the one that opens it, and first
-- the first descriptor for what pushes the skin. Returns the contact for flex_contact.lua, and the ways of each push, to its side and forward
function teeth_contact.New(face, shapes, jaw, first)
	local model, points, normals = face.model, face.points, face.normals
	local mouth = model.mouth
	local self = {model = model, is_lower = {}}
	local front, low, high, sum, total, lowest = -math.huge, math.huge, -math.huge, 0, 0, 0
	local opened = {}

	for i = 0, jaw.count - 1 do
		opened[jaw.points[i]] = jaw.moves[i * 3 + 1]
		lowest = min(lowest, jaw.moves[i * 3 + 1])
	end

	for quad = 0, mouth.count - 1 do
		if mouth.kinds[quad] ~= 2 then
			for i = quad * 4, quad * 4 + 3 do
				local p = mouth.quads[i]
				self.is_lower[p] = (opened[p] or 0) < lowest * 0.1

				if mouth.kinds[quad] == 0 then
					front, low, high = max(front, points[p * 3 + 2]),
					min(low, points[p * 3 + 1]),
					max(high, points[p * 3 + 1])
				end

				sum, total = sum + points[p * 3], total + 1
			end
		end
	end

	local middle = (low + high) / 2
	self.x, self.y, self.z = sum / total, middle - flex_contact.Tall, front - MIDDLE
	local upper, lower = make_surface(self, points, false), make_surface(self, points, true)
	-- the points that are looked at
	local held, cells = {}, {}

	local function get_jaw(p)
		return min(max((opened[p] or 0) / lowest, 0), 1) * APART
	end

	for p = 0, model.skin_count - 1 do
		local x, y, z = points[p * 3], points[p * 3 + 1], points[p * 3 + 2]
		local up = abs(y - middle)

		if up < SKIN_TALL and abs(x - self.x) < 0.07 and z > self.z - 0.03 then
			local a, nx, nz, counts = flex_contact.GetGap(upper, x - self.x, y - self.y, z - self.z)
			local b = flex_contact.GetGap(lower, x - self.x, y - self.y, z - self.z)
			local gap, faces = min(a, b), normals[p * 3] * nx + normals[p * 3 + 2] * nz
			local room

			if counts > 0 and gap > -BEHIND then
				if faces < -FACING and up < LINING_TALL and gap < LINING_REACH then
					room = LINING_ROOM
				elseif faces > FACING and gap < SKIN_REACH then
					room = SKIN_ROOM
				end
			end

			if room then
				local key = (
					"%d %d %d %d %d"
				):format(
					room == SKIN_ROOM and 1 or 0,
					floor(get_jaw(p) / APART * 2 + 0.5),
					floor((x - self.x) / CELL + 0.5),
					floor(y / CELL),
					floor(z / CELL)
				)

				if not cells[key] and #held < flex_contact.MostPoints then
					cells[key] = true
					held[#held + 1] = {
						point = p,
						x = x,
						y = y,
						z = z,
						jaw = get_jaw(p),
						a = min(a, room),
						b = min(b, room),
					}
				end
			end
		end
	end

	-- places that are far from each other, the same on both sides
	local centers = {}

	local function get_far(center, x, y, z, along)
		return sqrt(
			(
					x - center.x
				) ^ 2 + (
					y - center.y
				) ^ 2 + (
					z - center.z
				) ^ 2 + (
					along - center.jaw
				) ^ 2
		)
	end

	local spacing = 0

	for _ = 1, PLACES do
		local best, most = nil, -1

		for _, point in ipairs(held) do
			if point.x >= self.x then
				local near = #centers == 0 and point.x or math.huge

				for _, center in ipairs(centers) do
					near = min(near, get_far(center, point.x, point.y, point.z, point.jaw))
				end

				if near > most then best, most = point, near end
			end
		end

		spacing = most
		centers[#centers + 1] = {x = best.x, y = best.y, z = best.z, jaw = best.jaw, side = 1}
		centers[#centers + 1] = {x = self.x * 2 - best.x, y = best.y, z = best.z, jaw = best.jaw, side = -1}
	end

	local shares = {}

	-- fills shares, and returns whether any of it is there
	local function get_shares(x, y, z, along)
		local total = 0

		for k, center in ipairs(centers) do
			local t = max(1 - (get_far(center, x, y, z, along) / (spacing * REACH)) ^ 2, 0)
			shares[k] = t * t
			total = total + shares[k]
		end

		-- together they are all of it, and less at the edge
		for k = 1, #centers do
			shares[k] = shares[k] / max(total, SOFT)
		end

		return total > 0
	end

	local count = #held
	local arrays = {
		rest = ffi.new("float[?]", count * 3),
		rooms = ffi.new("float[?]", count * 2),
		upper = upper,
		lower = lower,
		moves = ffi.new("float[?]", #shapes * count * 3),
		jaws = ffi.new("float[?]", #shapes * 12),
		shares = ffi.new("float[?]", count * flex_contact.PerPoint * 2),
		sides = ffi.new("float[?]", #centers),
	}
	local place, descs = {}, {}

	for i, point in ipairs(held) do
		place[point.point] = i - 1
		arrays.rest[i * 3 - 3], arrays.rest[i * 3 - 2], arrays.rest[i * 3 - 1] = point.x, point.y, point.z
		arrays.rooms[i * 2 - 2], arrays.rooms[i * 2 - 1] = point.a, point.b
		get_shares(point.x, point.y, point.z, point.jaw)
		local order = {}

		for k = 1, #centers do
			order[k] = k
		end

		-- the rest of them hardly moves it
		table.sort(order, function(a, b)
			return shares[a] > shares[b]
		end)

		for k = 1, flex_contact.PerPoint do
			local o = ((i - 1) * flex_contact.PerPoint + k - 1) * 2
			arrays.shares[o], arrays.shares[o + 1] = order[k] - 1, shares[order[k]]
		end
	end

	for index, shape in ipairs(shapes) do
		descs[index] = shape.desc

		for i = 0, shape.ways.count - 1 do
			local at = place[shape.ways.points[i]]

			if at then
				for axis = 0, 2 do
					arrays.moves[((index - 1) * count + at) * 3 + axis] = shape.ways.moves[i * 3 + axis]
				end
			end
		end

		add_jaw(self, points, shape.ways, arrays.jaws + (index - 1) * 12)
	end

	local ways = {}

	for k, center in ipairs(centers) do
		arrays.sides[k - 1] = center.side

		for i = 1, 2 do
			ways[(k - 1) * 2 + i] = {
				count = 0,
				points = ffi.new("uint16_t[?]", model.skin_count),
				moves = ffi.new("float[?]", model.skin_count * 3),
			}
		end
	end

	for p = 0, model.skin_count - 1 do
		local x, y, z = points[p * 3], points[p * 3 + 1], points[p * 3 + 2]

		if abs(y - middle) < 0.08 and z > self.z - 0.06 and get_shares(x, y, z, get_jaw(p)) then
			for k, center in ipairs(centers) do
				if shares[k] > 0.002 then
					for i = 1, 2 do
						local way = ways[(k - 1) * 2 + i]
						way.points[way.count] = p
						way.moves[way.count * 3 + (i == 1 and 0 or 2)] = shares[k] * (i == 1 and center.side or 1)
						way.count = way.count + 1
					end
				end
			end
		end
	end

	return {
		x = self.x,
		y = self.y,
		z = self.z,
		points = count,
		descs = descs,
		pushes = #centers,
		first = first,
		arrays = arrays,
	},
	ways
end

return teeth_contact
