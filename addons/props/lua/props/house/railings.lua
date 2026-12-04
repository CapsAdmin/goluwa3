local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local railings = {}
local sin, cos, pi, floor = math.sin, math.cos, math.pi, math.floor
local HEIGHT = 1
railings.HEIGHT = HEIGHT
local BALUSTER = {
	{0.0005, 0},
	{0.045, 0},
	{0.045, 0.06},
	{0.03, 0.1},
	{0.028, 0.16},
	{0.05, 0.36},
	{0.055, 0.44},
	{0.04, 0.54},
	{0.024, 0.62},
	{0.03, 0.68},
	{0.045, 0.7},
	{0.045, 0.76},
	{0.0005, 0.76},
}

local function pipe(mesh, a, b, radius, sides)
	mesh:Tube(
		{{a[1], a[2], a[3], radius, 0, 0, 1}, {b[1], b[2], b[3], radius, 0, 0, 1}},
		{sides = sides, u_repeat = 1, v_length = 0.5}
	)
end

-- a thin metal run from (x0, z0) to (x1, z1) standing on y: "iron" with scrolls, anything else plain bars
function railings.Metal(mesh, kind, x0, z0, x1, z1, y)
	local dx, dz = x1 - x0, z1 - z0
	local length = math.sqrt(dx * dx + dz * dz)

	if kind == "iron" then
		pipe(mesh, {x0, y + HEIGHT, z0}, {x1, y + HEIGHT, z1}, 0.018, 6)
		pipe(mesh, {x0, y + 0.08, z0}, {x1, y + 0.08, z1}, 0.012, 6)
		pipe(mesh, {x0, y + HEIGHT - 0.12, z0}, {x1, y + HEIGHT - 0.12, z1}, 0.008, 6)

		for k = 0, floor(length / 0.11) do
			local t = k / floor(length / 0.11)
			local x, zz = x0 + dx * t, z0 + dz * t
			pipe(mesh, {x, y + 0.08, zz}, {x, y + HEIGHT, zz}, 0.007, 4)
		end

		local panels = math.max(1, floor(length / 0.55))
		local ux, uz = dx / length, dz / length

		for k = 0, panels - 1 do
			local t = (k + 0.5) / panels
			local cx, cz = x0 + dx * t, z0 + dz * t

			for _, spec in ipairs{{0.4, 0.09, 1}, {0.62, 0.07, -1}} do
				local ring = {}

				for i = 0, 16 do
					local angle = i / 16 * pi * 1.7 * spec[3]
					local r = spec[2] * (1 - i / 40)
					ring[#ring + 1] = {
						cx + ux * cos(angle) * r,
						y + spec[1] + sin(angle) * r,
						cz + uz * cos(angle) * r,
						0.007,
						0,
						0,
						1,
					}
				end

				mesh:Tube(ring, {sides = 4, u_repeat = 1, v_length = 0.3})
			end
		end

		return
	end

	pipe(mesh, {x0, y + HEIGHT, z0}, {x1, y + HEIGHT, z1}, 0.025, 8)
	pipe(mesh, {x0, y + 0.1, z0}, {x1, y + 0.1, z1}, 0.015, 6)
	local count = floor(length / 0.11)

	for i = 0, count do
		local t = i / count
		local w = (i == 0 or i == count) and 0.04 or 0.016
		mesh:Box(x0 + dx * t, y + HEIGHT / 2, z0 + dz * t, w, HEIGHT, w, 0.002, 0.5)
	end
end

local function run_frame(a, b)
	local dx, dz = b[1] - a[1], b[2] - a[2]
	local length = math.sqrt(dx * dx + dz * dz)
	return length, dx / length, dz / length
end

-- a horizontal section from `y0` to `y0 + height` along the run from `a` to `b`, `extend` past its ends, between `across0` and `across1` to its side
local function bar(mesh, a, b, y0, height, across0, across1, extend, tile)
	local length, dx, dz = run_frame(a, b)

	mesh:Slab(
		{
			{
				{-extend, across0},
				{length + extend, across0},
				{length + extend, across1},
				{-extend, across1},
			},
		},
		height,
		function(u, v, w)
			return a[1] + dx * u - dz * v, y0 + w, a[2] + dz * u + dx * v
		end,
		tile
	)
end

railings.Bar = bar

-- a railing standing on `y` along the plan polyline `points` ({x, z} each)
function railings.Add(h, kind, y, points)
	local m, tile = h.m, h.config.tile

	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local length, dx, dz = run_frame(a, b)

		if kind == "wall" then
			bar(m.walls, a, b, y, HEIGHT, -0.05, 0.05, 0, tile)
			bar(m.trim, a, b, y + HEIGHT, 0.06, -0.08, 0.08, 0.02, tile)
		elseif kind == "screen" then
			local contours = {{{0, 0}, {length, 0}, {length, HEIGHT}, {0, HEIGHT}}}
			local cell = 0.2
			local columns = floor((length - 0.12) / cell)

			for column = 0, columns - 1 do
				for row = 0, floor((HEIGHT - 0.2) / cell) - 1 do
					local hx = length / 2 - columns * cell / 2 + (column + 0.5) * cell
					local hy = 0.12 + (row + 0.5) * cell
					local r = cell * 0.36
					contours[#contours + 1] = {{hx, hy - r}, {hx + r, hy}, {hx, hy + r}, {hx - r, hy}}
				end
			end

			m.walls:Slab(
				contours,
				0.09,
				function(u, v, w)
					return a[1] + dx * u - dz * (w - 0.045), y + v, a[2] + dz * u + dx * (w - 0.045)
				end,
				tile
			)

			bar(m.trim, a, b, y + HEIGHT, 0.06, -0.08, 0.08, 0.02, tile)
		elseif kind == "baluster" or kind == "square" then
			bar(m.trim, a, b, y, 0.12, -0.08, 0.08, 0, tile)
			bar(m.trim, a, b, y + 0.88, 0.12, -0.1, 0.1, 0.02, tile)
			local count = math.max(1, floor(length / 0.15))

			for k = 0, count - 1 do
				local t = (k + 0.5) / count
				local x, z = a[1] + dx * length * t, a[2] + dz * length * t

				if kind == "square" then
					m.trim:Box(x, y + 0.5, z, 0.05, 0.76, 0.05, 0.005, tile)
				else
					local first = m.trim.vertex_count
					m.trim:Lathe(BALUSTER, 8, tile)
					m.trim:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {x, y + 0.12, z})
				end
			end
		elseif kind == "glass" then
			bar(m.panes, a, b, y + 0.05, 0.9, -0.006, 0.006, 0, 1)
			pipe(m.rails, {a[1], y + HEIGHT, a[2]}, {b[1], y + HEIGHT, b[2]}, 0.022, 8)
			local posts = floor(length / 1.2) + 1

			for k = 0, posts do
				m.rails:Box(
					a[1] + dx * length * k / posts,
					y + HEIGHT / 2,
					a[2] + dz * length * k / posts,
					0.03,
					HEIGHT,
					0.03,
					0.003,
					0.5
				)
			end
		else
			h.anchors.railings[#h.anchors.railings + 1] = {
				a[1],
				a[2],
				b[1],
				b[2],
				y,
				kind,
				kind == "iron" and
				h.config.iron_material or
				h.config.rail_material,
			}
		end

		h.collision:Points{
			{a[1] + dz * 0.03, y, a[2] - dx * 0.03},
			{a[1] - dz * 0.03, y, a[2] + dx * 0.03},
			{b[1] + dz * 0.03, y, b[2] - dx * 0.03},
			{b[1] - dz * 0.03, y, b[2] + dx * 0.03},
			{a[1] + dz * 0.03, y + HEIGHT, a[2] - dx * 0.03},
			{a[1] - dz * 0.03, y + HEIGHT, a[2] + dx * 0.03},
			{b[1] + dz * 0.03, y + HEIGHT, b[2] - dx * 0.03},
			{b[1] - dz * 0.03, y + HEIGHT, b[2] + dx * 0.03},
		}
	end
end

return railings
