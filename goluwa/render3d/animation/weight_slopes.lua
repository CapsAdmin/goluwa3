local ffi = require("ffi")
local sqrt = math.sqrt
local band, lshift, rshift = bit.band, bit.lshift, bit.rshift
-- how fast the weights of a skin change along its surface. A bone moves what goes with it as one piece, so cloth is only
-- pressed together or stretched where the weights change, and with these the skinning shader knows how much without
-- looking at the triangles: see WeightSlopes in skinning.lua
local weight_slopes = {}
-- for each vertex four bones of 8 bits, how much it gives way (and nothing, both 16 bits), and for each of the bones the
-- direction in which there is more of it. All but the bones in half floats
local PER_VERTEX = 16
weight_slopes.STRIDE = PER_VERTEX * 2
local bits = ffi.new("union { uint32_t u; float f; }")

local function to_half(value)
	bits.f = value
	local u = bits.u
	local sign = band(rshift(u, 16), 0x8000)
	local exponent = band(rshift(u, 23), 0xff) - 112

	if exponent <= 0 then return sign end

	if exponent >= 31 then return sign + 0x7bff end

	return sign + lshift(exponent, 10) + band(rshift(u, 13), 0x3ff)
end

-- weights has a row for each vertex with a column for each of width bones, and bones says from 0 which ones those are. It has
-- all of them and not the four that a skin keeps, as one that is left out there from some place on would be a sharp edge.
-- positions has three numbers for each vertex, in the units of the mesh. same says for each vertex which is the first one at
-- its place, whose row counts for all of them, so that nothing changes where the texture is cut. give is nil or how much
-- each vertex gives way when it is pressed together: 0 for what is too stiff to fold
function weight_slopes.Get(weights, width, bones, positions, count, indices, index_count, same, give)
	for column = 0, width - 1 do
		assert(bones[column] < 256, "too many bones")
	end

	local row = width * 3
	local slopes, areas = ffi.new("double[?]", count * row), ffi.new("double[?]", count)

	for first = 0, index_count - 1, 3 do
		local a, b, c = same[indices[first]], same[indices[first + 1]], same[indices[first + 2]]

		for _ = 1, 3 do
			local ao, bo, co = a * 3, b * 3, c * 3
			local ex, ey, ez = positions[co] - positions[bo],
			positions[co + 1] - positions[bo + 1],
			positions[co + 2] - positions[bo + 2]
			local dx, dy, dz = positions[bo] - positions[ao],
			positions[bo + 1] - positions[ao + 1],
			positions[bo + 2] - positions[ao + 2]
			local nx, ny, nz = dy * ez - dz * ey, dz * ex - dx * ez, dx * ey - dy * ex
			local area = sqrt(nx * nx + ny * ny + nz * nz)

			if area > 1e-20 then
				-- which way what is 1 at a and 0 at the others goes up, times the area
				local gx, gy, gz = (ny * ez - nz * ey) / area, (nz * ex - nx * ez) / area, (nx * ey - ny * ex) / area
				local from, to_a, to_b, to_c = a * width, a * row, b * row, c * row
				areas[a] = areas[a] + area

				for column = 0, width - 1 do
					local weight, o = weights[from + column], column * 3
					local x, y, z = gx * weight, gy * weight, gz * weight
					slopes[to_a + o], slopes[to_a + o + 1], slopes[to_a + o + 2] = slopes[to_a + o] + x, slopes[to_a + o + 1] + y, slopes[to_a + o + 2] + z
					slopes[to_b + o], slopes[to_b + o + 1], slopes[to_b + o + 2] = slopes[to_b + o] + x, slopes[to_b + o + 1] + y, slopes[to_b + o + 2] + z
					slopes[to_c + o], slopes[to_c + o + 1], slopes[to_c + o + 2] = slopes[to_c + o] + x, slopes[to_c + o + 1] + y, slopes[to_c + o + 2] + z
				end
			end

			a, b, c = b, c, a
		end
	end

	local out = ffi.new("uint16_t[?]", count * PER_VERTEX)
	local sizes = ffi.new("double[?]", width)

	for i = 0, count - 1 do
		local place = same[i]

		if areas[place] > 0 then
			local from, o = place * row, i * PER_VERTEX
			out[o + 2] = to_half(give and give[i] or 1)

			for column = 0, width - 1 do
				local k = from + column * 3
				sizes[column] = slopes[k] * slopes[k] + slopes[k + 1] * slopes[k + 1] + slopes[k + 2] * slopes[k + 2]
			end

			-- the four that matter the most
			for slot = 0, 3 do
				local most, best = 0, -1

				for column = 0, width - 1 do
					if sizes[column] > most then most, best = sizes[column], column end
				end

				if best >= 0 then
					sizes[best] = 0
					out[o + rshift(slot, 1)] = out[o + rshift(slot, 1)] + lshift(bones[best], band(slot, 1) * 8)

					for k = 0, 2 do
						out[o + 4 + slot * 3 + k] = to_half(slopes[from + best * 3 + k] / areas[place])
					end
				end
			end
		end
	end

	return out
end

return weight_slopes
