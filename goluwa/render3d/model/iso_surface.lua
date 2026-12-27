local ffi = require("ffi")
local lua_program = import("goluwa/render/lua_program.lua")
local iso_surface = {}
local floor, ceil, abs, sqrt, max, min = math.floor, math.ceil, math.abs, math.sqrt, math.max, math.min
local FloatArray = ffi.typeof("float[?]")
local DoubleArray = ffi.typeof("double[?]")
local IntArray = ffi.typeof("int32_t[?]")
local BLOCK = 8
-- what is not known, no surface goes through a cell with it
local SKIPPED = 0 / 0
-- fewer places than this are not worth a trip to the gpu
local FEW = 256

-- the field at places {x, y, z, x, ...} from 1. It is called from one place in a plain loop, as six times next to each
-- other is a lot to compile for a field with many shapes. With batch (options.batch) that is asked first
local function sample(batch, field, places, count)
	local values = DoubleArray(count + 1)

	if batch and count >= FEW and batch(field, places, count, values) then
		return values
	end

	for i = 1, count do
		values[i] = field(places[i * 3 - 2], places[i * 3 - 1], places[i * 3])
	end

	return values
end

-- the same for a function that says yes or no
local function check(batch, f, places, count)
	local values = DoubleArray(count + 1)

	if batch and count >= FEW and batch(f, places, count, values) then
		return values
	end

	for i = 1, count do
		values[i] = f(places[i * 3 - 2], places[i * 3 - 1], places[i * 3]) and 1 or 0
	end

	return values
end

local function evaluate(batch, field, lipschitz, skip, x0, y0, z0, cell, nx, ny, nz)
	local values = FloatArray(nx * ny * nz)
	local half = BLOCK * 0.5
	local reach = half * sqrt(3) * cell * lipschitz + cell
	local blocks = ceil(nx / BLOCK) * ceil(ny / BLOCK) * ceil(nz / BLOCK)
	local middles, block = DoubleArray(blocks * 3 + 1), 0

	for bz = 0, nz - 1, BLOCK do
		for by = 0, ny - 1, BLOCK do
			for bx = 0, nx - 1, BLOCK do
				middles[block * 3 + 1] = x0 + (bx + half) * cell
				middles[block * 3 + 2] = y0 + (by + half) * cell
				middles[block * 3 + 3] = z0 + (bz + half) * cell
				block = block + 1
			end
		end
	end

	local distances = sample(batch, field, middles, blocks)
	local count = 0

	for i = 1, blocks do
		local middle = distances[i]

		if abs(middle) > reach then
			middles[i * 3 - 2] = 1 / 0
		elseif
			skip and
			skip(middles[i * 3 - 2], middles[i * 3 - 1], middles[i * 3], half * sqrt(3) * cell, middle)
		then
			middles[i * 3 - 2], distances[i] = 1 / 0, SKIPPED
		else
			count = count + BLOCK ^ 3
		end
	end

	-- first where to look, then what is there. A block at the end of the grid is not a whole one
	local places, near
	places = DoubleArray(count * 3 + 1)

	for pass = 1, 2 do
		block, count = 0, 0

		for bz = 0, nz - 1, BLOCK do
			for by = 0, ny - 1, BLOCK do
				for bx = 0, nx - 1, BLOCK do
					block = block + 1
					local empty, middle = middles[block * 3 - 2] == 1 / 0, distances[block]

					if pass == 2 or not empty then
						for z = bz, min(bz + BLOCK, nz) - 1 do
							for y = by, min(by + BLOCK, ny) - 1 do
								local row = (z * ny + y) * nx

								if pass == 1 then
									for x = bx, min(bx + BLOCK, nx) - 1 do
										places[count * 3 + 1] = x0 + x * cell
										places[count * 3 + 2] = y0 + y * cell
										places[count * 3 + 3] = z0 + z * cell
										count = count + 1
									end
								elseif empty then
									for x = bx, min(bx + BLOCK, nx) - 1 do
										values[row + x] = middle
									end
								else
									for x = bx, min(bx + BLOCK, nx) - 1 do
										count = count + 1
										values[row + x] = near[count]
									end
								end
							end
						end
					end
				end
			end
		end

		if pass == 1 then near = sample(batch, field, places, count) end
	end

	return values
end

-- which way the field gets larger at places, and how much. All that has to be asked is asked at once
local function gradients(batch, field, places, count, e)
	local moved = DoubleArray(count * 18 + 1)
	local out, steepness = DoubleArray(count * 3 + 1), DoubleArray(count + 1)

	for side = 0, 5 do
		local from, axis = side * count * 3, floor(side / 2) + 1
		local by = side % 2 == 0 and e or -e
		ffi.copy(moved + from + 1, places + 1, count * 24)

		for i = axis, count * 3, 3 do
			moved[from + i] = places[i] + by
		end
	end

	local values = sample(batch, field, moved, count * 6)

	for axis = 1, 3 do
		local ahead, behind = (axis - 1) * 2 * count, ((axis - 1) * 2 + 1) * count

		for i = 1, count do
			out[i * 3 - 3 + axis] = values[ahead + i] - values[behind + i]
		end
	end

	for i = 1, count do
		local x, y, z = out[i * 3 - 2], out[i * 3 - 1], out[i * 3]
		local length = sqrt(x * x + y * y + z * z)

		if length < 1e-12 then
			x, y, z, length = 0, 1, 0, 1
			steepness[i] = 0
		else
			steepness[i] = length / (2 * e)
		end

		out[i * 3 - 2], out[i * 3 - 1], out[i * 3] = x / length, y / length, z / length
	end

	return out, steepness
end

-- moves the places near a line on the surface onto it. chosen are those to look at, returns those that are now on it
-- and those that were not near
local function onto_line(batch, field, line, positions, chosen, cell, surface)
	local on, off, near = {}, {}, {}
	local places = DoubleArray(#chosen * 3 + 1)

	local function gather(list)
		for n, i in ipairs(list) do
			places[n * 3 - 2], places[n * 3 - 1], places[n * 3] = positions[i * 3 - 2], positions[i * 3 - 1], positions[i * 3]
		end
	end

	gather(chosen)
	local away = sample(batch, line, places, #chosen)

	for n, i in ipairs(chosen) do
		if abs(away[n]) < cell * 0.7 then near[#near + 1] = i else off[#off + 1] = i end
	end

	-- where a line ends there is nothing to move onto
	if surface then
		gather(near)
		local distance = sample(batch, surface, places, #near)
		local close = {}

		for n, i in ipairs(near) do
			if abs(distance[n]) < cell then close[#close + 1] = i else off[#off + 1] = i end
		end

		near = close
	end

	gather(near)
	local count = #near

	for _ = 1, 3 do
		local normals, steepness = gradients(batch, field, places, count, 1e-3)
		local ahead, slopes = gradients(batch, line, places, count, 1e-3)
		local distances = sample(batch, line, places, count)

		for n = 1, count do
			local a, b, c = n * 3 - 2, n * 3 - 1, n * 3
			local along = ahead[a] * normals[a] + ahead[b] * normals[b] + ahead[c] * normals[c]
			local step = distances[n] / max(slopes[n] * (1 - along * along), 0.2)
			places[a] = places[a] - (ahead[a] - normals[a] * along) * step
			places[b] = places[b] - (ahead[b] - normals[b] * along) * step
			places[c] = places[c] - (ahead[c] - normals[c] * along) * step
		end

		distances = sample(batch, field, places, count)

		for n = 1, count do
			local back = distances[n] / max(steepness[n], 0.2)

			for axis = 0, 2 do
				places[n * 3 - axis] = places[n * 3 - axis] - normals[n * 3 - axis] * back
			end
		end
	end

	local left = sample(batch, line, places, count)

	for n, i in ipairs(near) do
		local x, y, z = places[n * 3 - 2], places[n * 3 - 1], places[n * 3]

		if
			abs(left[n]) < cell * 0.1 and
			max(
				abs(x - positions[i * 3 - 2]),
				abs(y - positions[i * 3 - 1]),
				abs(z - positions[i * 3])
			) < cell * 1.5
		then
			positions[i * 3 - 2], positions[i * 3 - 1], positions[i * 3] = x, y, z
			on[#on + 1] = i
		end
	end

	return on, off
end

-- turns a signed distance field (negative inside) into triangles of a mesh builder with surface nets. The uvs are box
-- projected in meters over options.tile. options.lipschitz is the steepest the field gets, above 1 for fields that
-- are bent or displaced: parts of the box further from the surface than that allows are skipped. options.keep(x, y, z)
-- leaves out the faces with a corner it says no to, for a surface that ends without being closed. To not spend time on
-- them, options.skip(x, y, z, reach, distance) can say that no face within reach of a place is kept, where distance is
-- the field there. A surface that is skipped everywhere needs options.may_be_empty. options.chart(x, y, z)
-- names the part of the surface a face is on, and options.uv(chart, x, y, z) lays it out flat instead, in meters.
-- options.line(x, y, z) is how far a place is from a line that the vertices next to it are moved onto. They
-- have a texture blend of 1, which falls to 0 at options.line_reach from it, so a material with a blend texture can draw
-- the line as wide everywhere. For a field that
-- is options.uncut with everything taken off where options.rim is above 0, the vertices next to the sharp edge between
-- the two are moved onto it, or it looks frayed. With options.open there are no faces where something was taken off, only
-- what is left of the surface of options.uncut, which ends there. options.batch(f, places, count, values) can fill in what one of these
-- functions gives at many places at once, or return false to have it called for each
function iso_surface.Build(mesh, field, bounds_min, bounds_max, cell, options)
	options = options or {}
	local tile, batch = options.tile or 1, options.batch
	local line, rim, uncut = options.line, options.rim, options.uncut
	local x0, y0, z0 = bounds_min[1], bounds_min[2], bounds_min[3]
	local nx = ceil((bounds_max[1] - x0) / cell) + 1
	local ny = ceil((bounds_max[2] - y0) / cell) + 1
	local nz = ceil((bounds_max[3] - z0) / cell) + 1
	local values = evaluate(
		batch,
		field,
		options.lipschitz or 1.2,
		options.skip,
		x0,
		y0,
		z0,
		cell,
		nx,
		ny,
		nz
	)
	local first = mesh:GetVertexCount()
	local slice = nx * ny
	local cells = IntArray(slice * nz)
	local count = 0
	local positions, room = DoubleArray(3 * 4096 + 1), 4096
	local on_line, line_blend = {}, nil
	-- 1 for what is inside of the surface, and more than a cell has corners for what is not known
	local inside = IntArray(slice * nz)

	for i = 0, slice * nz - 1 do
		local value = values[i]
		inside[i] = value < 0 and 1 or value >= 0 and 0 or 8
	end

	for z = 0, nz - 2 do
		for y = 0, ny - 2 do
			for x = 0, nx - 2 do
				local i = z * slice + y * nx + x
				local corners = inside[i] + inside[i + 1] + inside[i + nx] + inside[i + nx + 1] + inside[i + slice] + inside[i + slice + 1] + inside[i + slice + nx] + inside[i + slice + nx + 1]

				-- most cells are all in or all out
				if corners > 0 and corners < 8 then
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

					count = count + 1
					cells[i] = count

					if count > room then
						local larger = DoubleArray(room * 6 + 1)
						ffi.copy(larger, positions, ffi.sizeof(positions))
						positions, room = larger, room * 2
					end

					positions[count * 3 - 2] = x0 + (x + sx / crossings) * cell
					positions[count * 3 - 1] = y0 + (y + sy / crossings) * cell
					positions[count * 3] = z0 + (z + sz / crossings) * cell
				end
			end
		end
	end

	if count == 0 and options.may_be_empty then return first end

	assert(count > 0, "the field has no surface inside its bounds")
	local normals, steepness = gradients(batch, field, positions, count, cell * 0.25)
	local distances = sample(batch, field, positions, count)
	local chosen, on_rim = {}, {}

	for i = 1, count do
		if steepness[i] > 0.1 then
			local step = max(min(distances[i] / steepness[i], cell * 0.5), -cell * 0.5)
			positions[i * 3 - 2] = positions[i * 3 - 2] - normals[i * 3 - 2] * step
			positions[i * 3 - 1] = positions[i * 3 - 1] - normals[i * 3 - 1] * step
			positions[i * 3] = positions[i * 3] - normals[i * 3] * step
			chosen[#chosen + 1] = i
		end
	end

	if rim then
		on_rim, chosen = onto_line(batch, uncut, rim, positions, chosen, cell, uncut)
	end

	if line then
		for _, i in ipairs((onto_line(batch, field, line, positions, chosen, cell))) do
			on_line[i] = true
		end

		line_blend = sample(batch, line, positions, count)

		for i = 1, count do
			line_blend[i] = on_line[i] and 1 or max(1 - abs(line_blend[i]) / options.line_reach, 0)
		end
	end

	do
		local final = gradients(batch, field, positions, count, cell * 0.5)

		for i = 1, count do
			if steepness[i] > 0.1 then
				normals[i * 3 - 2], normals[i * 3 - 1], normals[i * 3] = final[i * 3 - 2], final[i * 3 - 1], final[i * 3]
			end
		end

		-- the light goes over the surface up to the edge, instead of turning somewhere before it
		if on_rim[1] then
			local places = DoubleArray(#on_rim * 3 + 1)

			for n, i in ipairs(on_rim) do
				places[n * 3 - 2], places[n * 3 - 1], places[n * 3] = positions[i * 3 - 2], positions[i * 3 - 1], positions[i * 3]
			end

			final = gradients(batch, uncut, places, #on_rim, cell * 0.5)

			for n, i in ipairs(on_rim) do
				normals[i * 3 - 2], normals[i * 3 - 1], normals[i * 3] = final[n * 3 - 2], final[n * 3 - 1], final[n * 3]
			end
		end
	end

	local kept = options.keep and check(batch, options.keep, positions, count)
	local depth = options.open and sample(batch, uncut, positions, count)
	local deep = -cell * 0.25
	-- a vertex is shared by the faces whose uvs are projected along the same axis
	local shared = {}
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

		if line_blend and line_blend[index] > 0 then
			mesh:SetVertexTextureBlend(found, line_blend[index])
		end

		shared[axis][index] = found
		return found
	end

	-- two of its corners can be the same one
	local function face(a, b, c, d, flip)
		if flip then b, d = d, b end

		if a ~= b and b ~= c and a ~= c then mesh:Triangle(a, b, c) end

		if a ~= c and c ~= d and a ~= d then mesh:Triangle(a, c, d) end
	end

	local function quad(a, b, c, d, flip)
		if a == 0 or b == 0 or c == 0 or d == 0 then return end

		-- it is split from a to c. A line that goes from b to d has to be an edge, or it is broken there
		if on_line[b] and on_line[d] and not (on_line[a] and on_line[c]) then
			a, b, c, d = b, c, d, a
		end

		if kept and kept[a] + kept[b] + kept[c] + kept[d] < 4 then return end

		if depth and min(depth[a], depth[b], depth[c], depth[d]) < deep then
			-- where the edge goes through it from corner to corner, half of it is still on the surface
			if depth[a] < deep then
				a = b
			elseif depth[b] < deep then
				b = c
			elseif depth[c] < deep then
				c = d
			else
				d = a
			end

			if min(depth[a], depth[b], depth[c], depth[d]) < deep then return end
		end

		if chart then
			local axis = chart(
				(positions[a * 3 - 2] + positions[c * 3 - 2]) * 0.5,
				(positions[a * 3 - 1] + positions[c * 3 - 1]) * 0.5,
				(positions[a * 3] + positions[c * 3]) * 0.5
			)
			a, b, c, d = vertex(a, axis), vertex(b, axis), vertex(c, axis), vertex(d, axis)
			face(a, b, c, d, flip)
			return
		end

		local nx = abs(normals[a * 3 - 2] + normals[b * 3 - 2] + normals[c * 3 - 2] + normals[d * 3 - 2])
		local ny = abs(normals[a * 3 - 1] + normals[b * 3 - 1] + normals[c * 3 - 1] + normals[d * 3 - 1])
		local nz = abs(normals[a * 3] + normals[b * 3] + normals[c * 3] + normals[d * 3])
		local axis = ny >= nx and ny >= nz and 2 or nx >= nz and 1 or 3
		a, b, c, d = vertex(a, axis), vertex(b, axis), vertex(c, axis), vertex(d, axis)
		face(a, b, c, d, flip)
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

	lua_program.SetNative(iso_surface.Noise, "noise")
	lua_program.SetNative(iso_surface.SmoothUnion, "union")
	lua_program.SetNative(iso_surface.SmoothCut, "cut")
	lua_program.SetNative(iso_surface.Ellipsoid, "ellipsoid")
	lua_program.SetNative(iso_surface.Cone, "cone")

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
