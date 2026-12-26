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

-- the squared distance of a place from a triangle, by the first number of its corners
local function to_triangle(p, a, b, c, x, y, z)
	local ax, ay, az = p[a], p[a + 1], p[a + 2]
	local ux, uy, uz = p[b] - ax, p[b + 1] - ay, p[b + 2] - az
	local vx, vy, vz = p[c] - ax, p[c + 1] - ay, p[c + 2] - az
	local wx, wy, wz = x - ax, y - ay, z - az
	local uu, uv, vv = ux * ux + uy * uy + uz * uz, ux * vx + uy * vy + uz * vz, vx * vx + vy * vy + vz * vz
	local wu, wv = wx * ux + wy * uy + wz * uz, wx * vx + wy * vy + wz * vz
	local det = uu * vv - uv * uv
	local s, t = wu * vv - wv * uv, wv * uu - wu * uv

	if det > 1e-20 and s >= 0 and t >= 0 and s + t <= det then
		s, t = s / det, t / det
	else
		-- the closest of its edges
		local s1 = max(min(wu / max(uu, 1e-20), 1), 0)
		local t2 = max(min(wv / max(vv, 1e-20), 1), 0)
		local t3 = max(min((wv - wu + uu - uv) / max(uu - 2 * uv + vv, 1e-20), 1), 0)
		local d1 = (wx - ux * s1) ^ 2 + (wy - uy * s1) ^ 2 + (wz - uz * s1) ^ 2
		local d2 = (wx - vx * t2) ^ 2 + (wy - vy * t2) ^ 2 + (wz - vz * t2) ^ 2
		local s3 = 1 - t3
		local d3 = (wx - ux * s3 - vx * t3) ^ 2 + (wy - uy * s3 - vy * t3) ^ 2 + (wz - uz * s3 - vz * t3) ^ 2
		return min(d1, d2, d3)
	end

	wx, wy, wz = wx - ux * s - vx * t, wy - uy * s - vy * t, wz - uz * s - vz * t
	return wx * wx + wy * wy + wz * wz
end

local function get_distances(p, triangles, count, low, cell, nx, ny, nz)
	local size = nx * ny * nz
	local squared, nearest = ffi.new("float[?]", size), ffi.new("int32_t[?]", size)

	for i = 0, size - 1 do
		squared[i], nearest[i] = 1e9, -1
	end

	local x0, y0, z0 = low[1], low[2], low[3]

	for i = 0, count * 3 - 1, 3 do
		local a, b, c = triangles[i] * 3, triangles[i + 1] * 3, triangles[i + 2] * 3
		local from_x = max(ceil((min(p[a], p[b], p[c]) - x0) / cell - BAND), 0)
		local from_y = max(ceil((min(p[a + 1], p[b + 1], p[c + 1]) - y0) / cell - BAND), 0)
		local from_z = max(ceil((min(p[a + 2], p[b + 2], p[c + 2]) - z0) / cell - BAND), 0)
		local to_x = min(floor((max(p[a], p[b], p[c]) - x0) / cell + BAND), nx - 1)
		local to_y = min(floor((max(p[a + 1], p[b + 1], p[c + 1]) - y0) / cell + BAND), ny - 1)
		local to_z = min(floor((max(p[a + 2], p[b + 2], p[c + 2]) - z0) / cell + BAND), nz - 1)

		for iz = from_z, to_z do
			for iy = from_y, to_y do
				for ix = from_x, to_x do
					local o = (iz * ny + iy) * nx + ix
					local d = to_triangle(p, a, b, c, x0 + ix * cell, y0 + iy * cell, z0 + iz * cell)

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
				local x_from, x_to = dx == 1 and 0 or nx - 1, dx == 1 and nx - 1 or 0

				for ix = x_from, x_to, dx do
					local o = (iz * ny + iy) * nx + ix
					local own = nearest[o]
					local x, y, z = x0 + ix * cell, y0 + iy * cell, z0 + iz * cell

					for axis = 1, 3 do
						local other = -1

						if axis == 1 then
							if ix ~= x_from then other = nearest[o - dx] end
						elseif axis == 2 then
							if iy - dy >= 0 and iy - dy < ny then other = nearest[o - dy * nx] end
						elseif iz - dz >= 0 and iz - dz < nz then
							other = nearest[o - dz * nx * ny]
						end

						if other >= 0 and other ~= own then
							local d = to_triangle(
								p,
								triangles[other] * 3,
								triangles[other + 1] * 3,
								triangles[other + 2] * 3,
								x,
								y,
								z
							)

							if d < squared[o] then
								squared[o], nearest[o] = d, other
								own = other
							end
						end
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

	return -((p[a + 1] - p[b + 1]) * (z - p[b + 2]) - (p[a + 2] - p[b + 2]) * (y - p[b + 1]))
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

	for i = 0, size - 1 do
		local d = sqrt(squared[i])
		data[i + HEADER] = windings[i] ~= 0 and -d or d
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
