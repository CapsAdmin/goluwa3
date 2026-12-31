local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local sweep_cloth = import("lua/body/sweep_cloth.lua")
local sin, cos, sqrt, min, max, pi = math.sin, math.cos, math.sqrt, math.min, math.max, math.pi
local smoothstep, normalize, gradient = sweep_cloth.Smoothstep, sweep_cloth.Normalize, sweep_cloth.Gradient
local along, settle = sweep_cloth.Along, sweep_cloth.Settle

-- each of some points {x, y, z}, from 0 to count, nearer to the ones next to it. The ends stay
local function smooth(points, count, passes)
	for _ = 1, passes do
		local new = {}

		for i = 1, count - 1 do
			local a, b, c = points[i - 1], points[i], points[i + 1]
			new[i] = {}

			for k = 1, 3 do
				new[i][k] = (a[k] + b[k] * 2 + c[k]) / 4
			end
		end

		for i = 1, count - 1 do
			for k = 1, 3 do
				points[i][k] = new[i][k]
			end
		end
	end
end

-- a tie: what goes around the neck and the knot, which bend with the body, and the blade, which is simulated. shell is what is
-- worn under it (garments.lua), tile the meters of a texture and detail how fine it is
local tie = {}
local PREFIX = "ValveBiped.Bip01_"
-- how far off the shirt it is
local OVER = 0.0012
-- how thick the loop is
local THICK = 0.0024
-- the blade comes out of the knot this far up in it, and is so much narrower than that there
local INSIDE, NARROW = 0.4, 0.8
-- how much of the blade it takes to get as wide as it is, and how long its point is as a share of the width
local WIDENS, POINT = 0.85, 0.5
-- in how many columns the blade is
local COLUMNS = 6

local function on_front(solid, y)
	local x = 0.26

	for _ = 1, 50 do
		x = x - solid(x, y, 0) * 0.7
	end

	return x
end

-- up along the shirt under the knot
local function get_slope(solid, y)
	local above, below = on_front(solid, y + 0.02), on_front(solid, y - 0.02)
	local ux, uy = normalize(above - below, 0.04, 0)
	return ux, uy
end

-- how wide the knot is and how far its front is off the shirt, at a share of its height
local function get_knot(data, share)
	local round = sqrt(max(1 - (max(math.abs(share - 0.5) * 2 - 0.55, 0) / 0.45) ^ 2, 0))
	local wide = data.knot[2] + (data.knot[1] - data.knot[2]) * smoothstep(0, 0.9, share)
	return wide * (0.55 + 0.45 * round), data.knot[4] * (0.35 + 0.65 * round)
end

function tie.tie(data, shell, tile, detail)
	local mesh = MeshBuilder.New()
	local solid, y0 = shell.Solid, data.y
	local high = data.knot[3]
	local ux, uy = get_slope(solid, y0)
	local nx, ny = uy, -ux
	local x0 = on_front(solid, y0)
	local columns, rows = max(math.floor(32 * detail + 0.5), 8), max(math.floor(18 * detail + 0.5), 6)
	local first = mesh:GetVertexCount()

	mesh:Patch(columns, rows, function(s, t)
		local around = -s * 2 * pi
		local wide, deep = get_knot(data, t)
		local up = (t - 0.5) * high
		local c, side = cos(around), sin(around)
		-- flat behind and full in front
		local out = OVER + deep / 2 + c * deep / 2 * (c > 0 and 1 or 0.9)
		local z = side * wide / 2 * (1 - 0.12 * max(c, 0) ^ 2)
		return x0 + ux * up + nx * out,
		y0 + uy * up + ny * out,
		z,
		-- the cloth is wound around it at an angle
		(up * 0.35 - z) / tile,
		(up + z * 0.35) / tile
	end)

	mesh:WeldNormals(first)
	-- from the nape down into the knot
	local line = {}

	for i, p in ipairs(data.path) do
		line[i] = {p[1], p[2], p[3]}
	end

	line[#line + 1] = {x0, y0 + high * 0.3, data.knot[1] * 0.25}
	local count = max(math.floor(46 * detail + 0.5), 12)

	for _, mirror in ipairs{1, -1} do
		local points, outward, length, before = {}, {}, 0, nil

		for i = 0, count do
			local x, y, z = along(line, i / count)
			x, y, z = settle(solid, x, y, z, OVER + THICK / 2)

			if i == 0 then z = 0 end

			points[i] = {x, y, z}
		end

		-- the cloth under it has small folds that it goes over
		smooth(points, count, 6)

		for i = 0, count do
			local p = points[i]

			if before then
				length = length + sqrt((p[1] - before[1]) ^ 2 + (p[2] - before[2]) ^ 2 + (p[3] - before[3]) ^ 2)
			end

			p[4], before = length, p
			outward[i] = {gradient(solid, p[1], p[2], p[3])}

			if i == 0 then outward[i][3] = 0 end
		end

		smooth(outward, count, 12)
		local index = {}

		for i = 0, count do
			local p, a, b = points[i], points[max(i - 1, 0)], points[min(i + 1, count)]
			local tx, ty, tz = normalize(b[1] - a[1], b[2] - a[2], b[3] - a[3])

			if i == 0 then tx, ty, tz = 0, 0, 1 end

			local ox, oy, oz = normalize(outward[i][1], outward[i][2], outward[i][3])
			local across_x, across_y, across_z = normalize(oy * tz - oz * ty, oz * tx - ox * tz, ox * ty - oy * tx)
			local half = (data.width + (data.knot[1] * 0.5 - data.width) * smoothstep(0.8, 1, i / count)) / 2
			index[i] = {}

			-- once around it, flat with round sides
			for k = 0, 8 do
				local angle = k / 8 * 2 * pi
				local c, s = cos(angle), sin(angle)
				local w = c * half
				local h = s * THICK / 2
				-- its edges are not further in than its middle where the shirt is round
				local x, y, z = p[1] + across_x * w, p[2] + across_y * w, p[3] + across_z * w
				h = h + max(OVER + THICK / 2 - solid(x, y, z), 0)
				local wx, wy, wz = normalize(
					across_x * c * THICK + ox * s * half,
					across_y * c * THICK + oy * s * half,
					across_z * c * THICK + oz * s * half
				)
				index[i][k] = mesh:Vertex(
					x + ox * h,
					y + oy * h,
					(z + oz * h) * mirror,
					wx,
					wy,
					wz * mirror,
					w / tile,
					p[4] * mirror / tile
				)
			end
		end

		for i = 0, count - 1 do
			for k = 0, 7 do
				local a, b, c, d = index[i][k], index[i + 1][k], index[i + 1][k + 1], index[i][k + 1]

				if mirror == 1 then mesh:Quad(a, d, c, b) else mesh:Quad(a, b, c, d) end
			end
		end
	end

	return mesh
end

-- how many particles the blade is
function tie.CountBlade(data)
	return (COLUMNS + 1) * (max(math.floor(data.length / data.cell + 0.5), 4) + 1)
end

-- the blade, and what of it is simulated, see fitting.MoveCloth
function tie.blade(data, shell, tile)
	local mesh = MeshBuilder.New()
	local solid = shell.Solid
	local high, deep = data.knot[3], data.knot[4]
	local ux, uy = get_slope(solid, data.y)
	local out = OVER + deep * 0.45
	local x, y = on_front(solid, data.y) + uy * out, data.y - ux * out
	local rows = max(math.floor(data.length / data.cell + 0.5), 4)
	local step = data.length / rows
	local down = high * (0.5 - INSIDE)
	x, y = x - ux * down, y - uy * down
	local path = {[0] = {x, y}}

	for i = 1, rows do
		local ny = y - step
		-- it lies down on the shirt under the knot
		local off = OVER + 0.01 + deep * 0.3 * (1 - smoothstep(0, 0.06, i * step))
		local nx = max(on_front(solid, ny) + off, x - step * 0.35)
		local l = step / sqrt((nx - x) ^ 2 + step * step)
		x, y = x + (nx - x) * l, y - step * l
		path[i] = {x, y}
	end

	local narrow = data.knot[2] * NARROW
	local point = data.blade * POINT
	local first = mesh:Patch(COLUMNS, rows, function(s, t)
		local side = s * 2 - 1
		-- the middle goes down further than the sides
		local at = t * (data.length - point * math.abs(side)) / step
		local i = min(math.floor(at), rows - 1)
		local f = at - i
		local a, b = path[i], path[i + 1]
		local wide = narrow + (data.blade - narrow) * smoothstep(0, WIDENS, t)
		return a[1] + (b[1] - a[1]) * f,
		a[2] + (b[2] - a[2]) * f,
		-side * wide / 2,
		side * wide / 2 / tile,
		-at * step / tile
	end)
	local columns = COLUMNS + 1
	return mesh,
	{
		{
			first = first,
			count = columns * (rows + 1),
			columns = columns,
			pinned = 2,
			air = data.air,
		},
	}
end

return tie
