local ffi = require("ffi")
local abs, floor, max, min, sqrt = math.abs, math.floor, math.max, math.min, math.sqrt
local sin, cos, atan2, pi = math.sin, math.cos, math.atan2, math.pi
-- cuts cloth out of flat panels, as they are in the files of garments, and sews them together around a body. What comes out is only
-- where the cloth begins, draping.lua lets it fall
local sewing = {}

-- a line through points. Between two it is straight, through more of them it is round
-- in the middle of a panel that is mirrored it goes over into its other half
local function get_curve(points, mirror)
	if #points == 2 then return points end

	local out = {}
	local STEPS = 12

	for i = 1, #points - 1 do
		local a, b, c, d = points[i - 1], points[i], points[i + 1], points[i + 2]

		if mirror and not a and b[1] == 0 then a = {-c[1], c[2]} end

		if mirror and not d and c[1] == 0 then d = {-b[1], b[2]} end

		-- at the other ends it goes on as it was
		a = a or {2 * b[1] - c[1], 2 * b[2] - c[2]}
		d = d or {2 * c[1] - b[1], 2 * c[2] - b[2]}

		for step = 0, STEPS - 1 do
			local t = step / STEPS
			local p = {}

			for k = 1, 2 do
				p[k] = 0.5 * (
						2 * b[k] + (
							c[k] - a[k]
						) * t + (
							2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]
						) * t * t + (
							3 * b[k] - a[k] - 3 * c[k] + d[k]
						) * t * t * t
					)
			end

			out[#out + 1] = p
		end
	end

	out[#out + 1] = points[#points]
	return out
end

local function get_length(curve)
	local length = 0

	for i = 2, #curve do
		length = length + sqrt((curve[i][1] - curve[i - 1][1]) ^ 2 + (curve[i][2] - curve[i - 1][2]) ^ 2)
	end

	return length
end

-- count + 1 points that are equally far from each other
local function resample(curve, count)
	local step, out = get_length(curve) / count, {curve[1]}
	local gone, at = 0, 1

	for i = 1, count - 1 do
		local want = step * i

		while true do
			local a, b = curve[at], curve[at + 1]
			local length = sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)

			if gone + length >= want or at + 1 == #curve then
				local t = min((want - gone) / max(length, 1e-12), 1)
				out[i + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t}

				break
			end

			gone, at = gone + length, at + 1
		end
	end

	out[count + 1] = curve[#curve]
	return out
end

local function is_inside(outline, x, y)
	local inside, b = false, outline[#outline]

	for _, a in ipairs(outline) do
		if (a[2] > y) ~= (b[2] > y) and x < (b[1] - a[1]) * (y - a[2]) / (b[2] - a[2]) + a[1] then
			inside = not inside
		end

		b = a
	end

	return inside
end

-- to a line, that is closed if it is not open
local function get_squared_distance(outline, x, y, is_open)
	local best, a = math.huge, outline[is_open and 1 or #outline]

	for _, b in ipairs(outline) do
		local dx, dy = b[1] - a[1], b[2] - a[2]
		local t = max(min(((x - a[1]) * dx + (y - a[2]) * dy) / max(dx * dx + dy * dy, 1e-18), 1), 0)
		best = min(best, (a[1] + dx * t - x) ^ 2 + (a[2] + dy * t - y) ^ 2)
		a = b
	end

	return best
end

-- the triangles between points, {a, b, c} counterclockwise, where no point is in the circle around another triangle (Bowyer
-- and Watson). Points that follow each other should be close
local function triangulate(points)
	local count = #points
	local low, high = {math.huge, math.huge}, {-math.huge, -math.huge}
	local X, Y = ffi.new("double[?]", count + 4), ffi.new("double[?]", count + 4)

	for i = 1, count do
		local p = points[i]
		X[i], Y[i] = p[1], p[2]

		for k = 1, 2 do
			low[k], high[k] = min(low[k], p[k]), max(high[k], p[k])
		end
	end

	local size = max(high[1] - low[1], high[2] - low[2]) * 50
	local mx, my = (low[1] + high[1]) / 2, (low[2] + high[2]) / 2
	X[count + 1], Y[count + 1] = mx - size, my - size
	X[count + 2], Y[count + 2] = mx + size, my - size
	X[count + 3], Y[count + 3] = mx, my + size
	-- a triangle is its three corners and then the triangles on the other side of what is opposite to each, -1 for none
	local room = count * 16 + 64
	local T, gone = ffi.new("int32_t[?]", room * 6), ffi.new("uint8_t[?]", room)
	T[0], T[1], T[2], T[3], T[4], T[5] = count + 1, count + 2, count + 3, -1, -1, -1
	local made_count, last = 1, 0

	local function is_outside(t, k, x, y)
		local a, b = T[t * 6 + (k + 1) % 3], T[t * 6 + (k + 2) % 3]
		return (X[b] - X[a]) * (y - Y[a]) - (Y[b] - Y[a]) * (x - X[a]) < 0
	end

	local function is_in_circle(t, x, y)
		local a, b, c = T[t * 6], T[t * 6 + 1], T[t * 6 + 2]
		local ax, ay = X[a] - x, Y[a] - y
		local bx, by = X[b] - x, Y[b] - y
		local cx, cy = X[c] - x, Y[c] - y
		return (
				ax * ax + ay * ay
			) * (
				bx * cy - cx * by
			) - (
				bx * bx + by * by
			) * (
				ax * cy - cx * ay
			) + (
				cx * cx + cy * cy
			) * (
				ax * by - bx * ay
			) > 0
	end

	-- the triangles that go for a point, for which point they were taken last, and the edges around them: from, to, what is on
	-- the other side, and what was on this one
	local todo, hole = ffi.new("int32_t[?]", room), ffi.new("int32_t[?]", room)
	local border = ffi.new("int32_t[?]", room * 4)
	-- the new triangle that has each corner as its second and as its third
	local from, to = ffi.new("int32_t[?]", count + 4), ffi.new("int32_t[?]", count + 4)

	local function make_room()
		local function get_larger(array, kind, size)
			local larger = ffi.new(kind .. "[?]", room * 2 * size)
			ffi.copy(larger, array, ffi.sizeof(array))
			return larger
		end

		T, gone, hole = get_larger(T, "int32_t", 6),
		get_larger(gone, "uint8_t", 1),
		get_larger(hole, "int32_t", 1)
		todo, border = get_larger(todo, "int32_t", 1), get_larger(border, "int32_t", 4)
		room = room * 2
	end

	for i = 1, count do
		local x, y = X[i], Y[i]
		local t = last

		-- those that are not gone could all make room for one point
		if made_count + count * 2 + 8 > room then make_room() end

		-- to the one it is in
		for _ = 1, made_count do
			local further = -1

			if is_outside(t, 0, x, y) then
				further = T[t * 6 + 3]
			elseif is_outside(t, 1, x, y) then
				further = T[t * 6 + 4]
			elseif is_outside(t, 2, x, y) then
				further = T[t * 6 + 5]
			end

			if further < 0 then break end

			t = further
		end

		local todo_count, border_count = 1, 0
		todo[0], hole[t] = t, i

		while todo_count > 0 do
			todo_count = todo_count - 1
			local t = todo[todo_count]
			gone[t] = 1

			for k = 0, 2 do
				local other = T[t * 6 + 3 + k]

				if other < 0 or hole[other] ~= i then
					if other >= 0 and is_in_circle(other, x, y) then
						hole[other] = i
						todo[todo_count] = other
						todo_count = todo_count + 1
					else
						local o = border_count * 4
						border[o], border[o + 1] = T[t * 6 + (k + 1) % 3], T[t * 6 + (k + 2) % 3]
						border[o + 2], border[o + 3] = other, t
						border_count = border_count + 1
					end
				end
			end
		end

		local first = made_count

		for n = 0, border_count - 1 do
			local a, b, other, own = border[n * 4], border[n * 4 + 1], border[n * 4 + 2], border[n * 4 + 3]

			-- what was taken into the hole later is not a border of it
			if other < 0 or hole[other] ~= i then
				local made = made_count
				local o = made * 6
				made_count = made + 1
				T[o], T[o + 1], T[o + 2], T[o + 3] = i, a, b, other
				from[a], to[b] = made, made
				last = made

				if other >= 0 then
					for k = other * 6 + 3, other * 6 + 5 do
						if T[k] == own then T[k] = made end
					end
				end
			end
		end

		for made = first, made_count - 1 do
			local o = made * 6
			T[o + 4], T[o + 5] = from[T[o + 2]], to[T[o + 1]]
		end
	end

	local out = {}

	for t = 0, made_count - 1 do
		local a, b, c = T[t * 6], T[t * 6 + 1], T[t * 6 + 2]

		if gone[t] == 0 and a <= count and b <= count and c <= count then
			out[#out + 1] = {a, b, c}
		end
	end

	return out
end

-- how far from an open edge it is folded in and sewn down
sewing.Hem = 0.018
local curves = setmetatable({}, {__mode = "k"})

-- how deep a place of a panel is tucked into what is worn below, by how far it is from the line that lies on the edge of that. Less than 0 is
-- not, nil is far from it. tuck: see garments.lua
function sewing.GetTucked(tuck, name, x, y)
	for _, other in ipairs(tuck and tuck.panels or {}) do
		if other == name then
			curves[tuck] = curves[tuck] or get_curve(tuck.line)
			local curve = curves[tuck]
			x = abs(x)
			local off, inside = sqrt(get_squared_distance(curve, x, y, true)), false

			for i = 2, #curve do
				local a, b = curve[i - 1], curve[i]

				if x >= a[1] and x < b[1] then
					inside = y < a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1])
				end
			end

			return inside and off or -off
		end
	end
end

-- fills an outline with points that are about cell apart. Those near where the hem of an open edge is sewn are put on that line
local function fill(outline, cell, open, hem, get_tucked)
	local points = {unpack(outline)}
	local low, high = {math.huge, math.huge}, {-math.huge, -math.huge}

	for _, p in ipairs(outline) do
		for k = 1, 2 do
			low[k], high[k] = min(low[k], p[k]), max(high[k], p[k])
		end
	end

	local fixed, near = #outline, (cell * 0.62) ^ 2

	for row = 0, floor((high[2] - low[2]) / (cell * 0.866)) do
		local columns = floor((high[1] - low[1]) / cell) + 1

		for i = 0, columns do
			local column = row % 2 == 0 and i or columns - i
			-- not on circles with each other
			local x = low[1] + (column + row % 2 * 0.5 + sin(column * 12.9 + row * 78.2) * 0.02) * cell
			local y = low[2] + (row + sin(column * 39.3 + row * 11.1) * 0.02) * cell * 0.866

			if is_inside(outline, x, y) and get_squared_distance(outline, x, y) > near then
				points[#points + 1] = {x, y}
			end
		end
	end

	local triangles = {}

	for _, t in ipairs(triangulate(points)) do
		local a, b, c = points[t[1]], points[t[2]], points[t[3]]
		local area = (b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1])

		if
			area > cell * cell * 1e-3 and
			is_inside(outline, (a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3)
		then
			triangles[#triangles + 1] = t
		end
	end

	-- evens out the size of them
	for _ = 1, 8 do
		local sum = {}

		for i = 1, #points do
			sum[i] = {0, 0, 0}
		end

		for _, t in ipairs(triangles) do
			for k = 1, 3 do
				local s = sum[t[k]]

				for n = 1, 2 do
					local p = points[t[(k + n - 1) % 3 + 1]]
					s[1], s[2], s[3] = s[1] + p[1], s[2] + p[2], s[3] + 1
				end
			end
		end

		for i = fixed + 1, #points do
			local p, s = points[i], sum[i]

			if s[3] > 0 then
				points[i] = {(p[1] + s[1] / s[3]) / 2, (p[2] + s[2] / s[3]) / 2}
			end
		end
	end

	local function get_from_open(x, y)
		local best = math.huge

		for _, curve in ipairs(open) do
			best = min(best, get_squared_distance(curve, x, y, true))
		end

		return sqrt(best)
	end

	for i = fixed + 1, open[1] and #points or 0 do
		local x, y = points[i][1], points[i][2]
		local off = get_from_open(x, y) - hem

		if abs(off) < cell * 0.45 then
			local step = 1e-5
			local dx, dy = get_from_open(x + step, y) - get_from_open(x - step, y),
			get_from_open(x, y + step) - get_from_open(x, y - step)
			local length = max(sqrt(dx * dx + dy * dy), 1e-12)
			points[i] = {x - dx / length * off, y - dy / length * off}
		end
	end

	-- it is cut where it is tucked in
	for i = fixed + 1, #points do
		local x, y = points[i][1], points[i][2]
		local off = get_tucked(x, y)

		if off and abs(off) < cell * 0.5 then
			local step = 1e-5
			local dx, dy = (get_tucked(x + step, y) or off) - (get_tucked(x - step, y) or off),
			(get_tucked(x, y + step) or off) - (get_tucked(x, y - step) or off)
			local length = max(sqrt(dx * dx + dy * dy), 1e-12)
			points[i] = {x - dx / length * off, y - dy / length * off}
		end
	end

	return points, triangles
end

local function mirrored(curve)
	local out = {}

	for i = #curve, 1, -1 do
		out[#out + 1] = {-curve[i][1], curve[i][2]}
	end

	return out
end

-- the panels as they are cut: what is only drawn as a half is whole, and what there is two of is there for both sides.
-- side is 1 on the right, -1 on the left and 0 for what is on both. The key of an edge is panel.edge and the side it is on
local function get_panels(data)
	local out = {}

	for _, panel in ipairs(data.panels) do
		if panel.around then
			out[#out + 1] = {
				name = panel.name,
				on = panel.on,
				side = 0,
				band = panel,
				turn = panel.turn,
				pushed = panel.pushed,
				pushed_from = panel.pushed_from,
				hold = panel.hold,
				snug = panel.snug,
				squash = panel.squash,
				fuller = panel.fuller,
				basted = panel.basted,
			}
		else
			local curves = {}

			for i, edge in ipairs(panel.edges) do
				curves[i] = get_curve(edge.points, panel.mirror)
			end

			if panel.mirror then
				local edges = {}

				for i, edge in ipairs(panel.edges) do
					edges[#edges + 1] = {
						key = panel.name .. "." .. edge.name .. 1,
						curve = curves[i],
						joined = edge.joined,
					}
				end

				for i = #curves, 1, -1 do
					edges[#edges + 1] = {
						key = panel.name .. "." .. panel.edges[i].name .. -1,
						curve = mirrored(curves[i]),
						joined = panel.edges[i].joined,
					}
				end

				out[#out + 1] = {
					name = panel.name,
					on = panel.on,
					side = 0,
					edges = edges,
					turn = panel.turn,
					pushed = panel.pushed,
					pushed_from = panel.pushed_from,
					hold = panel.hold,
					snug = panel.snug,
					squash = panel.squash,
					fuller = panel.fuller,
					basted = panel.basted,
				}
			else
				for _, side in ipairs{1, -1} do
					local edges = {}

					for i, edge in ipairs(panel.edges) do
						edges[i] = {
							key = panel.name .. "." .. edge.name .. side,
							curve = curves[i],
							joined = edge.joined,
						}
					end

					out[#out + 1] = {
						name = panel.name,
						on = panel.on,
						side = side,
						edges = edges,
						turn = panel.turn,
						pushed = panel.pushed,
						pushed_from = panel.pushed_from,
						hold = panel.hold,
						snug = panel.snug,
						squash = panel.squash,
						fuller = panel.fuller,
						basted = panel.basted,
					}
				end
			end
		end
	end

	return out
end

local function find(parents, key)
	while parents[key] and parents[key] ~= key do
		key = parents[key]
	end

	return key
end

-- place(panel, x, y) is where a place of a panel begins, and which way is out there. Returns the cloth as
-- count, X, Y: where each vertex is in its panel, and panel, which one of panels that is
-- point: which one of the points it is, that are where vertices are sewn together, and point_count
-- triangles, triangle_count: counterclockwise from the outside
-- P: three numbers for each point
-- from_seam, from_open: how far each vertex is from where its panel is sewn to another, and from where it ends
function sewing.Cut(data, cell, place)
	local panels = get_panels(data)
	local lengths, parents = {}, {}

	for _, panel in ipairs(panels) do
		for _, edge in ipairs(panel.edges or {}) do
			lengths[edge.key] = get_length(edge.curve)
		end
	end

	local seams = {}

	for _, seam in ipairs(data.seams) do
		-- an edge that is sewn to itself is in the middle, where the one on the right meets the one on the left
		for _, side in ipairs(seam[1] == seam[2] and {1} or {1, -1}) do
			local a, b = seam[1] .. side, seam[2] .. (seam[1] == seam[2] and -side or side)

			if not lengths[a] or not lengths[b] then
				error(("there is no edge %s or %s to sew"):format(seam[1], seam[2]), 0)
			end

			seams[#seams + 1] = {a, b}
			parents[find(parents, a)] = find(parents, b)
		end
	end

	-- both sides of a seam have as many corners
	local longest = {}

	for key, length in pairs(lengths) do
		local root = find(parents, key)
		longest[root] = max(longest[root] or 0, length)
	end

	-- a cloth ends where something is only basted on
	local sewn, basted = {}, {}

	for _, panel in ipairs(panels) do
		for _, edge in ipairs(panel.basted and panel.edges or {}) do
			basted[edge.key] = true
		end
	end

	for _, seam in ipairs(seams) do
		if not basted[seam[1]] and not basted[seam[2]] then
			sewn[seam[1]], sewn[seam[2]] = true, true
		end
	end

	for _, panel in ipairs(panels) do
		for _, name in ipairs(panel.band and panel.band.around or {}) do
			sewn[name .. 1], sewn[name .. -1] = true, true
		end
	end

	local X, Y, panel_of, triangles, edges = {}, {}, {}, {}, {}
	-- how much shorter it is than it is drawn
	local shorter = {}

	local function add(panel, x, y, share)
		local i = #X + 1
		X[i], Y[i], panel_of[i], shorter[i] = x, y, panel, share or 1
		return i
	end

	for index, panel in ipairs(panels) do
		if panel.edges then
			local outline, first = {}, #X

			for _, edge in ipairs(panel.edges) do
				local count = max(floor(longest[find(parents, edge.key)] / cell + 0.5), 2)
				local own = {}

				for i, p in ipairs(resample(edge.curve, count)) do
					own[i] = first + #outline + 1

					if i <= count then outline[#outline + 1] = p end
				end

				edges[edge.key] = own
			end

			local last = edges[panel.edges[#panel.edges].key]
			last[#last] = first + 1
			local open = {}

			for _, edge in ipairs(panel.edges) do
				if not sewn[edge.key] and not edge.joined then open[#open + 1] = edge.curve end
			end

			local points, faces = fill(
				outline,
				cell,
				open,
				panel.turn and panel.turn.height or sewing.Hem,
				function(x, y)
					return sewing.GetTucked(data.tuck, panel.name, x, y)
				end
			)

			for _, p in ipairs(points) do
				add(index, p[1], p[2])
			end

			for _, t in ipairs(faces) do
				triangles[#triangles + 1] = {first + t[1], first + t[2], first + t[3], index}
			end
		end
	end

	-- where each begins
	local P, out_of = {}, {}

	local function put(i)
		local panel = panels[panel_of[i]]
		P[i], out_of[i] = place(panel, X[i], Y[i])
	end

	for i = 1, #X do
		put(i)
	end

	local same = {}

	local function join(a, b)
		a, b = find(same, a), find(same, b)

		if a ~= b then same[max(a, b)] = min(a, b) end
	end

	local function get_apart(a, b)
		local p, q = P[a], P[b]
		return sqrt((p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2)
	end

	for _, seam in ipairs(seams) do
		local a, b = edges[seam[1]], edges[seam[2]]
		-- the ends that are closer to each other
		local turn = get_apart(a[1], b[1]) + get_apart(a[#a], b[#b]) > get_apart(a[1], b[#b]) + get_apart(a[#a], b[1])

		for i = 1, #a do
			join(a[i], b[turn and #b + 1 - i or i])
		end
	end

	-- the middle of what is sewn together
	local function weld()
		local sums = {}

		for i = 1, #X do
			local root = find(same, i)
			local sum = sums[root] or {0, 0, 0, 0}
			sums[root] = sum

			for k = 1, 3 do
				sum[k] = sum[k] + P[i][k]
			end

			sum[4] = sum[4] + 1
		end

		return sums
	end

	for index, panel in ipairs(panels) do
		local band = panel.band

		if band then
			local sums, after = weld(), {}
			local first, count = nil, 0

			local function connect(a, b, length)
				after[a] = after[a] or {}
				table.insert(after[a], b)
				after[a][b * -1] = length
			end

			for _, name in ipairs(band.around) do
				for _, side in ipairs{1, -1} do
					local key = name .. side
					local own = edges[key] or error("there is no edge " .. name .. " for a band", 0)

					for i = 2, #own do
						local a, b = find(same, own[i - 1]), find(same, own[i])

						if a ~= b then
							local length = sqrt((X[own[i]] - X[own[i - 1]]) ^ 2 + (Y[own[i]] - Y[own[i - 1]]) ^ 2)
							connect(a, b, length)
							connect(b, a, length)
							first = first or a
						end
					end
				end
			end

			-- around once
			local ring, before, at = {first}, nil, first

			while true do
				local near = after[at]

				if #near ~= 2 then error("the edges of a band do not go around", 0) end

				local other = near[1] == before and near[2] or near[1]

				if other == first then break end

				ring[#ring + 1] = other
				before, at = at, other
			end

			count = #ring
			local middle = {0, 0, 0}

			for _, i in ipairs(ring) do
				for k = 1, 3 do
					middle[k] = middle[k] + sums[i][k] / sums[i][4] / count
				end
			end

			local rows = max(floor(band.height / cell + 0.5), 2)
			local grid = {}
			local along = 0

			for n = 0, count do
				local root = ring[n % count + 1]
				local sum = sums[root]
				local x, y, z = sum[1] / sum[4], sum[2] / sum[4], sum[3] / sum[4]
				grid[n] = {}

				if n > 0 then along = along + after[root][-ring[n]] end

				for row = 0, rows do
					local up = row / rows * band.height
					local i = add(
						index,
						along,
						up,
						row == 0 and
							1 + (
								band.share - 1
							) * 0.4 or
							band.share + (
								(
									band.top or
									band.share
								) - band.share
							) * row / rows
					)
					local inward = up * 0.4 / max(sqrt((x - middle[1]) ^ 2 + (z - middle[3]) ^ 2), 1e-6)
					P[i] = {x + (middle[1] - x) * inward, y + up, z + (middle[3] - z) * inward}
					out_of[i] = {x - middle[1], 0, z - middle[3]}
					grid[n][row] = i

					if row == 0 then
						join(i, root)
					elseif n == count then
						join(i, grid[0][row])
					end
				end
			end

			for n = 1, count do
				for row = 1, rows do
					local a, b, c, d = grid[n - 1][row - 1], grid[n][row - 1], grid[n][row], grid[n - 1][row]

					if (n + row) % 2 == 0 then
						triangles[#triangles + 1] = {a, b, c, index}
						triangles[#triangles + 1] = {a, c, d, index}
					else
						triangles[#triangles + 1] = {a, b, d, index}
						triangles[#triangles + 1] = {b, c, d, index}
					end
				end
			end
		end
	end

	-- a panel is turned around as a whole
	local facing = {}

	for _, t in ipairs(triangles) do
		local a, b, c, out = P[t[1]], P[t[2]], P[t[3]], out_of[t[1]]
		local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
		local vx, vy, vz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
		facing[t[4]] = (
				facing[t[4]] or
				0
			) + (
				uy * vz - uz * vy
			) * out[1] + (
				uz * vx - ux * vz
			) * out[2] + (
				ux * vy - uy * vx
			) * out[3]
	end

	local count = #X
	local made = {
		panels = panels,
		count = count,
		X = ffi.new("double[?]", count),
		Y = ffi.new("double[?]", count),
		shorter = ffi.new("double[?]", count),
		panel = ffi.new("int32_t[?]", count),
		point = ffi.new("int32_t[?]", count),
		triangles = ffi.new("int32_t[?]", #triangles * 3),
		triangle_count = #triangles,
		point_count = 0,
		turned = {},
	}
	local ids = {}

	for i = 1, count do
		local root = find(same, i)

		if not ids[root] then
			ids[root] = made.point_count
			made.point_count = made.point_count + 1
		end

		made.X[i - 1], made.Y[i - 1], made.shorter[i - 1] = X[i], Y[i], shorter[i]
		made.panel[i - 1], made.point[i - 1] = panel_of[i], ids[root]
	end

	made.P = ffi.new("double[?]", made.point_count * 3)

	for root, sum in pairs(weld()) do
		for k = 1, 3 do
			made.P[ids[root] * 3 + k - 1] = sum[k] / sum[4]
		end
	end

	for index in ipairs(panels) do
		made.turned[index] = facing[index] < 0
	end

	for i, t in ipairs(triangles) do
		local o, turned = (i - 1) * 3, facing[t[4]] < 0
		made.triangles[o] = t[1] - 1
		made.triangles[o + 1] = t[turned and 3 or 2] - 1
		made.triangles[o + 2] = t[turned and 2 or 3] - 1
	end

	made.from_seam, made.from_open = ffi.new("double[?]", count), ffi.new("double[?]", count)
	local lines = {}

	for index, panel in ipairs(panels) do
		lines[index] = {seam = {}, open = {}}

		for _, edge in ipairs(panel.edges or {}) do
			if not edge.joined then
				table.insert(lines[index][sewn[edge.key] and "seam" or "open"], edge.curve)
			end
		end
	end

	local function get_nearest(curves, x, y)
		local best = 1

		for _, curve in ipairs(curves) do
			best = min(best, get_squared_distance(curve, x, y, true))
		end

		return sqrt(best)
	end

	for i = 1, count do
		local own, band = lines[panel_of[i]], panels[panel_of[i]].band

		if band then
			made.from_seam[i - 1], made.from_open[i - 1] = Y[i], band.height - Y[i]
		else
			made.from_seam[i - 1] = get_nearest(own.seam, X[i], Y[i])
			made.from_open[i - 1] = get_nearest(own.open, X[i], Y[i])
		end
	end

	return made
end

-- returns a function(panel, x, y) for which triangle of a cloth a place of a panel is in, how much it is of its second and third corner, and
-- how far in it is
local function get_finder(from)
	local by_cell, SIZE = {}, 0.02

	local function key(panel, x, y)
		return panel * 1e6 + floor(x / SIZE + 500) * 1000 + floor(y / SIZE + 100)
	end

	for t = 0, from.triangle_count - 1 do
		local a, b, c = from.triangles[t * 3], from.triangles[t * 3 + 1], from.triangles[t * 3 + 2]
		local X, Y = from.X, from.Y

		for x = floor(min(X[a], X[b], X[c]) / SIZE) - 1, floor(max(X[a], X[b], X[c]) / SIZE) + 1 do
			for y = floor(min(Y[a], Y[b], Y[c]) / SIZE) - 1, floor(max(Y[a], Y[b], Y[c]) / SIZE) + 1 do
				local k = key(from.panel[a], (x + 0.5) * SIZE, (y + 0.5) * SIZE)
				by_cell[k] = by_cell[k] or {}
				table.insert(by_cell[k], t)
			end
		end
	end

	return function(panel, x, y)
		local best, bt, bu, bv = -math.huge, nil, 0, 0

		for _, t in ipairs(by_cell[key(panel, x, y)] or {}) do
			local a, b, c = from.triangles[t * 3], from.triangles[t * 3 + 1], from.triangles[t * 3 + 2]
			local ux, uy = from.X[b] - from.X[a], from.Y[b] - from.Y[a]
			local vx, vy = from.X[c] - from.X[a], from.Y[c] - from.Y[a]
			local px, py = x - from.X[a], y - from.Y[a]
			local area = ux * vy - uy * vx
			local u, v = (px * vy - py * vx) / area, (ux * py - uy * px) / area
			local inside = min(u, v, 1 - u - v)

			if inside > best then best, bt, bu, bv = inside, t, u, v end
		end

		return bt, bu, bv, best
	end
end

-- how many times as long the bands of one cloth are as those of another, by panel. A band is as long as its corners are apart, which is a bit
-- different for each cell
local function get_band_scales(from, to)
	local wide_from, wide_to, scales = {}, {}, {}

	for _, pair in ipairs{{from, wide_from}, {to, wide_to}} do
		for i = 0, pair[1].count - 1 do
			local panel = pair[1].panel[i]
			pair[2][panel] = max(pair[2][panel] or 0, pair[1].X[i])
		end
	end

	for panel, wide in pairs(wide_to) do
		scales[panel] = to.panels[panel].band and wide_from[panel] / wide or 1
	end

	return scales
end

-- the triangle of one cloth that each vertex of another one of the same panels is in: three points of from for each, and how
-- much of each of them
function sewing.Locate(from, to)
	local points, shares = ffi.new("int32_t[?]", to.count * 3), ffi.new("double[?]", to.count * 3)
	local find_triangle, scales = get_finder(from), get_band_scales(from, to)

	for i = 0, to.count - 1 do
		local panel = to.panel[i]
		local bt, bu, bv = find_triangle(panel, to.X[i] * scales[panel], to.Y[i])
		assert(bt, "a place of a panel is not in it")
		-- next to a round edge it is a little outside
		bu, bv = max(bu, 0), max(bv, 0)
		local rest = max(1 - bu - bv, 0)
		local all = bu + bv + rest

		for k = 0, 2 do
			points[i * 3 + k] = from.point[from.triangles[bt * 3 + k]]
		end

		shares[i * 3], shares[i * 3 + 1], shares[i * 3 + 2] = rest / all, bu / all, bv / all
	end

	return points, shares
end

-- puts the points of one cloth where another one of the same panels is
function sewing.Move(from, to)
	local points, shares = sewing.Locate(from, to)
	local met = ffi.new("double[?]", to.point_count)
	ffi.fill(to.P, to.point_count * 24)

	for i = 0, to.count - 1 do
		local point = to.point[i]
		met[point] = met[point] + 1

		for k = i * 3, i * 3 + 2 do
			for c = 0, 2 do
				to.P[point * 3 + c] = to.P[point * 3 + c] + from.P[points[k] * 3 + c] * shares[k]
			end
		end
	end

	for o = 0, to.point_count * 3 - 1 do
		to.P[o] = to.P[o] / met[floor(o / 3)]
	end
end

-- about the same for panels that have another shape than those of from. What is outside of one of those is as far from it as place, see Cut,
-- puts it
function sewing.Adapt(from, to, place)
	local find_triangle, scales = get_finder(from), get_band_scales(from, to)
	local met, P = ffi.new("double[?]", to.point_count), to.P
	ffi.fill(P, to.point_count * 24)

	local function find_nearest(panel, x, y)
		local nearest, best = math.huge, nil

		for i = 0, from.count - 1 do
			if from.panel[i] == panel then
				local squared = (from.X[i] - x) ^ 2 + (from.Y[i] - y) ^ 2

				if squared < nearest then nearest, best = squared, i end
			end
		end

		return best
	end

	for i = 0, to.count - 1 do
		local panel, o = to.panel[i], to.point[i] * 3
		local x, y = to.X[i] * scales[panel], to.Y[i]
		local bt, bu, bv, inside = find_triangle(panel, x, y)
		local fx, fy, px, py, pz = 0, 0, 0, 0, 0

		if bt then
			bu, bv = max(bu, 0), max(bv, 0)
			local rest = max(1 - bu - bv, 0)
			local all = bu + bv + rest

			for k = 0, 2 do
				local corner = from.triangles[bt * 3 + k]
				local share, q = (k == 0 and rest or k == 1 and bu or bv) / all, from.point[corner] * 3
				fx, fy = fx + from.X[corner] * share, fy + from.Y[corner] * share
				px, py, pz = px + from.P[q] * share, py + from.P[q + 1] * share, pz + from.P[q + 2] * share
			end
		else
			local corner = find_nearest(panel, x, y)
			local q = from.point[corner] * 3
			fx, fy, px, py, pz, inside = from.X[corner], from.Y[corner], from.P[q], from.P[q + 1], from.P[q + 2], -1
		end

		if inside < 0 and not to.panels[panel].band then
			local a, b = place(to.panels[panel], x, y), place(to.panels[panel], fx, fy)
			px, py, pz = px + a[1] - b[1], py + a[2] - b[2], pz + a[3] - b[3]
		end

		met[to.point[i]] = met[to.point[i]] + 1
		P[o], P[o + 1], P[o + 2] = P[o] + px, P[o + 1] + py, P[o + 2] + pz
	end

	for o = 0, to.point_count * 3 - 1 do
		P[o] = P[o] / met[floor(o / 3)]
	end
end

-- a line drawn on a panel, or one of its edges, with places close to each other. line: {points} or {edge}
function sewing.GetLine(data, line)
	local points = line.points

	if line.edge then
		for _, panel in ipairs(data.panels) do
			for _, edge in ipairs(panel.name == line.panel and panel.edges or {}) do
				if edge.name == line.edge then points = edge.points end
			end
		end
	end

	if not points then error("there is no line on " .. tostring(line.panel), 0) end

	local out = {}

	for i, b in ipairs(get_curve(points)) do
		local a = out[#out] or b
		local count = max(math.ceil(sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2) / 0.005), 1)

		for k = i == 1 and count or 1, count do
			out[#out + 1] = {a[1] + (b[1] - a[1]) * k / count, a[2] + (b[2] - a[2]) * k / count}
		end
	end

	return out
end

function sewing.GetDistance(line, x, y)
	return sqrt(get_squared_distance(line, x, y, true))
end

-- places on a cloth by where they are in its panels. Returns At(name, side, x, y, lift): {x, y, z, nx, ny, nz, is_off = where there is no
-- cloth} and the vertex it is next to, and GetAlong(name, degrees) for how far along a band the place is that is in that direction,
-- 0 is in front and more is to the right
function sewing.GetSurface(cloth)
	local find_triangle = get_finder(cloth)
	local P, point, triangles = cloth.P, cloth.point, cloth.triangles
	local N = ffi.new("double[?]", cloth.point_count * 3)
	local index_of = {}

	for i, panel in ipairs(cloth.panels) do
		index_of[panel.name .. panel.side] = i
	end

	for t = 0, cloth.triangle_count - 1 do
		local a, b, c = point[triangles[t * 3]] * 3,
		point[triangles[t * 3 + 1]] * 3,
		point[triangles[t * 3 + 2]] * 3
		local ux, uy, uz = P[b] - P[a], P[b + 1] - P[a + 1], P[b + 2] - P[a + 2]
		local vx, vy, vz = P[c] - P[a], P[c + 1] - P[a + 1], P[c + 2] - P[a + 2]
		local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

		for _, o in ipairs{a, b, c} do
			N[o], N[o + 1], N[o + 2] = N[o] + nx, N[o + 1] + ny, N[o + 2] + nz
		end
	end

	for i = 0, cloth.point_count - 1 do
		local o = i * 3
		local length = max(sqrt(N[o] ^ 2 + N[o + 1] ^ 2 + N[o + 2] ^ 2), 1e-12)
		N[o], N[o + 1], N[o + 2] = N[o] / length, N[o + 1] / length, N[o + 2] / length
	end

	local self = {}

	-- a panel that there are two of has a side, others are the same for both
	function self.GetPanel(name, side)
		return index_of[name .. side] or
			index_of[name .. 0] or
			error("there is no panel " .. tostring(name), 0)
	end

	function self.At(name, side, x, y, lift)
		local t, u, v, inside = find_triangle(self.GetPanel(name, side), x, y)

		if not t then return {0, 0, 0, 0, 1, 0, is_off = true} end

		u, v = max(u, 0), max(v, 0)
		local rest = max(1 - u - v, 0)
		local all = u + v + rest
		local out = {0, 0, 0, 0, 0, 0, is_off = inside < -0.5}

		for k, share in ipairs{rest / all, u / all, v / all} do
			local o = point[triangles[t * 3 + k - 1]] * 3

			for n = 0, 2 do
				out[n + 1] = out[n + 1] + P[o + n] * share
				out[n + 4] = out[n + 4] + N[o + n] * share
			end
		end

		local length = max(sqrt(out[4] ^ 2 + out[5] ^ 2 + out[6] ^ 2), 1e-12)

		for n = 1, 3 do
			out[n + 3] = out[n + 3] / length
			out[n] = out[n] + out[n + 3] * lift
		end

		return out, triangles[t * 3]
	end

	function self.GetAlong(name, degrees)
		local index = self.GetPanel(name, 0)
		local cx, cz, count = 0, 0, 0

		for i = 0, cloth.count - 1 do
			if cloth.panel[i] == index then
				cx, cz, count = cx + P[point[i] * 3], cz + P[point[i] * 3 + 2], count + 1
			end
		end

		cx, cz = cx / count, cz / count
		local x, z = math.cos(math.rad(degrees)), math.sin(math.rad(degrees))
		local best, along = -math.huge, 0

		for i = 0, cloth.count - 1 do
			if cloth.panel[i] == index then
				local dx, dz = P[point[i] * 3] - cx, P[point[i] * 3 + 2] - cz
				local same = (dx * x + dz * z) / sqrt(dx * dx + dz * dz)

				if same > best then best, along = same, cloth.X[i] end
			end
		end

		return along
	end

	return self
end

return sewing
