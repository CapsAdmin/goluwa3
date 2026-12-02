local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local railings = {}
local sin, cos, pi, floor = math.sin, math.cos, math.pi, math.floor
local HEIGHT = 1

local function pipe(mesh, a, b, radius, sides)
	mesh:Tube(
		{{a[1], a[2], a[3], radius, 0, 0, 1}, {b[1], b[2], b[3], radius, 0, 0, 1}},
		{sides = sides, u_repeat = 1, v_length = 0.5}
	)
end

-- a run of railing along x at `z`, `width` wide, standing on `y`; `depth` > 0 adds returns toward +z at both ends
function railings.Add(h, kind, y, z, width, depth)
	local m, tile = h.m, h.config.tile
	local runs = {{-width / 2, z, width / 2, z}}

	if depth > 0 then
		for _, side in ipairs{-1, 1} do
			runs[#runs + 1] = {side * (width / 2 - 0.02), z, side * (width / 2 - 0.02), z + depth}
		end
	end

	if kind == "wall" or kind == "screen" then
		for i, run in ipairs(runs) do
			local length = math.max(math.abs(run[3] - run[1]), math.abs(run[4] - run[2]))
			local along_x = run[2] == run[4]
			local cx, cz = (run[1] + run[3]) / 2, (run[2] + run[4]) / 2

			if kind == "screen" and i == 1 then
				local contours = {
					{{-length / 2, 0}, {length / 2, 0}, {length / 2, HEIGHT}, {-length / 2, HEIGHT}},
				}
				local cell = 0.2
				local columns = floor((length - 0.12) / cell)

				for column = 0, columns - 1 do
					for row = 0, floor((HEIGHT - 0.2) / cell) - 1 do
						local hx = -columns * cell / 2 + (column + 0.5) * cell
						local hy = 0.12 + (row + 0.5) * cell
						local r = cell * 0.36
						contours[#contours + 1] = {{hx, hy - r}, {hx + r, hy}, {hx, hy + r}, {hx - r, hy}}
					end
				end

				m.walls:Slab(
					contours,
					0.09,
					function(u, v, w)
						return cx + u, y + v, cz - 0.045 + w
					end,
					tile
				)
			elseif along_x then
				m.walls:Box(cx, y + HEIGHT / 2, cz, length, HEIGHT, 0.1, 0.01, tile)
			else
				m.walls:Box(cx, y + HEIGHT / 2, cz, 0.1, HEIGHT, length, 0.01, tile)
			end

			if along_x then
				m.trim:Box(cx, y + HEIGHT + 0.03, cz, length + 0.04, 0.06, 0.16, 0.01, tile)
			else
				m.trim:Box(cx, y + HEIGHT + 0.03, cz, 0.16, 0.06, length, 0.01, tile)
			end
		end
	elseif kind == "baluster" then
		local spacing = 0.15
		local profile = {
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

		for _, run in ipairs(runs) do
			local dx, dz = run[3] - run[1], run[4] - run[2]
			local length = math.sqrt(dx * dx + dz * dz)
			local cx, cz = (run[1] + run[3]) / 2, (run[2] + run[4]) / 2
			local along_x = run[2] == run[4]
			local sx, sz = along_x and length or 0.16, along_x and 0.16 or length
			m.trim:Box(cx, y + 0.06, cz, sx, 0.12, sz, 0.01, tile)
			m.trim:Box(cx, y + 0.12 + 0.76 + 0.06, cz, sx + 0.04, 0.12, sz + 0.04, 0.015, tile)

			for k = 0, floor(length / spacing) - 1 do
				local t = (k + 0.5) / floor(length / spacing)
				local first = m.trim.vertex_count
				m.trim:Lathe(profile, 8, tile)
				m.trim:Transform(
					first,
					{1, 0, 0},
					{0, 1, 0},
					{0, 0, 1},
					{run[1] + dx * t, y + 0.12, run[2] + dz * t}
				)
			end
		end
	elseif kind == "iron" then
		local metal = m.iron

		for _, run in ipairs(runs) do
			local a, b = {run[1], y + HEIGHT, run[2]}, {run[3], y + HEIGHT, run[4]}
			pipe(metal, a, b, 0.018, 6)
			pipe(metal, {run[1], y + 0.08, run[2]}, {run[3], y + 0.08, run[4]}, 0.012, 6)
			pipe(
				metal,
				{run[1], y + HEIGHT - 0.12, run[2]},
				{run[3], y + HEIGHT - 0.12, run[4]},
				0.008,
				6
			)
			local dx, dz = run[3] - run[1], run[4] - run[2]
			local length = math.sqrt(dx * dx + dz * dz)

			for k = 0, floor(length / 0.11) do
				local t = k / floor(length / 0.11)
				local x, zz = run[1] + dx * t, run[2] + dz * t
				pipe(metal, {x, y + 0.08, zz}, {x, y + HEIGHT, zz}, 0.007, 4)
			end

			local panels = math.max(1, floor(length / 0.55))

			for k = 0, panels - 1 do
				local t = (k + 0.5) / panels
				local cx, cz = run[1] + dx * t, run[2] + dz * t
				local ux, uz = dx / length, dz / length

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

					metal:Tube(ring, {sides = 4, u_repeat = 1, v_length = 0.3})
				end
			end
		end
	elseif kind == "glass" then
		for _, run in ipairs(runs) do
			local dx, dz = run[3] - run[1], run[4] - run[2]
			local length = math.sqrt(dx * dx + dz * dz)
			local cx, cz = (run[1] + run[3]) / 2, (run[2] + run[4]) / 2
			local along_x = dz == 0
			m.panes:Box(
				cx,
				y + 0.5,
				cz,
				along_x and length or 0.012,
				0.9,
				along_x and 0.012 or length,
				0,
				1
			)
			pipe(m.rails, {run[1], y + HEIGHT, run[2]}, {run[3], y + HEIGHT, run[4]}, 0.022, 8)

			for k = 0, floor(length / 1.2) + 1 do
				local t = k / (floor(length / 1.2) + 1)
				local x, zz = run[1] + dx * t, run[2] + dz * t
				m.rails:Box(x, y + HEIGHT / 2, zz, 0.03, HEIGHT, 0.03, 0.003, 0.5)
			end
		end
	else
		for _, run in ipairs(runs) do
			local dx, dz = run[3] - run[1], run[4] - run[2]
			local length = math.sqrt(dx * dx + dz * dz)
			pipe(m.rails, {run[1], y + HEIGHT, run[2]}, {run[3], y + HEIGHT, run[4]}, 0.025, 8)
			pipe(m.rails, {run[1], y + 0.1, run[2]}, {run[3], y + 0.1, run[4]}, 0.015, 6)
			local count = floor(length / 0.11)

			for i = 0, count do
				local t = i / count
				local w = (i == 0 or i == count) and 0.04 or 0.016
				m.rails:Box(run[1] + dx * t, y + HEIGHT / 2, run[2] + dz * t, w, HEIGHT, w, 0.002, 0.5)
			end
		end
	end

	h.collision:Box(0, y + HEIGHT / 2, z, width, HEIGHT, 0.06)
end

return railings
