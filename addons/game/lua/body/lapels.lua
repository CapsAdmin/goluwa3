local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local abs, sqrt, min, max, exp, floor = math.abs, math.sqrt, math.min, math.max, math.exp, math.floor
-- the collar and the lapels of a jacket: strips of cloth that are folded over, swept along the fold. They lie on the
-- jacket at the fold and stand off it at their free edge, which a solid cut out of a distance field is too coarse for.
-- OVER is how far over the jacket the underside is
local OVER = 0.0015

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

-- the front of the field at a height and a distance from the middle
local function on_front(field, y, z)
	local x = 0.22

	for _ = 1, 50 do
		x = x - field(x, y, z) * 0.7
	end

	return x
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

-- options: field (what they lie on, the jacket without anything cut out), tile, detail, lift (how far the free edges stand off),
-- thickness, roll (how much higher the fold is), and as
-- lines of {x, y, z} from the nape to the front the fold and the edge of the collar, and as {y, z} from the button up
-- the fold and the edge of the lapel. The top end of the lapel is where the collar ends. They are sewn together from
-- the fold up to a part of the way to the edge, and cut away from each other from there: the collar straight to the
-- last point of its edge, the lapel down by drop. notch = {part, drop}. lift_left(y, own) is how much higher the left lapel lies
return function(options)
	local mesh = MeshBuilder.New()
	local field, detail = options.field, options.detail
	local lift, thickness, fold_height = options.lift, options.thickness, options.roll
	local columns = max(floor(14 * detail + 0.5), 5)
	local seam, drop = options.notch[1], options.notch[2]
	-- a column runs through the corner of the notch
	local corner = min(max(floor((columns - 1) * seam + 0.5), 1), columns - 2)

	local function column(j)
		j = j - 1

		if j <= corner then return j / corner * seam end

		return seam + (j - corner) / (columns - 1 - corner) * (1 - seam)
	end

	local fold_line, edge_line = {}, {}

	for i, p in ipairs(options.lapel_fold) do
		fold_line[i] = {on_front(field, p[1], p[2]), p[1], p[2]}
	end

	for i, p in ipairs(options.lapel_edge) do
		edge_line[i] = {on_front(field, p[1], p[2]), p[1], p[2]}
	end

	local function over(x, y, z, height)
		local gx, gy, gz = gradient(field, x, y, z)
		return {x + gx * height, y + gy * height, z + gz * height}, {gx, gy, gz}
	end

	local function cut_at(t, w)
		return drop * max(w - seam, 0) / (1 - seam) * smoothstep(0.6, 1, t)
	end

	-- a place on the lapel, t up along it and w from the fold to the edge
	local function lapel(t, w)
		local _, fy, fz = along(fold_line, t)
		local _, ey, ez = along(edge_line, t)
		local y, z = fy + (ey - fy) * w, fz + (ez - fz) * w
		local cut = cut_at(t, w)
		y, z = y - cut * 0.95, z - cut * 0.3
		local x = on_front(field, y, z)
		local across = sqrt((ey - fy) ^ 2 + (ez - fz) ^ 2)
		-- its edge stands off, but not at the button and less at the notch
		local off = smoothstep(0.1, 1, w) * smoothstep(0.01, 0.07, across) * smoothstep(0.17, 0.5, t)
		-- the roll is only at the fold, also where it is narrow
		local roll = fold_height * exp(-(w * max(across, 0.035) / 0.013) ^ 2)
		local height = OVER + thickness / 2 + roll + lift * off * (1 - 0.6 * smoothstep(0.6, 0.95, t))
		-- it comes out of the cloth above the button, so slowly that it is not steep there
		height = height - 0.0095 * (1 - smoothstep(0, 0.4, t))
		return over(x, y, z, height)
	end

	do
		local rows, inner = {out = {}, tile = options.tile, lift = options.lift_left, lengthwise = true}, {}
		local count = max(floor(44 * detail + 0.5), 8)

		for i = 1, count do
			local t = (i - 1) / (count - 1)
			rows[i], rows.out[i] = {}, {}

			for j = 1, columns do
				rows[i][j], rows.out[i][j] = lapel(t, column(j))
			end

			-- around the fold and in, past the edge of the jacket
			local p, n = rows[i][1], rows.out[i][1]
			inner[i] = {
				{p[1] - 0.034, p[2], p[3] + 0.003},
				{p[1] - 0.012, p[2], p[3] - 0.0015},
				{p[1] - 0.003, p[2], p[3] - 0.0025},
				{p[1] + n[1] * 0.0012, p[2], p[3] - 0.0016},
			}
		end

		sweep(mesh, rows, inner, false, thickness)
	end

	do
		local rows, inner = {out = {}, tile = options.tile, flip = true}, {}
		local count = max(floor(56 * detail + 0.5), 10)
		local fold, edge = {unpack(options.collar_fold)}, {}
		fold[#fold + 1] = lapel(1, 0)

		for i, p in ipairs(options.collar_edge) do
			edge[i] = {settle(field, p[1], p[2], p[3], OVER + thickness / 2 + lift * 0.05)}

			-- the middle of the back stays in the middle
			if i == 1 then edge[i][3] = 0 end
		end

		-- how far the end is from a straight line between the fold and the edge
		local last_fold, last_edge, bend = fold[#fold], edge[#edge], {}
		local inner_corner = lapel(1, seam)

		for j = 1, columns do
			local w = column(j)
			local p

			if w <= seam then
				p = lapel(1, w)
			else
				local f = (w - seam) / (1 - seam)
				p = {}

				for k = 1, 3 do
					p[k] = inner_corner[k] + (last_edge[k] - inner_corner[k]) * f
				end
			end

			bend[j] = {}

			for k = 1, 3 do
				bend[j][k] = p[k] - (last_fold[k] + (last_edge[k] - last_fold[k]) * w)
			end
		end

		for i = 1, count do
			local t = (i - 1) / (count - 1)
			local fx, fy, fz = along(fold, t)
			local ex, ey, ez = along(edge, t)
			rows[i], rows.out[i] = {}, {}

			for j = 1, columns do
				local w = column(j)
				local x, y, z = fx + (ex - fx) * w, fy + (ey - fy) * w, fz + (ez - fz) * w
				-- its end lies along the end of the lapel, up to the notch
				local k = smoothstep(0.5, 1, t)
				x, y, z = x + bend[j][1] * k, y + bend[j][2] * k, z + bend[j][3] * k
				-- fuller in the middle, as it is folded over
				local gx, gy, gz = gradient(field, x, y, z)
				local full = 0.004 * 4 * w * (1 - w) * (1 - smoothstep(0.6, 1, t))
				x, y, z = x + gx * full, y + gy * full, z + gz * full
				x, y, z = settle(
					field,
					x,
					y,
					z,
					OVER + thickness / 2 - 0.0015 * smoothstep(0.3, 1, w),
					true
				)
				-- and as flat as that is
				local front = smoothstep(0.65, 0.95, t)
				local raised = smoothstep(0.85, 1, t)
				-- the edge lies on the shoulder all the way around
				local flat = max(front, smoothstep(0.6, 1, w) * smoothstep(0.1, 0.25, t))

				if flat > 0 then
					local height = OVER + thickness / 2 + fold_height * exp(-(w * 0.058 / 0.013) ^ 2) + (
							lift * 0.4 * raised - 0.0015 * (
								1 - raised
							)
						) * smoothstep(0.1, 1, w)
					local sx, sy, sz = settle(field, x, y, z, height)
					x, y, z = x + (sx - x) * flat, y + (sy - y) * flat, z + (sz - z) * flat
				end

				if i == 1 then z = 0 end

				rows[i][j] = {x, y, z}
				local ox, oy, oz = gradient(field, x, y, z)
				rows.out[i][j] = {ox, oy + 0.5, oz}
			end

			-- over the fold and down at the neck, more to the inside at the front
			local p = rows[i][1]
			local ax, az = p[1] + 0.045, p[3]
			local l = sqrt(ax * ax + az * az)
			ax, az = ax / l, az / l
			local front = smoothstep(0.75, 1, t)
			local down = 1 - 0.4 * front
			inner[i] = {
				{
					p[1] - ax * 0.004 - 0.03 * front,
					p[2] - 0.045 * down,
					p[3] - az * 0.004 * (
						1 - front
					) + 0.003 * front,
				},
				{
					p[1] - ax * 0.005 - 0.01 * front,
					p[2] - 0.018 * down,
					p[3] - az * 0.005 * (
						1 - front
					) - 0.0015 * front,
				},
				{p[1] - ax * 0.0045, p[2] - 0.004, p[3] - az * 0.0045},
				{p[1] - ax * 0.0025, p[2] + 0.001, p[3] - az * 0.0025},
			}

			if i == 1 then for _, q in ipairs(inner[i]) do
				q[3] = 0
			end end
		end

		sweep(mesh, rows, inner, true, thickness)
	end

	return mesh
end
