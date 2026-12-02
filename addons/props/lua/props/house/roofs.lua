local railings = import("lua/props/house/railings.lua")
local roofs = {}
local sin, cos, pi = math.sin, math.cos, math.pi

local function parapet(h, height)
	local m, W, D, zf, top, tile = h.m, h.W, h.D, h.zf, h.top, h.config.tile
	m.walls:Box(0, top + height / 2, zf + 0.075, W, height, 0.15, 0.01, tile)
	m.trim:Box(0, top + height + 0.03, zf + 0.06, W + 0.06, 0.06, 0.2, 0.01, tile)

	for _, side in ipairs{-1, 1} do
		m.walls:Box(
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

	m.walls:Box(0, top + height / 2, D - 0.075, W, height, 0.15, 0.01, tile)
	h.collision:Box(0, top + height / 2, zf + 0.075, W, height, 0.15)
end

local function stair_house(h)
	h.m.walls:Box(-h.W / 2 + 1.4, h.top + 1.3, h.D - 2.5, 2.2, 2.6, 3, 0.01, h.config.tile)
end

-- builds the roof and returns where things can stand on it: {y, z0, z1}
function roofs.Add(h, kind)
	local m, W, D, zf, top, fh, tile = h.m, h.W, h.D, h.zf, h.top, h.fh, h.config.tile
	local inner = h.inner

	if kind == "setback" then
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
		railings.Add(h, h.railing, top, zf + 0.05, W - 0.04, back - zf - 0.1)
		return {y = top + fh + 0.16, z0 = back + 1, z1 = D - 1}
	elseif kind == "terrace" then
		railings.Add(h, h.railing, top, zf + 0.05, W - 0.04, D - zf - 0.1)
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

		local columns = math.floor(W / 0.076 * 4 + 0.5)

		h.m.sheet:Patch(columns, 4, function(a, b)
			local x = (a - 0.5) * (W - 0.2)
			local z = z1 + 0.2 - (z1 - z0 + 0.6) * b
			return x,
			top + height + 0.06 + b * 0.25 + sin(x / 0.076 * pi * 2) * 0.009,
			z,
			x / tile,
			z / tile
		end)

		h.collision:Box(0, top + height + 0.15, (z0 + z1) / 2, W, 0.3, z1 - z0)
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
