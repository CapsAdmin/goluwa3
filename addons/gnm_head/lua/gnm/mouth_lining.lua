local ffi = require("ffi")
-- the inside of the lips and cheeks stays behind the outside in every expression. The expressions of GNM move everybody by the same, and on those with thin
-- cheeks a smile brought the lining out of them. That faces away and is not seen, but light is traced against it, which made dark spots
local mouth_lining = {}
-- it is kept this far behind the outside where it is at rest, or as far as it is there. All sizes are in meters
local ROOM = 0.001
-- how far above and below the middle of the teeth it is looked at, to the side, and behind the front ones
local TALL, WIDE, DEEP = 0.034, 0.055, 0.05
-- what faces the middle of the mouth is lining, which is this far behind the front teeth
local MIDDLE, FACING = 0.03, 0.2
-- no skin is thicker than this
local MOST = 0.012
-- what is further to the side than this is not in front of it
local ASIDE = 0.002
-- it is moved in steps, as something else can be in front of it then, each together with what is this near
local STEPS, EVEN = 4, 0.003
-- where the lining is folded around the gums it can not be told which way is out, and nothing has to go further than this
local MOST_MOVE = 0.006
local max, min, sqrt, exp = math.max, math.min, math.sqrt, math.exp

-- the points of both sides
local function get_points(model)
	if model.mouth_sides then return model.mouth_sides end

	local mean, mouth = model.mean, model.mouth
	local front, low, high = -math.huge, math.huge, -math.huge

	for i = 0, mouth.count * 4 - 1 do
		if mouth.kinds[math.floor(i / 4)] == 0 then
			local o = mouth.quads[i] * 3
			front, low, high = max(front, mean[o + 2]), min(low, mean[o + 1]), max(high, mean[o + 1])
		end
	end

	local normals = model:GetNormals(mean, ffi.new("float[?]", model.point_count * 3))
	local middle, inner, outer = (low + high) / 2, {}, {}

	for p = 0, model.skin_count - 1 do
		local o = p * 3
		local x, y, z = mean[o], mean[o + 1] - middle, mean[o + 2]

		if math.abs(x) < WIDE and math.abs(y) < TALL and z > front - DEEP then
			local away = z - (front - MIDDLE)
			local faces = (normals[o] * x + normals[o + 2] * away) / max(sqrt(x * x + away * away), 1e-6)

			if faces < -FACING then
				inner[#inner + 1] = p
			elseif faces > FACING then
				outer[#outer + 1] = p
			end
		end
	end

	model.mouth_sides = {inner = inner, outer = outer}
	return model.mouth_sides
end

-- how far a place is behind the outside, and the normal there. nil if nothing is right in front of it or behind it
local function get_depth(points, normals, outer, x, y, z)
	local least, nearest = MOST * MOST, nil

	for i = 1, #outer do
		local o = outer[i] * 3
		local dx, dy, dz = points[o] - x, points[o + 1] - y, points[o + 2] - z
		local far = dx * dx + dy * dy + dz * dz

		if far < least then least, nearest = far, o end
	end

	if not nearest then return end

	local nx, ny, nz = normals[nearest], normals[nearest + 1], normals[nearest + 2]
	local depth = (
			points[nearest] - x
		) * nx + (
			points[nearest + 1] - y
		) * ny + (
			points[nearest + 2] - z
		) * nz

	if least - depth * depth < ASIDE * ASIDE then return depth, nx, ny, nz end
end

-- what an expression has to be for a face (face.lua) so that all of it leaves the lining where it belongs: ways and its moves, which are the same if it does.
-- state is a table that is kept for all expressions of a face
function mouth_lining.Keep(face, ways, state)
	local model = face.model
	local sides = get_points(model)

	if not state.rooms then
		state.rooms, state.is_side = {}, {}

		for i, p in ipairs(sides.inner) do
			local o = p * 3
			local depth = get_depth(
				face.points,
				face.normals,
				sides.outer,
				face.points[o],
				face.points[o + 1],
				face.points[o + 2]
			)
			state.rooms[i] = depth and min(depth, ROOM) or false
			state.is_side[p] = true
		end

		for _, p in ipairs(sides.outer) do
			state.is_side[p] = true
		end

		state.points = ffi.new("float[?]", model.point_count * 3)
		state.normals = ffi.new("float[?]", model.point_count * 3)
	end

	local is_near = false

	for i = 0, ways.count - 1 do
		if state.is_side[ways.points[i]] then
			is_near = true

			break
		end
	end

	if not is_near then return ways, ways.moves end

	local points = state.points
	ffi.copy(points, face.points, ffi.sizeof(points))

	for i = 0, ways.count - 1 do
		local p = ways.points[i] * 3

		for axis = 0, 2 do
			points[p + axis] = points[p + axis] + ways.moves[i * 3 + axis]
		end
	end

	local normals = model:GetNormals(points, state.normals)
	local moved, has_moved = {}, false

	for _ = 1, STEPS do
		local pushed = {}

		for i, p in ipairs(sides.inner) do
			local o, room = p * 3, state.rooms[i]

			if room then
				local x, y, z = points[o], points[o + 1], points[o + 2]
				local depth, nx, ny, nz = get_depth(points, normals, sides.outer, x, y, z)

				if depth and depth < room - 0.00005 then
					pushed[#pushed + 1] = {x, y, z, nx, ny, nz, room - depth}
				end
			end
		end

		if #pushed == 0 then break end

		has_moved = true

		-- what is around it goes along, less the further away it is
		for i, p in ipairs(sides.inner) do
			local o = p * 3
			local x, y, z, most, total = 0, 0, 0, 0, 0

			for _, push in ipairs(state.rooms[i] and pushed or {}) do
				local far = (
						points[o] - push[1]
					) ^ 2 + (
						points[o + 1] - push[2]
					) ^ 2 + (
						points[o + 2] - push[3]
					) ^ 2
				local weight = exp(-far / (EVEN * EVEN))
				x, y, z = x + push[4] * weight, y + push[5] * weight, z + push[6] * weight
				most, total = max(most, push[7] * weight), total + weight
			end

			if most > 0.00001 then
				local by = most / max(sqrt(x * x + y * y + z * z), 1e-9)
				local move = moved[p] or {0, 0, 0}
				moved[p] = move
				move[1], move[2], move[3] = move[1] - x * by, move[2] - y * by, move[3] - z * by
				local fits = min(MOST_MOVE / max(sqrt(move[1] ^ 2 + move[2] ^ 2 + move[3] ^ 2), 1e-9), 1)
				move[1], move[2], move[3] = move[1] * fits, move[2] * fits, move[3] * fits
			end
		end

		for p, move in pairs(moved) do
			for axis = 0, 2 do
				points[p * 3 + axis] = face.points[p * 3 + axis] + move[axis + 1]
			end
		end

		-- on top of what the expression does
		for i = 0, ways.count - 1 do
			local p = ways.points[i]

			if moved[p] then
				for axis = 0, 2 do
					points[p * 3 + axis] = points[p * 3 + axis] + ways.moves[i * 3 + axis]
				end
			end
		end
	end

	if not has_moved then return ways, ways.moves end

	local list, moves = {}, {}

	local function add(p, x, y, z)
		list[#list + 1] = p
		moves[#moves + 1], moves[#moves + 2], moves[#moves + 3] = x, y, z
	end

	for i = 0, ways.count - 1 do
		local p, move = ways.points[i], moved[ways.points[i]] or {0, 0, 0}
		add(
			p,
			ways.moves[i * 3] + move[1],
			ways.moves[i * 3 + 1] + move[2],
			ways.moves[i * 3 + 2] + move[3]
		)
		moved[p] = nil
	end

	for p, move in pairs(moved) do
		add(p, move[1], move[2], move[3])
	end

	local out = {
		count = #list,
		points = ffi.new("uint16_t[?]", #list, list),
		moves = ffi.new("float[?]", #moves, moves),
	}
	return out, out.moves
end

return mouth_lining
