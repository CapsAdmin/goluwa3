local ffi = require("ffi")
local iso_surface = {}
local floor, ceil, abs, sqrt, max, min = math.floor, math.ceil, math.abs, math.sqrt, math.max, math.min
local FloatArray = ffi.typeof("float[?]")
local IntArray = ffi.typeof("int32_t[?]")
local BLOCK = 8

local function evaluate(field, lipschitz, x0, y0, z0, cell, nx, ny, nz)
	local values = FloatArray(nx * ny * nz)
	local reach = BLOCK * 0.5 * sqrt(3) * cell * lipschitz + cell

	for bz = 0, nz - 1, BLOCK do
		for by = 0, ny - 1, BLOCK do
			for bx = 0, nx - 1, BLOCK do
				local half = BLOCK * 0.5
				local middle = field(x0 + (bx + half) * cell, y0 + (by + half) * cell, z0 + (bz + half) * cell)
				local empty = abs(middle) > reach

				for z = bz, min(bz + BLOCK, nz) - 1 do
					for y = by, min(by + BLOCK, ny) - 1 do
						local row = (z * ny + y) * nx

						if empty then
							for x = bx, min(bx + BLOCK, nx) - 1 do
								values[row + x] = middle
							end
						else
							for x = bx, min(bx + BLOCK, nx) - 1 do
								values[row + x] = field(x0 + x * cell, y0 + y * cell, z0 + z * cell)
							end
						end
					end
				end
			end
		end
	end

	return values
end

local function gradient(field, x, y, z, e)
	local gx = field(x + e, y, z) - field(x - e, y, z)
	local gy = field(x, y + e, z) - field(x, y - e, z)
	local gz = field(x, y, z + e) - field(x, y, z - e)
	local length = sqrt(gx * gx + gy * gy + gz * gz)

	if length < 1e-12 then return 0, 1, 0, 0 end

	return gx / length, gy / length, gz / length, length / (2 * e)
end

-- moves a place onto a line on the surface
local function onto_line(field, line, x, y, z)
	for _ = 1, 3 do
		local nx, ny, nz, steepness = gradient(field, x, y, z, 1e-3)
		local lx, ly, lz, slope = gradient(line, x, y, z, 1e-3)
		local along = lx * nx + ly * ny + lz * nz
		local step = line(x, y, z) / max(slope * (1 - along * along), 0.2)
		x, y, z = x - (lx - nx * along) * step,
		y - (ly - ny * along) * step,
		z - (lz - nz * along) * step
		local off = field(x, y, z) / max(steepness, 0.2)
		x, y, z = x - nx * off, y - ny * off, z - nz * off
	end

	return x, y, z
end

-- turns a signed distance field (negative inside) into triangles of a mesh builder with surface nets. The uvs are box
-- projected in meters over options.tile. options.lipschitz is the steepest the field gets, above 1 for fields that
-- are bent or displaced: parts of the box further from the surface than that allows are skipped. options.keep(x, y, z)
-- leaves out the faces with a corner it says no to, for a surface that ends without being closed. options.chart(x, y, z)
-- names the part of the surface a face is on, and options.uv(chart, x, y, z) lays it out flat instead, in meters.
-- options.line(x, y, z) is how far a place is from a line that the vertices next to it are moved onto. They
-- have a texture blend of 1 and all others 0, so a material with a blend texture can draw the line
function iso_surface.Build(mesh, field, bounds_min, bounds_max, cell, options)
	options = options or {}
	local tile = options.tile or 1
	local line = options.line
	local x0, y0, z0 = bounds_min[1], bounds_min[2], bounds_min[3]
	local nx = ceil((bounds_max[1] - x0) / cell) + 1
	local ny = ceil((bounds_max[2] - y0) / cell) + 1
	local nz = ceil((bounds_max[3] - z0) / cell) + 1
	local values = evaluate(field, options.lipschitz or 1.2, x0, y0, z0, cell, nx, ny, nz)
	local first = mesh:GetVertexCount()
	local slice = nx * ny
	local cells = IntArray(slice * nz)
	local count = 0
	local positions = {}
	local normals = {}
	local on_line = {}

	for z = 0, nz - 2 do
		for y = 0, ny - 2 do
			for x = 0, nx - 2 do
				local i = z * slice + y * nx + x
				local sx, sy, sz, crossings = 0, 0, 0, 0

				for corner = 0, 7 do
					local cx = corner % 2
					local cy = floor(corner / 2) % 2
					local cz = floor(corner / 4)
					local a = values[i + cx + cy * nx + cz * slice]

					if cx == 0 then
						local b = values[i + 1 + cy * nx + cz * slice]

						if (a < 0) ~= (b < 0) then
							sx, sy, sz, crossings = sx + a / (a - b), sy + cy, sz + cz, crossings + 1
						end
					end

					if cy == 0 then
						local b = values[i + cx + nx + cz * slice]

						if (a < 0) ~= (b < 0) then
							sx, sy, sz, crossings = sx + cx, sy + a / (a - b), sz + cz, crossings + 1
						end
					end

					if cz == 0 then
						local b = values[i + cx + cy * nx + slice]

						if (a < 0) ~= (b < 0) then
							sx, sy, sz, crossings = sx + cx, sy + cy, sz + a / (a - b), crossings + 1
						end
					end
				end

				if crossings > 0 then
					local px = x0 + (x + sx / crossings) * cell
					local py = y0 + (y + sy / crossings) * cell
					local pz = z0 + (z + sz / crossings) * cell
					local gx, gy, gz, steepness = gradient(field, px, py, pz, cell * 0.25)

					if steepness > 0.1 then
						local step = max(min(field(px, py, pz) / steepness, cell * 0.5), -cell * 0.5)
						px, py, pz = px - gx * step, py - gy * step, pz - gz * step

						if line and abs(line(px, py, pz)) < cell * 0.7 then
							local lx, ly, lz = onto_line(field, line, px, py, pz)

							-- where the line ends there is nothing to move onto
							if max(abs(lx - px), abs(ly - py), abs(lz - pz)) < cell * 1.5 then
								px, py, pz = lx, ly, lz
								on_line[count + 1] = true
							end
						end

						gx, gy, gz = gradient(field, px, py, pz, cell * 0.5)
					end

					count = count + 1
					cells[i] = count
					positions[count * 3 - 2], positions[count * 3 - 1], positions[count * 3] = px, py, pz
					normals[count * 3 - 2], normals[count * 3 - 1], normals[count * 3] = gx, gy, gz
				end
			end
		end
	end

	assert(count > 0, "the field has no surface inside its bounds")
	-- a vertex is shared by the faces whose uvs are projected along the same axis
	local shared = {}
	local keep = options.keep
	local chart, layout = options.chart, options.uv

	local function vertex(index, axis)
		shared[axis] = shared[axis] or {}
		local found = shared[axis][index]

		if found then return found end

		local x, y, z = positions[index * 3 - 2], positions[index * 3 - 1], positions[index * 3]
		local u = axis == 1 and z or x
		local v = axis == 2 and z or y

		if layout then u, v = layout(axis, x, y, z) end

		found = mesh:Vertex(
			x,
			y,
			z,
			normals[index * 3 - 2],
			normals[index * 3 - 1],
			normals[index * 3],
			u / tile,
			v / tile
		)

		if on_line[index] then mesh:SetVertexTextureBlend(found, 1) end

		shared[axis][index] = found
		return found
	end

	local function quad(a, b, c, d, flip)
		if a == 0 or b == 0 or c == 0 or d == 0 then return end

		if
			keep and
			not (
				keep(positions[a * 3 - 2], positions[a * 3 - 1], positions[a * 3]) and
				keep(positions[b * 3 - 2], positions[b * 3 - 1], positions[b * 3]) and
				keep(positions[c * 3 - 2], positions[c * 3 - 1], positions[c * 3]) and
				keep(positions[d * 3 - 2], positions[d * 3 - 1], positions[d * 3])
			)
		then
			return
		end

		if chart then
			local axis = chart(
				(positions[a * 3 - 2] + positions[c * 3 - 2]) * 0.5,
				(positions[a * 3 - 1] + positions[c * 3 - 1]) * 0.5,
				(positions[a * 3] + positions[c * 3]) * 0.5
			)
			a, b, c, d = vertex(a, axis), vertex(b, axis), vertex(c, axis), vertex(d, axis)

			if flip then mesh:Quad(a, d, c, b) else mesh:Quad(a, b, c, d) end

			return
		end

		local nx = abs(normals[a * 3 - 2] + normals[b * 3 - 2] + normals[c * 3 - 2] + normals[d * 3 - 2])
		local ny = abs(normals[a * 3 - 1] + normals[b * 3 - 1] + normals[c * 3 - 1] + normals[d * 3 - 1])
		local nz = abs(normals[a * 3] + normals[b * 3] + normals[c * 3] + normals[d * 3])
		local axis = ny >= nx and ny >= nz and 2 or nx >= nz and 1 or 3
		a, b, c, d = vertex(a, axis), vertex(b, axis), vertex(c, axis), vertex(d, axis)

		if flip then mesh:Quad(a, d, c, b) else mesh:Quad(a, b, c, d) end
	end

	for z = 1, nz - 2 do
		for y = 1, ny - 2 do
			for x = 1, nx - 2 do
				local i = z * slice + y * nx + x
				local inside = values[i] < 0

				if inside ~= (values[i + 1] < 0) then
					quad(cells[i - nx - slice], cells[i - slice], cells[i], cells[i - nx], not inside)
				end

				if inside ~= (values[i + nx] < 0) then
					quad(cells[i - 1 - slice], cells[i - 1], cells[i], cells[i - slice], not inside)
				end

				if inside ~= (values[i + slice] < 0) then
					quad(cells[i - 1 - nx], cells[i - nx], cells[i], cells[i - 1], not inside)
				end
			end
		end
	end

	return first
end

do
	local function length3(x, y, z)
		return sqrt(x * x + y * y + z * z)
	end

	function iso_surface.Sphere(x, y, z, r)
		return length3(x, y, z) - r
	end

	-- not an exact distance away from the surface, but close to one near it
	function iso_surface.Ellipsoid(x, y, z, rx, ry, rz)
		local k0 = length3(x / rx, y / ry, z / rz)
		local k1 = length3(x / (rx * rx), y / (ry * ry), z / (rz * rz))

		if k1 < 1e-9 then return -min(rx, ry, rz) end

		return k0 * (k0 - 1) / k1
	end

	function iso_surface.Box(x, y, z, hx, hy, hz, r)
		r = r or 0
		x, y, z = abs(x) - hx + r, abs(y) - hy + r, abs(z) - hz + r
		return length3(max(x, 0), max(y, 0), max(z, 0)) + min(max(x, y, z), 0) - r
	end

	-- from a to b with radius ra to rb
	function iso_surface.Cone(x, y, z, ax, ay, az, bx, by, bz, ra, rb)
		local dx, dy, dz = bx - ax, by - ay, bz - az
		local t = ((x - ax) * dx + (y - ay) * dy + (z - az) * dz) / (dx * dx + dy * dy + dz * dz)
		t = max(min(t, 1), 0)
		return length3(x - ax - dx * t, y - ay - dy * t, z - az - dz * t) - (ra + (rb - ra) * t)
	end

	function iso_surface.SmoothUnion(a, b, k)
		local h = max(k - abs(a - b), 0) / k
		return min(a, b) - h * h * k * 0.25
	end

	function iso_surface.SmoothCut(a, b, k)
		local h = max(k - abs(-b - a), 0) / k
		return max(a, -b) + h * h * k * 0.25
	end
end

do
	local bit = require("bit")
	local band, bxor, rshift, tobit = bit.band, bit.bxor, bit.rshift, bit.tobit

	local function hash(x, y, z)
		local h = tobit(band(x, 0xffff) * 26699 + band(y, 0xffff) * 17321 + band(z, 0xffff) * 7919)
		h = bxor(h, rshift(h, 13))
		h = tobit(band(h, 0xffff) * 24631 + rshift(h, 16) * 12889 + 40503)
		h = bxor(h, rshift(h, 11))
		h = tobit(band(h, 0xffff) * 31153 + rshift(h, 16) * 6701)
		return band(bxor(h, rshift(h, 15)), 0xffff) / 65535
	end

	-- value noise from -1 to 1
	function iso_surface.Noise(x, y, z)
		local ix, iy, iz = floor(x), floor(y), floor(z)
		local fx, fy, fz = x - ix, y - iy, z - iz
		fx, fy, fz = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy), fz * fz * (3 - 2 * fz)
		local a = hash(ix, iy, iz)
		local b = hash(ix + 1, iy, iz)
		local c = hash(ix, iy + 1, iz)
		local d = hash(ix + 1, iy + 1, iz)
		local e = hash(ix, iy, iz + 1)
		local f = hash(ix + 1, iy, iz + 1)
		local g = hash(ix, iy + 1, iz + 1)
		local h = hash(ix + 1, iy + 1, iz + 1)
		a, c, e, g = a + (b - a) * fx, c + (d - c) * fx, e + (f - e) * fx, g + (h - g) * fx
		a, e = a + (c - a) * fy, e + (g - e) * fy
		return (a + (e - a) * fz) * 2 - 1
	end

	function iso_surface.Fbm(x, y, z, octaves)
		local sum, amplitude, norm = 0, 1, 0

		for _ = 1, octaves do
			sum = sum + iso_surface.Noise(x, y, z) * amplitude
			norm = norm + amplitude
			x, y, z = x * 2.03 + 17.1, y * 2.03 + 5.3, z * 2.03 + 31.7
			amplitude = amplitude * 0.5
		end

		return sum / norm
	end
end

return iso_surface
