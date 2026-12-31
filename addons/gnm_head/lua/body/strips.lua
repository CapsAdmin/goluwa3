local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local shape = import("lua/body/shape.lua")
local steps = import("lua/body/garment_steps.lua")
local abs, sqrt, min, max, floor, pi = math.abs, math.sqrt, math.min, math.max, math.floor, math.pi
local cos, sin = math.cos, math.sin
-- what is sewn onto clothes and too thin for a distance field: a waistband with its loops, a fly and buttonholes. Each
-- is a grid of vertices that is laid on the surface of the cloth. shell is that (garments.lua), tile the meters of a
-- texture and detail how fine it is
local strips = {}
-- how far under the surface the sides of a strip go
local SUNK = 0.0015
-- how round an edge is
local ROUND = 0.0012
-- how far from a drawn line the texture blend ends, as in mesh.lua
local SEAM_REACH = 0.03

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function normalize(x, y, z)
	local l = sqrt(x * x + y * y + z * z)

	if l < 1e-12 then return 0, 1, 0 end

	return x / l, y / l, z / l
end

local function gradient(field, x, y, z)
	local e = 0.002
	return normalize(
		field(x + e, y, z) - field(x - e, y, z),
		field(x, y + e, z) - field(x, y - e, z),
		field(x, y, z + e) - field(x, y, z - e)
	)
end

-- a place on the front of a cloth, height above it
local function on_front(shell, y, z, height)
	local field, x = shell.Solid, 0.22

	for _ = 1, 40 do
		x = x - field(x, y, z) * 0.7
	end

	local nx, ny, nz = gradient(field, x, y, z)
	return {x + nx * height, y + ny * height, z + nz * height, nx, ny, nz}
end

-- a place on it at an angle around the trunk, 0 is in front and the right side has more than that
local function around(shell, y, angle, height)
	local field, middle = shell.Solid, shell.Middle(y)
	local c, s, r = cos(angle), sin(angle), 0.26

	for _ = 1, 40 do
		r = r - field(middle + c * r, y, s * r) * 0.7
	end

	local x, z = middle + c * r, s * r
	local nx, ny, nz = gradient(field, x, y, z)
	return {x + nx * height, y + ny * height, z + nz * height, nx, ny, nz}
end

local function subtract(a, b)
	return a[1] - b[1], a[2] - b[2], a[3] - b[3]
end

-- grid[i][j] = {x, y, z, nx, ny, nz}, where the last three are about which way it faces, u, v and blend are those of the
-- texture. closed joins the last column to the first
local function add_grid(mesh, grid, tile, closed)
	local rows, columns = #grid, #grid[1]
	local index = {}

	local function get(i, j)
		if closed then j = (j - 1) % columns + 1 end

		return grid[max(min(i, rows), 1)][max(min(j, columns), 1)]
	end

	for i = 1, rows do
		index[i] = {}

		for j = 1, columns do
			local p = grid[i][j]
			local ux, uy, uz = subtract(get(i + 1, j), get(i - 1, j))
			local vx, vy, vz = subtract(get(i, j + 1), get(i, j - 1))
			local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

			if nx * nx + ny * ny + nz * nz < 1e-20 then nx, ny, nz = p[4], p[5], p[6] end

			if grid.flip then nx, ny, nz = -nx, -ny, -nz end

			if p.keep then nx, ny, nz = p[4], p[5], p[6] end

			index[i][j] = mesh:Vertex(p[1], p[2], p[3], nx, ny, nz, p.u / tile, p.v / tile)
			mesh:SetVertexTextureBlend(index[i][j], p.blend or 0)
		end
	end

	for i = 1, rows - 1 do
		for j = 1, closed and columns or columns - 1 do
			local a, b, c, d = index[i][j], index[i + 1][j], index[i + 1][j % columns + 1], index[i][j % columns + 1]

			if grid.flip then mesh:Quad(a, d, c, b) else mesh:Quad(a, b, c, d) end
		end
	end
end

-- which way a grid has to be turned for its faces to look outward, from what its places say
local function face_out(grid)
	local i, j = floor(#grid / 2), floor(#grid[1] / 2)
	local ux, uy, uz = subtract(grid[i + 1][j], grid[i][j])
	-- the first row can be all in one place, as in a disc
	local vx, vy, vz = subtract(grid[i + 1][j + 1], grid[i + 1][j])
	local p = grid[i][j]
	grid.flip = (
			uy * vz - uz * vy
		) * p[4] + (
			uz * vx - ux * vz
		) * p[5] + (
			ux * vy - uy * vx
		) * p[6] < 0
	return grid
end

-- steps along a length with a round edge at both ends: {how far along it is, how much of the height it has}, where less than
-- 0 is under the surface. open leaves the edges out
local function get_steps(length, count, open)
	local out = {}

	if not open then
		out[1], out[2], out[3] = {0, -1}, {0, 0.55}, {ROUND * 0.35, 0.88}
	end

	for i = 0, count do
		out[#out + 1] = {open and length * i / count or ROUND + (length - ROUND * 2) * i / count, 1}
	end

	if not open then
		out[#out + 1], out[#out + 2], out[#out + 3] = {length - ROUND * 0.35, 0.88}, {length, 0.55}, {length, -1}
	end

	return out
end

-- a strip of cloth: get(along, across, height) is a place on it
local function add_strip(mesh, long, wide, thickness, tile, get)
	local grid = {}

	for i, step in ipairs(long) do
		grid[i] = {}

		for j, side in ipairs(wide) do
			local share = min(step[2], side[2])
			grid[i][j] = get(step[1], side[1], share < 0 and -SUNK or share * thickness)
		end
	end

	add_grid(mesh, face_out(grid), tile)
end

local function get_count(amount, detail)
	return max(floor(amount * detail + 0.5), 2)
end

-- how far around a trunk the cloth goes, for the angles of a place. It is a table of the length up to each
local function measure(shell, y)
	local COUNT = 96
	local lengths, last = {[0] = 0}, around(shell, y, 0, 0)

	for i = 1, COUNT do
		local p = around(shell, y, i / COUNT * 2 * pi, 0)
		local x, _, z = subtract(p, last)
		lengths[i] = lengths[i - 1] + sqrt(x * x + z * z)
		last = p
	end

	local whole = lengths[COUNT]
	return function(length)
		local turns = floor(length / whole)
		length = length - turns * whole
		local i = 0

		while i < COUNT - 1 and lengths[i + 1] < length do
			i = i + 1
		end

		return (
				i + (
					length - lengths[i]
				) / (
					lengths[i + 1] - lengths[i]
				) + turns * COUNT
			) / COUNT * 2 * pi
	end,
	whole
end

-- a band around the trunk, its left end lies over the right one in front and goes past the middle by lap
function strips.band(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local bottom, thickness, lap = data.y - data.height / 2, data.thickness, data.lap
	local get_angle, whole = measure(shell, data.y)
	local under = lap * 0.4
	local length = whole + lap + under

	add_strip(
		mesh,
		get_steps(length, get_count(130, detail)),
		get_steps(data.height, get_count(3, detail)),
		thickness,
		tile,
		function(along, across, height)
			-- the end that is on top is the first one
			if height > 0 then
				height = height + thickness * (
						1 - smoothstep(lap + under + 0.01, lap + under + 0.05, along)
					)
			end

			local p = around(shell, bottom + across, get_angle(lap - along), height)
			p.u, p.v = along, across
			return p
		end
	)

	return mesh
end

-- straps that stand off the band, the same on both sides. places are lists with the degrees around the trunk
function strips.loops(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local low, high, half = data.y - data.height / 2, data.y + data.height / 2, data.width / 2
	local thickness, lift = data.thickness, data.lift
	-- up along it: height, and how much of the lift it has
	local path = {
		{low, -0.4},
		{low + 0.001, 0.25},
		{low + 0.004, 0.75},
		{low + 0.009, 1},
		{(
			low + high
		) / 2, 1},
		{high - 0.007, 1},
		{high - 0.002, 0.85},
		{high, 0.5},
		{high + 0.0005, -0.2},
	}
	-- around it: to the side, and how much of the thickness
	local section = {{-1, 0}, {-1, 0.6}, {-0.85, 1}, {0.85, 1}, {1, 0.6}, {1, 0}}

	for _, side in ipairs{1, -1} do
		for _, place in ipairs(data.places) do
			local degrees = place[1]

			if side == 1 or degrees > 0 and degrees < 180 then
				local angle, grid = math.rad(degrees) * side, {}
				local tx, tz = -sin(angle), cos(angle)

				for i, step in ipairs(path) do
					grid[i] = {}
					local p = around(shell, step[1], angle, 0)

					for j, corner in ipairs(section) do
						local height = lift * step[2] + thickness * corner[2]
						grid[i][j] = {
							p[1] + p[4] * height + tx * half * corner[1],
							p[2] + p[5] * height,
							p[3] + p[6] * height + tz * half * corner[1],
							p[4],
							p[5],
							p[6],
							u = half * corner[1],
							v = step[1],
						}
					end
				end

				-- the middle of a section is on the outside
				add_grid(mesh, face_out(grid), tile, true)
			end
		end
	end

	return mesh
end

-- the fold that hides the zip: the left side lies over the right one a bit past the middle, and is sewn on along a line that
-- turns to the middle at the bottom
function strips.fly(data, shell, tile, detail, weave)
	local mesh = MeshBuilder.New()
	local top, bottom, width, lap = data.top, data.bottom, data.width, data.lap
	local curve = min(width * 1.6, (top - bottom) * 0.8)
	-- the weave goes on into that of the cloth it is on, which is the other way around past the middle
	local middle_u = weave and
		select(1, weave("leg_front_left", on_front(shell, top, -1e-4, 0)[1], top, -1e-4))
	-- places across it from the seam: how far to the outside, how thick it is. Then come those up to the free edge
	local OUTSIDE = {
		{0.014, 0},
		{0.009, 0.15},
		{0.004, 0.4},
		{0, 0.45},
		{-0.004, 0.6},
		{-0.009, 0.8},
	}
	local rows, columns = get_count(30, detail), get_count(4, detail)
	local grid = {}

	local function get_place(y, z, height, blend)
		local p = on_front(shell, y, z, height)

		if weave then
			local u, v = weave("leg_front_left", p[1], y, -abs(z))
			p.u, p.v = z > 0 and middle_u * 2 - u or u, v
		else
			p.u, p.v = z, y
		end

		p.blend = blend
		return p
	end

	for i = 0, rows do
		local t = i / rows
		-- along the seam: straight down, then a quarter of an ellipse to the middle
		local straight = (top - bottom - curve) / (top - bottom - curve + (curve + width) * 0.79)
		local y, z, out_y, out_z

		if t < straight then
			y, z, out_y, out_z = top + (bottom + curve - top) * t / straight, -width, 0, -1
		else
			local angle = (t - straight) / (1 - straight) * pi / 2
			y, z = bottom + curve - curve * sin(angle), -width * cos(angle)
			out_y, out_z = normalize(-sin(angle) / curve, -cos(angle) / width, 0)
		end

		-- the free edge, from there to the seam is less and less level
		local edge_y, edge_z = top + (bottom + 0.012 - top) * t, lap
		local row = {}

		for k, place in ipairs(OUTSIDE) do
			local out = place[1]
			row[k] = get_place(
				y + out_y * out,
				min(z + out_z * out, lap),
				place[2] * data.thickness + (k == 1 and -0.0008 or 0.0002),
				max(1 - abs(out) / SEAM_REACH, 0)
			)
		end

		local last = OUTSIDE[#OUTSIDE][1]
		local from_y, from_z = y + out_y * last, z + out_z * last

		for k = 1, columns do
			local share = k / columns
			local to_y, to_z = from_y + (edge_y - from_y) * share, from_z + (edge_z - from_z) * share
			local away = sqrt((to_y - y) ^ 2 + (to_z - z) ^ 2)
			row[#row + 1] = get_place(to_y, to_z, data.thickness * (0.8 + 0.2 * share), max(1 - away / SEAM_REACH, 0))
		end

		row[#row + 1] = get_place(edge_y, edge_z + 0.0006, -SUNK, 0)
		grid[i + 1] = row
	end

	add_grid(mesh, face_out(grid), tile)
	return mesh
end

-- places on a shell for two numbers, height above it: a height, and how far to the side it is in front and behind, or how
-- far forward from the line down the outside or the inside of a leg
local ON = {
	front = on_front,
	back = function(shell, y, z, height)
		local field, x = shell.Solid, -0.26

		for _ = 1, 40 do
			x = x + field(x, y, z) * 0.7
		end

		local nx, ny, nz = gradient(field, x, y, z)
		return {x + nx * height, y + ny * height, z + nz * height, nx, ny, nz}
	end,
}

local function on_side(outward)
	return function(shell, y, forward, height, side)
		local field, J = shell.Solid, shell.Body.Joints
		local from, to = J.hip, J.knee

		if y < J.knee[2] then from, to = J.knee, J.ankle end

		local down = max((from[2] - y) / (from[2] - to[2]), 0)
		local x = from[1] + (to[1] - from[1]) * down + forward
		local z = from[3] + (to[3] - from[3]) * down

		for _ = 1, 40 do
			z = max(z - field(x, y, z * side) * 0.7, 0)
		end

		if outward < 0 then
			-- from there through the leg
			z = z - 0.04

			for _ = 1, 40 do
				z = max(z + field(x, y, z * side) * 0.7, 0)
			end
		end

		local nx, ny, nz = gradient(field, x, y, z * side)
		return {
			x + nx * height,
			y + ny * height,
			z * side + nz * height,
			nx,
			ny,
			nz,
			-- there is no cloth, as under its lower end
			is_off = abs(field(x, y, z * side)) > 0.002,
		}
	end
end

ON.outside, ON.inside = on_side(1), on_side(-1)

-- places close to each other on a line that is bent through points
local function get_curve(points)
	local line = {}

	for i = 1, #points - 1 do
		local a, b, c, d = points[i - 1] or points[i], points[i], points[i + 1], points[i + 2] or points[i + 1]
		local COUNT = 12

		for k = i == 1 and 0 or 1, COUNT do
			local t = k / COUNT
			local at = {}

			for n = 1, 2 do
				at[n] = 0.5 * (
						2 * b[n] + (
							c[n] - a[n]
						) * t + (
							2 * a[n] - 5 * b[n] + 4 * c[n] - d[n]
						) * t * t + (
							3 * b[n] - a[n] - 3 * c[n] + d[n]
						) * t * t * t
					)
			end

			line[#line + 1] = at
		end
	end

	return line
end

-- the same on one that is straight from point to point
local function get_straight(points)
	local line = {points[1]}

	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local COUNT = 12

		for k = 1, COUNT do
			local t = k / COUNT
			line[#line + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t}
		end
	end

	return line
end

-- a line as far to the side of another everywhere
function strips.GetBeside(line, distance)
	local out = {}

	for i, at in ipairs(line) do
		local before, after = line[max(i - 1, 1)], line[min(i + 1, #line)]
		local dy, dz = normalize(after[1] - before[1], after[2] - before[2], 0)
		out[i] = {at[1] - dz * distance, at[2] + dy * distance}
	end

	return out
end

-- threads one after the other along a line, on both sides of the body. points are {height, side or forward}, the line is
-- bent through them. lines, instead of points, are several of such lists that have corners, as around a pocket
function strips.stitches(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	-- on the panels of sewn cloth, lines are {panel, line} then
	local surface = data.on == "panels" and shell.GetSurface(data.sewn, detail) or nil
	local place = surface or ON[data.on] or error("stitches are not on " .. tostring(data.on), 0)
	local on_leg = data.on == "outside" or data.on == "inside"
	local lines = {}

	if surface then
		lines = data.lines
	elseif data.lines then
		for i, points in ipairs(data.lines) do
			lines[i] = get_straight(points)
		end
	else
		local line = get_curve(data.points)

		for row = 1, data.rows do
			lines[row] = strips.GetBeside(line, (row - 1) * data.apart)
		end
	end

	-- far away several of them are one
	local step = (data.length + data.gap) / detail
	local share = data.length / (data.length + data.gap)
	local half, high = data.thickness / 2, data.thickness * 0.45
	local ACROSS = {{-1, -0.8}, {-0.6, 0.7}, {0.6, 0.7}, {1, -0.8}}
	local ALONG = {{0, 0}, {0.18, 1}, {0.82, 1}, {1, 0}}
	-- cloth that is bent or moved for a build would close over them otherwise
	local lift = data.lift + 0.0006

	for _, side in ipairs(data.mirror and {1, -1} or {1}) do
		for _, line in ipairs(lines) do
			local places, lengths = {}, {0}
			local panel, over = surface and line[1], surface and line.lift or 0

			if surface then
				-- one that is only on one side
				line = line.side and line.side ~= side and {} or line[2]
			end

			for i, at in ipairs(line) do
				local y, across = at[1], at[2]
				local p = surface and
					surface.At(panel, side, at[1], at[2], lift + over) or
					on_leg and
					place(shell, y, across, lift, side)
					or
					place(shell, y, across * side, lift)

				if not on_leg and not surface then
					-- past the side of the body there is no cloth
					p.is_off = abs(shell.Solid(p[1] - p[4] * lift, p[2] - p[5] * lift, p[3] - p[6] * lift)) > 0.002
				end

				places[i] = p

				if i > 1 then
					local x, y, z = subtract(p, places[i - 1])
					lengths[i] = lengths[i - 1] + sqrt(x * x + y * y + z * z)
				end
			end

			-- it ends where the cloth does
			for i = 1, #places do
				local p = places[i]
				p.is_off = p.is_off or not surface and shell.Cut(p[1], p[2], p[3]) > -0.002
			end

			local segment = 1

			local function get(at)
				while segment < #places - 1 and lengths[segment + 1] < at do
					segment = segment + 1
				end

				while segment > 1 and lengths[segment] > at do
					segment = segment - 1
				end

				local a, b = places[segment], places[segment + 1]
				local t = (at - lengths[segment]) / max(lengths[segment + 1] - lengths[segment], 1e-9)
				local out = {}

				for n = 1, 6 do
					out[n] = a[n] + (b[n] - a[n]) * t
				end

				return out, b[1] - a[1], b[2] - a[2], b[3] - a[3], a.is_off or b.is_off
			end

			for i = 0, places[2] and floor(lengths[#lengths] / step) - 1 or -1 do
				local grid = {}

				if select(5, get((i + 0.5 * share) * step)) then goto continue end

				for k, along in ipairs(ALONG) do
					local p, dx, dy, dz = get((i + along[1] * share) * step)
					local nx, ny, nz = normalize(p[4], p[5], p[6])
					local sx, sy, sz = normalize(dy * nz - dz * ny, dz * nx - dx * nz, dx * ny - dy * nx)
					grid[k] = {}

					for n, corner in ipairs(ACROSS) do
						local out, up = corner[1] * half, along[2] == 0 and -high or corner[2] * high
						grid[k][n] = {
							p[1] + sx * out + nx * up,
							p[2] + sy * out + ny * up,
							p[3] + sz * out + nz * up,
							nx + sx * corner[1],
							ny + sy * corner[1],
							nz + sz * corner[1],
							u = out,
							v = along[1] * step,
						}
					end
				end

				grid.flip = false
				local ux, uy, uz = subtract(grid[3][2], grid[2][2])
				local vx, vy, vz = subtract(grid[2][3], grid[2][2])
				local p = get((i + 0.5 * share) * step)
				grid.flip = (
						uy * vz - uz * vy
					) * p[4] + (
						uz * vx - ux * vz
					) * p[5] + (
						ux * vy - uy * vx
					) * p[6] < 0
				add_grid(mesh, grid, tile)

				::continue::
			end
		end
	end

	return mesh
end

-- round buttons with a rim on the panels of sewn cloth
function strips.studs(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local surface = shell.GetSurface(data.sewn, detail)
	-- from the middle out: how far of the radius, how much of the height
	local PROFILE = {
		{0, 0.72},
		{0.35, 0.7},
		{0.62, 0.62},
		{0.72, 0.68},
		{0.82, 1},
		{0.92, 0.95},
		{1, 0.6},
		{0.97, -0.1},
	}
	local around_count = max(floor(28 * detail), 8)

	for _, stud in ipairs(data.studs) do
		local x = stud.degrees and surface.GetAlong(stud.panel, stud.degrees) or stud.at
		local p = surface.At(stud.panel, stud.side or 1, x, stud.y, stud.lift or 0)
		local nx, ny, nz = p[4], p[5], p[6]
		local sx, sy, sz = normalize(nz, 0, -nx)
		local tx, ty, tz = ny * sz - nz * sy, nz * sx - nx * sz, nx * sy - ny * sx
		local grid = {}

		for i = 0, around_count do
			local angle = i / around_count * pi * 2
			local c, s = cos(angle), sin(angle)
			local ax, ay, az = sx * c + tx * s, sy * c + ty * s, sz * c + tz * s
			grid[i + 1] = {}

			for k, at in ipairs(PROFILE) do
				local a, b = PROFILE[max(k - 1, 1)], PROFILE[min(k + 1, #PROFILE)]
				local out, up = -(b[2] - a[2]) * stud.height, (b[1] - a[1]) * stud.radius
				local r, h = at[1] * stud.radius, at[2] * stud.height
				grid[i + 1][k] = {
					p[1] + ax * r + nx * h,
					p[2] + ay * r + ny * h,
					p[3] + az * r + nz * h,
					nx * up + ax * out,
					ny * up + ay * out,
					nz * up + az * out,
					u = c * r,
					v = s * r,
				}
			end
		end

		add_grid(mesh, face_out(grid), tile)
	end

	return mesh
end

-- a bar of thread with a slit in it, level. places are {height, side}
function strips.buttonholes(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local SIDES, COUNT = 6, max(floor(24 * detail / 2) * 2, 8)
	local half, thick = data.width / 2, data.thickness

	for _, place in ipairs(data.places) do
		local grid = {}
		-- on whichever half is there
		local lift = 0

		if shell.Halves then
			lift = place[2] < 0 and shell.Halves.Lift(place[1], -place[2]) or 0
		end

		for i = 0, COUNT do
			local angle = i / COUNT * 2 * pi
			local c, s = cos(angle), sin(angle)
			local z = place[2] + (
					c > 0 and
					1 or
					c < 0 and
					-1 or
					0
				) * (
					half - thick * 1.4
				) + c * thick * 1.4
			local y = place[1] + s * thick * 1.1
			local base = on_front(shell, y, z, lift)
			grid[i + 1] = {}

			for k = 1, SIDES do
				local turn = k / SIDES * 2 * pi
				local out, up = cos(turn) * thick, sin(turn) * thick
				grid[i + 1][k] = {
					base[1] + base[4] * up,
					base[2] + s * out + base[5] * up,
					base[3] + c * out + base[6] * up,
					base[4] * sin(turn),
					base[5] * sin(turn) + s * cos(turn),
					base[6] * sin(turn) + c * cos(turn),
					u = i * 0.002,
					v = k * 0.001,
				}
			end
		end

		add_grid(mesh, face_out(grid), tile, true)
	end

	return mesh
end

-- the surface of a shoe with the edges of its leather, less is what of that is left out
local function get_shoe(shell, less)
	if not shell.Leather then return shell.Solid end

	local solid, relief, sharp = shell.Solid, shell.Relief, less or shell.Sharp
	return function(x, y, z)
		local d = solid(x, y, z)

		-- further away there is none
		if d > 0.028 or d < -0.028 then return d end

		return d + relief(x, y, z) - sharp(x, y, z)
	end
end

-- a place on a shoe, height above it, by how far forward it is and the angle around its middle
local function on_shoe(shell, x, angle, height, field)
	local base = steps.SHOE_MIDDLE
	field = field or get_shoe(shell)
	local middle, c, s, r = shell.Last(1, x), cos(angle), sin(angle), 0.13
	-- past the middle of the body is the other shoe
	local most = s < 0 and (middle - 0.001) / -s or r
	r = min(r, most)

	for _ = 1, 50 do
		r = min(r - field(x, base + c * r, middle + s * r) * 0.7, most)
	end

	local y, z = base + c * r, middle + s * r
	local nx, ny, nz = gradient(field, x, y, z)
	return {x + nx * height, y + ny * height, z + nz * height, nx, ny, nz}
end

-- for a place by how far it is across from the middle of the top
local function across_shoe(shell, x, across, height)
	return on_shoe(shell, x, math.atan2(across, shell.Last(3, x) - steps.SHOE_MIDDLE), height)
end

local function mirror(p, side)
	return {
		p[1],
		p[2],
		p[3] * side,
		p[4],
		p[5],
		(
			p[6] or
			0
		) * side,
		u = p.u,
		v = p.v,
		keep = p.keep,
	}
end

-- a grid on both sides of the body
local function add_both(mesh, grid, tile, closed)
	for side = -1, 1, 2 do
		local own = {}

		for i, row in ipairs(grid) do
			own[i] = {}

			for j, p in ipairs(row) do
				own[i][j] = mirror(p, side)
			end
		end

		add_grid(mesh, face_out(own), tile, closed)
	end
end

-- small dark discs along lines of {angle, how far forward}, each {line, how far apart, which side of it}
function strips.holes(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local RADIUS, IN = 0.0011, 0.0042

	for _, info in ipairs(data.lines) do
		local line, spacing = info[1], info[2] / min(detail, 1)
		local read = shape.Profile(line)
		local last, length = nil, 0
		local COUNT = info[2] > 0 and 400 or -1

		-- the one across a strap
		if info[5] > 0 then
			local STEPS, grid = 16, {}

			for i = 0, STEPS do
				local t = i / STEPS * 2 - 1
				local x = read(1, 0) + info[4] / 2 * info[3]
				local angle = math.atan2(t * info[5] / 2, shell.Last(3, x) - steps.SHOE_MIDDLE)
				x = read(1, math.deg(abs(angle))) + info[4] / 2 * info[3]
				grid[i + 1] = {}

				for k = -1, 1 do
					local p = on_shoe(shell, x + k * 0.0016 * sqrt(max(1 - t * t, 0.02)), angle, 0.0003)
					p.u, p.v = k * 0.002, t * 0.02
					grid[i + 1][k + 2] = p
				end
			end

			add_both(mesh, grid, tile)
		end

		for i = 0, COUNT do
			local degrees = line[1][1] + (line[#line][1] - line[1][1]) * i / COUNT
			local x = read(1, degrees) + IN * info[3]

			for turn = -1, 1, 2 do
				if turn == 1 or degrees > 0 then
					local p

					if turn == 1 then
						p = on_shoe(shell, x, math.rad(degrees), 0.0002)

						if last then
							local dx, dy, dz = subtract(p, last)
							length = length + sqrt(dx * dx + dy * dy + dz * dz)
						end

						last = p
						info.is_next = i == 0 or length >= spacing

						if info.is_next then length = 0 end
					elseif info.was_next then
						p = on_shoe(shell, x, -math.rad(degrees), 0.0002)
					end

					if
						p and
						(
							turn == -1 or
							info.is_next
						)
						and
						shell.Cut(p[1], p[2], p[3]) < -0.004 and
						p[2] > 0.022
					then
						local ax, ay, az = normalize(p[5], -p[4], 0)
						local bx, by, bz = p[5] * az - p[6] * ay, p[6] * ax - p[4] * az, p[4] * ay - p[5] * ax
						local grid = {{}, {}}

						for k = 1, 6 do
							local c, s = cos(k / 6 * 2 * pi) * RADIUS, sin(k / 6 * 2 * pi) * RADIUS
							grid[1][k] = {p[1], p[2], p[3], p[4], p[5], p[6], u = 0, v = 0, keep = true}
							grid[2][k] = {
								p[1] + ax * c + bx * s,
								p[2] + ay * c + by * s,
								p[3] + az * c + bz * s,
								p[4],
								p[5],
								p[6],
								u = c,
								v = s,
								keep = true,
							}
						end

						add_both(mesh, grid, tile, true)
					end
				end
			end

			-- the other side of the first one is itself
			info.was_next = info.is_next
		end
	end

	return mesh
end

-- the edges of the panels of leather on a shoe that have a thickness, each as places in even steps {x, y, z, normal, which way is inside}.
-- spacing is how far apart they are
local function get_edges(shell, spacing)
	local out = {}
	local base = steps.SHOE_MIDDLE

	for _, info in ipairs(shell.Leather or {}) do
		local step, field = info.step, get_shoe(shell, info.under)
		local last = 112
		local paths = {}

		-- {how far forward, angle} along the line, on one side or on both. past is how far behind it
		local function add_line(from, to, past)
			local path = {}
			local COUNT = 260

			for i = 0, COUNT do
				local degrees = from + (to - from) * i / COUNT
				local at = abs(degrees)
				local slope = (info.read(1, at + 2) - info.read(1, at - 2)) / (4 / 57.29578 * 0.05)
				path[i + 1] = {
					info.read(1, at) + info.facing * past * sqrt(1 + slope * slope),
					math.rad(degrees),
				}
			end

			paths[#paths + 1] = path
			return path
		end

		if step.gap > 0 then
			for turn = -1, 1, 2 do
				local function get_angle(x)
					return math.atan2(step.gap, shell.Last(3, x) - base)
				end

				-- where the line meets the edge in the middle
				local x = info.read(1, 0)

				for _ = 1, 8 do
					x = info.read(1, math.deg(get_angle(x)))
				end

				local line = add_line(math.deg(get_angle(x)) * turn, last * turn, 0)
				local path = {}

				for i = 80, 1, -1 do
					local at = x - info.facing * -0.001 * i
					path[#path + 1] = {at, get_angle(at) * turn}
				end

				for _, place in ipairs(line) do
					path[#path + 1] = place
				end

				paths[#paths] = path
			end
		else
			add_line(-last, last, 0)

			if step.width > 0 then add_line(-last, last, step.width) end
		end

		for _, path in ipairs(paths) do
			local run = {}

			local function finish()
				local count = #run

				if count > 8 then
					-- even steps
					local lengths = {0}

					for i = 2, count do
						local dx, dy, dz = subtract(run[i], run[i - 1])
						lengths[i] = lengths[i - 1] + sqrt(dx * dx + dy * dy + dz * dz)
					end

					local wanted, k, places = max(floor(lengths[count] / spacing + 0.5), 4), 1, {}

					for i = 0, wanted do
						local at = lengths[count] * i / wanted

						while k < count - 1 and lengths[k + 1] < at do
							k = k + 1
						end

						local t, a, b = (at - lengths[k]) / max(lengths[k + 1] - lengths[k], 1e-9), run[k], run[k + 1]
						places[i + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t}
					end

					-- a corner is cut round
					for _ = 1, max(floor(0.00002 / spacing ^ 2 + 0.5), 1) do
						local before = {}

						for i, p in ipairs(places) do
							before[i] = {p[1], p[2], p[3]}
						end

						for i = 2, #places - 1 do
							for axis = 1, 3 do
								places[i][axis] = (before[i - 1][axis] + before[i][axis] * 2 + before[i + 1][axis]) / 4
							end
						end
					end

					local vote = 0

					for i, p in ipairs(places) do
						local tx, ty, tz = normalize(subtract(places[min(i + 1, #places)], places[max(i - 1, 1)]))
						p[4], p[5], p[6] = gradient(field, p[1], p[2], p[3])
						p[7], p[8], p[9] = normalize(p[5] * tz - p[6] * ty, p[6] * tx - p[4] * tz, p[4] * ty - p[5] * tx)
						vote = vote + info.get_inside(p[1] + p[7] * 0.003, p[2] + p[8] * 0.003, p[3] + p[9] * 0.003) - info.get_inside(p[1] - p[7] * 0.003, p[2] - p[8] * 0.003, p[3] - p[9] * 0.003)
					end

					places.turn, places.length = vote < 0 and -1 or 1, lengths[count]
					places.field, places.step = field, step
					out[#out + 1] = places
				end

				run = {}
			end

			for _, place in ipairs(path) do
				local p = on_shoe(shell, place[1], place[2], 0, field)

				-- above that is the foot, below it the sole
				if shell.Cut(p[1], p[2], p[3]) > 0 or p[2] < 0.011 then
					finish()
				else
					run[#run + 1] = p
				end
			end

			finish()
		end
	end

	return out
end

-- a place that far inside of one of those edges, and height above what the leather lies on
local function in_leather(edge, i, inside, height)
	local p, field = edge[i], edge.field
	local far = inside * edge.turn
	local x, y, z = p[1] + p[7] * far, p[2] + p[8] * far, p[3] + p[9] * far
	local nx, ny, nz = p[4], p[5], p[6]

	for _ = 1, 4 do
		local d = field(x, y, z) * 0.8
		x, y, z = x - nx * d, y - ny * d, z - nz * d
		nx, ny, nz = gradient(field, x, y, z)
	end

	return {x + nx * height, y + ny * height, z + nz * height, nx, ny, nz}
end

function strips.leather(data, shell, tile, detail)
	local mesh = MeshBuilder.New()

	for _, edge in ipairs(get_edges(shell, 0.0022 / min(detail, 1))) do
		local thick = edge.step.thickness
		local most = edge.step.width > 0 and edge.step.width * 0.45 or 0.0105
		-- {how far in, height, if it faces as what is below}: the edge that was cut, a little round, the top, and down into the solid, which is as high there
		local rows = {
			{0, -0.0004},
			{0, thick * 0.7},
			{thick * 0.12, thick * 0.9},
			{thick * 0.4, thick, true},
			{0.0035, thick, true},
			{most * 0.68, thick, true},
			{most, thick - 0.0006, true},
		}
		local grid = {}

		for k, row in ipairs(rows) do
			grid[k] = {}

			for i = 1, #edge do
				local p = in_leather(edge, i, row[1], row[2])
				p.u, p.v, p.keep = edge.length * (i - 1) / (#edge - 1), row[1], row[3]

				-- the cut itself faces away from the leather
				if k <= 2 then
					local n = edge[i]
					local far, up = -edge.turn, k == 2 and 0.45 or 0
					p[4], p[5], p[6] = normalize(n[7] * far + p[4] * up, n[8] * far + p[5] * up, n[9] * far + p[6] * up)
					p.keep = true
				elseif k == 3 then
					local n = edge[i]
					local far = -edge.turn * 0.6
					p[4], p[5], p[6] = normalize(n[7] * far + p[4], n[8] * far + p[5], n[9] * far + p[6])
					p.keep = true
				end

				grid[k][i] = p
			end
		end

		add_both(mesh, grid, tile)
	end

	return mesh
end

function strips.leather_threads(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local LENGTH, APART, HALF = 0.0022, 0.0031, 0.00033

	-- too small to be seen from further away
	if detail < 0.6 then return mesh end

	for _, edge in ipairs(get_edges(shell, APART)) do
		local inside, height = edge.step.thread, edge.step.thickness

		for i = 1, inside > 0 and #edge - 1 or 0 do
			local a, b = in_leather(edge, i, inside, height), in_leather(edge, i + 1, inside, height)
			local tx, ty, tz = subtract(b, a)
			local sx, sy, sz = normalize(ty * a[6] - tz * a[5], tz * a[4] - tx * a[6], tx * a[5] - ty * a[4])
			local grid = {}

			for k = 0, 3 do
				local t = k / 3
				local along = (0.5 + (t - 0.5) * LENGTH / APART)
				-- its ends go down into the holes
				local up = (k == 0 or k == 3) and -HALF or HALF * 0.5
				grid[k + 1] = {}

				for j = -1, 1 do
					local rise = up + (j == 0 and HALF or -HALF * 0.6)
					grid[k + 1][j + 2] = {
						a[1] + tx * along + sx * j * HALF + a[4] * rise,
						a[2] + ty * along + sy * j * HALF + a[5] * rise,
						a[3] + tz * along + sz * j * HALF + a[6] * rise,
						a[4],
						a[5],
						a[6],
						u = t * LENGTH,
						v = j * HALF,
					}
				end
			end

			add_both(mesh, grid, tile)
		end
	end

	return mesh
end

-- a round edge along the opening of a shoe, by how high that is {how far forward, height}
function strips.mouth(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local field, read = shell.Solid, shape.Profile(data.stations)
	-- it has tight corners at the instep, which it would cut across with fewer
	local COUNT, SIDES, HALF = max(get_count(64, detail), 44), detail < 0.6 and 4 or 7, 0.0021
	local FINE = 180
	local mx, mz = -0.04, shell.Last(1, -0.04)
	local fine, places, grid = {}, {}, {}

	for i = 1, FINE do
		local angle = i / FINE * 2 * pi
		local c, s = cos(angle), sin(angle)

		local function is_inside(r)
			local x = mx + c * r
			return field(x, read(1, x), mz + s * r) < 0
		end

		-- where it first comes out of the leather, as it is steep in front
		local r, far = 0.01, 0.15

		for step = 0.012, 0.15, 0.002 do
			if not is_inside(step) then
				far = step

				break
			end

			r = step
		end

		for _ = 1, 12 do
			local half = (r + far) / 2

			if is_inside(half) then r = half else far = half end
		end

		local x, z = mx + c * r, mz + s * r
		fine[i] = {x, read(1, x), z}
	end

	-- even steps along it
	local lengths = {[0] = 0}

	for i = 1, FINE do
		local a, b = fine[i], fine[i % FINE + 1]
		lengths[i] = lengths[i - 1] + sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
	end

	do
		local k = 1

		for i = 1, COUNT do
			local wanted = lengths[FINE] * (i - 1) / COUNT

			while lengths[k] < wanted do
				k = k + 1
			end

			local a, b = fine[k], fine[k % FINE + 1]
			local t = (wanted - lengths[k - 1]) / (lengths[k] - lengths[k - 1])
			places[i] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t}
		end
	end

	for i, p in ipairs(places) do
		local tx, ty, tz = normalize(subtract(places[i % COUNT + 1], places[(i - 2) % COUNT + 1]))
		local nx, ny, nz = gradient(field, p[1], p[2], p[3])
		local ux, uy, uz = normalize(ty * nz - tz * ny, tz * nx - tx * nz, tx * ny - ty * nx)
		grid[i] = {}

		for k = 1, SIDES do
			-- its outside goes on into the leather
			local c, s = cos(k / SIDES * 2 * pi), sin(k / SIDES * 2 * pi)
			local out = c * HALF - HALF * 0.65
			grid[i][k] = {
				p[1] + nx * out + ux * s * HALF,
				p[2] + ny * out + uy * s * HALF,
				p[3] + nz * out + uz * s * HALF,
				nx * c + ux * s,
				ny * c + uy * s,
				nz * c + uz * s,
				u = k * 0.002,
				v = i * 0.004,
			}
		end
	end

	grid[COUNT + 1] = grid[1]
	add_both(mesh, grid, tile, true)
	return mesh
end

-- a sole with a heel under a shoe, along its outline
function strips.soles(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local outline = shell.Outline
	local mx, mz = 0.035, shell.Last(1, 0.035)
	local COUNT = get_count(72, detail)
	local fine, lengths = {}, {[0] = 0}

	-- even steps along it
	for i = 0, 360 do
		local c, s, r = cos(i / 180 * pi), sin(i / 180 * pi), 0.22

		for _ = 1, 60 do
			r = r - (outline(mx + c * r, mz + s * r) - data.welt) * 0.8
		end

		fine[i] = {mx + c * r, mz + s * r}

		if i > 0 then
			lengths[i] = lengths[i - 1] + sqrt((fine[i][1] - fine[i - 1][1]) ^ 2 + (fine[i][2] - fine[i - 1][2]) ^ 2)
		end
	end

	local function get_ring(points)
		local ring = {}

		for i, at in ipairs(points) do
			local a, b = points[(i - 2) % #points + 1], points[i % #points + 1]
			local dx, dz = b[1] - a[1], b[2] - a[2]
			local l = sqrt(dx * dx + dz * dz)
			ring[i] = {at[1], at[2], dz / l, -dx / l}
		end

		return ring
	end

	local around = {}

	do
		local k = 0

		for i = 1, COUNT do
			local wanted = lengths[360] * (i - 1) / COUNT

			while lengths[k + 1] < wanted do
				k = k + 1
			end

			local t = (wanted - lengths[k]) / (lengths[k + 1] - lengths[k])
			around[i] = {
				fine[k][1] + (
					fine[k + 1][1] - fine[k][1]
				) * t,
				fine[k][2] + (
					fine[k + 1][2] - fine[k][2]
				) * t,
			}
		end
	end

	local ball, back = data.height[1], data.height[2]

	-- the tip is a bit off the ground
	local function get_top(x)
		return back + (
				ball - back
			) * smoothstep(-0.05, 0.075, x) + 0.004 * smoothstep(0.1, 0.19, x)
	end

	local function get_bottom(x)
		return max(get_top(x) - data.thickness, 0.004 * smoothstep(0.1, 0.19, x))
	end

	-- rows are {how far out, height at a place, how much it faces up}
	local function add_rows(ring, rows)
		local grid = {}

		for i, row in ipairs(rows) do
			grid[i] = {}

			for j, at in ipairs(ring) do
				grid[i][j] = {
					at[1] + at[3] * row[1],
					row[2](at[1]),
					at[2] + at[4] * row[1],
					at[3],
					row[3],
					at[4],
					u = j * 0.004,
					v = i * 0.004,
				}
			end
		end

		add_both(mesh, grid, tile, true)
	end

	local function up(get, more)
		return function(x)
			return get(x) + more
		end
	end

	local ring = get_ring(around)
	add_rows(
		ring,
		{
			{-0.0012, get_bottom, -0.4},
			{0, up(get_bottom, 0.0012), 0},
			{0, up(get_top, -0.0055), 0},
			{-0.001, up(get_top, -0.0045), 0},
			{0, up(get_top, -0.0035), 0},
			{0, up(get_top, -0.001), 0},
			{-0.001, get_top, 0.6},
		}
	)
	add_rows(
		ring,
		{
			{-0.001, get_top, 5},
			{-0.005, get_top, 5},
			{-0.012, get_top, 5},
			{-0.026, get_top, 5},
		}
	)

	-- all of what is below, from the edge to the line along the middle
	local function add_ground(ring, inset, get)
		local grid = {}

		for i = 0, 3 do
			grid[i + 1] = {}

			for j, at in ipairs(ring) do
				local x, z = at[1] - at[3] * inset, at[2] - at[4] * inset
				z = z + (shell.Last(1, x) - z) * i / 3
				grid[i + 1][j] = {x, get(x), z, 0, -1, 0, u = x, v = z}
			end
		end

		add_both(mesh, grid, tile, true)
	end

	add_ground(ring, 0.0012, get_bottom)
	-- the heel, straight in front
	local heel, first, last = {}, nil, nil

	for i = 1, COUNT do
		local at = around[i]

		if at[1] < data.heel then
			first = first or at
			last = at
			heel[#heel + 1] = {at[1], at[2]}
		end
	end

	for i = 0, 6 do
		heel[#heel + 1] = {data.heel, last[2] + (first[2] - last[2]) * i / 6}
	end

	heel = get_ring(heel)

	local function ground(y)
		return function()
			return y
		end
	end

	add_rows(
		heel,
		{
			{-0.0022, ground(0), -0.4},
			{-0.001, ground(0.0012), 0},
			{-0.001, ground(0.0058), 0},
			{-0.0016, ground(0.0063), 0},
			{-0.001, ground(0.0068), 0},
			{-0.0006, up(get_bottom, 0.001), 0},
		}
	)
	add_ground(heel, 0.0022, ground(0))
	return mesh
end

-- laces across the gap of a shoe, and a bow behind the last of them
function strips.laces(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local half, apart, bow = data.thickness / 2, data.apart, data.bow
	local SIDES = detail < 0.6 and 3 or 6

	-- path(t) is how far forward, across, and how far off the shoe
	local function add_cord(path, count, wide)
		count = get_count(count, detail)
		wide = wide or 1
		local places, grid = {}, {}

		for i = 0, count do
			places[i] = across_shoe(shell, path(i / count))
		end

		for i = 0, count do
			local p = places[i]
			local tx, ty, tz = normalize(subtract(places[min(i + 1, count)], places[max(i - 1, 0)]))
			local sx, sy, sz = normalize(ty * p[6] - tz * p[5], tz * p[4] - tx * p[6], tx * p[5] - ty * p[4])
			local nx, ny, nz = sy * tz - sz * ty, sz * tx - sx * tz, sx * ty - sy * tx
			grid[i + 1] = {}

			for k = 1, SIDES do
				local c, s = cos(k / SIDES * 2 * pi), sin(k / SIDES * 2 * pi)
				grid[i + 1][k] = {
					p[1] + (
						sx * c * wide + nx * s
					) * half,
					p[2] + (
						sy * c * wide + ny * s
					) * half,
					p[3] + (
						sz * c * wide + nz * s
					) * half,
					sx * c + nx * s,
					sy * c + ny * s,
					sz * c + nz * s,
					u = k * 0.002,
					v = i * 0.002,
				}
			end
		end

		add_both(mesh, grid, tile, true)
	end

	local function get_row(i)
		return data.from + (data.to - data.from) * (i - 1) / max(data.rows - 1, 1)
	end

	for i = 1, data.rows do
		local x = get_row(i)

		-- both ends go down into their holes
		add_cord(
			function(t)
				local across = (t * 2 - 1) * apart
				return x, across, half * 1.2 - (half * 2.6) * abs(t * 2 - 1) ^ 6
			end,
			14,
			1.4
		)

		if i < data.rows then
			local after = get_row(i + 1)

			for turn = -1, 1, 2 do
				add_cord(
					function(t)
						return x + (after - x) * t,
						(t * 2 - 1) * apart * turn,
						half * 0.6 - (half * 2) * abs(t * 2 - 1) ^ 4
					end,
					12,
					1.2
				)
			end
		end
	end

	if bow > 0 then
		local x = get_row(data.rows)

		-- the knot
		add_cord(
			function(t)
				local out = t * 2 - 1
				return x + out * 0.002, out * 0.0045, half * (2.2 + 0.8 * (1 - out * out))
			end,
			6,
			1.9
		)

		for turn = -1, 1, 2 do
			add_cord(
				function(t)
					local far = sin(t * pi) ^ 0.8
					return x + 0.004 * far + 0.0085 * sin(t * 2 * pi) * (0.4 + 0.6 * far),
					turn * (0.002 + bow * far),
					half * 2.4 + 0.005 * sin(min(t, 1 - t) * 2 * pi) * (1 - 0.4 * far)
				end,
				26
			)

			add_cord(
				function(t)
					return x + 0.002 + 0.03 * t + 0.004 * sin(t * 4),
					turn * (0.003 + bow * 0.95 * t),
					half * (2.2 - 1.1 * t) + 0.0025 * sin(t * pi)
				end,
				16
			)
		end
	end

	return mesh
end

return strips
