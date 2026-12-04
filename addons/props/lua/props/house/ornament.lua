local ornament = {}
local floor = math.floor
local COLUMN = {
	{0.0005, 0},
	{0.17, 0},
	{0.17, 0.08},
	{0.15, 0.1},
	{0.15, 0.14},
	{0.125, 0.18},
	{0.11, 0.26},
	{0.1, 0.6},
	{0.1, 0.7},
	{0.12, 0.74},
	{0.14, 0.8},
	{0.17, 0.82},
	{0.17, 0.9},
	{0.0005, 0.9},
}

-- a lathed column with a base and a capital from y0 to y1 at (x, z); the shaft stretches, the ends keep their size
local function column(mesh, x, z, y0, y1, tile)
	local height = y1 - y0
	local profile = {}

	for i, p in ipairs(COLUMN) do
		local y = p[2]

		if y >= 0.6 then
			y = height - (0.9 - y)
		elseif y > 0.26 then
			y = 0.26 + (y - 0.26) / 0.34 * (height - 0.56)
		end

		profile[i] = {p[1], y}
	end

	local first = mesh.vertex_count
	mesh:Lathe(profile, 12, tile)
	mesh:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {x, y0, z})
end

-- round columns standing on the corners of a balcony up to the slab of the floor above when that floor has one
function ornament.Columns(h)
	for _, slab in ipairs(h.slabs) do
		if slab.corners then
			local above

			for _, other in ipairs(h.slabs) do
				if other.k == slab.k + 1 and other.col == slab.col and other.corners then
					above = other
				end
			end

			if above then
				local fy = h.G + (slab.k - 1) * h.fh

				for i, corner in ipairs(slab.corners) do
					local z = math.max(corner[2], above.corners[i][2])
					column(h.m.accent, corner[1], z, fy + 0.15, fy + h.fh, h.config.tile)
					h.collision:Box(corner[1], fy + h.fh / 2, z, 0.3, h.fh - 0.3, 0.3)
				end
			end
		end
	end
end

-- a band of small blocks under the front edge of every balcony slab
function ornament.Dentils(h)
	local m, tile = h.m, h.config.tile

	for _, slab in ipairs(h.slabs) do
		if slab.edge then
			local fy = h.G + (slab.k - 1) * h.fh

			for i = 1, #slab.edge - 1 do
				local a, b = slab.edge[i], slab.edge[i + 1]
				local dx, dz = b[1] - a[1], b[2] - a[2]
				local length = math.sqrt(dx * dx + dz * dz)
				local count = math.max(1, floor(length / 0.16))

				for j = 0, count - 1 do
					local t = (j + 0.5) / count
					m.accent:Box(a[1] + dx * t, fy - 0.06, a[2] + dz * t + 0.06, 0.07, 0.12, 0.1, 0.005, tile)
				end
			end

			m.accent:Box(
				(slab.col.e0 + slab.col.e1) / 2,
				fy - 0.15,
				h.zf - 0.04,
				slab.col.e1 - slab.col.e0,
				0.06,
				0.08,
				0.005,
				tile
			)
		end
	end
end

-- a cornice at the top of every floor across the whole front
function ornament.Cornices(h)
	local m, W, tile, zf = h.m, h.W, h.config.tile, h.zf

	for k = 1, h.floors - 1 do
		local fy = h.G + (k - 1) * h.fh
		m.trim:Box(0, fy + h.fh - 0.06, zf - 0.06, W + 0.12, 0.12, 0.12, 0.01, tile)
		m.trim:Box(0, fy + h.fh - 0.16, zf - 0.03, W + 0.06, 0.08, 0.06, 0.01, tile)
	end
end

-- flat pilasters on the piers with a block at every floor line
function ornament.Pilasters(h)
	local m, W, tile, zf = h.m, h.W, h.config.tile, h.zf

	for _, side in ipairs{-1, 1} do
		local x = side * (W / 2 - h.pier / 2)
		m.accent:Box(x, (h.G + h.top) / 2, zf - 0.04, h.pier + 0.06, h.top - h.G, 0.08, 0.01, tile)

		for k = 0, h.floors - 1 do
			m.accent:Box(x, h.G + k * h.fh + 0.08, zf - 0.07, h.pier + 0.14, 0.16, 0.14, 0.01, tile)
		end
	end
end

-- a deep frame standing `depth` in front of the column `col` from the first floor to above the roof line
function ornament.Frame(h, col, depth)
	local m, tile, zf = h.m, h.config.tile, h.zf
	local y0, y1 = h.G, h.top + 0.6
	local z = zf - depth / 2

	for _, x in ipairs{col.x0 - 0.1, col.x1 + 0.1} do
		m.accent:Box(x, (y0 + y1) / 2, z, 0.2, y1 - y0, depth, 0.01, tile)
		h.collision:Box(x, (y0 + y1) / 2, z, 0.2, y1 - y0, depth)
	end

	m.accent:Box((col.x0 + col.x1) / 2, y1 - 0.15, z, col.x1 - col.x0 + 0.4, 0.3, depth, 0.01, tile)
end

return ornament
