local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local forge = {}
local sqrt, abs, cos, sin, pi = math.sqrt, math.abs, math.cos, math.sin, math.pi
forge.TILE = 0.4

-- shapes are drawn as {along the blade, across it} with the height off its flat side, which is -z, x and y of the weapon
local function get_uv(along, width, height, nw, nh)
	return along / forge.TILE, (abs(nh) >= abs(nw) and width or height) / forge.TILE
end

function forge.Face(mesh, points, inside, uv)
	local nx, ny, nz = 0, 0, 0
	local count = #points

	for i = 1, count do
		local a, b = points[i], points[i % count + 1]
		nx = nx + (a[2] - b[2]) * (a[3] + b[3])
		ny = ny + (a[3] - b[3]) * (a[1] + b[1])
		nz = nz + (a[1] - b[1]) * (a[2] + b[2])
	end

	if nx * nx + ny * ny + nz * nz < 1e-18 then return end

	local p = points[1]
	local flip = nx * (p[1] - inside[1]) + ny * (p[2] - inside[2]) + nz * (p[3] - inside[3]) < 0

	if flip then nx, ny, nz = -nx, -ny, -nz end

	local first

	for i = 1, count do
		local q = points[flip and count + 1 - i or i]
		local u, v

		if uv then
			u, v = uv(q[1], q[2], q[3])
		else
			u, v = get_uv(q[1], q[2], q[3], ny, nz)
		end

		local index = mesh:Vertex(q[2], q[3], -q[1], ny, nz, -nx, u, v)
		first = first or index
	end

	-- turning along, across and height into -z, x and y mirrors the winding
	for i = 1, count - 2 do
		mesh:Triangle(first, first + i + 1, first + i)
	end
end

function forge.Loft(mesh, stations, uv)
	local sides = #stations[1].ring
	local centers = {}

	for i, station in ipairs(stations) do
		local w, h = 0, 0

		for _, p in ipairs(station.ring) do
			w, h = w + p[1] / sides, h + p[2] / sides
		end

		centers[i] = {station.along, w, h}
	end

	local function point(station, k)
		local p = station.ring[k]
		return {station.along + (p[3] or 0), p[1], p[2]}
	end

	for i = 1, #stations - 1 do
		local a, b = stations[i], stations[i + 1]
		local inside = {
			(
				centers[i][1] + centers[i + 1][1]
			) / 2,
			(
				centers[i][2] + centers[i + 1][2]
			) / 2,
			(
				centers[i][3] + centers[i + 1][3]
			) / 2,
		}

		for k = 1, sides do
			local n = k % sides + 1
			forge.Face(mesh, {point(a, k), point(a, n), point(b, n), point(b, k)}, inside, uv)
		end
	end

	for _, i in ipairs{1, #stations} do
		local cap = {}

		for k = 1, sides do
			cap[k] = point(stations[i], k)
		end

		forge.Face(mesh, cap, centers[i == 1 and 2 or i - 1], uv)
	end
end

function forge.Ring(sides, width, height, turn, w, h)
	local ring = {}

	for i = 1, sides do
		local angle = (i - 1) / sides * pi * 2 + (turn or 0)
		ring[i] = {(w or 0) + cos(angle) * width, (h or 0) + sin(angle) * height}
	end

	return ring
end

-- a bar with a flat shaded round or faceted section along points of {along, across, height, width radius, height radius}
function forge.Rod(mesh, points, sides, turn, uv)
	local stations = {}

	for i, p in ipairs(points) do
		stations[i] = {
			along = p[1],
			ring = forge.Ring(sides, p[4], p[5] or p[4], turn or pi / sides, p[2], p[3]),
		}
	end

	forge.Loft(mesh, stations, uv)
end

local function get_inset(ring, points, get_bevel)
	local count = #ring
	local inset = {}

	for i = 1, count do
		local previous, current, following = points[ring[(i - 2) % count + 1]], points[ring[i]], points[ring[i % count + 1]]
		local ax, ay = current[1] - previous[1], current[2] - previous[2]
		local bx, by = following[1] - current[1], following[2] - current[2]
		local al, bl = sqrt(ax * ax + ay * ay), sqrt(bx * bx + by * by)
		ax, ay, bx, by = ax / al, ay / al, bx / bl, by / bl
		local da, db = get_bevel(previous, current), get_bevel(current, following)
		-- where the two edges meet once each has moved in by its bevel
		local cross = ax * by - ay * bx

		if abs(cross) < 0.05 then
			inset[i] = {current[1] - ay * da, current[2] + ax * da}
		else
			local px, py = current[1] - ay * da, current[2] + ax * da
			local qx, qy = current[1] - by * db, current[2] + bx * db
			local t = ((qx - px) * by - (qy - py) * bx) / cross
			inset[i] = {px + ax * t, py + ay * t}
		end
	end

	return inset
end

-- a flat piece cut from outlines of {along, across, bevel to the next point}, the first one the shape and the others holes in it
function forge.Plate(mesh, contours, options)
	local half = options.Thickness / 2
	local rim = (options.Edge or options.Thickness) / 2
	local bevel = options.Bevel or 0
	local height = options.Height or 0
	local uv = options.UV
	local bevels = {}

	for _, contour in ipairs(contours) do
		for i, p in ipairs(contour) do
			bevels[p] = bevels[p] or {}
			bevels[p][contour[i % #contour + 1]] = p[3]
			local q = contour[i % #contour + 1]
			bevels[q] = bevels[q] or {}
			bevels[q][p] = p[3]
		end
	end

	local function get_bevel(a, b)
		return bevels[a][b] or bevel
	end

	local points, rings = MeshBuilder.Rings(contours)
	local inset_contours = {}
	local insets = {}

	for r, ring in ipairs(rings) do
		insets[r] = get_inset(ring, points, get_bevel)
		inset_contours[r] = insets[r]
	end

	local face_points, triangles = MeshBuilder.Triangulate(inset_contours)

	for _, side in ipairs{-1, 1} do
		local inside = {0, 0, height - side}

		for _, t in ipairs(triangles) do
			local a, b, c = face_points[t[1]], face_points[t[2]], face_points[t[3]]
			local taper = options.Taper
			forge.Face(
				mesh,
				{
					{
						a[1],
						a[2],
						height + side * half * (
							taper and
							taper(a[1]) or
							1
						),
					},
					{
						b[1],
						b[2],
						height + side * half * (
							taper and
							taper(b[1]) or
							1
						),
					},
					{
						c[1],
						c[2],
						height + side * half * (
							taper and
							taper(c[1]) or
							1
						),
					},
				},
				{a[1], a[2], height},
				uv
			)
		end
	end

	for r, ring in ipairs(rings) do
		local count = #ring
		local inset = insets[r]

		for i = 1, count do
			local j = i % count + 1
			local a, b = points[ring[i]], points[ring[j]]
			local ia, ib = inset[i], inset[j]
			local ta = options.Taper and options.Taper(a[1]) or 1
			local tb = options.Taper and options.Taper(b[1]) or 1
			local dx, dy = b[1] - a[1], b[2] - a[2]
			local length = sqrt(dx * dx + dy * dy)
			local inside = {(a[1] + b[1]) / 2 - dy / length, (a[2] + b[2]) / 2 + dx / length, height}

			if rim > 0 then
				forge.Face(
					mesh,
					{
						{a[1], a[2], height - rim * ta},
						{b[1], b[2], height - rim * tb},
						{b[1], b[2], height + rim * tb},
						{a[1], a[2], height + rim * ta},
					},
					inside,
					uv
				)
			end

			if get_bevel(a, b) > 0 then
				for _, side in ipairs{-1, 1} do
					forge.Face(
						mesh,
						{
							{a[1], a[2], height + side * rim * ta},
							{b[1], b[2], height + side * rim * tb},
							{ib[1], ib[2], height + side * half * tb},
							{ia[1], ia[2], height + side * half * ta},
						},
						{inside[1], inside[2], height - side},
						uv
					)
				end
			end
		end
	end
end

function forge.Mirror(points)
	local out = {}

	for i = #points, 1, -1 do
		out[#out + 1] = {
			points[i][1],
			-points[i][2],
			points[i - 1] and
			points[i - 1][3] or
			points[#points][3],
		}
	end

	return out
end

-- an arc of {along, across} points around a center, for curved blades and guards
function forge.Arc(along, across, radius, from, to, steps, squash)
	local out = {}

	for i = 0, steps do
		local angle = math.rad(from + (to - from) * i / steps)
		out[#out + 1] = {along + cos(angle) * radius, across + sin(angle) * radius * (squash or 1)}
	end

	return out
end

-- a strip along a path of {along, across, half width}, for the lines energy runs in
function forge.Strip(path)
	local left, right = {}, {}

	for i, p in ipairs(path) do
		local a, b = path[math.max(i - 1, 1)], path[math.min(i + 1, #path)]
		local dx, dy = b[1] - a[1], b[2] - a[2]
		local length = sqrt(dx * dx + dy * dy)
		dx, dy = dx / length, dy / length
		left[#left + 1] = {p[1] - dy * p[3], p[2] + dx * p[3]}
		right[#right + 1] = {p[1] + dy * p[3], p[2] - dx * p[3]}
	end

	for i = #left, 1, -1 do
		right[#right + 1] = left[i]
	end

	return right
end

function forge.Curve(a, b, c, steps)
	local out = {}

	for i = 0, steps do
		local t = i / steps
		local s = 1 - t
		out[#out + 1] = {
			s * s * a[1] + 2 * s * t * b[1] + t * t * c[1],
			s * s * a[2] + 2 * s * t * b[2] + t * t * c[2],
		}
	end

	return out
end

function forge.Join(...)
	local out = {}

	for _, points in ipairs{...} do
		for _, p in ipairs(points) do
			out[#out + 1] = p
		end
	end

	return out
end

-- a ring around the blade's axis with a diamond section, from and to in degrees for a part of one
function forge.Torus(mesh, along, radius, section, height, segments, from, to, uv)
	from, to = math.rad(from or 0), math.rad(to or 360)
	local closed = to - from > 6.28

	local function get_section(i)
		local angle = from + (to - from) * i / segments
		local c, s = cos(angle), sin(angle)
		return {
			{along - height, c * radius, s * radius},
			{along, c * (
				radius + section
			), s * (
				radius + section
			)},
			{along + height, c * radius, s * radius},
			{along, c * (
				radius - section
			), s * (
				radius - section
			)},
		},
		{along, c * radius, s * radius}
	end

	for i = 0, segments - 1 do
		local a, center = get_section(i)
		local b, following = get_section(i + 1)
		local inside = {along, (center[2] + following[2]) / 2, (center[3] + following[3]) / 2}

		for k = 1, 4 do
			local n = k % 4 + 1
			forge.Face(mesh, {a[k], a[n], b[n], b[k]}, inside, uv)
		end

		if not closed and i == 0 then forge.Face(mesh, a, following, uv) end

		if not closed and i == segments - 1 then forge.Face(mesh, b, center, uv) end
	end
end

-- a crystal of two points, along a direction in degrees off the blade's axis and around it
function forge.Shard(mesh, along, radius, around, lean, length, width, uv)
	around, lean = math.rad(around), math.rad(lean)
	local rw, rh = cos(around), sin(around)
	local da, dr = cos(lean), sin(lean)
	local axis = {da, rw * dr, rh * dr}
	local out = {-dr, rw * da, rh * da}
	local side = {0, -rh, rw}
	local center = {along, rw * radius, rh * radius}

	local function point(a, o, s)
		return {
			center[1] + axis[1] * a + out[1] * o + side[1] * s,
			center[2] + axis[2] * a + out[2] * o + side[2] * s,
			center[3] + axis[3] * a + out[3] * o + side[3] * s,
		}
	end

	local middle = -length * 0.18
	local ring = {
		point(middle, width * 0.5, 0),
		point(middle, 0, width),
		point(middle, -width * 0.5, 0),
		point(middle, 0, -width),
	}

	for _, tip in ipairs{point(length * 0.5, 0, 0), point(-length * 0.5, 0, 0)} do
		for k = 1, 4 do
			forge.Face(mesh, {ring[k], ring[k % 4 + 1], tip}, center, uv)
		end
	end
end

function forge.Orb(mesh, along, across, height, radius, sides, uv)
	local points = {}
	local steps = math.floor(sides / 2)

	for i = 0, steps do
		local angle = i / steps * pi
		points[#points + 1] = {
			along - cos(angle) * radius,
			across,
			height,
			math.max(sin(angle) * radius, radius * 0.02),
		}
	end

	forge.Rod(mesh, points, sides, nil, uv)
end

-- what is built into this instead of the mesh leans back by slope for each metre across, away from the middle
function forge.Lean(mesh, slope)
	return {
		Vertex = function(_, x, y, z, nx, ny, nz, u, v)
			nx = nx - slope * ny
			local length = sqrt(nx * nx + ny * ny + nz * nz)
			return mesh:Vertex(x, y + x * slope, z, nx / length, ny / length, nz / length, u, v)
		end,
		Triangle = function(_, a, b, c)
			mesh:Triangle(a, b, c)
		end,
	}
end

-- energy runs along u from the grip to the tip, v is across
function forge.FlowUV(from, to)
	return function(along, width, height)
		return (along - from) / (to - from), 0.5 + width * 2
	end
end

return forge
