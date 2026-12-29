local ffi = require("ffi")
local codec = import("goluwa/codec.lua")
local json = import("goluwa/codecs/json.lua")
local deflate = import("goluwa/codecs/deflate.lua")
local vfs = import("goluwa/vfs.lua")
local skull = import("lua/hair/skull.lua")
local packed_file = import("lua/body/packed_file.lua")
local min, max, abs, floor, sqrt = math.min, math.max, math.abs, math.floor, math.sqrt
local sin, cos = math.sin, math.cos
-- single hairs (render3d/strands) out of a haircut that is made of cards: each of them is a strip of quads from the root to the tip with
-- hairs painted on it. The hairs go along its two edges, and to where the painted ones are, so they gather to the same points
local strips = {}
-- how finely the painting is looked at, along a strip and across it, and how many places a hair can have between its edges
local ROWS, COLUMNS, PLACES = 32, 40, 32

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function smoothstep(low, high, x)
	x = min(max((x - low) / (high - low), 0), 1)
	return x * x * (3 - 2 * x)
end

local function normalize(x, y, z)
	local length = max(sqrt(x * x + y * y + z * z), 1e-9)
	return x / length, y / length, z / length
end

-- the strips of a mesh, whose triangles are between the vertices at positions x, y, z and u, v ({x, y, z, u, v} each, from 0). Each is a list of
-- rows {left, right} from the root to the tip, which are at the lower and the higher v
function strips.Split(vertices, count, indices, index_count)
	local parent = {}

	for i = 0, count - 1 do
		parent[i] = i
	end

	local function find(i)
		while parent[i] ~= i do
			parent[i] = parent[parent[i]]
			i = parent[i]
		end

		return i
	end

	local same = {}

	for i = 0, count - 1 do
		local key = ("%.5f %.5f %.5f %.5f %.5f"):format(unpack(vertices[i]))

		if same[key] then parent[find(i)] = find(same[key]) else same[key] = i end
	end

	for i = 0, index_count - 3, 3 do
		parent[find(indices[i])] = find(indices[i + 1])
		parent[find(indices[i + 1])] = find(indices[i + 2])
	end

	local groups, order = {}, {}

	for i = 0, count - 1 do
		local root = find(i)

		if not groups[root] then
			groups[root] = {}
			order[#order + 1] = groups[root]
		end

		table.insert(groups[root], vertices[i])
	end

	local out = {}

	for _, group in ipairs(order) do
		local first, last = math.huge, -math.huge

		for _, vertex in ipairs(group) do
			first, last = min(first, vertex[4]), max(last, vertex[4])
		end

		table.sort(group, function(a, b)
			return a[5] < b[5]
		end)

		-- the edges on their own, as they are not always cut at the same heights
		local left, right, rows = {}, {}, {}

		for _, vertex in ipairs(group) do
			local edge = vertex[4] < (first + last) / 2 and left or right
			local before = edge[#edge]

			-- where the normal is another one there are two
			if not before or abs(before[5] - vertex[5]) > 1e-5 then
				edge[#edge + 1] = vertex
			end
		end

		for i = 1, max(#left, #right) do
			rows[i] = {left[i] or left[#left] or right[i], right[i] or right[#right] or left[i]}
		end

		if rows[2] then out[#out + 1] = rows end
	end

	return out
end

-- where hairs are painted between two edges: places[t][q] is how far one is to the right edge at t along it when a share q of them is
-- left of it (get_place), and cover[t] how much of it they cover, never more than before it
local function read_painting(image, rows)
	local first, last = rows[1], rows[#rows]
	local pixels = ffi.cast("const uint8_t *", image.buffer:GetBuffer())
	local width, height = image.width, image.height
	local across = {}
	-- it is repeated along long ones
	local repeats = min(first[1][5], last[1][5]) < -0.01 or max(first[1][5], last[1][5]) > 1.01

	for r = 0, ROWS do
		across[r] = {}
		local t = r / ROWS
		local v = lerp(first[1][5], last[1][5], t)

		for c = 0, COLUMNS - 1 do
			local u = lerp(first[1][4], first[2][4], (c + 0.5) / COLUMNS)
			local x = floor(u % 1 * width)
			local sum = 0

			for dy = -4, 4, 2 do
				local y = floor((1 - v) * height + dy)
				y = repeats and y % height or min(max(y, 0), height - 1)

				for dx = -1, 1 do
					sum = sum + pixels[(y * width + (x + dx) % width) * 4]
				end
			end

			across[r][c] = sum / 15 / 255
		end
	end

	-- hairs do not jump from one row to the next
	for _ = 1, 3 do
		local even = {}

		for r = 0, ROWS do
			even[r] = {}
			local a, b, c = across[max(r - 1, 0)], across[r], across[min(r + 1, ROWS)]

			for i = 0, COLUMNS - 1 do
				even[r][i] = (a[i] + b[i] * 2 + c[i]) / 4
			end
		end

		across = even
	end

	local cover, places = {}, {}
	local most = 0

	for r = 0, ROWS do
		local sum = 0

		for c = 0, COLUMNS - 1 do
			sum = sum + across[r][c]
		end

		cover[r] = sum / COLUMNS
		most = max(most, cover[r])
		places[r] = {}
		local at, c = 0, -1

		for q = 0, PLACES do
			local wanted = q / PLACES * (sum + 0.04)

			while c < COLUMNS - 1 and at < wanted do
				c = c + 1
				at = at + across[r][c] + 0.04 / COLUMNS
			end

			local over = c >= 0 and (at - wanted) / (across[r][c] + 0.04 / COLUMNS) or 0
			places[r][q] = min(max((c + 1 - over) / COLUMNS, 0), 1)
		end
	end

	-- where it starts again the hairs do not end
	if repeats then for r = 0, ROWS do
		cover[r] = most
	end end

	-- the root is faded in on some
	local least = most

	for r = 0, ROWS do
		if r / ROWS > 0.12 then least = min(least, cover[r]) end

		cover[r] = least / max(most, 1e-6)
	end

	return {most = most, cover = cover, places = places}
end

local function get_place(painting, t, q)
	local places = painting.places
	local r, p = min(max(t, 0), 0.9999) * ROWS, min(max(q, 0), 0.9999) * PLACES
	local a, b = floor(r), floor(p)
	local low = lerp(places[a][b], places[a][b + 1], p - b)
	return lerp(low, lerp(places[a + 1][b], places[a + 1][b + 1], p - b), r - a)
end

-- a place between the points of a list, smooth (Catmull-Rom). list[i] is {x, y, z}
local function sample(list, side, at, k)
	local count = #list
	local i = min(floor(at), count - 2)
	local t = at - i
	local b, c = list[i + 1][side][k], list[i + 2][side][k]
	local a = i > 0 and list[i][side][k] or b * 2 - c
	local d = list[i + 3] and list[i + 3][side][k] or c * 2 - b
	return b + 0.5 * t * (
			c - a + t * (
				2 * a - 5 * b + 4 * c - d + t * (
					3 * (
						b - c
					) + d - a
				)
			)
		)
end

-- what a point at a row of a strip is bound to, from 0
local function get_bound(guides, chain, at)
	local rows = chain[2]
	local row = min(floor(at), #rows - 2)
	return guides:At(chain[1], lerp(rows[row + 1], rows[row + 2], at - row))
end

local function stay(x, y, z)
	return x, y, z
end

-- of a curl, in meters: how long one turn of it is and how far it goes out
local CURL_LENGTH, CURL_RADIUS = 0.0095, 0.0021

-- how many hairs a strip gets, and how many points along each. length and wide are in meters
local function get_amount(strip, length, wide, painting, density)
	local steps = min(max(floor(length / 0.013) + 2, length < 0.02 and 2 or 4), max(#strip - 1, 12))

	-- one that turns around something has to have all its corners
	if strip.is_wound then steps = max(steps, #strip - 1) end

	if strip.curl then steps = max(steps, floor(length / CURL_LENGTH * 7) + 1) end

	return wide * 100 * density * painting.most * (strip.density or 1), steps
end

-- puts the hairs of all strips of a model (Load) into hairs (strands.New with IsFree). move(x, y, z) is where a point of them is on this
-- head, and each goes along with what `chains` (AddGuides) has for its strip. config: hairs is how many there are in a centimeter of a strip that is all covered, radius, stray as in generators/modeled.lua
function strips.Grow(hairs, model, move, head, rng, config, chains)
	local center = head.center

	for index, from in ipairs(model.strips) do
		local painting = model.paintings[from.painting]
		local rows, length, wide = {}, 0, 0
		local move = from.placed and stay or move

		for i, row in ipairs(from) do
			local left, right = {move(row[1][1], row[1][2], row[1][3])}, {move(row[2][1], row[2][2], row[2][3])}
			rows[i] = {left, right}

			-- it is round across: how far its middle is off the line between the edges
			if row[3] then
				local x, y, z = move(row[3][1], row[3][2], row[3][3])
				rows[i][3] = {
					x - (
						left[1] + right[1]
					) / 2,
					y - (
						left[2] + right[2]
					) / 2,
					z - (
						left[3] + right[3]
					) / 2,
				}
			end

			wide = max(
				wide,
				sqrt((left[1] - right[1]) ^ 2 + (left[2] - right[2]) ^ 2 + (left[3] - right[3]) ^ 2)
			)

			if i > 1 then
				local before = rows[i - 1]
				length = length + sqrt(
						(
								left[1] + right[1] - before[1][1] - before[2][1]
							) ^ 2 + (
								left[2] + right[2] - before[1][2] - before[2][2]
							) ^ 2 + (
								left[3] + right[3] - before[1][3] - before[2][3]
							) ^ 2
					) / 2
			end
		end

		local count, steps = get_amount(from, length, wide, painting, config.hairs)
		count = max(floor(count + rng:Range(0, 1)), 1)
		-- those that end where the painted hairs go on are tucked in there, and have no tip
		local has_tip = 1 - smoothstep(0.1, 0.5, painting.cover[ROWS])
		local strip_tone = 0.5 + rng:Range(-0.1, 0.1) * (config.uneven or 1) + (from.tone or 0)
		-- the hairs of a tuft curl together
		local curl_phase, curl_way = rng:Range(0, 6.28), rng:Sign()
		local curl_turns = length / CURL_LENGTH * rng:Range(0.75, 1.3) * 6.28
		-- it is not seen where one strip ends and the next one starts when its hairs come out of the skin around it
		local scatter = {}

		if config.scatter then
			local a, b = rows[1], rows[2]
			local ax, ay, az = normalize(a[2][1] - a[1][1], a[2][2] - a[1][2], a[2][3] - a[1][3])
			local bx, by, bz = normalize(b[1][1] - a[1][1], b[1][2] - a[1][2], b[1][3] - a[1][3])
			scatter = {ax, ay, az, bx, by, bz}
		end

		for i = 1, count do
			local off_x, off_y, off_z = 0, 0, 0

			if config.scatter then
				local s, d = rng:Range(-1, 1) * config.scatter, rng:Range(-1, 1) * config.scatter
				off_x = scatter[1] * s + scatter[4] * d
				off_y = scatter[2] * s + scatter[5] * d
				off_z = scatter[3] * s + scatter[6] * d
			end

			local q = (i - 1 + rng:Range(0, 1)) / count
			-- as many end as there are fewer painted
			local ends, share = 1, rng:Range(0, 0.96)

			for r = 1, ROWS do
				if painting.cover[r] < share then
					ends = max((r - rng:Range(0, 1)) / ROWS, 0.15)

					break
				end
			end

			-- and they end one after the other towards the tip, where there is only one left
			ends = min(
				ends,
				i == floor(count / 2) + 1 and 1 or 1 - 0.3 * has_tip * rng:Range(0, 1) ^ 1.8
			)
			local stray = rng:Range(0, 1) < config.stray and rng:Range(0.4, 1.6) or 0
			local tone = min(max(strip_tone + rng:Gaussian() * 0.13, 0), 1)
			local radius = config.radius * rng:Range(0.75, 1.2)
			-- a strip has no thickness, a lock does
			local depth = rng:Range(-1, 1) * (config.depth or 0.0009)
			local wave, phase, speed = rng:Range(0.0001, 0.0005) * (1 + stray * 3), rng:Range(0, 6.28), rng:Range(3, 8)
			local curl_from = curl_phase + rng:Range(-0.7, 0.7)
			local curl_radius = (from.curl or 0) * CURL_RADIUS * rng:Range(0.7, 1.2)
			local side, up = rng:Range(-1, 1) * stray * 0.006, rng:Range(-1, 1) * stray * 0.006

			for k = 0, steps do
				local s = k / steps
				local t = s * ends
				local at = t * (#rows - 1)
				-- the rows are not evenly apart on the painting
				local painted = t

				do
					local row = min(floor(at), #rows - 2)
					local v = lerp(from[row + 1][1][5], from[row + 2][1][5], at - row)
					painted = (v - from[1][1][5]) / (from[#from][1][5] - from[1][1][5])
				end

				local together = max((t - 0.3) / 0.7, 0) ^ 1.2 * has_tip * (config.gather or 1)
				-- a few painted ones cross each other, and are not followed
				local f = painting.most > 0.22 and get_place(painting, painted, q) or lerp(0.1, 0.9, q)
				-- and the tips come together
				f = lerp(f, get_place(painting, painted, 0.5), together)
				local lx, ly, lz = sample(rows, 1, at, 1), sample(rows, 1, at, 2), sample(rows, 1, at, 3)
				local rx, ry, rz = sample(rows, 2, at, 1), sample(rows, 2, at, 2), sample(rows, 2, at, 3)
				local row = min(floor(at), #rows - 2)
				local a, b = rows[row + 1], rows[row + 2]
				local dx, dy, dz = normalize(
					b[1][1] + b[2][1] - a[1][1] - a[2][1],
					b[1][2] + b[2][2] - a[1][2] - a[2][2],
					b[1][3] + b[2][3] - a[1][3] - a[2][3]
				)
				local wx, wy, wz = normalize(a[2][1] - a[1][1], a[2][2] - a[1][2], a[2][3] - a[1][3])
				local nx, ny, nz = normalize(dy * wz - dz * wy, dz * wx - dx * wz, dx * wy - dy * wx)
				local x, y, z = lerp(lx, rx, f), lerp(ly, ry, f), lerp(lz, rz, f)

				if rows[1][3] then
					local round = 4 * f * (1 - f)
					x = x + sample(rows, 3, at, 1) * round
					y = y + sample(rows, 3, at, 2) * round
					z = z + sample(rows, 3, at, 3) * round
				end

				local off = lerp(1, config.scatter_tip or 0, t)
				x, y, z = x + off_x * off, y + off_y * off, z + off_z * off

				if nx * (x - center[1]) + ny * (y - center[2]) + nz * (z - center[3]) < 0 then
					nx, ny, nz = -nx, -ny, -nz
				end

				local w = side * t * t + wave * sin(phase + t * speed) * t * (1 - together)
				local d = (depth + wave * cos(phase * 1.7 + t * speed) * t) * (1 - together) + up * t * t

				if from.curl then
					local angle, size = curl_from + curl_way * curl_turns * t, curl_radius * min(t * 5, 1)
					w, d = w + cos(angle) * size, d + sin(angle) * size
				end

				hairs:AddFree(
					x + wx * w + nx * d,
					y + wy * w + ny * d,
					z + wz * w + nz * d,
					nx,
					ny,
					nz,
					1,
					radius * (1 - 0.9 * smoothstep(0.7, 1, s)),
					t,
					tone,
					k == steps
				)

				if chains and chains[index] then
					hairs:Bind(get_bound(hairs.Guides, chains[index], at))
				end
			end
		end
	end
end

-- chains for what moves the hairs (render3d/strands/guides.lua) through the middle of strips that lie next to each other, at most count. Those that
-- do not come out of the head are a braid, which is one thick chain, or it would fall apart. Returns for each strip which chain it goes along
-- with and where on it each of its rows is, nil for those that do not move (is_fixed). options are those of GUIDES:Add, and no_braid
function strips.AddGuides(guides, model, move, head, count, options)
	local lines, braid, others, index_of = {}, {}, {}, {}
	local BRAID_POINTS = 16
	local has_braid = not (options and options.no_braid)

	for i, from in ipairs(model.strips) do
		local line = {}

		if from.is_fixed then goto continue end

		for k, row in ipairs(from) do
			local ax, ay, az = move(row[1][1], row[1][2], row[1][3])
			local bx, by, bz = move(row[2][1], row[2][2], row[2][3])
			line[k] = {(ax + bx) / 2, (ay + by) / 2, (az + bz) / 2}
		end

		lines[i] = line

		if has_braid and head:GetHeight(line[1][1], line[1][2], line[1][3], 1) > 0.025 then
			braid[#braid + 1] = i
		end

		::continue::
	end

	local rope, top, bottom = nil, -math.huge, math.huge

	for _, i in ipairs(braid) do
		for _, point in ipairs(lines[i]) do
			top, bottom = max(top, point[2]), min(bottom, point[2])
		end
	end

	if #braid > 40 and top - bottom > 0.1 then
		-- it hangs, so it is in order by height
		local sums, path = {}, {}

		for _, i in ipairs(braid) do
			for _, point in ipairs(lines[i]) do
				local at = floor((top - point[2]) / (top - bottom) * (BRAID_POINTS - 0.001)) + 1
				local sum = sums[at] or {0, 0, 0, 0}
				sums[at] = sum

				for k = 1, 3 do
					sum[k] = sum[k] + point[k]
				end

				sum[4] = sum[4] + 1
			end
		end

		for at = 1, BRAID_POINTS do
			local sum = sums[at]

			if sum then
				path[#path + 1] = {sum[1] / sum[4], sum[2] / sum[4], sum[3] / sum[4]}
			end
		end

		rope = guides:Add(path, {stiffness = 0.5, radius = 0.016})
	end

	local out = {}
	local is_braid = {}

	for _, i in ipairs(braid) do
		is_braid[i] = rope ~= nil
	end

	for i, line in pairs(lines) do
		if rope and not is_braid[i] then
			-- one that ends in it
			local tip = line[#line]
			local t, distance = guides:FindNearest(rope, tip[1], tip[2], tip[3])
			is_braid[i] = t > 0.3 and distance < 0.03
		end

		local rows = {}

		if is_braid[i] then
			for k, point in ipairs(line) do
				rows[k] = guides:FindNearest(rope, point[1], point[2], point[3])
			end

			out[i] = {rope, rows}
		else
			local along = 0
			rows[1] = 0

			for k = 2, #line do
				local a, b = line[k - 1], line[k]
				along = along + sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
				rows[k] = along
			end

			for k = 2, #line do
				rows[k] = rows[k] / max(along, 1e-9)
			end

			others[#others + 1] = line
			index_of[#others] = i
			out[i] = {nil, rows}
		end
	end

	for k, chain in ipairs(guides:AddLines(others, count, 8, options)) do
		out[index_of[k]][1] = chain
	end

	return out
end

-- short ones on the skin next to where those of Grow come out of it, count of them, so that it is not seen between them
function strips.GrowGround(hairs, head, rng, count, radius)
	local points, most = hairs.free, hairs.free_count
	local center = head.center
	local STEP, HEIGHT = 0.006, 0.001
	local from = {}

	for i = 0, most - 2 do
		local p = points[i]

		if p.last == 0 and p.at < 0.35 * 255 then
			local height = head:GetHeight(p.x, p.y, p.z, 1)

			if height > -0.004 and height < 0.008 then
				local q = points[i + 1]
				from[#from + 1] = {p.x, p.y, p.z, normalize(q.x - p.x, q.y - p.y, q.z - p.z)}
			end
		end
	end

	if not from[1] then return end

	for _ = 1, count do
		local start = from[rng:Int(1, #from)]
		local x = start[1] + rng:Range(-0.004, 0.004)
		local y = start[2] + rng:Range(-0.004, 0.004)
		local z = start[3] + rng:Range(-0.004, 0.004)
		local dx = start[4] + rng:Range(-0.25, 0.25)
		local dy = start[5] + rng:Range(-0.25, 0.25)
		local dz = start[6] + rng:Range(-0.25, 0.25)
		local tone = min(max(0.42 + rng:Gaussian() * 0.12, 0), 1)

		for k = 0, 2 do
			local nx, ny, nz = normalize(x - center[1], y - center[2], z - center[3])
			local down = HEIGHT * (0.3 + k * 0.7) - head:GetHeight(x, y, z, 1)
			x, y, z = x + nx * down, y + ny * down, z + nz * down
			hairs:AddFree(x, y, z, nx, ny, nz, 1, radius * (1 - k * 0.3), k * 0.1, tone, k == 2)
			x, y, z = x + dx * STEP, y + dy * STEP, z + dz * STEP
		end
	end
end

-- what casts the shadows: narrower strips that lie a little deeper, for the texture of the generators
-- options: every, which of them get one, and wide, how much wider those are for it
function strips.BuildCards(mesh, model, move, head, rng, guides, chains, options)
	local WIDTH, DEEPER, CELLS = 0.75, 0.0015, 8
	local center = head.center
	local bound, count = {}, 0
	local every, wide = options and options.every or 1, options and options.wide or 1

	for index, from in ipairs(model.strips) do
		if index % every ~= 0 or from.has_no_card then goto continue end

		local cell = from.cell and from.cell >= 4 and from.cell < 7 and from.cell or rng:Int(0, 3)
		local move = from.placed and stay or move
		local before

		for i, row in ipairs(from) do
			local t = (i - 1) / (#from - 1)
			local shade = lerp(0.6, 1, t)
			mesh:SetColor(shade, shade, shade)
			local ax, ay, az = move(row[1][1], row[1][2], row[1][3])
			local bx, by, bz = move(row[2][1], row[2][2], row[2][3])
			local ids = {}

			for k = 0, 1 do
				local f = 0.5 + (k - 0.5) * WIDTH * wide * (1 - 0.5 * t)
				local x, y, z = lerp(ax, bx, f), lerp(ay, by, f), lerp(az, bz, f)
				local ox, oy, oz = normalize(x - center[1], y - center[2], z - center[3])
				ids[k] = mesh:Vertex(
					x - ox * DEEPER,
					y - oy * DEEPER,
					z - oz * DEEPER,
					ox,
					oy,
					oz,
					(cell + 0.1 + 0.8 * k) / CELLS,
					lerp(0.25, 0.9, t)
				)

				if guides and chains[index] then
					bound[ids[k]] = get_bound(guides, chains[index], i - 1)
				end

				count = max(count, ids[k] + 1)
			end

			if before then mesh:Quad(before[0], before[1], ids[1], ids[0]) end

			before = ids
		end

		::continue::
	end

	if guides then guides:SetCards(bound, count) end
end

do
	local PAINTINGS

	-- the cells of the texture hair_strands (textures.lua) as those of read_painting. The last one is for strips that are tucked in at
	-- their ends
	local function get_paintings()
		if PAINTINGS then return PAINTINGS end

		PAINTINGS = {}

		for cell = 0, 8 do
			local is_closed = cell >= 7
			local cover, places = {}, {}

			for r = 0, ROWS do
				local y = r / ROWS
				local there = 0

				-- the hairs of the texture end anywhere from here on
				for a = 0, 9 do
					for b = 0, 9 do
						local ends = 1 - 0.6 * ((a + 0.5) / 10) ^ 2 - 0.6 * abs(0.07 + 0.86 * (b + 0.5) / 10 - 0.5)

						if y <= ends then there = there + 0.01 end
					end
				end

				cover[r] = is_closed and 1 or there
				places[r] = {}
				local gather = is_closed and 1.12 or lerp(1, 0.45, smoothstep(0.25, 1, y))

				for q = 0, PLACES do
					places[r][q] = 0.5 + 0.88 * (q / PLACES - 0.5) * gather
				end
			end

			PAINTINGS[cell + 1] = {
				most = cell < 4 and 0.75 or cell < 6 and 0.32 or cell == 6 and 0.1 or 0.8,
				cover = cover,
				places = places,
			}
		end

		return PAINTINGS
	end

	-- a row of a strip out of the vertices of a card, the ones at its edges and the one between them, if there is one. t is how far it is from
	-- the root
	function strips.GetRow(mesh, left, middle, right, t)
		local a, b = mesh.vertices[left].position, mesh.vertices[right].position
		local row = {{a[0], a[1], a[2], 0, t}, {b[0], b[1], b[2], 1, t}}

		if middle then
			local m = mesh.vertices[middle].position
			row[3] = {m[0], m[1], m[2]}
		end

		return row
	end

	-- one out of the columns of a closed sheet, along the hairs on it from the root. columns[i][j] are the vertices, from and to are the first
	-- and last j. Adds a strip between each two of them
	function strips.AddSheet(list, mesh, columns, count, from, to, options)
		local steps = min(abs(to - from), options and options.is_wound and 70 or 14)

		for i = 0, count - 1 do
			local strip = table.merge({cell = 8, is_fixed = true}, options or {})

			for k = 0, steps do
				local j = from + floor((to - from) * k / steps + 0.5)
				strip[k + 1] = strips.GetRow(mesh, columns[i][j], nil, columns[i + 1][j], k / steps)
			end

			list[#list + 1] = strip
		end
	end

	-- a mesh of single hairs with guides out of a list of strips that a generator has made around the head `from`, on another head. Each strip has a cell
	-- of the texture, and can have density, tone, is_fixed (it does not move) and placed (it is on this head already). config: hairs, radius,
	-- stray, gather and depth as for Grow, budget is about how many points there are at most, cards as for BuildCards, stiffness and
	-- held, up to how far from the skin hair lies still, or no stiffness for hair that is too short to move
	function strips.Build(list, from, head, rng, config)
		local model = {strips = list, paintings = get_paintings()}
		local move = from and from ~= head and head:GetMove(from) or stay
		local total = 0

		for _, strip in ipairs(list) do
			strip.painting = strip.cell + 1
			local length, wide = 0, 0

			for i, row in ipairs(strip) do
				local a, b = row[1], row[2]
				wide = max(wide, sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2))

				if i > 1 then
					local c = strip[i - 1][1]
					length = length + sqrt((a[1] - c[1]) ^ 2 + (a[2] - c[2]) ^ 2 + (a[3] - c[3]) ^ 2)
				end
			end

			local count, steps = get_amount(strip, length, wide, model.paintings[strip.painting], config.hairs)
			total = total + count * (steps + 1)
		end

		-- fewer of them are thicker for it
		local share = min(config.budget / total, 1)
		local guided = config.stiffness and
			import("goluwa/render3d/strands/guides.lua").New({head:GetCapsule()}, 6)
		local chains = guided and
			strips.AddGuides(
				guided,
				model,
				move,
				head,
				170,
				{
					stiffness = config.stiffness,
					no_braid = true,
					is_held = function(x, y, z)
						return head:GetHeight(x, y, z, 1) < config.held
					end,
				}
			)
		local hairs = import("goluwa/render3d/strands/strands.lua").New{
			Color = {0.5, 0.46, 0.41},
			ColorTip = {0.68, 0.65, 0.6},
			Roughness = 0.36,
			IsFree = true,
			Guides = guided,
		}
		strips.Grow(
			hairs,
			model,
			move,
			head,
			rng:Fork("hairs"),
			{
				hairs = config.hairs * share,
				radius = config.radius * min(share ^ -0.5, 1.8),
				stray = config.stray,
				gather = config.gather,
				depth = config.depth,
				scatter = config.scatter,
				scatter_tip = config.scatter_tip,
				uneven = config.uneven,
			},
			chains
		)

		hairs:BakeOpenness(
			function(x, y, z)
				return head:GetHeight(x, y, z, 1)
			end,
			0.45,
			config.dense or 0.5
		)

		hairs:RemoveHidden(0.1)
		local mesh = import("goluwa/render3d/model/mesh_builder.lua").New()
		strips.BuildCards(mesh, model, move, head, rng:Fork("cards"), guided, chains, config.cards)
		local polygon = mesh:Build{static = true}
		polygon:SetKeepDetail(true)
		polygon.Strands = hairs
		return polygon
	end
end

-- writes what is needed of the hair of a collada model to a file for Load, in meters with the face to -z. info: path, unit is how many meters
-- one of the model is, hair, head and eyes are the names of the materials, painting is the path of the picture of the hairs and like another head
-- (skull.lua). It has to be where there is a gpu, and is done once
function strips.Convert(info, to)
	local unit = info.unit
	local found = {}

	import("lua/model_decoders/dae.lua").Decode(
		info.path,
		vfs.GetAbsolutePath(info.path),
		function(polygon, material)
			local name = material:GetName()

			for _, key in ipairs{"hair", "head", "eyes"} do
				if info[key] == name then
					local from, index = polygon.mesh.vertex_buffer, polygon.mesh.index_buffer
					local vertices, low, high = {}, {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}

					for i = 0, from:GetVertexCount() - 1 do
						local v = ffi.cast("const float *", from.data + i * from.stride)
						-- they look to z
						local vertex = {-v[0] * unit, v[1] * unit, -v[2] * unit, v[4], v[5]}
						vertices[i] = vertex

						for k = 1, 3 do
							low[k], high[k] = min(low[k], vertex[k]), max(high[k], vertex[k])
						end
					end

					found[key] = {
						vertices = vertices,
						count = from:GetVertexCount(),
						indices = index.indices,
						index_count = index.index_count,
						middle = {(low[1] + high[1]) / 2, (low[2] + high[2]) / 2, (low[3] + high[3]) / 2},
					}
				end
			end
		end,
		nil,
		function() end
	)

	local points = ffi.new("double[?]", found.head.count * 3)

	for i = 0, found.head.count - 1 do
		local vertex = found.head.vertices[i]
		points[i * 3], points[i * 3 + 1], points[i * 3 + 2] = vertex[1], vertex[2], vertex[3]
	end

	local image = codec.DecodeFile(info.painting)
	local list = strips.Split(found.hair.vertices, found.hair.count, found.hair.indices, found.hair.index_count)
	local paintings, ids = {}, {}

	for _, rows in ipairs(list) do
		local a, b = rows[1], rows[#rows]
		local key = ("%.3f %.3f %.3f %.3f"):format(a[1][4] % 1, a[1][5], a[2][4] % 1, b[1][5])

		if not ids[key] then
			paintings[#paintings + 1] = read_painting(image, rows)
			ids[key] = #paintings
		end

		rows.painting = ids[key]
	end

	local head = skull.FromPoints(points, found.head, found.eyes.middle, info.like)
	vfs.Write(to, strips.Encode({strips = list, paintings = paintings, head = head}))
end

-- a model as a file: a line of json and then arrays that are packed together (lua/body/packed_file.lua). First the surface of the head, then of
-- each painting its cover and places, how many rows each strip has and which painting, and of each row its two edges, as shares
-- of the box around all of it, and how far down the painting it is
local VERSION = 1
local ROW, FINE = 7, 65535

local function get_painting_size()
	return (ROWS + 1) * (PLACES + 2)
end

function strips.Encode(model)
	local head = model.head:GetData()
	local low, high = {math.huge, math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge, -math.huge}
	local total = 0

	for _, strip in ipairs(model.strips) do
		total = total + #strip

		for _, row in ipairs(strip) do
			for side = 1, 2 do
				for k = 1, 3 do
					low[k], high[k] = min(low[k], row[side][k]), max(high[k], row[side][k])
				end
			end

			low[4], high[4] = min(low[4], row[1][5]), max(high[4], row[1][5])
		end
	end

	local function pack(value, k)
		return floor((value - low[k]) / (high[k] - low[k]) * FINE + 0.5)
	end

	local surface = ffi.new("float[?]", #head.surface, head.surface)
	local size = get_painting_size()
	local pictures = ffi.new("uint8_t[?]", #model.paintings * size)
	local most = {}

	for i, painting in ipairs(model.paintings) do
		most[i] = painting.most
		local at = (i - 1) * size

		for r = 0, ROWS do
			pictures[at] = floor(painting.cover[r] * 255 + 0.5)

			for q = 0, PLACES do
				pictures[at + 1 + q] = floor(painting.places[r][q] * 255 + 0.5)
			end

			at = at + PLACES + 2
		end
	end

	local counts = ffi.new("uint16_t[?]", #model.strips * 2)
	local rows = ffi.new("uint16_t[?]", total * ROW)
	local at = 0

	for i, strip in ipairs(model.strips) do
		counts[i * 2 - 2], counts[i * 2 - 1] = #strip, strip.painting

		for _, row in ipairs(strip) do
			for k = 1, 3 do
				rows[at + k - 1] = pack(row[1][k], k)
				rows[at + k + 2] = pack(row[2][k], k)
			end

			rows[at + 6] = pack(row[1][5], 4)
			at = at + ROW
		end
	end

	local bytes = {}

	for i, array in ipairs{surface, pictures, counts, rows} do
		bytes[i] = ffi.string(array, ffi.sizeof(array))
	end

	bytes = table.concat(bytes)
	return json.encode{
		version = VERSION,
		center = head.center,
		eyes = head.eyes,
		surface = #head.surface,
		most = most,
		strips = #model.strips,
		rows = total,
		low = low,
		high = high,
	} .. "\n" .. deflate.Encode(ffi.cast("const uint8_t *", bytes), #bytes, 4)
end

function strips.Decode(data)
	local file = packed_file.Open(data, VERSION)
	local header = file.Header
	local low, high = header.low, header.high
	local from, surface = file:Take("float", header.surface), {}

	for i = 1, header.surface do
		surface[i] = from[i - 1]
	end

	local model = {
		head = skull.FromData{center = header.center, eyes = header.eyes, surface = surface},
		paintings = {},
		strips = {},
	}
	local size = get_painting_size()

	for i, most in ipairs(header.most) do
		local picture, at = file:Take("uint8_t", size), 0
		local cover, places = {}, {}

		for r = 0, ROWS do
			cover[r], places[r] = picture[at] / 255, {}

			for q = 0, PLACES do
				places[r][q] = picture[at + 1 + q] / 255
			end

			at = at + PLACES + 2
		end

		model.paintings[i] = {most = most, cover = cover, places = places}
	end

	local counts = file:Take("uint16_t", header.strips * 2)
	local rows, at = file:Take("uint16_t", header.rows * ROW), 0

	local function unpack_at(i, k)
		return low[k] + rows[at + i] / FINE * (high[k] - low[k])
	end

	for i = 1, header.strips do
		local strip = {painting = counts[i * 2 - 1]}

		for row = 1, counts[i * 2 - 2] do
			local down = unpack_at(6, 4)
			strip[row] = {
				{unpack_at(0, 1), unpack_at(1, 2), unpack_at(2, 3), 0, down},
				{unpack_at(3, 1), unpack_at(4, 2), unpack_at(5, 3), 1, down},
			}
			at = at + ROW
		end

		model.strips[i] = strip
	end

	file:Close()
	return model
end

local loaded = {}

-- what Convert has written, by its path
function strips.Load(path)
	local entry = loaded[path]

	if not entry then
		entry = strips.Decode(assert(vfs.Read(path)))
		loaded[path] = entry
	end

	return entry
end

return strips
