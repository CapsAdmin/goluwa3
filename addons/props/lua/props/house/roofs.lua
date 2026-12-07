local railings = import("lua/props/house/railings.lua")
local props = import("lua/props/props.lua")
local windows = import("lua/props/house/windows.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
local roofs = {}

local function parapet(h, height)
	local m, W, D, zf, top, tile = h.m, h.W, h.D, h.zf, h.top, h.config.tile
	m.walls:Box(0, top + height / 2, zf + 0.075, W, height, 0.15, 0.01, tile)
	m.trim:Box(0, top + height + 0.03, zf + 0.06, W + 0.06, 0.06, 0.2, 0.01, tile)

	for _, side in ipairs{-1, 1} do
		m.sides:Box(
			side * (W / 2 - 0.075),
			top + height / 2,
			(zf + D) / 2,
			0.15,
			height,
			D - zf,
			0.01,
			tile
		)
	end

	m.sides:Box(0, top + height / 2, D - 0.075, W, height, 0.15, 0.01, tile)
	h.collision:Box(0, top + height / 2, zf + 0.075, W, height, 0.15)
end

-- side and back walls of the roof behind `z`
local function parapet_back(h, height, z)
	local m, W, D, top, tile = h.m, h.W, h.D, h.top, h.config.tile

	for _, side in ipairs{-1, 1} do
		m.sides:Box(
			side * (W / 2 - 0.075),
			top + height / 2,
			(z + D) / 2,
			0.15,
			height,
			D - z,
			0.01,
			tile
		)
	end

	m.sides:Box(0, top + height / 2, D - 0.075, W, height, 0.15, 0.01, tile)
end

local function stair_house(h)
	h.m.sides:Box(
		h.stair_side * (h.W / 2 - 1.4),
		h.top + 1.3,
		h.D - 2.5,
		2.2,
		2.6,
		3,
		0.01,
		h.config.tile
	)
end

-- a railing along the front of the roof with returns back to `z1`
local function front_railing(h, y, z1)
	local x, z = h.W / 2 - 0.02, h.zf + 0.05
	railings.Add(h, h.railing, y, {{-x, z1}, {-x, z}, {x, z}, {x, z1}})
end

local function front_plane(z)
	return function(u, v, w)
		return u, v, z + w
	end
end

local function circle(cx, cy, r, steps)
	local points = {}

	for i = 0, steps - 1 do
		local angle = i / steps * pi * 2
		points[#points + 1] = {cx + cos(angle) * r, cy + sin(angle) * r}
	end

	return points
end

-- a round window of radius `r` at (x, y) in a wall whose front is at `z`
local function round_window(h, x, y, r, z)
	local m = h.m
	m.panes:Slab({circle(x, y, r, 24)}, 0.02, front_plane(z + 0.1), 1)
	m.frames:Slab(
		{circle(x, y, r, 24), circle(x, y, r - 0.07, 24)},
		0.08,
		front_plane(z + 0.04),
		0.5
	)
	m.frames:Box(x, y, z + 0.08, r * 2 - 0.1, 0.05, 0.05, 0.003, 0.5)
	m.frames:Box(x, y, z + 0.08, 0.05, r * 2 - 0.1, 0.05, 0.003, 0.5)
end

-- a gable facing the street: a wall triangle at `z0` from `y` up `rise`, tiled slopes from `eave` in front of it back
-- to `z1`, fascia boards along the rakes and a vent in the middle ("round" or "arch")
local function gable_front(h, y, rise, z0, z1, eave, vent)
	local m, W, tile = h.m, h.W, h.config.tile
	local half = W / 2 + eave
	local slope = math.sqrt(half * half + (rise * half / (W / 2)) ^ 2)
	local c, s = half / slope, rise * half / (W / 2) / slope
	local apex = y + rise

	for _, side in ipairs{-1, 1} do
		m.tiles:Slab(
			{{{z0 - eave, 0}, {z1, 0}, {z1, slope}, {z0 - eave, slope}}},
			0.06,
			function(u, v, w)
				return side * v * c, apex - v * s + w, u
			end,
			1.5
		)

		local foot = apex - slope * s
		m.trim:Slab(
			{
				{
					{side * half, foot},
					{0, apex},
					{0, apex - 0.2},
					{side * (
						half - 0.05
					), foot - 0.18},
				},
			},
			0.05,
			front_plane(z0 - eave - 0.05),
			tile
		)
	end

	local triangle = {{-W / 2, y}, {W / 2, y}, {0, apex}}
	local contours = {triangle}
	local o

	if vent == "round" then
		local r = math.min(0.55, rise * 0.22, W * 0.14)
		contours[2] = circle(0, y + rise * 0.36, r, 24)
		round_window(h, 0, y + rise * 0.36, r, z0)
	elseif vent == "arch" then
		local width = math.min(1.2, W * 0.3)
		o = {
			x = 0,
			y = y,
			sill = 0.15,
			head = math.min(rise * 0.62, 0.15 + width / 2 + 1.2),
			width = width,
			kind = "french",
			arch = true,
		}
		contours[2] = windows.Outline(o)
		windows.Add(h, o, z0 + 0.12, false)
		windows.Surround(h, o, z0, false)
	end

	m.walls:Slab(contours, 0.2, front_plane(z0), tile)
	m.sides:Slab({triangle}, 0.15, front_plane(z1 - 0.15), tile)
	m.trim:Box(0, y + 0.06, z0 - 0.06, W + 0.12, 0.12, 0.14, 0.01, tile)
	h.collision:Points{
		{-W / 2, y, z0},
		{W / 2, y, z0},
		{0, apex, z0},
		{-W / 2, y, z1},
		{W / 2, y, z1},
		{0, apex, z1},
	}
end

-- builds the roof and returns where things can stand on it: {y, z0, z1}
function roofs.Add(h, kind)
	local m, W, D, zf, top, fh, tile = h.m, h.W, h.D, h.zf, h.top, h.fh, h.config.tile
	local inner = h.inner

	if kind == "hat" then
		local depth, height = 3.4, 2.7
		local z1 = zf + depth
		front_railing(h, top, z1)

		for _, side in ipairs{-1, 1} do
			local x = side * (W / 2 - 0.15)
			m.walls:Box(x, top + height / 2, zf + 0.15, 0.3, height, 0.3, 0.01, tile)
			m.sides:Box(x, top + height / 2, (zf + 0.3 + z1) / 2, 0.3, height, depth - 0.3, 0.01, tile)
			h.collision:Box(x, top + height / 2, (zf + z1) / 2, 0.3, height, depth)
		end

		m.walls:Box(0, top + height / 2, z1 - 0.1, W - 0.6, height, 0.2, 0, tile)
		local y0, y1 = top + height - 0.7, top + height
		local contours = {
			{
				{-W / 2 - 0.15, y0},
				{W / 2 + 0.15, y0},
				{W / 2 + 0.15, y1},
				{-W / 2 - 0.15, y1},
			},
		}

		for i = -1, 1 do
			local x, y, r = i * W * 0.22, (y0 + y1) / 2, 0.17
			contours[#contours + 1] = {{x, y - r}, {x + r, y}, {x, y + r}, {x - r, y}}
		end

		m.walls:Slab(contours, 0.2, front_plane(zf - 0.35), tile)
		m.walls:Box(0, y1 + 0.1, (zf - 0.35 + z1) / 2, W + 0.3, 0.2, depth + 0.35, 0.01, tile)
		m.trim:Box(0, y1 + 0.22, zf - 0.36, W + 0.34, 0.06, 0.06, 0.005, tile)
		h.collision:Box(0, y1 + 0.1, (zf - 0.35 + z1) / 2, W + 0.3, 0.2, depth + 0.35)
		parapet_back(h, 0.9, z1)
		stair_house(h)
		return {y = top, z0 = z1 + 0.5, z1 = D - 3.5}
	elseif kind == "spire" then
		parapet(h, 0.3)
		stair_house(h)
		gable_front(h, top + 0.3, W * h.rng:Range(0.85, 1.05), zf, zf + 3, 0.25, "round")
		return {y = top, z0 = zf + 3.5, z1 = D - 3.5}
	elseif kind == "pediment" then
		parapet(h, 0.5)
		stair_house(h)
		gable_front(h, top + 0.5, W * 0.34, zf, zf + 2.5, 0.15, "arch")
		return {y = top, z0 = zf + 3, z1 = D - 3.5}
	elseif kind == "aframe" then
		local rise = W * h.rng:Range(0.7, 0.85)
		gable_front(h, top, rise, zf + 0.5, D, 0.45, "round")
		m.walls:Box(0, top + 0.075, zf + 0.25, W, 0.15, 0.5, 0.01, tile)
		front_railing(h, top + 0.15, zf + 0.5)
		return {y = top, z0 = 1, z1 = 0}
	elseif kind == "canopy" then
		local z0, z1 = zf + 0.1, zf + h.rng:Range(3, 4.5)
		local height, rise, half = 2.3, W * h.rng:Range(0.14, 0.22), W / 2 - 0.12
		front_railing(h, top, z1)
		parapet_back(h, 0.9, z1)
		stair_house(h)

		local function arch(a)
			return (a * 2 - 1) * half, top + height + rise * (1 - (a * 2 - 1) ^ 2)
		end

		local ribs = math.max(2, math.floor((z1 - z0) / 0.9 + 0.5))

		for i = 0, ribs do
			local z = z0 + i * (z1 - z0) / ribs
			local points = {}

			for j = 0, 12 do
				local x, y = arch(j / 12)
				points[#points + 1] = {x, y, z, 0.022, 0, 0, 1}
			end

			m.iron:Tube(points, {sides = 6, u_repeat = 1, v_length = 0.5})

			for j = 1, 9 do
				local x, y = arch(j / 10)
				h.Mesh("plastic_blue"):Box(x * 1.05, y + 0.026, z, 0.035, 0.018, 0.035, 0.006, 0.5)
			end
		end

		for _, x in ipairs{-half, half} do
			for _, z in ipairs{z0, z1} do
				m.iron:Box(x, top + height / 2, z, 0.06, height, 0.06, 0.005, 0.5)
			end

			m.iron:Box(x, top + height, (z0 + z1) / 2, 0.06, 0.06, z1 - z0, 0.005, 0.5)
		end

		for _, z in ipairs{z0, z1} do
			m.iron:Tube(
				{{-half, top + height, z, 0.02, 0, 0, 1}, {half, top + height, z, 0.02, 0, 0, 1}},
				{sides = 6, u_repeat = 1, v_length = 0.5}
			)
		end

		for j = 1, 7 do
			local x, y = arch(j / 8)
			m.iron:Tube(
				{{0, top + height, z0, 0.012, 0, 0, 1}, {x, y, z0, 0.012, 0, 0, 1}},
				{sides = 4, u_repeat = 1, v_length = 0.5}
			)
		end

		local z_front, z_back = z0 - 0.2, z1 + 0.15

		m.canopy:Patch(24, 1, function(a, t)
			local x, y = arch(a)
			local z = z_front + (z_back - z_front) * t
			return x * 1.05, y + 0.018, z, a, t
		end)

		return {y = top, z0 = z1 + 0.5, z1 = D - 3.5}
	elseif kind == "cage" then
		local z0, z1 = zf + 0.1, zf + h.rng:Range(3.5, 5)
		local height, half = h.rng:Range(2.3, 2.7), W / 2 - 0.1
		front_railing(h, top, z1)
		parapet_back(h, 0.9, z1)
		stair_house(h)
		local y0 = top + railings.HEIGHT + 0.1
		local posts = math.max(2, math.floor(W / 1.6 + 0.5))

		for i = 0, posts do
			m.iron:Box(
				-half + i * half * 2 / posts,
				top + height / 2,
				z0,
				0.05,
				height,
				0.05,
				0.004,
				0.5
			)
		end

		for _, x in ipairs{-half, half} do
			m.iron:Box(x, top + height / 2, z1, 0.05, height, 0.05, 0.004, 0.5)
			m.iron:Box(x, top + height / 2, (z0 + z1) / 2, 0.05, height, 0.05, 0.004, 0.5)
		end

		for _, y in ipairs{y0, (y0 + top + height) / 2, top + height - 0.03} do
			m.iron:Box(0, y, z0, half * 2, 0.04, 0.03, 0.003, 0.5)

			for _, x in ipairs{-half, half} do
				m.iron:Box(x, y, (z0 + z1) / 2, 0.03, 0.04, z1 - z0, 0.003, 0.5)
			end
		end

		local bar_height = top + height - y0

		for i = 1, math.floor(half * 2 / 0.12) - 1 do
			m.iron:Box(
				-half + i * 0.12,
				(y0 + top + height) / 2,
				z0,
				0.014,
				bar_height,
				0.014,
				0.002,
				0.5
			)
		end

		for i = 1, math.floor((z1 - z0) / 0.12) - 1 do
			for _, x in ipairs{-half, half} do
				m.iron:Box(x, (y0 + top + height) / 2, z0 + i * 0.12, 0.014, bar_height, 0.014, 0.002, 0.5)
			end
		end

		h.collision:Box(0, top + height / 2, z0, half * 2, height, 0.05)
		h.anchors.sheets[#h.anchors.sheets + 1] = {
			x = 0,
			y = top + height + 0.06 - props.corrugations[h.config.sheet_material].depth,
			z = (z0 + z1) / 2,
			width = W + 0.1,
			length = z1 - z0 + 0.5,
			rise = 0.2,
			material = h.config.sheet_material,
		}
		return {y = top, z0 = z1 + 0.5, z1 = D - 3.5}
	elseif kind == "setback_gable" then
		local back = zf + 2.6
		m.walls:Box(0, top + fh / 2, (back + D) / 2, W, fh, D - back, 0.01, tile)
		m.panes:Box(0, top + 1.25, back - 0.01, inner - 1.4, 2.2, 0.02, 0, 1)
		m.frames:Box(0, top + 2.38, back - 0.03, inner - 1.3, 0.06, 0.06, 0.005, 0.5)
		h.collision:Box(0, top + fh / 2, (back + D) / 2, W, fh, D - back)
		front_railing(h, top, back - 0.05)
		gable_front(h, top + fh, W * 0.3, back, D, 0.35, "round")
		return {y = top, z0 = 1, z1 = 0}
	elseif kind == "setback" then
		local back = zf + 2.6
		m.walls:Box(0, top + fh / 2, (back + D) / 2, W, fh, D - back, 0.01, tile)
		m.walls:Box(
			0,
			top + fh + 0.08,
			(back + D) / 2 - 0.3,
			W + 0.1,
			0.16,
			D - back + 0.6,
			0.01,
			tile
		)
		m.panes:Box(0, top + 1.25, back - 0.01, inner - 0.8, 2.2, 0.02, 0, 1)
		m.frames:Box(0, top + 2.38, back - 0.03, inner - 0.7, 0.06, 0.06, 0.005, 0.5)
		h.collision:Box(0, top + fh / 2, (back + D) / 2, W, fh, D - back)
		front_railing(h, top, back - 0.05)
		return {y = top + fh + 0.16, z0 = back + 1, z1 = D - 1}
	elseif kind == "terrace" then
		front_railing(h, top, D - 0.05)
		stair_house(h)

		for _, x in ipairs{-W / 2 + 0.3, W / 2 - 0.3} do
			for _, z in ipairs{zf + 0.4, zf + 3.2} do
				h.m.iron:Box(x, top + 1.25, z, 0.06, 2.5, 0.06, 0.005, 0.5)
			end

			h.m.iron:Box(x, top + 2.5, zf + 1.8, 0.06, 0.06, 2.9, 0.005, 0.5)
		end

		for z = zf + 0.4, zf + 3.2, 0.35 do
			h.m.iron:Box(0, top + 2.55, z, W - 0.5, 0.04, 0.04, 0.003, 0.5)
		end

		return {y = top, z0 = zf + 4, z1 = D - 3.5}
	elseif kind == "frame" then
		parapet(h, 0.6)
		local z0, z1 = zf + 0.4, zf + h.rng:Range(4, 6)
		local height = h.rng:Range(2.4, 2.9)

		for _, x in ipairs{-W / 2 + 0.25, W / 2 - 0.25} do
			for _, z in ipairs{z0, (z0 + z1) / 2, z1} do
				h.m.iron:Box(x, top + height / 2, z, 0.08, height, 0.08, 0.005, 0.5)
			end

			h.m.iron:Box(x, top + height, (z0 + z1) / 2, 0.08, 0.1, z1 - z0, 0.005, 0.5)
		end

		for _, z in ipairs{z0, (z0 + z1) / 2, z1} do
			h.m.iron:Box(0, top + height, z, W - 0.4, 0.1, 0.08, 0.005, 0.5)
		end

		h.anchors.sheets[#h.anchors.sheets + 1] = {
			x = 0,
			y = top + height + 0.06 - props.corrugations[h.config.sheet_material].depth,
			z = (z0 + z1) / 2 - 0.1,
			width = W - 0.2,
			length = z1 - z0 + 0.6,
			rise = 0.25,
			material = h.config.sheet_material,
		}
		stair_house(h)
		return {y = top, z0 = z1 + 0.6, z1 = D - 3.5}
	elseif kind == "hip" then
		parapet(h, 0.4)
		local eave = 0.3
		local x0, x1, z0, z1 = -W / 2 - eave, W / 2 + eave, zf - eave, math.min(D, zf + 5.5)
		local rise = h.rng:Range(1.6, 2.2)
		local ridge = math.max(0, (z1 - z0) - (x1 - x0)) / 2
		local base = top + 0.4
		local apex = {(z0 + z1) / 2 - ridge, (z0 + z1) / 2 + ridge}
		local a, b, c, d = {x0, base, z0}, {x1, base, z0}, {x1, base, z1}, {x0, base, z1}
		local p, q = {0, base + rise, apex[1]}, {0, base + rise, apex[2]}
		local inside = {0, base + rise * 0.3, (z0 + z1) / 2}

		local function uv(x, y, z, nx, ny, nz)
			local along = math.abs(nx) > math.abs(nz) and z or x
			return along / 2, -(y - base) / math.max(0.3, math.sqrt(nx * nx + nz * nz)) / 2
		end

		m.tiles:Polygon({a, b, q, p}, uv, inside)
		m.tiles:Polygon({b, c, q}, uv, inside)
		m.tiles:Polygon({c, d, p, q}, uv, inside)
		m.tiles:Polygon({d, a, p}, uv, inside)
		h.collision:Points{a, b, c, d, p, q}

		for _, side in ipairs{-1, 1} do
			local tower_z = z0 + 0.5
			m.walls:Box(side * (W / 2 - 0.35), base + 0.6, tower_z + 0.3, 0.5, 1.2, 0.5, 0.01, tile)
		end

		return {y = top, z0 = z1 + 0.5, z1 = D - 0.8}
	end

	parapet(h, h.config.parapet)
	stair_house(h)

	if kind == "gable" then
		local rise = W * 0.3
		local outer = {{-W / 2 - 0.05, 0}, {W / 2 + 0.05, 0}, {0, rise}}
		local hole = {{-W / 2 + 0.35, 0.12}, {W / 2 - 0.35, 0.12}, {0, rise - 0.22}}
		local y = top + h.config.parapet

		m.trim:Slab(
			{outer, hole},
			0.12,
			function(u, v, w)
				return u, y + v, zf + w - 0.06
			end,
			tile
		)

		m.walls:Slab({hole}, 0.2, function(u, v, w)
			return u, y + v, zf + w
		end, tile)
	end

	return {y = top, z0 = zf + 1, z1 = D - 3.5}
end

return roofs
