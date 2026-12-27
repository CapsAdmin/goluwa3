local sqrt, min, max, floor = math.sqrt, math.min, math.max, math.floor
-- strips of cloth that are folded over and swept along the fold, for collars and lapels
local sweep_cloth = {}

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function normalize(x, y, z)
	local l = sqrt(x * x + y * y + z * z)

	if l < 1e-9 then return 0, 1, 0 end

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

-- a smooth line through points, t from 0 to 1
local function along(points, t)
	local at = min(t * (#points - 1), #points - 1 - 1e-6)
	local i = floor(at)
	local f = at - i
	local b, c = points[i + 1], points[i + 2]
	local a, d = points[i] or b, points[i + 3] or c
	local out = {}

	for k = 1, 3 do
		out[k] = 0.5 * (
				2 * b[k] + (
					c[k] - a[k]
				) * f + (
					2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]
				) * f * f + (
					3 * b[k] - a[k] - 3 * c[k] + d[k]
				) * f * f * f
			)
	end

	return out[1], out[2], out[3]
end

-- moves a point to a height over the field, or only up to it
local function settle(field, x, y, z, height, only_up)
	for _ = 1, 6 do
		local off = height - field(x, y, z)

		if only_up and off <= 0 then break end

		local gx, gy, gz = gradient(field, x, y, z)
		x, y, z = x + gx * off * 0.9, y + gy * off * 0.9, z + gz * off * 0.9
	end

	return x, y, z
end

-- a strip along rows of points: rows[i][j] is the middle of the cloth from the fold (j = 1) to the free edge. inner[i]
-- are more points from the fold on, down into the jacket. Both sides of the body get one
local function sweep(mesh, rows, inner, closed_back, thickness)
	local count = #rows
	local width = #rows[1]
	local h = thickness / 2
	-- the line around a section of the cloth: over it, around the edge, and back under it
	local sections = {}

	for i = 1, count do
		local line = {}

		for _, p in ipairs(inner[i]) do
			line[#line + 1] = p
		end

		local normals = {}

		for j = 1, width do
			local a, b = rows[max(i - 1, 1)][j], rows[min(i + 1, count)][j]
			local c, d = rows[i][max(j - 1, 1)], rows[i][min(j + 1, width)]
			local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
			local vx, vy, vz = d[1] - c[1], d[2] - c[2], d[3] - c[3]

			-- the other half is a mirror image
			if closed_back and i == 1 then ux, uy = 0, 0 end

			local nx, ny, nz = normalize(uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx)
			local out = rows.out[i][j]

			if nx * out[1] + ny * out[2] + nz * out[3] < 0 then
				nx, ny, nz = -nx, -ny, -nz
			end

			normals[j] = {nx, ny, nz}
			local p = rows[i][j]
			line[#line + 1] = {p[1] + nx * h, p[2] + ny * h, p[3] + nz * h}
		end

		local last, before, n = rows[i][width], rows[i][width - 1], normals[width]
		local ex, ey, ez = normalize(last[1] - before[1], last[2] - before[2], last[3] - before[3])
		line[#line + 1] = {
			last[1] + (
				ex + n[1] * 0.6
			) * h * 0.8,
			last[2] + (
				ey + n[2] * 0.6
			) * h * 0.8,
			last[3] + (
				ez + n[3] * 0.6
			) * h * 0.8,
		}
		line[#line + 1] = {
			last[1] + (
				ex - n[1] * 0.6
			) * h * 0.8,
			last[2] + (
				ey - n[2] * 0.6
			) * h * 0.8,
			last[3] + (
				ez - n[3] * 0.6
			) * h * 0.8,
		}

		for j = width, max(floor(width * 0.3), 1), -1 do
			local p, m = rows[i][j], normals[j]
			line[#line + 1] = {p[1] - m[1] * h, p[2] - m[2] * h, p[3] - m[3] * h}
		end

		sections[i] = line
	end

	local points = #sections[1]

	local function difference(a, b)
		return b[1] - a[1], b[2] - a[2], b[3] - a[3]
	end

	local fold = #inner[1] + 1
	-- which way the fold goes, evened out so that the weave does not swirl where it turns
	local reach = max(floor(count * 0.15), 1)
	local tangents = {}

	for i = 1, count do
		local a, b = sections[max(i - reach, 1)][fold], sections[min(i + reach, count)][fold]
		local x, y, z = difference(a, b)

		-- the other half is a mirror image
		if closed_back and i <= reach then
			local c = sections[reach - i + 2][fold]
			x, y, z = b[1] - c[1], b[2] - c[2], b[3] + c[3]
		end

		tangents[i] = {normalize(x, y, z)}
	end

	-- how far along the strip a point is from where its row starts
	local function shift(i, k)
		local x, y, z = difference(sections[i][fold], sections[i][k])
		local t = tangents[i]
		return x * t[1] + y * t[2] + z * t[3]
	end

	for _, mirror in ipairs{1, -1} do
		local index = {}
		local along_strip = 0

		for i = 1, count do
			index[i] = {}
			local across = 0

			if i > 1 then
				local dx, dy, dz = difference(sections[i - 1][fold], sections[i][fold])
				along_strip = along_strip + sqrt(dx * dx + dy * dy + dz * dz)
			end

			local before = shift(i, 1)

			for k = 1, points do
				local p = sections[i][k]
				-- the left half of a jacket lies over the right one
				local higher = mirror == -1 and rows.lift and rows.lift(p[2], p[3]) or 0
				local ux, uy, uz = difference(sections[max(i - 1, 1)][k], sections[min(i + 1, count)][k])
				local vx, vy, vz = difference(sections[i][max(k - 1, 1)], sections[i][min(k + 1, points)])

				if closed_back and i == 1 then ux, uy = 0, 0 end

				local nx, ny, nz = normalize(uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx)

				if rows.flip then nx, ny, nz = -nx, -ny, -nz end

				if k > 1 then
					local dx, dy, dz = difference(sections[i][k - 1], p)
					local slant = shift(i, k) - before
					across = across + sqrt(max(dx * dx + dy * dy + dz * dz - slant * slant, 0))
				end

				-- a row that is at an angle to the fold does not bend the weave
				before = shift(i, k)
				local strip = along_strip + before
				index[i][k] = mesh:Vertex(
					p[1] + higher,
					p[2],
					p[3] * mirror,
					nx,
					ny,
					nz * mirror,
					(rows.lengthwise and across or strip) * mirror / rows.tile,
					(rows.lengthwise and strip or -across) / rows.tile
				)
			end
		end

		for i = 1, count - 1 do
			for k = 1, points - 1 do
				local a, b, c, d = index[i][k], index[i + 1][k], index[i + 1][k + 1], index[i][k + 1]

				if (mirror == 1) == (rows.flip or false) then
					mesh:Quad(a, d, c, b)
				else
					mesh:Quad(a, b, c, d)
				end
			end
		end

		-- the ends of the strip, between its upper and under side
		local ends = closed_back and {count} or {1, count}

		for _, i in ipairs(ends) do
			local first = #inner[1] + 1
			local over, under = first, points
			local other = min(max(i == 1 and 2 or count - 1, 1), count)
			local nx, ny, nz = normalize(difference(sections[other][first + 1], sections[i][first + 1]))
			local rim = {}

			for k = first, points do
				local p = sections[i][k]
				local higher = mirror == -1 and rows.lift and rows.lift(p[2], p[3]) or 0
				rim[k] = mesh:Vertex(p[1] + higher, p[2], p[3] * mirror, nx, ny, nz * mirror, k * 0.002 / rows.tile, 0)
			end

			while over + 1 < under - 1 do
				local a, b, c, d = rim[over], rim[over + 1], rim[under - 1], rim[under]
				-- both ways around, it is seen from one side only
				mesh:Quad(a, b, c, d)
				mesh:Quad(a, d, c, b)
				over, under = over + 1, under - 1
			end
		end
	end
end

sweep_cloth.Smoothstep = smoothstep
sweep_cloth.Normalize = normalize
sweep_cloth.Gradient = gradient
sweep_cloth.Along = along
sweep_cloth.Settle = settle
sweep_cloth.Sweep = sweep
return sweep_cloth
