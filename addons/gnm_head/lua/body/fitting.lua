local ffi = require("ffi")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local weld = import("lua/body/weld.lua")
local skin_kernel = import("lua/body/skin_kernel.lua")
local weight_slopes = import("goluwa/render3d/animation/weight_slopes.lua")
local max, min, sqrt, exp, floor, abs = math.max, math.min, math.sqrt, math.exp, math.floor, math.abs
-- moves clothes from the body that they were made on (bodies.lua) to any build of it. Cloth remembers the vertices of the
-- body near it, and goes where those go. All is in the meters of shape.lua
local fitting = {}
local atan2, TAU = math.atan2, math.pi * 2
-- of how many vertices of the body a place on the cloth knows
local NEAR = 16
-- how far around it those count at least, and how much further for each meter it is away from the skin
local REACH, LOOSE_REACH = 0.022, 1.2
-- the same for which bones it goes with. Close to the skin it has to bend just like it, or the skin comes through
local BEND_REACH, LOOSE_BEND_REACH = 0.009, 0.8
local BEND_ROUNDS = 6
-- and thick cloth, which is what spans hollows, or it crumples at the armpits
local THICK_BEND_ROUNDS = 40
-- over how much of the cloth the weights are evened out to see where it is pressed together
local SLOPE_REACH = 0.015
-- how close cloth may come to the skin where it was not closer already. Enough for a jacket not to sink into a sweater on a
-- build that is a lot larger than what they were made on
local GAP = 0.014
-- what lies along the skin gets this even if it was closer, or inside, as a tight sweater is and a collar
-- that the neck of the body it was made for is cut off under
local INSIDE, TIGHT_GAP = -0.04, 0.0015
local ALONG_FROM, ALONG_TO = 0.2, 0.7
-- cloth this far in that does not lie along the skin is the lid of a collar, which stays where it is
local LID = -0.001
-- how often the way the cloth moves is evened out over it, and how often it is pushed out of the skin, with a little of that
-- after each. Otherwise it crumples where the skin under it goes different ways, as below the jaw
local SHIFT_ROUNDS, PUSHES = 6, 4
-- on the other body it has more to go over, as a flat chest, and so it has where it hangs this far out, as over a belly
local FAR = 0.05
local PUSH_ROUNDS = 1
-- how often the way the cloth faces is evened out over it, to turn its normals by
local NORMAL_ROUNDS = 8
local OTHER_SHIFT_ROUNDS, OTHER_PUSHES, OTHER_PUSH_ROUNDS = 40, 8, 4
local CELL = 0.05
-- how many cells away it looks for the skin, and how many for what has none there, as the front of a wide jacket
local RINGS, MOST_RINGS = 3, 8
local HEAD = "Head1"
local BODY_BONES = body_skeleton.Count
-- cloth this far from the skin starts to and only follows the body evened out so often, so that it hangs over the hollows
local LOOSE_FROM, LOOSE_TO, LOOSE_ROUNDS = 0.003, 0.01, 12
-- what is pushed out hangs straight down from there and does not go back in under a belly: only so much for each meter further
-- down. That is for cloth this far from the skin, down to where the trunk ends, but for what has bones of its own to hang by
local HANG_SLOPE = 0.15
local HANG_FROM, HANG_TO = 0.0075, 0.0115
local HANG_BOTTOM, HANG_FULL = 0.8, 0.88
-- it is found on a grid around the trunk: from which height to which, how high a row is, how many columns there are around the
-- middle and how far a vertex reaches
local HANG_LOW, HANG_HIGH, HANG_ROW, HANG_COLUMNS = 0.7, 1.38, 0.02, 48
local HANG_MIDDLE, HANG_REACH = 0.02, 0.03
local neighbours_of = setmetatable({}, {__mode = "k"})

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

-- the vertices of the faces of the body, and the neighbours of each
local function get_neighbours(source)
	local known = neighbours_of[source]

	if known then return known[1], known[2] end

	local count = source.header.faces.body
	local sets, list = {}, {}

	local function connect(a, b)
		if not sets[a] then
			sets[a] = {}
			list[#list + 1] = a
		end

		sets[a][b] = true
	end

	for corner = 0, count * 4 - 1, 4 do
		for k = 0, 3 do
			local a, b = source.faces[corner + k], source.faces[corner + (k + 1) % 4]
			connect(a, b)
			connect(b, a)
		end
	end

	table.sort(list)
	local neighbours = {}

	for _, vertex in ipairs(list) do
		local own = {}

		for other in pairs(sets[vertex]) do
			own[#own + 1] = other
		end

		table.sort(own)
		neighbours[vertex] = own
	end

	neighbours_of[source] = {list, neighbours}
	return list, neighbours
end

-- values are three numbers for each vertex, each round mixes half of the neighbours into a vertex
local function even_out(values, count, list, neighbours, rounds)
	for _ = 1, rounds do
		local out = ffi.new("double[?]", count * 3)

		for _, i in ipairs(list) do
			local own = neighbours[i]

			for k = 0, 2 do
				local sum = 0

				for n = 1, #own do
					sum = sum + values[own[n] * 3 + k]
				end

				out[i * 3 + k] = values[i * 3 + k] * 0.5 + sum / #own * 0.5
			end
		end

		values = out
	end

	return values
end

local function to_array(points, count)
	local out = ffi.new("double[?]", count * 3)

	for i = 0, count - 1 do
		local p = points[i]
		out[i * 3], out[i * 3 + 1], out[i * 3 + 2] = p.x, p.y, p.z
	end

	return out
end

local function get_normals(source, positions, count)
	local normals = ffi.new("double[?]", count * 3)
	local faces = source.faces

	for corner = 0, source.header.faces.body * 4 - 1, 4 do
		local a, b, c, d = faces[corner] * 3, faces[corner + 1] * 3, faces[corner + 2] * 3, faces[corner + 3] * 3
		local ux, uy, uz = positions[c] - positions[a],
		positions[c + 1] - positions[a + 1],
		positions[c + 2] - positions[a + 2]
		local vx, vy, vz = positions[d] - positions[b],
		positions[d + 1] - positions[b + 1],
		positions[d + 2] - positions[b + 2]
		local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

		for k = 0, 3 do
			local o = faces[corner + k] * 3
			normals[o], normals[o + 1], normals[o + 2] = normals[o] + nx, normals[o + 1] + ny, normals[o + 2] + nz
		end
	end

	for i = 0, count - 1 do
		local o = i * 3
		local length = max(sqrt(normals[o] ^ 2 + normals[o + 1] ^ 2 + normals[o + 2] ^ 2), 1e-12)
		normals[o], normals[o + 1], normals[o + 2] = normals[o] / length, normals[o + 1] / length, normals[o + 2] / length
	end

	return normals
end

-- how far out of the skin there can be skin again
local CAVITY = 0.12

-- does a ray hit a triangle, by the first number of its corners
local function hits(p, a, b, c, x, y, z, dx, dy, dz)
	local ax, ay, az = p[b] - p[a], p[b + 1] - p[a + 1], p[b + 2] - p[a + 2]
	local bx, by, bz = p[c] - p[a], p[c + 1] - p[a + 1], p[c + 2] - p[a + 2]
	local px, py, pz = dy * bz - dz * by, dz * bx - dx * bz, dx * by - dy * bx
	local det = ax * px + ay * py + az * pz

	if abs(det) < 1e-14 then return false end

	local tx, ty, tz = x - p[a], y - p[a + 1], z - p[a + 2]
	local u = (tx * px + ty * py + tz * pz) / det

	if u < 0 or u > 1 then return false end

	local qx, qy, qz = ty * az - tz * ay, tz * ax - tx * az, tx * ay - ty * ax
	local v = (dx * qx + dy * qy + dz * qz) / det

	if v < 0 or u + v > 1 then return false end

	local distance = (bx * qx + by * qy + bz * qz) / det
	return distance > 1e-4 and distance < CAVITY
end

local inside_of = setmetatable({}, {__mode = "k"})

-- the vertices in the mouth, the throat and the nose, which cloth does not follow: straight out of them is skin again
local function find_inside(source, base, list, neighbours, p, count, names)
	if inside_of[source] then return inside_of[source] end

	local is_head, inside = {}, {}

	for _, i in ipairs(list) do
		for _, entry in ipairs(base.skins[i]) do
			if names[entry[1]] == HEAD then is_head[i] = entry[2] end
		end
	end

	-- the quads around it, with their middle and how far their corners are from it
	local faces, quads, spheres = source.faces, {}, {}

	for corner = 0, source.header.faces.body * 4 - 1, 4 do
		if is_head[faces[corner]] then
			local x, y, z, radius = 0, 0, 0, 0

			for k = 0, 3 do
				local o = faces[corner + k] * 3
				x, y, z = x + p[o] / 4, y + p[o + 1] / 4, z + p[o + 2] / 4
			end

			for k = 0, 3 do
				local o = faces[corner + k] * 3
				radius = max(radius, (p[o] - x) ^ 2 + (p[o + 1] - y) ^ 2 + (p[o + 2] - z) ^ 2)
			end

			quads[#quads + 1] = corner
			spheres[#spheres + 1] = {x, y, z, radius}
		end
	end

	local quad_count = #quads
	local s = ffi.new("double[?]", quad_count * 4)

	for i, sphere in ipairs(spheres) do
		for k = 1, 4 do
			s[(i - 1) * 4 + k - 1] = sphere[k]
		end
	end

	local normals = get_normals(source, p, count)

	for _, i in ipairs(list) do
		if (is_head[i] or 0) > 0.99 then
			local o = i * 3
			local x, y, z = p[o], p[o + 1], p[o + 2]
			local dx, dy, dz = normals[o], normals[o + 1], normals[o + 2]

			for n = 0, quad_count - 1 do
				local cx, cy, cz = s[n * 4] - x, s[n * 4 + 1] - y, s[n * 4 + 2] - z
				local along = cx * dx + cy * dy + cz * dz

				if
					cx * cx + cy * cy + cz * cz - along * along <= s[n * 4 + 3] and
					abs(along) < CAVITY * 2
				then
					local corner = quads[n + 1]
					local a, b, c, d = faces[corner], faces[corner + 1], faces[corner + 2], faces[corner + 3]

					if
						a ~= i and
						b ~= i and
						c ~= i and
						d ~= i and
						(
							hits(p, a * 3, b * 3, c * 3, x, y, z, dx, dy, dz) or
							hits(p, a * 3, c * 3, d * 3, x, y, z, dx, dy, dz)
						)
					then
						inside[i] = true

						break
					end
				end
			end
		end
	end

	-- and what is mostly surrounded by those, as the end of the throat
	for _ = 1, 6 do
		local more = {}

		for _, i in ipairs(list) do
			if not inside[i] and (is_head[i] or 0) > 0.99 then
				local around = 0

				for _, other in ipairs(neighbours[i]) do
					if inside[other] then around = around + 1 end
				end

				if around > #neighbours[i] / 2 then more[#more + 1] = i end
			end
		end

		for _, i in ipairs(more) do
			inside[i] = true
		end
	end

	inside_of[source] = inside
	return inside
end

-- the points of a body (figure.GetTypical) that clothes are made on, for what lies on it to know its place
function fitting.New(source, base)
	local names = {}

	for name, index in pairs(body_skeleton.GetIndices()) do
		names[index] = name
	end

	local count = source.header.vertices
	local arms, legs = ffi.new("double[?]", count), ffi.new("double[?]", count)
	local list, neighbours = get_neighbours(source)
	local places = to_array(base.positions, count)
	-- four bones for each vertex and how much it goes with them, which is 0 for those it does not have
	local bones, bone_shares = ffi.new("int32_t[?]", count * 4), ffi.new("double[?]", count * 4)

	-- how much of a vertex goes with an arm or a hand, and with a leg, less than 0 for the left one
	for _, i in ipairs(list) do
		assert(#base.skins[i] <= 4)

		for n, entry in ipairs(base.skins[i]) do
			bones[i * 4 + n - 1], bone_shares[i * 4 + n - 1] = entry[1], entry[2]
		end

		for _, entry in ipairs(base.skins[i]) do
			local name = names[entry[1]]

			if
				name:find("Arm", nil, true) or
				name:find("Forearm", nil, true) or
				name:find("Hand", nil, true) or
				name:find("Finger", nil, true)
			then
				arms[i] = arms[i] + entry[2]
			end

			if name == "R_Thigh" or name == "R_Calf" then
				legs[i] = legs[i] + entry[2]
			elseif name == "L_Thigh" or name == "L_Calf" then
				legs[i] = legs[i] - entry[2]
			end
		end
	end

	return {
		source = source,
		count = count,
		list = list,
		neighbours = neighbours,
		places = places,
		arms = arms,
		legs = legs,
		inside = find_inside(source, base, list, neighbours, places, count, names),
		normals = get_normals(source, places, count),
		bones = bones,
		bone_shares = bone_shares,
	}
end

-- the vertices that cloth can follow, sorted by which cell of a grid they are in: those of a cell are from starts[cell] up to
-- starts[cell + 1], and the cells of a column along z come after each other
local function get_grid(under)
	if under.grid then return under.grid end

	local places, inside = under.places, under.inside
	local list, cells = {}, {}
	local low, high = {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}

	for _, i in ipairs(under.list) do
		if not inside[i] then
			list[#list + 1] = i

			for k = 1, 3 do
				local cell = floor(places[i * 3 + k - 1] / CELL)
				low[k], high[k] = min(low[k], cell), max(high[k], cell)
			end
		end
	end

	local nx, ny, nz = high[1] - low[1] + 1, high[2] - low[2] + 1, high[3] - low[3] + 1
	local starts = ffi.new("int32_t[?]", nx * ny * nz + 1)

	for n, i in ipairs(list) do
		local x, y, z = places[i * 3], places[i * 3 + 1], places[i * 3 + 2]
		cells[n] = (
				(
					floor(x / CELL) - low[1]
				) * ny + floor(y / CELL) - low[2]
			) * nz + floor(z / CELL) - low[3]
		starts[cells[n] + 1] = starts[cells[n] + 1] + 1
	end

	for cell = 1, nx * ny * nz do
		starts[cell] = starts[cell] + starts[cell - 1]
	end

	local vertices, ends = ffi.new("int32_t[?]", #list), ffi.new("int32_t[?]", nx * ny * nz + 1)
	ffi.copy(ends, starts, (nx * ny * nz + 1) * 4)

	for n, i in ipairs(list) do
		vertices[ends[cells[n]]] = i
		ends[cells[n]] = ends[cells[n]] + 1
	end

	under.grid = {
		vertices = vertices,
		starts = starts,
		x = low[1],
		y = low[2],
		z = low[3],
		nx = nx,
		ny = ny,
		nz = nz,
		-- room for as many of them as there are, for who looks for some
		found = ffi.new("int32_t[?]", #list),
		squares = ffi.new("double[?]", #list),
	}
	return under.grid
end

-- the cells up to so many away from a place: from which to which along x and y, and along z from which up to how many
local function get_range(grid, rings, x, y, z)
	local cx, cy, cz = floor(x / CELL) - grid.x, floor(y / CELL) - grid.y, floor(z / CELL) - grid.z
	local from_z = min(max(cz - rings, 0), grid.nz)
	return max(cx - rings, 0),
	min(cx + rings, grid.nx - 1),
	max(cy - rings, 0),
	min(cy + rings, grid.ny - 1),
	from_z,
	max(min(cz + rings + 1, grid.nz) - from_z, 0)
end

-- what is this far away counts as much as what is of the other part of the body, or of the other side
local APART = 0.06

-- how much further away, squared, a vertex counts as that is of the other side. The legs touch, and reach over the middle a bit
-- where they do, so below the crotch, which goes from 0 to 1, it matters which leg it is of
local function get_other_side(places, legs, vertex, below, z)
	local pz = places[vertex * 3 + 2]
	local apart = z * pz < 0 and min(abs(z), abs(pz), APART) * (1 - below) or 0

	if below > 0 then
		local leg = legs[vertex]

		if leg * z < 0 then apart = max(apart, APART * below * abs(leg)) end
	end

	return apart * apart * 9
end

local bone_sums = ffi.new("double[?]", BODY_BONES)

-- calls add(name of a bone, how much) for what the skin near a place goes with. arm is how much of that is the arm and not the trunk or a leg
function fitting.AddWeights(under, names, arm, add, x, y, z)
	local grid, places, arms, legs = get_grid(under), under.places, under.arms, under.legs
	local starts, vertices, ny, nz = grid.starts, grid.vertices, grid.ny, grid.nz
	local found, squares = grid.found, grid.squares
	local below = smoothstep(0, 0.03, under.crotch - y)
	local count, closest = 0, math.huge

	for rings = 1, 3 do
		local from_x, to_x, from_y, to_y, from_z, depth = get_range(grid, rings, x, y, z)
		count, closest = 0, math.huge

		for cx = from_x, to_x do
			for cy = from_y, to_y do
				local cell = (cx * ny + cy) * nz + from_z

				for n = starts[cell], starts[cell + depth] - 1 do
					local i = vertices[n]
					local px, py, pz = places[i * 3], places[i * 3 + 1], places[i * 3 + 2]
					local other = abs(arm - arms[i]) * APART
					local squared = (x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2 + other * other
					squared = squared + get_other_side(places, legs, i, below, z)
					closest = min(closest, squared)
					found[count], squares[count] = i, squared
					count = count + 1
				end
			end
		end

		if closest < (rings * CELL) ^ 2 then break end
	end

	local reach = BEND_REACH + sqrt(closest) * LOOSE_BEND_REACH
	local total, sums = 0, bone_sums
	local bones, bone_shares = under.bones, under.bone_shares
	ffi.fill(sums, BODY_BONES * 8)

	for n = 0, count - 1 do
		local share = exp((closest - squares[n]) / (reach * reach))

		if share > 0.01 then
			total = total + share
			local i = found[n]
			local k = i * 4
			local a, b, c, d = bones[k], bones[k + 1], bones[k + 2], bones[k + 3]
			sums[a] = sums[a] + bone_shares[k] * share
			sums[b] = sums[b] + bone_shares[k + 1] * share
			sums[c] = sums[c] + bone_shares[k + 2] * share
			sums[d] = sums[d] + bone_shares[k + 3] * share
		end
	end

	for bone = 0, BODY_BONES - 1 do
		if sums[bone] > 0 then add(names[bone], sums[bone] / total) end
	end
end

-- the same for many places at once, or nil where that is not quicker. places is {x, y, z, arm, ...} as floats. Returns add_weights(add, i) for one
-- of them
function fitting.GetWeights(under, names, places, count)
	if count == 0 or not skin_kernel.IsAvailable() then return end

	local sums = skin_kernel.GetWeights(
		under,
		get_grid(under),
		places,
		count,
		{
			near = NEAR,
			bones = BODY_BONES,
			rings = 3,
			cell = CELL,
			crotch = under.crotch,
			apart = APART,
			bend_reach = BEND_REACH,
			loose_bend_reach = LOOSE_BEND_REACH,
		}
	)
	return function(add, i)
		for bone = 0, BODY_BONES - 1 do
			local share = sums[i * BODY_BONES + bone]

			if share > 0 then add(names[bone], share) end
		end
	end
end

-- how far a place is out of the skin around it: near are its vertices, reach how far they count
local function get_distance(positions, normals, near, from, x, y, z, reach)
	local sum, total, nx, ny, nz = 0, 1e-30, 0, 0, 0
	local closest = math.huge

	for k = from, from + NEAR - 1 do
		local o = near[k] * 3

		if o >= 0 then
			closest = min(
				closest,
				(x - positions[o]) ^ 2 + (y - positions[o + 1]) ^ 2 + (z - positions[o + 2]) ^ 2
			)
		end
	end

	for k = from, from + NEAR - 1 do
		local o = near[k] * 3

		if o >= 0 then
			local dx, dy, dz = x - positions[o], y - positions[o + 1], z - positions[o + 2]
			local weight = exp((closest - dx * dx - dy * dy - dz * dz) / (reach * reach))
			local ax, ay, az = normals[o], normals[o + 1], normals[o + 2]
			sum = sum + (dx * ax + dy * ay + dz * az) * weight
			total = total + weight
			nx, ny, nz = nx + ax * weight, ny + ay * weight, nz + az * weight
		end
	end

	local length = max(sqrt(nx * nx + ny * ny + nz * nz), 1e-9)
	return sum / total, nx / length, ny / length, nz / length
end

-- the edges between the places of a mesh, once for each triangle, with how long they are on average
local function get_edges(indices, index_count, same, count, positions)
	local from, to, totals = ffi.new("int32_t[?]", index_count),
	ffi.new("int32_t[?]", index_count),
	ffi.new("double[?]", count)
	local squares = 0

	for corner = 0, index_count - 1, 3 do
		for k = 0, 2 do
			local a, b = same[indices[corner + k]], same[indices[corner + (k + 1) % 3]]
			from[corner + k], to[corner + k] = a, b
			totals[a], totals[b] = totals[a] + 1, totals[b] + 1
			a, b = a * 3, b * 3
			local x, y, z = positions[a] - positions[b],
			positions[a + 1] - positions[b + 1],
			positions[a + 2] - positions[b + 2]
			squares = squares + x * x + y * y + z * z
		end
	end

	return {
		from = from,
		to = to,
		totals = totals,
		count = index_count,
		length = sqrt(squares / max(index_count, 1)),
	}
end

local function add_neighbours(sums, values, edges)
	local from, to = edges.from, edges.to

	for edge = 0, edges.count - 1 do
		local a, b = from[edge], to[edge]
		sums[a], sums[b] = sums[a] + values[b], sums[b] + values[a]
	end
end

local function mix(values, sums, totals, count)
	for i = 0, count - 1 do
		values[i] = values[i] * 0.5 + sums[i] / max(totals[i], 1) * 0.5
	end
end

-- a part of a mesh with at most so many vertices is a thread, which keeps its shape
local SMALL_PART = 32

-- which vertices hang together: the first one of the part that each is of, and how many it has
local function get_parts(packed, same)
	local count, indices = packed.vertex_count, packed.indices
	local roots, sizes = ffi.new("int32_t[?]", count), ffi.new("int32_t[?]", count)

	for i = 0, count - 1 do
		roots[i] = i
	end

	local function find(i)
		while roots[i] ~= i do
			roots[i] = roots[roots[i]]
			i = roots[i]
		end

		return i
	end

	for t = 0, packed.index_count - 1, 3 do
		local a = find(same[indices[t]])

		for k = 1, 2 do
			local b = find(same[indices[t + k]])
			roots[max(a, b)] = min(a, b)
			a = min(a, b)
		end
	end

	for i = 0, count - 1 do
		if same[i] == i then
			roots[i] = find(i)
			sizes[roots[i]] = sizes[roots[i]] + 1
		end
	end

	return {roots = roots, sizes = sizes}
end

-- after that many rounds a small part is the same all over: what counts there is how many edges each vertex has. Does that, and returns the
-- edges of the rest
local function level_small_parts(rows, width, count, edges, parts, same)
	local roots, sizes, totals = parts.roots, parts.sizes, edges.totals
	local sums, all = ffi.new("double[?]", count), ffi.new("double[?]", count)

	for i = 0, count - 1 do
		if same[i] == i then all[roots[i]] = all[roots[i]] + totals[i] end
	end

	for column = 0, width - 1 do
		ffi.fill(sums, count * 8)

		for i = 0, count - 1 do
			if same[i] == i then
				sums[roots[i]] = sums[roots[i]] + rows[i * width + column] * totals[i]
			end
		end

		for i = 0, count - 1 do
			if same[i] == i and sizes[roots[i]] <= SMALL_PART and all[roots[i]] > 0 then
				rows[i * width + column] = sums[roots[i]] / all[roots[i]]
			end
		end
	end

	local from, to, left = ffi.new("int32_t[?]", edges.count), ffi.new("int32_t[?]", edges.count), 0

	for edge = 0, edges.count - 1 do
		if sizes[roots[edges.from[edge]]] > SMALL_PART then
			from[left], to[left] = edges.from[edge], edges.to[edge]
			left = left + 1
		end
	end

	return {from = from, to = to, totals = totals, count = left}
end

-- a row of numbers for each vertex, each round mixes half of the neighbours into it. One column after the other, as luajit
-- does not always compile a short loop over the columns within a long one, and then this takes four times as long
local function even_out_rows(rows, width, count, edges, rounds)
	if edges.count == 0 then return end

	local values, sums = ffi.new("double[?]", count), ffi.new("double[?]", count)

	for column = 0, width - 1 do
		for i = 0, count - 1 do
			values[i] = rows[i * width + column]
		end

		for _ = 1, rounds do
			ffi.fill(sums, count * 8)
			add_neighbours(sums, values, edges)
			mix(values, sums, edges.totals, count)
		end

		for i = 0, count - 1 do
			rows[i * width + column] = values[i]
		end
	end
end

-- the bones of the upper arms, and that of the chest for what goes with nothing else
local LEFT_ARM, RIGHT_ARM = body_skeleton.GetIndices().L_UpperArm, body_skeleton.GetIndices().R_UpperArm
local UPPER_ARMS = {[LEFT_ARM] = true, [RIGHT_ARM] = true}
local CHEST = body_skeleton.GetIndices().Spine4
local NECK, HEAD = body_skeleton.GetIndices().Neck1, body_skeleton.GetIndices().Head1
local THIGHS = {body_skeleton.GetIndices().L_Thigh, body_skeleton.GetIndices().R_Thigh}
-- from the middle of the body to the side
local MIDDLE_FROM, MIDDLE_TO = 0.02, 0.12

-- weights is the row of a vertex: a share of what goes with an upper arm goes with the other bones there instead
local function hold_still(weights, bones, width, chest, share)
	local taken, rest = 0, 0

	for column = 0, width - 1 do
		local weight = weights[column]

		if UPPER_ARMS[bones[column]] then
			taken = taken + weight * share
			weights[column] = weight * (1 - share)
		else
			rest = rest + weight
		end
	end

	if taken == 0 then return end

	if rest < 0.02 then
		weights[chest] = weights[chest] + taken
		return
	end

	for column = 0, width - 1 do
		if not UPPER_ARMS[bones[column]] then
			weights[column] = weights[column] * (1 + taken / rest)
		end
	end
end

-- the same for a collar: this share of it goes with the neck, whatever the skin there does. What went with the neck and the head
-- goes with the chest otherwise
local function hold_neck(weights, columns, width, share)
	local neck, head, chest = columns[NECK], columns[HEAD], columns[CHEST]
	weights[chest] = weights[chest] + weights[neck] + weights[head]
	weights[neck], weights[head] = 0, 0

	for column = 0, width - 1 do
		weights[column] = weights[column] * (1 - share)
	end

	weights[neck] = share
end

-- how the mesh bends: like the skin under it, but for bones that the skin does not have, as those of a skirt. That is
-- evened out over the cloth, or it tears where the skin goes from one bone to another
local function get_skin(under, polygon, near, bends, same, positions, parts)
	local packed, skin = polygon.packed, polygon.Skin
	local count, indices = packed.vertex_count, packed.indices
	local body_bones, bone_shares = under.bones, under.bone_shares
	local is_used, leg_bones = ffi.new("bool[256]"), body_skeleton.GetIndices()
	is_used[CHEST], is_used[LEFT_ARM], is_used[RIGHT_ARM] = true, true, true
	is_used[NECK], is_used[HEAD], is_used[leg_bones.Pelvis] = true, true, true

	for slot = 0, count * 4 - 1 do
		if skin.BoneWeights[slot] > 0 and skin.BoneIndices[slot] >= BODY_BONES then
			is_used[skin.BoneIndices[slot]], is_used[leg_bones.Pelvis] = true, true
		end
	end

	for k = 0, count * NEAR - 1 do
		if near[k] >= 0 then
			for n = near[k] * 4, near[k] * 4 + 3 do
				if bone_shares[n] > 0 then is_used[body_bones[n]] = true end
			end
		end
	end

	-- a row for each vertex with a column for each bone that is used
	local columns, bones, width = ffi.new("int32_t[256]"), ffi.new("int32_t[256]"), 0

	for bone = 0, 255 do
		if is_used[bone] then
			columns[bone], bones[width] = width, bone
			width = width + 1
		end
	end

	-- what hangs does that by bones of its own, and the rest of it stays with the hips instead of the legs
	local hanging = ffi.new("int32_t[256]", columns)

	for _, name in ipairs{"L_Thigh", "R_Thigh", "L_Calf", "R_Calf"} do
		hanging[leg_bones[name]] = columns[leg_bones.Pelvis]
	end

	local weights, is_thick = ffi.new("double[?]", count * width), false

	for i = 0, count - 1 do
		if same[i] == i then
			local skin_share, row = 1, i * width

			for slot = i * 4, i * 4 + 3 do
				local bone, weight = skin.BoneIndices[slot], skin.BoneWeights[slot]

				if weight > 0 and bone >= BODY_BONES then
					weights[row + columns[bone]] = weight
					skin_share = skin_share - weight
				end
			end

			local from = skin_share < 1 and hanging or columns

			for k = i * NEAR, i * NEAR + NEAR - 1 do
				if near[k] >= 0 then
					for n = near[k] * 4, near[k] * 4 + 3 do
						local o = row + from[body_bones[n]]
						weights[o] = weights[o] + bone_shares[n] * bends[k] * skin_share
					end
				end
			end

			local still, tuck, neck = skin.Hold[i * 4], skin.Hold[i * 4 + 1], skin.Hold[i * 4 + 2]

			if still > 0 then
				hold_still(weights + row, bones, width, columns[CHEST], still)
			end

			if tuck > 0 then
				for column = row, row + width - 1 do
					weights[column] = weights[column] * (1 - tuck)
				end

				local arm = row + columns[positions[i * 3 + 2] > 0 and RIGHT_ARM or LEFT_ARM]
				weights[arm] = weights[arm] + tuck
			end

			if neck >= 0 then hold_neck(weights + row, columns, width, neck) end

			-- what spans both legs goes with the hips in the middle, or one half of it is higher than the other when the
			-- hips are not level
			local span = skin.Hold[i * 4 + 3] * (
					1 - smoothstep(MIDDLE_FROM, MIDDLE_TO, abs(positions[i * 3 + 2]))
				)
			is_thick = is_thick or skin.Hold[i * 4 + 3] > 0.5

			if span > 0 then
				for _, thigh in ipairs(THIGHS) do
					if is_used[thigh] then
						local from, to = row + columns[thigh], row + columns[leg_bones.Pelvis]
						weights[to] = weights[to] + weights[from] * span
						weights[from] = weights[from] * (1 - span)
					end
				end
			end
		end
	end

	local edges = get_edges(indices, packed.index_count, same, count, positions)
	even_out_rows(weights, width, count, edges, is_thick and THICK_BEND_ROUNDS or BEND_ROUNDS)
	local bone_indices, bone_weights = ffi.new("uint8_t[?]", count * 4), ffi.new("float[?]", count * 4)
	local most, most_bones = ffi.new("double[5]"), ffi.new("int32_t[5]")

	for i = 0, count - 1 do
		if same[i] == i then
			-- the five that count the most, the largest first
			ffi.fill(most, 5 * 8)

			for column = 0, width - 1 do
				local weight, bone = weights[i * width + column], bones[column]

				if weight > most[4] then
					local slot = 4

					while slot > 0 and weight > most[slot - 1] do
						most[slot], most_bones[slot] = most[slot - 1], most_bones[slot - 1]
						slot = slot - 1
					end

					most[slot], most_bones[slot] = weight, bone
				end
			end

			-- without a jump where two of them change places
			local rest, total = most[4], 0

			for slot = 0, 3 do
				if most[slot] > 0 then total = total + most[slot] - rest end
			end

			for slot = 0, 3 do
				if most[slot] > 0 then
					bone_indices[i * 4 + slot] = most_bones[slot]
					bone_weights[i * 4 + slot] = (most[slot] - rest) / total
				end
			end
		else
			for slot = 0, 3 do
				bone_indices[i * 4 + slot] = bone_indices[same[i] * 4 + slot]
				bone_weights[i * 4 + slot] = bone_weights[same[i] * 4 + slot]
			end
		end
	end

	-- where the skin has them from one of its vertices to the next is too uneven to see how they change
	local rounds = floor((SLOPE_REACH / (0.5 * edges.length)) ^ 2 + 0.5)

	if rounds > SMALL_PART then
		edges = level_small_parts(weights, width, count, edges, parts, same)
	end

	even_out_rows(weights, width, count, edges, rounds)
	local scaled = ffi.new("double[?]", count * 3)

	for i = 0, count * 3 - 1 do
		scaled[i] = positions[i] * shape.Scale
	end

	return {
		BoneIndices = bone_indices,
		BoneWeights = bone_weights,
		Flexes = skin.Flexes,
		-- cloth folds where it is pressed together
		WeightSlopes = weight_slopes.Get(
			weights,
			width,
			bones,
			scaled,
			count,
			indices,
			packed.index_count,
			same,
			skin.Give
		),
		Sheet = skin.Sheet,
	}
end

-- what is pushed out of the skin is so by which way it faces, which would tear a thread apart. All of it goes as far as any of it does
local function lift_small_parts(parts, same, count, gaps, wanted)
	local pushes = {}

	for i = 0, count - 1 do
		if same[i] == i and parts.sizes[parts.roots[i]] <= SMALL_PART then
			local root = parts.roots[i]
			pushes[root] = max(pushes[root] or 0, wanted[i] - gaps[i])
		end
	end

	for i = 0, count - 1 do
		if same[i] == i then
			local push = pushes[parts.roots[i]]

			if push and push > 0 then wanted[i] = gaps[i] + push end
		end
	end
end

-- which vertices of the skin are the nearest to each place, the closest first and -1 after the last, and how far away they are, squared
local function find_near(under, positions, same, skin, count)
	local grid, places, legs = get_grid(under), under.places, under.legs

	if skin_kernel.IsAvailable() then
		return skin_kernel.FindNear(
			under,
			grid,
			positions,
			same,
			skin.BoneIndices,
			skin.BoneWeights,
			count,
			{
				near = NEAR,
				bones = BODY_BONES,
				rings = RINGS,
				most_rings = MOST_RINGS,
				cell = CELL,
				crotch = under.crotch,
				apart = APART,
				bend_reach = BEND_REACH,
				loose_bend_reach = LOOSE_BEND_REACH,
			}
		)
	end

	local starts, grid_vertices, ny, nz = grid.starts, grid.vertices, grid.ny, grid.nz
	local bones, bone_shares = under.bones, under.bone_shares
	local near, all_squares = ffi.new("int32_t[?]", count * NEAR, -1), ffi.new("double[?]", count * NEAR)
	-- how much it goes with each bone
	local own = ffi.new("double[256]")

	for i = 0, count - 1 do
		if same[i] == i then
			local x, y, z = positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]
			local found, squares = near + i * NEAR, all_squares + i * NEAR

			for slot = i * 4, i * 4 + 3 do
				if skin.BoneWeights[slot] > 0 then
					own[skin.BoneIndices[slot]] = skin.BoneWeights[slot]
				end
			end

			local below = smoothstep(0, 0.03, under.crotch - y)
			local kept = 0

			for rings = 1, MOST_RINGS do
				local from_x, to_x, from_y, to_y, from_z, depth = get_range(grid, rings, x, y, z)
				kept = 0

				for cx = from_x, to_x do
					for cy = from_y, to_y do
						local cell = (cx * ny + cy) * nz + from_z

						for n = starts[cell], starts[cell + depth] - 1 do
							local vertex = grid_vertices[n]
							local o = vertex * 3
							local squared = (x - places[o]) ^ 2 + (y - places[o + 1]) ^ 2 + (z - places[o + 2]) ^ 2

							-- it only counts as further away from here on
							if kept < NEAR or squared <= squares[NEAR - 1] then
								-- what does not bend with it is another part of the body that happens to be near
								local k = vertex * 4
								local alike = min(bone_shares[k], own[bones[k]]) + min(bone_shares[k + 1], own[bones[k + 1]]) + min(bone_shares[k + 2], own[bones[k + 2]]) + min(bone_shares[k + 3], own[bones[k + 3]])
								squared = squared * (1 + 8 * (1 - alike) ^ 2)

								if below > 0 then
									squared = squared + get_other_side(places, legs, vertex, below, z)
								end

								local at = kept

								while
									at > 0 and
									(
										squares[at - 1] > squared or
										squares[at - 1] == squared and
										found[at - 1] > vertex
									)
								do
									at = at - 1
								end

								if at < NEAR then
									kept = min(kept + 1, NEAR)

									for k = kept - 1, at + 1, -1 do
										found[k], squares[k] = found[k - 1], squares[k - 1]
									end

									found[at], squares[at] = vertex, squared
								end
							end
						end
					end
				end

				if kept == NEAR or kept > 0 and rings >= RINGS then break end
			end

			for slot = i * 4, i * 4 + 3 do
				own[skin.BoneIndices[slot]] = 0
			end
		end
	end

	return near, all_squares
end

-- remembers for a mesh with a Skin that lies on a body (fitting.New) which vertices of it are near each of its own
function fitting.Attach(under, polygon)
	local places = under.places
	local vertices, count = polygon.packed.vertices, polygon.packed.vertex_count
	local skin = polygon.Skin
	local near, shares = ffi.new("int32_t[?]", count * NEAR, -1), ffi.new("double[?]", count * NEAR)
	local bends = ffi.new("double[?]", count * NEAR)
	-- how far it is from the skin, and how far it has to stay at least
	local wanted = ffi.new("double[?]", count)
	local gaps = ffi.new("double[?]", count)
	-- how much it hangs, see get_hang
	local hangs = ffi.new("double[?]", count)
	-- how much it spans the hollows, see get_span
	local spans = skin.Hold and ffi.new("double[?]", count) or nil
	local positions = ffi.new("double[?]", count * 3)

	for i = 0, count - 1 do
		local p = vertices[i].position
		positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2] = p[0] / shape.Scale, p[1] / shape.Scale, p[2] / shape.Scale
	end

	-- vertices at one place are one, whatever their uv
	local same = weld(positions, count, 1e-5)
	local nearest, all_squares = find_near(under, positions, same, skin, count)

	for i = 0, count - 1 do
		if same[i] == i then
			local x, y, z = positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]
			local own_bones, arm = 0, 0

			for slot = i * 4, i * 4 + 3 do
				local weight, bone = skin.BoneWeights[slot], skin.BoneIndices[slot]

				if weight > 0 and bone >= BODY_BONES then own_bones = own_bones + weight end
			end

			local found, squares, kept = nearest + i * NEAR, all_squares + i * NEAR, 0

			while kept < NEAR and found[kept] >= 0 do
				kept = kept + 1
			end

			assert(kept > 0, "too far away from the body")
			local closest = sqrt(squares[0])
			local reach, total = REACH + closest * LOOSE_REACH, 0
			local bend_reach, bend_total = BEND_REACH + closest * LOOSE_BEND_REACH, 0

			for k = 0, kept - 1 do
				local share = exp((squares[0] - squares[k]) / (reach * reach))
				near[i * NEAR + k], shares[i * NEAR + k] = found[k], share
				total = total + share
				local bend = exp((squares[0] - squares[k]) / (bend_reach * bend_reach))
				bends[i * NEAR + k] = bend
				bend_total = bend_total + bend
			end

			for k = 0, NEAR - 1 do
				shares[i * NEAR + k] = shares[i * NEAR + k] / total
				bends[i * NEAR + k] = bends[i * NEAR + k] / bend_total
			end

			local gap, nx, ny, nz = get_distance(places, under.normals, near, i * NEAR, x, y, z, 0.012)
			local normal = vertices[i].normal
			local along = nx * normal[0] + ny * normal[1] + nz * normal[2]
			gaps[i], wanted[i] = gap, min(gap, GAP)

			for k = 0, NEAR - 1 do
				if near[i * NEAR + k] >= 0 then
					arm = arm + under.arms[near[i * NEAR + k]] * shares[i * NEAR + k]
				end
			end

			hangs[i] = smoothstep(HANG_FROM, HANG_TO, gap) * max(own_bones, smoothstep(HANG_BOTTOM, HANG_FULL, y)) * (
					1 - arm
				)

			if spans then spans[i] = skin.Hold[i * 4 + 3] * max(1 - arm * 2, 0) end

			if along < ALONG_FROM then
				if gap < LID then wanted[i] = -math.huge end
			elseif gap > INSIDE and gap < TIGHT_GAP then
				-- by how much it lies along the skin, as neighbours have to go about as far
				wanted[i] = gap + (TIGHT_GAP - gap) * min((along - ALONG_FROM) / (ALONG_TO - ALONG_FROM), 1)
			end
		end
	end

	local parts = get_parts(polygon.packed, same)
	lift_small_parts(parts, same, count, gaps, wanted)
	return {
		under = under,
		polygon = polygon,
		near = near,
		shares = shares,
		gaps = gaps,
		wanted = wanted,
		hangs = hangs,
		spans = spans,
		skin = get_skin(under, polygon, near, bends, same, positions, parts),
		same = same,
	}
end

-- what turns a into b, applied to v: all are unit vectors
local function turn(ax, ay, az, bx, by, bz, x, y, z)
	local cx, cy, cz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
	local dot = ax * bx + ay * by + az * bz

	if dot < -0.99 then return x, y, z end

	local along = (cx * x + cy * y + cz * z) / (1 + dot)
	return x * dot + cy * z - cz * y + cx * along,
	y * dot + cz * x - cx * z + cy * along,
	z * dot + cx * y - cy * x + cz * along
end

-- three numbers for each vertex of the cloth, each round mixes half of the neighbours into a vertex
local function even_out_cloth(values, attached, rounds)
	local packed, same = attached.polygon.packed, attached.same
	local count, indices, index_count = packed.vertex_count, packed.indices, packed.index_count

	if rounds < 1 then return end

	local sums, totals = ffi.new("double[?]", count * 3), ffi.new("double[?]", count)

	for corner = 0, index_count - 1, 3 do
		local a, b, c = same[indices[corner]], same[indices[corner + 1]], same[indices[corner + 2]]
		-- one at a time, as two of them can be the same
		totals[a] = totals[a] + 2
		totals[b] = totals[b] + 2
		totals[c] = totals[c] + 2
	end

	for round = 1, rounds do
		if round > 1 then ffi.fill(sums, count * 24) end

		for corner = 0, index_count - 1, 3 do
			local a, b, c = same[indices[corner]] * 3,
			same[indices[corner + 1]] * 3,
			same[indices[corner + 2]] * 3

			for k = 0, 2 do
				local x, y, z = values[a + k], values[b + k], values[c + k]
				sums[a + k] = sums[a + k] + y + z
				sums[b + k] = sums[b + k] + x + z
				sums[c + k] = sums[c + k] + x + y
			end
		end

		for i = 0, count - 1 do
			if totals[i] > 0 then
				for o = i * 3, i * 3 + 2 do
					values[o] = values[o] * 0.5 + sums[o] / totals[i] * 0.5
				end
			end
		end
	end
end

-- the normals of the triangles around each place, evened out, as some are too thin to have a good one
local function get_cloth_normals(positions, attached)
	local packed, same = attached.polygon.packed, attached.same
	local count, indices, index_count = packed.vertex_count, packed.indices, packed.index_count
	local normals = ffi.new("double[?]", count * 3)

	for i = 0, index_count - 1, 3 do
		local a, b, c = same[indices[i]] * 3, same[indices[i + 1]] * 3, same[indices[i + 2]] * 3
		local ux, uy, uz = positions[b] - positions[a],
		positions[b + 1] - positions[a + 1],
		positions[b + 2] - positions[a + 2]
		local vx, vy, vz = positions[c] - positions[a],
		positions[c + 1] - positions[a + 1],
		positions[c + 2] - positions[a + 2]
		local nx, ny, nz = uz * vy - uy * vz, ux * vz - uz * vx, uy * vx - ux * vy
		-- one after the other, as two of them can be the same
		normals[a], normals[a + 1], normals[a + 2] = normals[a] + nx, normals[a + 1] + ny, normals[a + 2] + nz
		normals[b], normals[b + 1], normals[b + 2] = normals[b] + nx, normals[b + 1] + ny, normals[b + 2] + nz
		normals[c], normals[c + 1], normals[c + 2] = normals[c] + nx, normals[c + 1] + ny, normals[c + 2] + nz
	end

	even_out_cloth(normals, attached, NORMAL_ROUNDS)

	for o = 0, count * 3 - 1, 3 do
		local length = max(sqrt(normals[o] ^ 2 + normals[o + 1] ^ 2 + normals[o + 2] ^ 2), 1e-12)
		normals[o], normals[o + 1], normals[o + 2] = normals[o] / length, normals[o + 1] / length, normals[o + 2] / length
	end

	return normals
end

local HANG_ROWS = floor((HANG_HIGH - HANG_LOW) / HANG_ROW) + 1

-- how much further out than the skin under it cloth is that hangs, by its place on the body: shifts is how far each vertex
-- of that has moved. Returns nil if nothing hangs, and the most of it
local function get_hang(under, shifts)
	local places, arms = under.places, under.arms
	local cells = HANG_ROWS * HANG_COLUMNS
	local sums, totals = ffi.new("double[?]", cells), ffi.new("double[?]", cells)

	for _, i in ipairs(under.list) do
		local o = i * 3
		local x, y, z = places[o] - HANG_MIDDLE, places[o + 1], places[o + 2]

		if arms[i] < 0.5 and y > HANG_LOW - HANG_REACH and y < HANG_HIGH + HANG_REACH then
			local distance = max(sqrt(x * x + z * z), 0.03)
			local out = (shifts[o] * x + shifts[o + 2] * z) / distance
			local column = atan2(z, x) / TAU * HANG_COLUMNS
			local width = TAU / HANG_COLUMNS * distance
			local reach = floor(HANG_REACH * 2 / width) + 1

			for row = max(floor((y - HANG_REACH * 2 - HANG_LOW) / HANG_ROW), 0), min(floor((y + HANG_REACH * 2 - HANG_LOW) / HANG_ROW) + 1, HANG_ROWS - 1) do
				local dy = HANG_LOW + row * HANG_ROW - y

				for c = floor(column) - reach, floor(column) + 1 + reach do
					local along = (c - column) * width
					local weight = exp(-(dy * dy + along * along) / (HANG_REACH * HANG_REACH)) * (1 - arms[i])
					local cell = row * HANG_COLUMNS + c % HANG_COLUMNS
					sums[cell], totals[cell] = sums[cell] + out * weight, totals[cell] + weight
				end
			end
		end
	end

	local more, most = ffi.new("double[?]", cells), 0

	for column = 0, HANG_COLUMNS - 1 do
		local hang = -math.huge

		for row = HANG_ROWS - 1, 0, -1 do
			local cell = row * HANG_COLUMNS + column
			hang = hang - HANG_SLOPE * HANG_ROW

			if totals[cell] > 1e-6 then
				local out = sums[cell] / totals[cell]
				hang = max(hang, out)
				more[cell] = hang - out
			elseif row < HANG_ROWS - 1 then
				-- between the legs
				more[cell] = more[cell + HANG_COLUMNS]
			end

			most = max(most, more[cell])
		end
	end

	if most < 0.001 then return nil, 0 end

	-- evened out around the trunk
	for _ = 1, 3 do
		local out = ffi.new("double[?]", cells)

		for row = 0, HANG_ROWS - 1 do
			for column = 0, HANG_COLUMNS - 1 do
				local o = row * HANG_COLUMNS
				out[o + column] = more[o + column] * 0.5 + (
						more[o + (
							column + 1
						) % HANG_COLUMNS] + more[o + (
							column - 1
						) % HANG_COLUMNS]
					) * 0.25
			end
		end

		more = out
	end

	-- how far out a place goes, and which way that is
	return function(x, y, z)
		x = x - HANG_MIDDLE
		local row = max(min((y - HANG_LOW) / HANG_ROW, HANG_ROWS - 1.001), 0)
		local column = atan2(z, x) / TAU * HANG_COLUMNS % HANG_COLUMNS
		local r, c = floor(row), floor(column)
		local tr, tc = row - r, column - c
		local o, next = r * HANG_COLUMNS, (c + 1) % HANG_COLUMNS
		c = c % HANG_COLUMNS
		local low = more[o + c] + (more[o + next] - more[o + c]) * tc
		o = o + HANG_COLUMNS
		local high = more[o + c] + (more[o + next] - more[o + c]) * tc
		local distance = max(sqrt(x * x + z * z), 1e-6)
		return low + (high - low) * tr, x / distance, z / distance
	end,
	most
end

-- the outline of the trunk as if something was stretched around it, by height and angle: rows from SPAN_LOW up. Around it
-- that is a convex hull. In front it also goes straight over what is lower than SPAN_FRONT from top to bottom, as under
-- the breasts and at the navel
local SPAN_LOW, SPAN_ROW, SPAN_ROWS, SPAN_COLUMNS = 0.8, 0.01, 66, 96
local SPAN_FRONT = 14
-- cloth keeps its distance to that outline up to this, and goes over to it this softly, and over so many rounds
local SPAN_GAP, SPAN_BLEND, SPAN_ROUNDS = 0.012, 0.006, 10
local SPAN_FADE, SPAN_TOP = 1.36, 1.44

-- the corners of the convex hull of {x, z}, around it
local function get_hull(points)
	table.sort(points, function(a, b)
		if a[1] ~= b[1] then return a[1] < b[1] end

		return a[2] < b[2]
	end)

	local out = {}

	local function add(from, to, step)
		local start = #out

		for i = from, to, step do
			local p = points[i]

			while #out > start + 1 do
				local a, b = out[#out - 1], out[#out]

				if (b[1] - a[1]) * (p[2] - a[2]) - (b[2] - a[2]) * (p[1] - a[1]) > 0 then
					break
				end

				out[#out] = nil
			end

			out[#out + 1] = p
		end

		out[#out] = nil
	end

	add(1, #points, 1)
	add(#points, 1, -1)
	return out
end

-- returns how far out it is from the middle at a place, and the way there
local function get_span(under, body)
	local arms, faces = under.arms, under.source.faces
	local rows = {}

	for row = 0, SPAN_ROWS - 1 do
		rows[row] = {}
	end

	for corner = 0, under.source.header.faces.body * 4 - 1 do
		local a = faces[corner]
		local b = faces[corner % 4 == 3 and corner - 3 or corner + 1]

		if arms[a] < 0.5 and arms[b] < 0.5 then
			local ay, by = body[a * 3 + 1], body[b * 3 + 1]

			-- each edge is there twice, once from each side
			if ay < by then
				local from = max(math.ceil((ay - SPAN_LOW) / SPAN_ROW), 0)

				for row = from, min(floor((by - SPAN_LOW) / SPAN_ROW), SPAN_ROWS - 1) do
					local t = (SPAN_LOW + row * SPAN_ROW - ay) / (by - ay)
					local ax, az = body[a * 3], body[a * 3 + 2]
					table.insert(
						rows[row],
						{
							ax + (
								body[b * 3] - ax
							) * t - HANG_MIDDLE,
							az + (
								body[b * 3 + 2] - az
							) * t,
						}
					)
				end
			end
		end
	end

	local around = ffi.new("double[?]", SPAN_ROWS * SPAN_COLUMNS)

	for row = 0, SPAN_ROWS - 1 do
		local hull = #rows[row] > 2 and get_hull(rows[row]) or {}

		for column = 0, SPAN_COLUMNS - 1 do
			local angle = column / SPAN_COLUMNS * TAU
			local dx, dz = math.cos(angle), math.sin(angle)
			local out = math.huge

			-- the first of its sides on the way out
			for i, a in ipairs(hull) do
				local b = hull[i % #hull + 1]
				local nx, nz = b[2] - a[2], a[1] - b[1]
				local facing = nx * dx + nz * dz

				if facing > 1e-9 then out = min(out, (nx * a[1] + nz * a[2]) / facing) end
			end

			around[row * SPAN_COLUMNS + column] = out == math.huge and 0 or max(out, 0)
		end
	end

	local spanned = ffi.new("double[?]", SPAN_ROWS * SPAN_COLUMNS)

	for column = 0, SPAN_COLUMNS - 1 do
		local front = smoothstep(0.2, 0.8, math.cos(column / SPAN_COLUMNS * TAU))

		for row = 0, SPAN_ROWS - 1 do
			local own = around[row * SPAN_COLUMNS + column]
			local most = own

			if front > 0 then
				for low = max(row - SPAN_FRONT + 1, 0), row - 1 do
					local from = around[low * SPAN_COLUMNS + column]

					for high = row + 1, min(low + SPAN_FRONT, SPAN_ROWS - 1) do
						local to = around[high * SPAN_COLUMNS + column]
						most = max(most, from + (to - from) * (row - low) / (high - low))
					end
				end
			end

			spanned[row * SPAN_COLUMNS + column] = own + (most - own) * front
		end
	end

	return function(x, y, z)
		x = x - HANG_MIDDLE
		local row = max(min((y - SPAN_LOW) / SPAN_ROW, SPAN_ROWS - 1.001), 0)
		local column = atan2(z, x) / TAU * SPAN_COLUMNS % SPAN_COLUMNS
		local r, c = floor(row), floor(column)
		local tr, tc = row - r, column - c
		local o, next = r * SPAN_COLUMNS, (c + 1) % SPAN_COLUMNS
		c = c % SPAN_COLUMNS
		local low = spanned[o + c] + (spanned[o + next] - spanned[o + c]) * tc
		o = o + SPAN_COLUMNS
		local high = spanned[o + c] + (spanned[o + next] - spanned[o + c]) * tc
		local distance = max(sqrt(x * x + z * z), 1e-6)
		return low + (high - low) * tr, distance, x / distance, z / distance
	end
end

local moves = setmetatable({}, {__mode = "k"})

-- the skin of a build and how far it is from that of the body the clothes were made on, once for all that is worn
local function get_move(under, build)
	local known = moves[build]

	if known and known.under == under and known.version == build.version then
		return known
	end

	local body = to_array(build.positions, under.count)
	local moved = ffi.new("double[?]", under.count * 3)

	for o = 0, under.count * 3 - 1 do
		moved[o] = body[o] - under.places[o]
	end

	local evened = even_out(moved, under.count, under.list, under.neighbours, LOOSE_ROUNDS)
	local hang, most = get_hang(under, evened)
	moves[build] = {
		under = under,
		version = build.version,
		body = body,
		normals = get_normals(under.source, body, under.count),
		moved = moved,
		evened = evened,
		hang = hang,
		far = min(most / FAR, 1),
	}
	return moves[build]
end

-- the same triangles with other vertices
local function copy_mesh(polygon, vertices, skin)
	local packed = polygon.packed
	local size = ffi.sizeof(packed.indices) / packed.index_count
	local indices = ffi.new(size == 2 and "uint16_t[?]" or "uint32_t[?]", packed.index_count)
	ffi.copy(indices, packed.indices, size * packed.index_count)
	local out = Polygon3D.New()
	out:UploadVertexArray(vertices, packed.vertex_count, indices, packed.index_count, true)
	out:SetName(polygon:GetName())
	out:SetLODLevel(polygon:GetLODLevel())
	out:SetLODDistance(polygon:GetLODDistance())
	out:SetLODKeep(polygon:GetLODKeep())
	out.Skin = skin
	return out
end

-- the normals of what Attach returned as it was made, which are the same for every build
local first_normals = setmetatable({}, {__mode = "k"})

-- the mesh as it is on somebody (figure.New), is_other for one of the other body
function fitting.Move(attached, build, is_other)
	local under, polygon = attached.under, attached.polygon
	local packed = polygon.packed
	local count, near, shares, same = packed.vertex_count, attached.near, attached.shares, attached.same
	local move = get_move(under, build)
	local body, body_normals, moved, evened, hang = move.body, move.normals, move.moved, move.evened, move.hang
	local hangs = attached.hangs
	local positions, old = ffi.new("double[?]", count * 3), ffi.new("double[?]", count * 3)
	local shifts = ffi.new("double[?]", count * 3)

	for i = 0, count - 1 do
		if same[i] == i then
			local p, to = packed.vertices[i].position, i * 3
			old[to], old[to + 1], old[to + 2] = p[0] / shape.Scale, p[1] / shape.Scale, p[2] / shape.Scale
			local loose = max(min((attached.gaps[i] - LOOSE_FROM) / (LOOSE_TO - LOOSE_FROM), 1), 0)

			for k = i * NEAR, i * NEAR + NEAR - 1 do
				local o = near[k] * 3

				if o >= 0 then
					local tight, even = shares[k] * (1 - loose), shares[k] * loose

					for c = 0, 2 do
						shifts[to + c] = shifts[to + c] + moved[o + c] * tight + evened[o + c] * even
					end
				end
			end

			if hang and hangs[i] > 0 then
				local more, dx, dz = hang(old[to], old[to + 1], old[to + 2])
				shifts[to] = shifts[to] + dx * more * hangs[i]
				shifts[to + 2] = shifts[to + 2] + dz * more * hangs[i]
			end
		end
	end

	local far = is_other and 1 or move.far

	local function get_rounds(near, other)
		return floor(near + (other - near) * far + 0.5)
	end

	even_out_cloth(shifts, attached, get_rounds(SHIFT_ROUNDS, OTHER_SHIFT_ROUNDS))
	local push_rounds = get_rounds(PUSH_ROUNDS, OTHER_PUSH_ROUNDS)

	for _ = 1, get_rounds(PUSHES, OTHER_PUSHES) do
		for i = 0, count - 1 do
			if same[i] == i then
				local o = i * 3
				local x, y, z = old[o] + shifts[o], old[o + 1] + shifts[o + 1], old[o + 2] + shifts[o + 2]
				local d, nx, ny, nz = get_distance(body, body_normals, near, i * NEAR, x, y, z, 0.012)
				local push = attached.wanted[i] - d

				if push > 0 then
					shifts[o] = shifts[o] + nx * push
					shifts[o + 1] = shifts[o + 1] + ny * push
					shifts[o + 2] = shifts[o + 2] + nz * push
				end
			end
		end

		even_out_cloth(shifts, attached, push_rounds)
	end

	if attached.spans then
		local pushed, is_pushed = ffi.new("double[?]", count * 3), false

		for i = 0, count - 1 do
			local share = attached.spans[i]

			if same[i] == i and share > 0 then
				move.span = move.span or get_span(under, body)
				local o = i * 3
				local x, y, z = old[o] + shifts[o], old[o + 1] + shifts[o + 1], old[o + 2] + shifts[o + 2]
				local out, distance, dx, dz = move.span(x, y, z)
				local d = out + min(attached.gaps[i], SPAN_GAP) - distance
				d = (
						d + sqrt(d * d + SPAN_BLEND * SPAN_BLEND)
					) / 2 * share * (
						1 - smoothstep(SPAN_FADE, SPAN_TOP, y)
					)
				pushed[o], pushed[o + 2], is_pushed = dx * d, dz * d, true
			end
		end

		if is_pushed then
			-- so that ribs and hems stay as they are
			even_out_cloth(pushed, attached, SPAN_ROUNDS)

			for o = 0, count * 3 - 1 do
				shifts[o] = shifts[o] + pushed[o]
			end
		end
	end

	for o = 0, count * 3 - 1 do
		positions[o] = old[o] + shifts[o]
	end

	local before = first_normals[attached] or get_cloth_normals(old, attached)
	first_normals[attached] = before
	local after = get_cloth_normals(positions, attached)
	local vertices = vertex_layout.ArrayType(count)
	ffi.copy(vertices, packed.vertices, count * vertex_layout.Stride)

	for i = 0, count - 1 do
		local vertex, o = vertices[i], same[i] * 3
		vertex.position[0] = positions[o] * shape.Scale
		vertex.position[1] = positions[o + 1] * shape.Scale
		vertex.position[2] = positions[o + 2] * shape.Scale

		for _, name in ipairs{"normal", "tangent"} do
			local v = vertex[name]
			v[0], v[1], v[2] = turn(
				before[o],
				before[o + 1],
				before[o + 2],
				after[o],
				after[o + 1],
				after[o + 2],
				v[0],
				v[1],
				v[2]
			)
		end
	end

	return copy_mesh(polygon, vertices, attached.skin)
end

-- where the skin of a build is, for Follow
function fitting.GetPlaces(under, build)
	return to_array(build.positions, under.count)
end

-- returns a function that moves a mesh of Move by as much as the skin below each of its vertices has moved since then, which is a lot quicker. Its
-- normals stay, and it is not pushed out of the skin. from is what GetPlaces returned for the build that it was made for, and it is called with that for another
function fitting.Follow(attached, polygon, from)
	local vertices, count = polygon.packed.vertices, polygon.packed.vertex_count
	local near, shares, same = attached.near, attached.shares, attached.same
	local start = ffi.new("float[?]", count * 3)

	for i = 0, count - 1 do
		local p = vertices[i].position
		start[i * 3], start[i * 3 + 1], start[i * 3 + 2] = p[0], p[1], p[2]
	end

	return function(to)
		for i = 0, count - 1 do
			local first, x, y, z = same[i] * NEAR, 0, 0, 0

			for k = first, first + NEAR - 1 do
				if near[k] >= 0 then
					local o, share = near[k] * 3, shares[k]
					x = x + (to[o] - from[o]) * share
					y = y + (to[o + 1] - from[o + 1]) * share
					z = z + (to[o + 2] - from[o + 2]) * share
				end
			end

			local p, o = vertices[i].position, i * 3
			p[0], p[1], p[2] = start[o] + x * shape.Scale,
			start[o + 1] + y * shape.Scale,
			start[o + 2] + z * shape.Scale
		end
	end
end

-- how far a place on the body has moved on a build
function fitting.GetShift(under, build, x, y, z)
	local grid, places = get_grid(under), under.places
	local from_x, to_x, from_y, to_y, from_z, depth = get_range(grid, 2, x, y, z)
	local dx, dy, dz, total = 0, 0, 0, 1e-12

	for cx = from_x, to_x do
		for cy = from_y, to_y do
			local cell = (cx * grid.ny + cy) * grid.nz + from_z

			for n = grid.starts[cell], grid.starts[cell + depth] - 1 do
				local i = grid.vertices[n]
				local px, py, pz = places[i * 3], places[i * 3 + 1], places[i * 3 + 2]
				local squared = (x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2
				local weight = 1 / (squared + 1e-4) ^ 2
				local to = build.positions[i]
				dx = dx + (to.x - px) * weight
				dy = dy + (to.y - py) * weight
				dz = dz + (to.z - pz) * weight
				total = total + weight
			end
		end
	end

	return dx / total, dy / total, dz / total
end

-- how many vertices of a mesh one that is sewn to it goes with
local SEWN_TO = 3

-- remembers what the upper rows of something that hangs (skirt.lua, tie.lua) are sewn to: which vertices of a mesh with a Skin are near
-- each of them, as {vertex of the cloth, {vertex, share}, ...}
function fitting.Sew(polygon, cloth, on)
	local places, vertices, count = polygon.packed.vertices, on.packed.vertices, on.packed.vertex_count
	local out = {}

	for _, sheet in ipairs(cloth) do
		for i = sheet.first, sheet.first + (sheet.columns or 0) * (sheet.pinned or 0) - 1 do
			local p = places[i].position
			local x, y, z = p[0], p[1], p[2]
			local found = {}

			for v = 0, count - 1 do
				local q = vertices[v].position
				local squared = (q[0] - x) ^ 2 + (q[1] - y) ^ 2 + (q[2] - z) ^ 2
				local last = found[SEWN_TO]

				if not last or squared < last[2] then
					local at = min(#found + 1, SEWN_TO)

					while at > 1 and found[at - 1][2] > squared do
						found[at] = found[at - 1]
						at = at - 1
					end

					found[at] = {v, squared}
				end
			end

			local total = 0

			for _, near in ipairs(found) do
				near[2] = 1 / (near[2] + 1e-8)
				total = total + near[2]
			end

			for _, near in ipairs(found) do
				near[2] = near[2] / total
			end

			out[i] = found
		end
	end

	return out
end

-- where one of those is: how far what it is sewn to has moved, and its bones
local function get_sewn(near, before, after, names)
	local dx, dy, dz, sums, bones = 0, 0, 0, {}, {}
	local skin = after.Skin

	for _, entry in ipairs(near) do
		local v, share = entry[1], entry[2]
		local a, b = before.packed.vertices[v].position, after.packed.vertices[v].position
		dx, dy, dz = dx + (b[0] - a[0]) * share,
		dy + (b[1] - a[1]) * share,
		dz + (b[2] - a[2]) * share

		for slot = v * 4, v * 4 + 3 do
			local weight = skin.BoneWeights[slot]

			if weight > 0 then
				local name = names[skin.BoneIndices[slot] + 1]
				sums[name] = (sums[name] or 0) + weight * share
			end
		end
	end

	for name, weight in pairs(sums) do
		bones[#bones + 1] = {name, weight}
	end

	table.sort(bones, function(a, b)
		return a[1] < b[1]
	end)

	return dx, dy, dz, bones
end

-- how much of the way a row that is held goes there in a 60th of a second, the first one
local HELD = 0.5

-- what hangs goes along with the place it hangs from. cloth is what the piece has: for each sheet its first vertex and count, and
-- either root, pins and bones (scarf.lua), or how many columns it has, of which the upper pinned rows are sewn to another
-- mesh, and the held rows after those are pulled to where they would be if they were too, less and less, or it would bend as
-- on a hinge there. on is that: near (Sew), before and after (as it was made and as it is on the build), and names of the bones.
-- Without it they go along with the body where they are sewn on, and there are no pins of them.
-- Returns the mesh and the pins where they are then, in the size of the model
function fitting.MoveCloth(under, build, polygon, cloth, on)
	local packed = polygon.packed
	local vertices = vertex_layout.ArrayType(packed.vertex_count)
	ffi.copy(vertices, packed.vertices, packed.vertex_count * vertex_layout.Stride)
	local pins = {}

	local function move(i, dx, dy, dz)
		local p = vertices[i].position
		p[0], p[1], p[2] = p[0] + dx, p[1] + dy, p[2] + dz
		return p
	end

	for _, tail in ipairs(cloth) do
		if tail.columns then
			for column = 0, tail.columns - 1 do
				local dx, dy, dz, bones
				local held = tail.held or 0

				for i = tail.first + column, tail.first + tail.count - 1, tail.columns do
					local row = (i - tail.first - column) / tail.columns

					if not on then
						if row == 0 then
							local p = vertices[i].position
							dx, dy, dz = fitting.GetShift(under, build, p[0] / shape.Scale, p[1] / shape.Scale, p[2] / shape.Scale)
							dx, dy, dz = dx * shape.Scale, dy * shape.Scale, dz * shape.Scale
						end

						move(i, dx, dy, dz)
					elseif row < tail.pinned then
						dx, dy, dz, bones = get_sewn(on.near[i], on.before, on.after, on.names)
						local p = move(i, dx, dy, dz)
						pins[#pins + 1] = {p[0], p[1], p[2], bones = bones}
					else
						local p = move(i, dx, dy, dz)
						local free = (row - tail.pinned + 1) / (held + 1)

						if free < 1 then
							pins[#pins + 1] = {p[0], p[1], p[2], bones = bones, pull = HELD * (1 - free) ^ 2}
						end
					end
				end
			end

			goto continue
		end

		local dx, dy, dz = fitting.GetShift(under, build, unpack(tail.root))

		for i = tail.first, tail.first + tail.count - 1 do
			move(i, dx * shape.Scale, dy * shape.Scale, dz * shape.Scale)
		end

		for _, i in ipairs(tail.pins) do
			local p = vertices[i].position
			pins[#pins + 1] = {p[0], p[1], p[2], bones = tail.bones}
		end

		::continue::
	end

	return copy_mesh(polygon, vertices), pins
end

return fitting
