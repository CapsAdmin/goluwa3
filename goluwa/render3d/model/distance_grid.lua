local ffi = require("ffi")
local lua_program = import("goluwa/render/lua_program.lua")
-- a closed mesh as a distance field: how far every place of a grid is from it is worked out once, and what is between
-- them is read smoothly, which rounds a corner by a fraction of a cell. A field can be part of others that are made on
-- the gpu (lua_program.lua)
local distance_grid = {}
local floor, ceil, sqrt, max, min = math.floor, math.ceil, math.sqrt, math.max, math.min
-- where it starts, how large a cell is and how many there are along each axis come before the distances
local HEADER = 7
-- how many cells around a triangle ask for it right away, the others hear of it from their neighbours
local BAND = 1.5
-- the grids are kept, by where they start when they are put after each other
local grids, order, total = {}, {}, 0

-- the squared distance of a place from a triangle: o is where its nine numbers start. What it is inside of the triangle and
-- what it is at the closest of its edges are both worked out and one is taken without a branch, as the loops around it do not
-- compile with one ("register coalescing too complex")
local function to_triangle(corners, o, x, y, z)
	local ax, ay, az = corners[o], corners[o + 1], corners[o + 2]
	local ux, uy, uz = corners[o + 3] - ax, corners[o + 4] - ay, corners[o + 5] - az
	local vx, vy, vz = corners[o + 6] - ax, corners[o + 7] - ay, corners[o + 8] - az
	local wx, wy, wz = x - ax, y - ay, z - az
	local uu, uv, vv = ux * ux + uy * uy + uz * uz,
	ux * vx + uy * vy + uz * vz,
	vx * vx + vy * vy + vz * vz
	local wu, wv = wx * ux + wy * uy + wz * uz, wx * vx + wy * vy + wz * vz
	local det = uu * vv - uv * uv
	local s, t = wu * vv - wv * uv, wv * uu - wu * uv
	-- 1 if it is next to it or there is no inside, otherwise 0
	local outside = min(max(-s, -t, s + t - det, 1e-20 - det, 0) * 1e300 * 1e300, 1)
	local s1 = max(min(wu / max(uu, 1e-20), 1), 0)
	local t2 = max(min(wv / max(vv, 1e-20), 1), 0)
	local t3 = max(min((wv - wu + uu - uv) / max(uu - 2 * uv + vv, 1e-20), 1), 0)
	local s3 = 1 - t3
	local d1 = (wx - ux * s1) ^ 2 + (wy - uy * s1) ^ 2 + (wz - uz * s1) ^ 2
	local d2 = (wx - vx * t2) ^ 2 + (wy - vy * t2) ^ 2 + (wz - vz * t2) ^ 2
	local d3 = (
			wx - ux * s3 - vx * t3
		) ^ 2 + (
			wy - uy * s3 - vy * t3
		) ^ 2 + (
			wz - uz * s3 - vz * t3
		) ^ 2
	det = max(det, 1e-20)
	s, t = s / det, t / det
	wx, wy, wz = wx - ux * s - vx * t, wy - uy * s - vy * t, wz - uz * s - vz * t
	return (wx * wx + wy * wy + wz * wz) * (1 - outside) + min(d1, d2, d3) * outside
end

-- squared, with one more cell around the grid on all sides
local function get_distances(p, triangles, count, low, cell, nx, ny, nz)
	local row, slice = nx + 2, (nx + 2) * (ny + 2)
	local size = slice * (nz + 2)
	-- of each cell, and which triangle that is to
	local squared, nearest = ffi.new("float[?]", size), ffi.new("int32_t[?]", size)
	local corners = ffi.new("double[?]", count * 9)

	for i = 0, size - 1 do
		squared[i], nearest[i] = 1e9, -1
	end

	for i = 0, count * 3 - 1 do
		local from = triangles[i] * 3
		corners[i * 3], corners[i * 3 + 1], corners[i * 3 + 2] = p[from], p[from + 1], p[from + 2]
	end

	local x0, y0, z0 = low[1], low[2], low[3]

	for i = 0, count - 1 do
		local a = i * 9
		local b, c = a + 3, a + 6
		local from_x = max(ceil((min(corners[a], corners[b], corners[c]) - x0) / cell - BAND), 0)
		local from_y = max(ceil((min(corners[a + 1], corners[b + 1], corners[c + 1]) - y0) / cell - BAND), 0)
		local from_z = max(ceil((min(corners[a + 2], corners[b + 2], corners[c + 2]) - z0) / cell - BAND), 0)
		local to_x = min(floor((max(corners[a], corners[b], corners[c]) - x0) / cell + BAND), nx - 1)
		local to_y = min(
			floor((max(corners[a + 1], corners[b + 1], corners[c + 1]) - y0) / cell + BAND),
			ny - 1
		)
		local to_z = min(
			floor((max(corners[a + 2], corners[b + 2], corners[c + 2]) - z0) / cell + BAND),
			nz - 1
		)

		for iz = from_z, to_z do
			for iy = from_y, to_y do
				for ix = from_x, to_x do
					local o = (iz + 1) * slice + (iy + 1) * row + ix + 1
					local d = to_triangle(corners, a, x0 + ix * cell, y0 + iy * cell, z0 + iz * cell)

					if d < squared[o] then squared[o], nearest[o] = d, i end
				end
			end
		end
	end

	-- what is nearest to a place is mostly what is nearest to one next to it
	for sweep = 0, 7 do
		local dx = sweep % 2 == 0 and 1 or -1
		local dy = floor(sweep / 2) % 2 == 0 and 1 or -1
		local dz = sweep < 4 and 1 or -1

		for iz = dz == 1 and 0 or nz - 1, dz == 1 and nz - 1 or 0, dz do
			for iy = dy == 1 and 0 or ny - 1, dy == 1 and ny - 1 or 0, dy do
				local start = (iz + 1) * slice + (iy + 1) * row + 1
				local y, z = y0 + iy * cell, z0 + iz * cell

				for ix = dx == 1 and 0 or nx - 1, dx == 1 and nx - 1 or 0, dx do
					local o = start + ix
					local x = x0 + ix * cell
					local other = nearest[o - dx]

					if other >= 0 and other ~= nearest[o] then
						local d = to_triangle(corners, other * 9, x, y, z)

						if d < squared[o] then squared[o], nearest[o] = d, other end
					end

					other = nearest[o - dy * row]

					if other >= 0 and other ~= nearest[o] then
						local d = to_triangle(corners, other * 9, x, y, z)

						if d < squared[o] then squared[o], nearest[o] = d, other end
					end

					other = nearest[o - dz * slice]

					if other >= 0 and other ~= nearest[o] then
						local d = to_triangle(corners, other * 9, x, y, z)

						if d < squared[o] then squared[o], nearest[o] = d, other end
					end
				end
			end
		end
	end

	return squared
end

-- which side of an edge a place is on, the same number for both triangles at it but for its sign
local function side_of(p, a, b, y, z)
	if a < b then
		return (
				p[b + 1] - p[a + 1]
			) * (
				z - p[a + 2]
			) - (
				p[b + 2] - p[a + 2]
			) * (
				y - p[a + 1]
			)
	end

	return -(
		(
			p[a + 1] - p[b + 1]
		) * (
			z - p[b + 2]
		) - (
			p[a + 2] - p[b + 2]
		) * (
			y - p[b + 1]
		)
	)
end

-- how often the mesh goes around each place, from what is crossed on the way there along x
local function get_windings(p, triangles, count, low, cell, nx, ny, nz)
	local windings = ffi.new("int8_t[?]", nx * ny * nz)
	-- not right through a corner
	local x0, y0, z0 = low[1], low[2] + cell * 0.0137, low[3] + cell * 0.0171

	for i = 0, count * 3 - 1, 3 do
		local a, b, c = triangles[i] * 3, triangles[i + 1] * 3, triangles[i + 2] * 3
		local from_y = max(ceil((min(p[a + 1], p[b + 1], p[c + 1]) - y0) / cell), 0)
		local from_z = max(ceil((min(p[a + 2], p[b + 2], p[c + 2]) - z0) / cell), 0)
		local to_y = min(floor((max(p[a + 1], p[b + 1], p[c + 1]) - y0) / cell), ny - 1)
		local to_z = min(floor((max(p[a + 2], p[b + 2], p[c + 2]) - z0) / cell), nz - 1)

		for iz = from_z, to_z do
			for iy = from_y, to_y do
				local y, z = y0 + iy * cell, z0 + iz * cell
				local ab, bc, ca = side_of(p, a, b, y, z), side_of(p, b, c, y, z), side_of(p, c, a, y, z)

				if ab > 0 and bc > 0 and ca > 0 or ab < 0 and bc < 0 and ca < 0 then
					local x = (p[a] * bc + p[b] * ca + p[c] * ab) / (ab + bc + ca)
					local ix = max(ceil((x - x0) / cell), 0)

					if ix < nx then
						local o = (iz * ny + iy) * nx + ix
						windings[o] = windings[o] + (ab > 0 and 1 or -1)
					end
				end
			end
		end
	end

	for o = 0, nx * ny * nz - 1 do
		if o % nx ~= 0 then windings[o] = windings[o] + windings[o - 1] end
	end

	return windings
end

local function read(x, y, z, start)
	local data = grids[start]
	local cell, nx, ny, nz = data[3], data[4], data[5], data[6]
	x, y, z = (x - data[0]) / cell, (y - data[1]) / cell, (z - data[2]) / cell
	-- from its edge on it only gets further
	local cx, cy, cz = max(min(x, nx - 2), 1), max(min(y, ny - 2), 1), max(min(z, nz - 2), 1)
	local over = sqrt((x - cx) ^ 2 + (y - cy) ^ 2 + (z - cz) ^ 2)
	local ix, iy, iz = floor(cx + 0.5), floor(cy + 0.5), floor(cz + 0.5)
	local fx, fy, fz = cx - ix, cy - iy, cz - iz
	local ax, bx = 0.5 * (0.5 - fx) ^ 2, 0.75 - fx * fx
	local ex = 1 - ax - bx
	local ay, by = 0.5 * (0.5 - fy) ^ 2, 0.75 - fy * fy
	local ey = 1 - ay - by
	local az, bz = 0.5 * (0.5 - fz) ^ 2, 0.75 - fz * fz
	local ez = 1 - az - bz
	local row, slice = nx, nx * ny
	local o = iz * slice + iy * row + ix + HEADER
	local below, above = o - slice, o + slice
	local a = ay * (
			ax * data[below - row - 1] + bx * data[below - row] + ex * data[below - row + 1]
		) + by * (
			ax * data[below - 1] + bx * data[below] + ex * data[below + 1]
		) + ey * (
			ax * data[below + row - 1] + bx * data[below + row] + ex * data[below + row + 1]
		)
	local b = ay * (
			ax * data[o - row - 1] + bx * data[o - row] + ex * data[o - row + 1]
		) + by * (
			ax * data[o - 1] + bx * data[o] + ex * data[o + 1]
		) + ey * (
			ax * data[o + row - 1] + bx * data[o + row] + ex * data[o + row + 1]
		)
	local c = ay * (
			ax * data[above - row - 1] + bx * data[above - row] + ex * data[above - row + 1]
		) + by * (
			ax * data[above - 1] + bx * data[above] + ex * data[above + 1]
		) + ey * (
			ax * data[above + row - 1] + bx * data[above + row] + ex * data[above + row + 1]
		)
	return az * a + bz * b + ez * c + over * cell
end

lua_program.SetNative(read, "read_grid")

-- positions has three numbers for each vertex and triangles three vertices for each of the count triangles, both arrays
-- from 0. min and max are the corners of the box that is worked out, which has to go around the mesh a bit. Returns a function(x, y, z)
function distance_grid.New(options)
	local low, high, cell = options.min, options.max, options.cell
	local nx = ceil((high[1] - low[1]) / cell) + 1
	local ny = ceil((high[2] - low[2]) / cell) + 1
	local nz = ceil((high[3] - low[3]) / cell) + 1
	local p, triangles, count = options.positions, options.triangles, options.count
	local squared = get_distances(p, triangles, count, low, cell, nx, ny, nz)
	local windings = get_windings(p, triangles, count, low, cell, nx, ny, nz)
	local size = nx * ny * nz
	local data = ffi.new("float[?]", size + HEADER, low[1], low[2], low[3], cell, nx, ny, nz)

	for iz = 0, nz - 1 do
		for iy = 0, ny - 1 do
			local from, to = ((iz + 1) * (ny + 2) + iy + 1) * (nx + 2) + 1, (iz * ny + iy) * nx

			for ix = 0, nx - 1 do
				local d = sqrt(squared[from + ix])
				data[to + ix + HEADER] = windings[to + ix] ~= 0 and -d or d
			end
		end
	end

	local start = total
	grids[start] = data
	order[#order + 1] = {start = start, data = data, count = size + HEADER}
	total = total + size + HEADER
	lua_program.SetGrids(order, total)
	return function(x, y, z)
		return read(x, y, z, start)
	end
end

return distance_grid
