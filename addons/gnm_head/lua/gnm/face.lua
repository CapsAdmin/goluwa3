local ffi = require("ffi")
-- the face of somebody: weights of body_model.lua. Dragging finds the smallest change of them that brings a place to where it is pulled, so the
-- rest of the face goes along the way it does between people, and it stops where people do.
-- That is measured along the change itself, which is one way for a face to be different: the weights are independent and of the same size, so how far
-- a face is along any mix of them is in standard deviations too. All of a face together has a limit of its own, or many small drags would add up
-- to somebody who does not exist
local face = {}
-- how far a change may go, in standard deviations: 1 in 370 people is further than 3 from the average in one thing
face.Limit = 3
-- from which share of the limit on it gets harder
local SOFT = 0.7
-- all of the weights together are about as large for everybody, the root of how many there are. How much more than that is still somebody,
-- at a limit of 3
local MOST_OVERALL = 1.15
-- how exactly a place is where it is pulled, in meters: across the view, and along it, where nobody can see it
local EXACT, EXACT_DEPTH = 0.0002, 0.01
-- how much is held still around a place: how far off it that starts, and how much what is further moves for one standard deviation of change, from
-- a Hold of 0 to 1. Meters
local HOLD_FROM, HOLD_LOOSE, HOLD_TIGHT = 0.03, 0.003, 0.0003
-- the same for places on a body, whose parts are larger, and how still the head is held then, which is a face that somebody made
local BODY_FROM, BODY_LOOSE, BODY_HEAD = 0.12, 0.0015, 0.0002
-- how far under the eyes a head ends
local UNDER_CHIN = 0.13
-- of how many points one is looked at for that, and for what is reset
local EVERY = 23
-- how far around a place it is reset, on a face and on a body, and how exactly
local RESET_REACH, BODY_RESET_REACH, RESET_EXACT = 0.022, 0.09, 0.0007
local META = {}
META.__index = META

function face.New(model)
	local self = setmetatable(
		{
			model = model,
			weights = ffi.new("double[?]", model.count),
			points = ffi.new("float[?]", model.point_count * 3),
			normals = ffi.new("float[?]", model.point_count * 3),
			limit = face.Limit,
			hold = 0.5,
			-- whether it is the body that is dragged and not the face
			is_body = false,
			version = 0,
		},
		META
	)
	self:Update()
	return self
end

function META:Update()
	self.model:GetPoints(self.weights, self.points, self.style)
	self.model:GetNormals(self.points, self.normals)
	self.version = self.version + 1
end

function META:SetWeights(weights)
	for k = 0, self.model.count - 1 do
		self.weights[k] = weights[k]
	end

	self:Update()
end

-- how much of each style of body_model.lua is added to it, by their names. They do not count for how unusual it is. Update has to be called after it
function META:SetStyle(style)
	self.style = style
end

-- how much both sides are made the same by its style
function META:GetEven()
	return self.style and self.style.even or 0
end

function META:CopyWeights()
	local out = ffi.new("double[?]", self.model.count)
	ffi.copy(out, self.weights, ffi.sizeof(out))
	return out
end

function META:GetLength()
	local sum = 0

	for k = 0, self.model.count - 1 do
		sum = sum + self.weights[k] ^ 2
	end

	return math.sqrt(sum)
end

function META:GetMostLength()
	return math.sqrt(self.model.count) * MOST_OVERALL * self.limit / face.Limit
end

-- somebody else. random is one of goluwa/math/random.lua, amount is how far they are from the average, 1 for people as they are
function META:Randomize(random, amount)
	for k = 0, self.model.count - 1 do
		local value

		-- nobody is much further than the limit in one thing
		repeat
			value = random:Gaussian()		
		until math.abs(value) <= face.Limit

		self.weights[k] = value * (amount or 1)
	end

	local share = self:GetMostLength() / math.max(self:GetLength(), 1e-9)

	if share < 1 then
		for k = 0, self.model.count - 1 do
			self.weights[k] = self.weights[k] * share
		end
	end

	self:Update()
end

-- the share of people who are closer to the average than this face, all in all
function META:GetUnusual()
	local count = self.model.count
	-- wilson and hilferty: the third root of a sum of squares is close to normal
	local spread = 2 / (9 * count)
	local x = ((self:GetLength() ^ 2 / count) ^ (1 / 3) - (1 - spread)) / math.sqrt(spread)
	local t = 1 / (1 + 0.2316419 * math.abs(x))
	local tail = math.exp(-x * x / 2) / math.sqrt(2 * math.pi) * t * (
			0.31938153 + t * (
				-0.356563782 + t * (
					1.781477937 + t * (
						-1.821255978 + t * 1.330274429
					)
				)
			)
		)
	return x > 0 and 1 - tail or tail
end

-- the nearest place on the skin or an eyeball that a ray hits, in the model: {corners, shares, position, distance, is_eye}, or nil. corners are the points
-- that it is between
function META:Cast(ox, oy, oz, dx, dy, dz)
	local points, triangles = self.points, self.model.triangles
	local nearest, first, share_b, share_c = math.huge, nil, 0, 0

	for i = 0, self.model.index_count - 1, 3 do
		local a, b, c = triangles[i] * 3, triangles[i + 1] * 3, triangles[i + 2] * 3
		local ax, ay, az = points[a], points[a + 1], points[a + 2]
		local ux, uy, uz = points[b] - ax, points[b + 1] - ay, points[b + 2] - az
		local vx, vy, vz = points[c] - ax, points[c + 1] - ay, points[c + 2] - az
		local px, py, pz = dy * vz - dz * vy, dz * vx - dx * vz, dx * vy - dy * vx
		local det = ux * px + uy * py + uz * pz

		-- they are clockwise, so those that face the ray are below 0
		if det < -1e-14 then
			local tx, ty, tz = ox - ax, oy - ay, oz - az
			local s = (tx * px + ty * py + tz * pz) / det

			if s >= 0 and s <= 1 then
				local qx, qy, qz = ty * uz - tz * uy, tz * ux - tx * uz, tx * uy - ty * ux
				local t = (dx * qx + dy * qy + dz * qz) / det

				if t >= 0 and s + t <= 1 then
					local far = (vx * qx + vy * qy + vz * qz) / det

					if far > 0 and far < nearest then
						nearest, first, share_b, share_c = far, i, s, t
					end
				end
			end
		end
	end

	local eye

	for index, point in ipairs{self.model.left_eye, self.model.right_eye} do
		local o = point * 3
		local x, y, z = ox - points[o], oy - points[o + 1], oz - points[o + 2]
		local radius = points[self.model.radii * 3 + index - 1]
		local along = x * dx + y * dy + z * dz
		local inside = along * along - (x * x + y * y + z * z - radius * radius)

		if inside > 0 then
			local far = -along - math.sqrt(inside)

			if far > 0 and far < nearest then nearest, eye = far, point end
		end
	end

	if nearest == math.huge then return end

	return {
		corners = eye and
			{eye} or
			{triangles[first], triangles[first + 1], triangles[first + 2]},
		shares = eye and {1} or {1 - share_b - share_c, share_b, share_c},
		position = {ox + dx * nearest, oy + dy * nearest, oz + dz * nearest},
		distance = nearest,
		is_eye = eye ~= nil,
	}
end

-- where the place of a hit is now
function META:GetPosition(corners, shares)
	local x, y, z = 0, 0, 0

	for i, corner in ipairs(corners) do
		local o = corner * 3
		x = x + self.points[o] * shares[i]
		y = y + self.points[o + 1] * shares[i]
		z = z + self.points[o + 2] * shares[i]
	end

	return x, y, z
end

-- what one of each weight does to a place, along x, y and z
local function get_rows(model, corners, shares, even)
	local rows = {}

	for axis = 1, 3 do
		local row = ffi.new("double[?]", model.count)

		for i, corner in ipairs(corners) do
			model:AddRow(corner, axis - 1, shares[i], row, even)
		end

		rows[axis] = row
	end

	return rows
end

-- adds a row times itself to the lower half of a matrix
local function add_square(matrix, count, row, offset, weight)
	for i = 0, count - 1 do
		local by, o = row[offset + i] * weight, i * count

		for j = 0, i do
			matrix[o + j] = matrix[o + j] + by * row[offset + j]
		end
	end
end

-- cholesky, in place
local function factor(matrix, count)
	for i = 0, count - 1 do
		local a = i * count

		for j = 0, i do
			local b, sum = j * count, matrix[a + j]

			for k = 0, j - 1 do
				sum = sum - matrix[a + k] * matrix[b + k]
			end

			matrix[a + j] = i == j and math.sqrt(sum) or sum / matrix[b + j]
		end
	end
end

local function solve(matrix, count, x)
	for i = 0, count - 1 do
		local o, sum = i * count, x[i]

		for k = 0, i - 1 do
			sum = sum - matrix[o + k] * x[k]
		end

		x[i] = sum / matrix[o + i]
	end

	for i = count - 1, 0, -1 do
		local sum = x[i]

		for k = i + 1, count - 1 do
			sum = sum - matrix[k * count + i] * x[k]
		end

		x[i] = sum / matrix[i * count + i]
	end
end

-- for matrices of others with only their lower half: Factor changes one in place, and then Solve makes x of matrix * out = x what comes out
face.Factor, face.Solve = factor, solve

-- how high the head begins, under the chin
function META:GetNeck()
	return self.model.mean[self.model.left_eye * 3 + 1] - UNDER_CHIN
end

-- what it costs to change the weights: themselves, and what moves that is not near one of the places
function META:NewCosts(places)
	local model, count = self.model, self.model.count
	local matrix = ffi.new("double[?]", count * count)

	for k = 0, count - 1 do
		matrix[k * count + k] = 1
	end

	if self.hold <= 0 then return matrix end

	local still = HOLD_LOOSE * (HOLD_TIGHT / HOLD_LOOSE) ^ self.hold
	local each = 1 / (still * still) / (model.skin_count / EVERY)
	local each_head, reach = each, HOLD_FROM
	local neck = math.huge

	if self.is_body then
		each = 1 / (BODY_LOOSE * BODY_LOOSE) / (model.skin_count / EVERY)
		each_head, reach = 1 / (BODY_HEAD * BODY_HEAD) / (model.skin_count / EVERY), BODY_FROM
		neck = self:GetNeck()
	end

	local row = ffi.new("double[?]", count)

	for point = 0, model.skin_count - 1, EVERY do
		local o, near = point * 3, 0

		for _, place in ipairs(places) do
			local far = (
					self.points[o] - place[1]
				) ^ 2 + (
					self.points[o + 1] - place[2]
				) ^ 2 + (
					self.points[o + 2] - place[3]
				) ^ 2
			near = math.max(near, math.exp(-far / (2 * reach * reach)))
		end

		for axis = 0, 2 do
			ffi.fill(row, ffi.sizeof(row))
			model:AddRow(point, axis, 1, row, self:GetEven())
			add_square(
				matrix,
				count,
				row,
				0,
				(self.points[o + 1] > neck and each_head or each) * (1 - near)
			)
		end
	end

	return matrix
end

local Grab = {}
Grab.__index = Grab

-- holds the place of a hit, and the same one on the other side if it is not split. view is the direction it is seen from
function META:Grab(hit, view, split)
	local model = self.model
	local self = setmetatable({face = self, from = self:CopyWeights(), hit = hit, held = {}}, Grab)

	local function hold(corners, shares, side)
		local x, y, z = self.face:GetPosition(corners, shares)
		self.held[#self.held + 1] = {
			corners = corners,
			shares = shares,
			side = side,
			view = {view[1] * side, view[2], view[3]},
			rows = get_rows(model, corners, shares, self.face:GetEven()),
			x,
			y,
			z,
		}
	end

	hold(hit.corners, hit.shares, 1)

	if not split then
		local corners = {}

		for i, corner in ipairs(hit.corners) do
			corners[i] = model.mirror[corner]
		end

		hold(corners, hit.shares, -1)
	end

	local count = model.count
	self.matrix = self.face:NewCosts(self.held)
	local across, along = 1 / EXACT ^ 2, 1 / EXACT_DEPTH ^ 2

	for _, place in ipairs(self.held) do
		local depth = ffi.new("double[?]", count)

		for axis = 1, 3 do
			add_square(self.matrix, count, place.rows[axis], 0, across)

			for k = 0, count - 1 do
				depth[k] = depth[k] + place.rows[axis][k] * place.view[axis]
			end
		end

		place.depth = depth
		add_square(self.matrix, count, depth, 0, along - across)
	end

	factor(self.matrix, count)
	self.across, self.along = across, along
	return self
end

-- by how much a change is made smaller so that it stays among people, from 0 to 1, and how far along itself the face is then
local function get_share(from, change, count, limit, most)
	local length, along, start = 0, 0, 0

	for k = 0, count - 1 do
		length = length + change[k] ^ 2
		along = along + change[k] * from[k]
		start = start + from[k] ^ 2
	end

	length = math.sqrt(length)

	if length < 1e-9 then return 0, 0 end

	along = along / length
	-- one that is further already can only go back
	local room = math.max(limit - along, 0)
	-- where the line leaves the ball that all of a face has to be in
	local inside = along * along - (start - most * most)
	room = math.min(room, inside > 0 and math.max(math.sqrt(inside) - along, 0) or 0)
	local free, far = room * SOFT, length

	if far > free then
		local rest = room - free
		far = rest > 0 and free + rest * (1 - math.exp(-(far - free) / rest)) or 0
	end

	return far / length, along + far
end

-- pulls it by this much from where it was taken. The same pull is always the same face, whatever the way there was.
-- With is_quick only the weights are changed, and Update has to be called after the last one
function Grab:Pull(x, y, z, is_quick)
	local face, count = self.face, self.face.model.count
	local change = ffi.new("double[?]", count)

	for _, place in ipairs(self.held) do
		local by = {x * place.side, y, z}
		local depth = by[1] * place.view[1] + by[2] * place.view[2] + by[3] * place.view[3]

		for k = 0, count - 1 do
			change[k] = change[k] + place.depth[k] * depth * (self.along - self.across)

			for axis = 1, 3 do
				change[k] = change[k] + place.rows[axis][k] * by[axis] * self.across
			end
		end
	end

	solve(self.matrix, count, change)
	local share, along = get_share(self.from, change, count, face.limit, face:GetMostLength())

	for k = 0, count - 1 do
		face.weights[k] = self.from[k] + change[k] * share
	end

	self.along_way, self.share = along, share

	-- where that gets it, which is known without the rest of the face
	if is_quick then
		local held, out = self.held[1], {}

		for axis = 1, 3 do
			out[axis] = held[axis]

			for k = 0, count - 1 do
				out[axis] = out[axis] + held.rows[axis][k] * change[k] * share
			end
		end

		return out[1], out[2], out[3]
	end

	face:Update()
	return face:GetPosition(self.hit.corners, self.hit.shares)
end

-- what is around the place of a hit goes to where it is on the average person, or one with other weights, and the rest stays as well as it can
function META:ResetAt(hit, split, weights)
	local model, count = self.model, self.model.count
	local x, y, z = self:GetPosition(hit.corners, hit.shares)
	local places = {{x, y, z}}

	if not split then places[2] = {-x, y, z} end

	local matrix, change = self:NewCosts(places), ffi.new("double[?]", count)
	local near = {}
	local reach = self.is_body and BODY_RESET_REACH or RESET_REACH

	for point = 0, model.skin_count - 1 do
		local o = point * 3

		for _, place in ipairs(places) do
			local far = (
					self.points[o] - place[1]
				) ^ 2 + (
					self.points[o + 1] - place[2]
				) ^ 2 + (
					self.points[o + 2] - place[3]
				) ^ 2

			if far < reach * reach then
				near[#near + 1] = point

				break
			end
		end
	end

	-- with its style
	local average = model:GetPoints(
		weights or ffi.new("double[?]", count),
		ffi.new("float[?]", model.point_count * 3),
		self.style
	)
	local row = ffi.new("double[?]", count)
	local every = math.max(math.floor(#near / 150), 1)
	local weight = 1 / RESET_EXACT ^ 2 / math.ceil(#near / every)

	for i = 1, #near, every do
		for axis = 0, 2 do
			local at = near[i] * 3 + axis
			local off = (average[at] - self.points[at]) * weight
			ffi.fill(row, ffi.sizeof(row))
			model:AddRow(near[i], axis, 1, row, self:GetEven())
			add_square(matrix, count, row, 0, weight)

			for k = 0, count - 1 do
				change[k] = change[k] + row[k] * off
			end
		end
	end

	factor(matrix, count)
	solve(matrix, count, change)
	local share = get_share(self.weights, change, count, self.limit, self:GetMostLength())

	for k = 0, count - 1 do
		self.weights[k] = self.weights[k] + change[k] * share
	end

	self:Update()
end

return face
