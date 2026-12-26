local ffi = require("ffi")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local max, min, sqrt, exp, floor, abs = math.max, math.min, math.sqrt, math.exp, math.floor, math.abs
-- moves clothes that were made for one of our bodies (bodies.lua) along with the body of makehuman. Its mesh is pressed
-- onto the body they were made for once, so that each of its vertices has a place there. Cloth remembers the vertices
-- near it, and goes where those go. All is in the meters of shape.lua
local fitting = {}
-- how often the mesh is pressed on and evened out, and how much of the evening out is left at the end
local PRESSES = 20
-- the same when it starts from how it lay on a body that was a little different
local QUICK_PRESSES = 4
-- of how many vertices of the body a place on the cloth knows
local NEAR = 16
-- how far around it those count at least, and how much further for each meter it is away from the skin
local REACH, LOOSE_REACH = 0.022, 1.2
-- the same for which bones it goes with. Close to the skin it has to bend just like it, or the skin comes through
local BEND_REACH, LOOSE_BEND_REACH = 0.009, 0.8
local BEND_ROUNDS = 6
-- how close cloth may come to the skin where it was not closer already
local GAP = 0.004
-- what lies along the skin gets this even if it was closer, or inside, as a tight sweater is and a collar
-- that the neck of the body it was made for is cut off under
local INSIDE, TIGHT_GAP = -0.04, 0.003
local ALONG_FROM, ALONG_TO = 0.2, 0.7
-- cloth this far in that does not lie along the skin is the lid of a collar, which stays where it is
local LID = -0.001
-- how often the way the cloth moves is evened out over it, and how often it is pushed out of the skin, with a little of that
-- after each. Otherwise it crumples where the skin under it goes different ways, as below the jaw
local SHIFT_ROUNDS, PUSHES = 6, 4
local CELL = 0.05
local HEAD = "Head1"
local BODY_BONES = #body_skeleton.Bones
-- cloth this far from the skin starts to and only follows the body evened out so often, so that it hangs over the hollows
local LOOSE_FROM, LOOSE_TO, LOOSE_ROUNDS = 0.003, 0.01, 12
local neighbours_of = setmetatable({}, {__mode = "k"})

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

-- which part of our bodies most of the weight of a vertex is on, so that an arm is pressed onto the arm even where it is
-- next to the chest
local function get_part(skin, names)
	local arm, leg = 0, 0

	for _, entry in ipairs(skin) do
		local name = names[entry[1]]

		if name:find("UpperArm", nil, true) or name:find("Forearm", nil, true) then
			arm = arm + entry[2]
		elseif name:find("Thigh", nil, true) or name:find("Calf", nil, true) then
			leg = leg + entry[2]
		end
	end

	return arm > 0.95 and "Arm" or leg > 0.95 and "Leg" or "Distance"
end

-- presses a build of makehuman (makehuman.GetShape) that is about as big onto the body shape_of (bodies.Compile). last is
-- what this returned for a body that was a little different, which gives a rougher one in less time
function fitting.Press(source, base, shape_of, last)
	local names = {}

	for name, index in pairs(body_skeleton.GetIndices()) do
		names[index] = name
	end

	local count = source.header.vertices
	local list, neighbours = get_neighbours(source)
	local start = to_array(base.positions, count)
	local moved = ffi.new("double[?]", count * 3)
	local parts = {}
	local presses = last and QUICK_PRESSES or PRESSES

	if last then
		for o = 0, count * 3 - 1 do
			moved[o] = last.places[o] - start[o]
		end
	end

	for _, i in ipairs(list) do
		parts[i] = shape_of[get_part(base.skins[i], names)]
	end

	local e = 1e-3

	local function press(i, field)
		local o = i * 3
		local x, y, z = start[o] + moved[o], start[o + 1] + moved[o + 1], start[o + 2] + moved[o + 2]
		local side = z < 0 and -1 or 1
		z = z * side
		local d = field(x, y, z)
		local gx = (field(x + e, y, z) - d) / e
		local gy = (field(x, y + e, z) - d) / e
		local gz = (field(x, y, z + e) - d) / e
		local step = max(min(d / max(gx * gx + gy * gy + gz * gz, 0.3), 0.02), -0.02)
		moved[o] = moved[o] - gx * step
		moved[o + 1] = moved[o + 1] - gy * step
		moved[o + 2] = moved[o + 2] - gz * step * side
	end

	local inside = find_inside(source, base, list, neighbours, start, count, names)

	for round = 1, presses do
		for _, i in ipairs(list) do
			press(i, parts[i])
		end

		-- the shifts are evened out so that the vertices stay in order, less and less
		moved = even_out(moved, count, list, neighbours, presses - round)
	end

	local places = ffi.new("double[?]", count * 3)

	for o = 0, count * 3 - 1 do
		places[o] = start[o] + moved[o]
	end

	return {
		source = source,
		count = count,
		list = list,
		neighbours = neighbours,
		places = places,
		inside = inside,
		normals = get_normals(source, places, count),
		skins = base.skins,
	}
end

local function get_key(x, y, z)
	return (
			floor(x / CELL) + 64
		) * 65536 + (
			floor(y / CELL) + 64
		) * 256 + floor(z / CELL) + 64
end

local function get_grid(pressed)
	if pressed.grid then return pressed.grid end

	local grid = {}

	for _, i in ipairs(pressed.list) do
		if not pressed.inside[i] then
			local key = get_key(pressed.places[i * 3], pressed.places[i * 3 + 1], pressed.places[i * 3 + 2])
			grid[key] = grid[key] or {}
			table.insert(grid[key], i)
		end
	end

	pressed.grid = grid
	return grid
end

local function by_distance(a, b)
	if a[2] == b[2] then return a[1] < b[1] end

	return a[2] < b[2]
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

-- how the mesh bends: like the skin under it, but for bones that the skin does not have, as those of a skirt. That is
-- evened out over the cloth, or it tears where the skin goes from one bone to another
local function get_skin(pressed, polygon, near, bends, same)
	local packed, skin = polygon.packed, polygon.Skin
	local count, indices = packed.vertex_count, packed.indices
	local columns, bones = {}, {}

	local function get_column(bone)
		if not columns[bone] then
			bones[#bones + 1] = bone
			columns[bone] = #bones - 1
		end

		return columns[bone]
	end

	for slot = 0, count * 4 - 1 do
		if skin.BoneWeights[slot] > 0 and skin.BoneIndices[slot] >= BODY_BONES then
			get_column(skin.BoneIndices[slot])
		end
	end

	for k = 0, count * NEAR - 1 do
		if near[k] >= 0 then
			for _, entry in ipairs(pressed.skins[near[k]]) do
				get_column(entry[1])
			end
		end
	end

	local width = #bones
	local weights = ffi.new("double[?]", count * width)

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

			for k = i * NEAR, i * NEAR + NEAR - 1 do
				if near[k] >= 0 then
					for _, entry in ipairs(pressed.skins[near[k]]) do
						local o = row + columns[entry[1]]
						weights[o] = weights[o] + entry[2] * bends[k] * skin_share
					end
				end
			end
		end
	end

	for _ = 1, BEND_ROUNDS do
		local sums, totals = ffi.new("double[?]", count * width), ffi.new("double[?]", count)

		for corner = 0, packed.index_count - 1, 3 do
			for k = 0, 2 do
				local to, from = same[indices[corner + k]], same[indices[corner + (k + 1) % 3]]
				totals[to], totals[from] = totals[to] + 1, totals[from] + 1

				for column = 0, width - 1 do
					local a, b = to * width + column, from * width + column
					sums[a], sums[b] = sums[a] + weights[b], sums[b] + weights[a]
				end
			end
		end

		for i = 0, count - 1 do
			if totals[i] > 0 then
				for o = i * width, i * width + width - 1 do
					weights[o] = weights[o] * 0.5 + sums[o] / totals[i] * 0.5
				end
			end
		end
	end

	local bone_indices, bone_weights = ffi.new("uint8_t[?]", count * 4), ffi.new("float[?]", count * 4)

	for i = 0, count - 1 do
		local list, total = {}, 0

		for column = 0, width - 1 do
			local weight = weights[same[i] * width + column]

			if weight > 0 then list[#list + 1] = {bones[column + 1], -weight} end
		end

		table.sort(list, by_distance)
		-- without a jump where two of them change places
		local rest = list[5] and -list[5][2] or 0

		for slot = 1, min(4, #list) do
			total = total - list[slot][2] - rest
		end

		for slot = 1, min(4, #list) do
			bone_indices[i * 4 + slot - 1] = list[slot][1]
			bone_weights[i * 4 + slot - 1] = (-list[slot][2] - rest) / total
		end
	end

	return {BoneIndices = bone_indices, BoneWeights = bone_weights, Flexes = skin.Flexes}
end

-- remembers for a mesh with a Skin that lies on the body it was pressed onto which vertices of it are near each of its own
function fitting.Attach(pressed, polygon)
	local grid, places = get_grid(pressed), pressed.places
	local vertices, count = polygon.packed.vertices, polygon.packed.vertex_count
	local skin = polygon.Skin
	local near, shares = ffi.new("int32_t[?]", count * NEAR, -1), ffi.new("double[?]", count * NEAR)
	local bends = ffi.new("double[?]", count * NEAR)
	-- how far it is from the skin, and how far it has to stay at least
	local wanted = ffi.new("double[?]", count)
	local gaps, first_at = ffi.new("double[?]", count), {}
	local same = ffi.new("int32_t[?]", count)

	for i = 0, count - 1 do
		local p = vertices[i].position
		local x, y, z = p[0] / shape.Scale, p[1] / shape.Scale, p[2] / shape.Scale
		-- vertices at one place are one, whatever their uv
		local id = ("%.5f %.5f %.5f"):format(x, y, z)
		local first = first_at[id]
		same[i] = first or i

		if not first then
			first_at[id] = i
			local own = {}

			for slot = 0, 3 do
				local weight = skin.BoneWeights[i * 4 + slot]

				if weight > 0 then own[skin.BoneIndices[i * 4 + slot]] = weight end
			end

			local found = {}

			for rings = 1, 3 do
				found = {}

				for dx = -rings, rings do
					for dy = -rings, rings do
						for dz = -rings, rings do
							local cell = grid[get_key(x + dx * CELL, y + dy * CELL, z + dz * CELL)]

							for _, vertex in ipairs(cell or {}) do
								-- what does not bend with it is another part of the body that happens to be near
								local alike = 0

								for _, entry in ipairs(pressed.skins[vertex]) do
									alike = alike + min(entry[2], own[entry[1]] or 0)
								end

								local o = vertex * 3
								local squared = (x - places[o]) ^ 2 + (y - places[o + 1]) ^ 2 + (z - places[o + 2]) ^ 2
								found[#found + 1] = {vertex, squared * (1 + 8 * (1 - alike) ^ 2), alike}
							end
						end
					end
				end

				if #found >= NEAR then break end
			end

			table.sort(found, by_distance)
			local closest = sqrt(found[1][2])
			local reach, total = REACH + closest * LOOSE_REACH, 0
			local bend_reach, bend_total = BEND_REACH + closest * LOOSE_BEND_REACH, 0

			for k = 1, min(NEAR, #found) do
				local share = exp((found[1][2] - found[k][2]) / (reach * reach))
				near[i * NEAR + k - 1], shares[i * NEAR + k - 1] = found[k][1], share
				total = total + share
				local bend = exp((found[1][2] - found[k][2]) / (bend_reach * bend_reach))
				bends[i * NEAR + k - 1] = bend
				bend_total = bend_total + bend
			end

			for k = 0, NEAR - 1 do
				shares[i * NEAR + k] = shares[i * NEAR + k] / total
				bends[i * NEAR + k] = bends[i * NEAR + k] / bend_total
			end

			local gap, nx, ny, nz = get_distance(places, pressed.normals, near, i * NEAR, x, y, z, 0.012)
			local normal = vertices[i].normal
			local along = nx * normal[0] + ny * normal[1] + nz * normal[2]
			gaps[i], wanted[i] = gap, min(gap, GAP)

			if along < ALONG_FROM then
				if gap < LID then wanted[i] = -math.huge end
			elseif gap > INSIDE and gap < TIGHT_GAP then
				-- by how much it lies along the skin, as neighbours have to go about as far
				wanted[i] = gap + (TIGHT_GAP - gap) * min((along - ALONG_FROM) / (ALONG_TO - ALONG_FROM), 1)
			end
		end
	end

	return {
		pressed = pressed,
		polygon = polygon,
		near = near,
		shares = shares,
		gaps = gaps,
		wanted = wanted,
		skin = get_skin(pressed, polygon, near, bends, same),
		same = same,
	}
end

-- the normals of the triangles around each place
local function get_cloth_normals(positions, indices, index_count, same, count)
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

		for _, o in ipairs{a, b, c} do
			normals[o], normals[o + 1], normals[o + 2] = normals[o] + nx, normals[o + 1] + ny, normals[o + 2] + nz
		end
	end

	for o = 0, count * 3 - 1, 3 do
		local length = max(sqrt(normals[o] ^ 2 + normals[o + 1] ^ 2 + normals[o + 2] ^ 2), 1e-12)
		normals[o], normals[o + 1], normals[o + 2] = normals[o] / length, normals[o + 1] / length, normals[o + 2] / length
	end

	return normals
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
	local count, indices = packed.vertex_count, packed.indices

	for _ = 1, rounds do
		local sums, totals = ffi.new("double[?]", count * 3), ffi.new("double[?]", count)

		for corner = 0, packed.index_count - 1, 3 do
			local a, b, c = same[indices[corner]], same[indices[corner + 1]], same[indices[corner + 2]]
			-- one at a time, as two of them can be the same
			totals[a] = totals[a] + 2
			totals[b] = totals[b] + 2
			totals[c] = totals[c] + 2
			a, b, c = a * 3, b * 3, c * 3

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

-- the mesh as it is on a build of makehuman (makehuman.GetShape)
function fitting.Move(attached, build)
	local pressed, polygon = attached.pressed, attached.polygon
	local packed, places = polygon.packed, pressed.places
	local count, near, shares, same = packed.vertex_count, attached.near, attached.shares, attached.same
	local body = to_array(build.positions, pressed.count)
	local body_normals = get_normals(pressed.source, body, pressed.count)
	local moved = ffi.new("double[?]", pressed.count * 3)

	for o = 0, pressed.count * 3 - 1 do
		moved[o] = body[o] - places[o]
	end

	local evened = even_out(moved, pressed.count, pressed.list, pressed.neighbours, LOOSE_ROUNDS)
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
		end
	end

	even_out_cloth(shifts, attached, SHIFT_ROUNDS)

	for round = 1, PUSHES do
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

		even_out_cloth(shifts, attached, 1)
	end

	for o = 0, count * 3 - 1 do
		positions[o] = old[o] + shifts[o]
	end

	local before = get_cloth_normals(old, packed.indices, packed.index_count, same, count)
	local after = get_cloth_normals(positions, packed.indices, packed.index_count, same, count)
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

	local size = ffi.sizeof(packed.indices) / packed.index_count
	local indices = ffi.new(size == 2 and "uint16_t[?]" or "uint32_t[?]", packed.index_count)
	ffi.copy(indices, packed.indices, size * packed.index_count)
	local out = Polygon3D.New()
	out:UploadVertexArray(vertices, count, indices, packed.index_count, true)
	out:SetName(polygon:GetName())
	out:SetLODLevel(polygon:GetLODLevel())
	out:SetLODDistance(polygon:GetLODDistance())
	out.Skin = attached.skin
	return out
end

-- how far a place on the body it was pressed onto has moved on a build
function fitting.GetShift(pressed, build, x, y, z)
	local grid, places = get_grid(pressed), pressed.places
	local dx, dy, dz, total = 0, 0, 0, 1e-12

	for cx = -2, 2 do
		for cy = -2, 2 do
			for cz = -2, 2 do
				for _, i in ipairs(grid[get_key(x + cx * CELL, y + cy * CELL, z + cz * CELL)] or {}) do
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
	end

	return dx / total, dy / total, dz / total
end

return fitting
