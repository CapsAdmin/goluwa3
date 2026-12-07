local railings = import("lua/props/house/railings.lua")
local windows = import("lua/props/house/windows.lua")
local bays = {}
local sin, pi, floor = math.sin, math.pi, math.floor

local function plane(z)
	return function(u, v, w)
		return u, v, z + w
	end
end

-- the openings of one floor in a column: "single", "arched", "twin" or "door_window"
local function openings(h, layout, open, col, fy, rng)
	local kind = h.window
	local cx, cw = (col.x0 + col.x1) / 2, col.x1 - col.x0
	local margin = open and 0.25 or 0.5

	if h.ornament.shutters or h.ornament.surrounds then
		margin = math.max(margin, 0.45)
	end

	local sill = open and 0.15 or 0.9
	local head = kind == "french" and 2.6 or 2.5

	if layout == "door_window" and not open then layout = "twin" end

	if layout == "twin" and cw - 3 * margin < 1.4 then layout = "single" end

	if layout == "door_window" and cw - 3 * margin < 1.6 then layout = "single" end

	if layout == "single" or layout == "arched" then
		local width = cw - 2 * margin

		if h.ornament.shutters then width = math.min(width, cw * 0.45) end

		local arch = layout == "arched"

		if arch then
			head = h.fh - 0.3
			width = math.min(width, 2 * (head - sill - 1.1))
		end

		return {
			{
				x = cx,
				y = fy,
				sill = sill,
				head = head,
				width = width,
				kind = kind,
				arch = arch,
			},
		}
	elseif layout == "twin" then
		local width = (cw - 3 * margin) / 2

		if h.ornament.shutters then width = math.min(width, cw * 0.22) end

		return {
			{
				x = cx - (width + margin) / 2,
				y = fy,
				sill = sill,
				head = head,
				width = width,
				kind = kind,
			},
			{
				x = cx + (width + margin) / 2,
				y = fy,
				sill = sill,
				head = head,
				width = width,
				kind = kind,
			},
		}
	end

	assert(layout == "door_window", "unknown opening layout " .. tostring(layout))
	local side = rng:Sign()
	local door = 0.9
	local width = cw - 3 * margin - door
	return {
		{
			x = cx + side * (cw / 2 - margin - door / 2),
			y = fy,
			sill = 0.15,
			head = 2.3,
			width = door,
			kind = "door",
		},
		{
			x = cx - side * (cw / 2 - margin - width / 2),
			y = fy,
			sill = kind == "grid" and 0.9 or 0.15,
			head = head,
			width = width,
			kind = kind,
		},
	}
end

-- the plan outline of a bowed balcony from e0 to e1 bulging `depth` in front of z
local function bow_front(e0, e1, z, depth)
	local points = {}

	for i = 0, 12 do
		local t = i / 12
		points[#points + 1] = {e0 + (e1 - e0) * t, z - depth * (0.55 + 0.45 * sin(pi * t))}
	end

	return points
end

bays.BowFront = bow_front

-- one floor `k` of the column `col` ({x0, x1} between its piers, {e0, e1} out to the house edges): `bay.front` is
-- "window", "balcony", "bow", "loggia", "curtain" or "slot" (a stair window half a floor up), `bay.openings` the layout
function bays.Add(h, bay, col, k, rng)
	local m, config, tile = h.m, h.config, h.config.tile
	local fy, fh, tw, zf, B = h.G + (k - 1) * h.fh, h.fh, h.tw, h.zf, config.balcony
	local front = bay.front
	local cx, cw = (col.x0 + col.x1) / 2, col.x1 - col.x0
	local zw = front == "loggia" and zf + B or zf
	local slab = {front = front, k = k, col = col}
	h.slabs[#h.slabs + 1] = slab

	if front == "curtain" then
		m.curtain:Box(cx, fy + fh / 2, zf + 0.05, cw, fh, 0.03, 0, 1)
		m.walls:Box(cx, fy + fh / 2, (zf + 0.07 + h.CORE) / 2, cw, fh, h.CORE - zf - 0.07, 0, tile)
		local columns = math.max(2, floor(cw / 1.1 + 0.5))

		for i = 0, columns do
			m.alu:Box(col.x0 + i * cw / columns, fy + fh / 2, zf + 0.02, 0.06, fh, 0.06, 0.004, 0.5)
		end

		m.alu:Box(cx, fy, zf + 0.02, cw, 0.12, 0.06, 0.004, 0.5)
		m.alu:Box(cx, fy + 1.05, zf + 0.02, cw, 0.05, 0.06, 0.004, 0.5)
		h.anchors.ledges[#h.anchors.ledges + 1] = {cx + rng:Sign() * (cw / 2 - 0.45), fy + 0.4, zf, k, "wall"}
		return
	end

	local list

	if front == "slot" then
		list = {
			{
				x = cx,
				y = fy,
				sill = fh * 0.55,
				head = fh - 0.15,
				width = math.min(0.6, cw - 0.3),
				kind = "slot",
			},
		}
	else
		list = openings(h, bay.openings, front ~= "window", col, fy, rng)
	end

	local spans = {}

	for _, o in ipairs(list) do
		spans[#spans + 1] = {o.x - o.width / 2, o.x + o.width / 2}
	end

	table.sort(spans, function(a, b)
		return a[1] < b[1]
	end)

	local piers = {}

	for i = 2, #spans do
		piers[#piers + 1] = (spans[i - 1][2] + spans[i][1]) / 2
	end

	local outline = {{col.x0, fy}}

	for i = 1, #piers do
		outline[#outline + 1] = {piers[i], fy}
	end

	outline[#outline + 1] = {col.x1, fy}
	outline[#outline + 1] = {col.x1, fy + fh}

	for i = #piers, 1, -1 do
		outline[#outline + 1] = {piers[i], fy + fh}
	end

	outline[#outline + 1] = {col.x0, fy + fh}
	local contours = {outline}

	for _, o in ipairs(list) do
		contours[#contours + 1] = windows.Outline(o)
	end

	m.walls:Slab(contours, tw, plane(zw), tile)

	if zw + tw < h.CORE then
		m.walls:Box(cx, fy + fh / 2, (zw + tw + h.CORE) / 2, cw, fh, h.CORE - zw - tw, 0, tile)
	end

	local louvered = rng:Next() < config.louvers

	for _, o in ipairs(list) do
		if o.kind == "slot" then
			m.panes:Box(
				o.x,
				fy + (o.sill + o.head) / 2,
				zw + tw * 0.7,
				o.width,
				o.head - o.sill,
				0.02,
				0,
				1
			)
			local bars = floor(o.width / 0.1)

			for i = 1, bars - 1 do
				m.iron:Box(
					o.x - o.width / 2 + i * o.width / bars,
					fy + (o.sill + o.head) / 2,
					zw + tw * 0.4,
					0.016,
					o.head - o.sill,
					0.016,
					0.002,
					0.5
				)
			end

			for _, t in ipairs{0.33, 0.66} do
				m.iron:Box(
					o.x,
					fy + o.sill + (o.head - o.sill) * t,
					zw + tw * 0.4,
					o.width,
					0.03,
					0.012,
					0.002,
					0.5
				)
			end

			m.trim:Box(o.x, fy + o.sill - 0.03, zw - 0.04, o.width + 0.1, 0.06, 0.08, 0.005, tile)
		else
			windows.Add(h, o, zw + tw * 0.6, louvered)

			if h.ornament.surrounds then
				windows.Surround(h, o, zw, h.ornament.shutters and o.kind ~= "door")
			elseif front == "window" and o.sill > 0.3 then
				m.trim:Box(o.x, fy + o.sill - 0.03, zf - 0.05, o.width + 0.16, 0.06, 0.1, 0.005, tile)
			end
		end
	end

	if h.hood ~= "none" then
		for _, o in ipairs(list) do
			if o.kind ~= "slot" and not o.arch then windows.Hood(h, o, zw, h.hood) end
		end
	end

	if front == "balcony" then
		m.walls:Box(cx, fy + 0.075, zf - B / 2, col.e1 - col.e0, 0.15, B, 0.01, tile)
		m.trim:Box(cx, fy + 0.075, zf - B - 0.02, col.e1 - col.e0 + 0.04, 0.17, 0.04, 0.005, tile)
		h.collision:Box(cx, fy + 0.075, zf - B / 2, col.e1 - col.e0, 0.15, B)
		local x0, x1, z = col.e0 + 0.02, col.e1 - 0.02, zf - B + 0.05
		railings.Add(h, h.railing, fy + 0.15, {{x0, zf}, {x0, z}, {x1, z}, {x1, zf}})
		slab.edge = {{col.e0, zf - B}, {col.e1, zf - B}}
		slab.corners = {{col.e0 + 0.15, zf - B + 0.15}, {col.e1 - 0.15, zf - B + 0.15}}
		h.anchors.ledges[#h.anchors.ledges + 1] = {cx + rng:Sign() * (cw / 2 - 0.55), fy + 0.15, zf, k, "balcony"}
	elseif front == "bow" then
		local outline = bow_front(col.e0, col.e1, zf, B)
		local plan = {{col.e1, zf}, {col.e0, zf}}
		local band = {}

		for _, p in ipairs(outline) do
			plan[#plan + 1] = p
		end

		for i = #outline, 1, -1 do
			band[#band + 1] = {outline[i][1], outline[i][2] - 0.02}
		end

		for _, p in ipairs(bow_front(col.e0 + 0.03, col.e1 - 0.03, zf, B - 0.08)) do
			band[#band + 1] = p
		end

		local function floor_plan(y)
			return function(u, v, w)
				return u, y + w, v
			end
		end

		m.walls:Slab({plan}, 0.15, floor_plan(fy), tile)
		m.trim:Slab({band}, 0.17, floor_plan(fy - 0.01), tile)
		local hull = {}

		for _, p in ipairs(plan) do
			hull[#hull + 1] = {p[1], fy, p[2]}
			hull[#hull + 1] = {p[1], fy + 0.15, p[2]}
		end

		h.collision:Points(hull)
		local rail = {{col.e0 + 0.06, zf}}

		for _, p in ipairs(bow_front(col.e0 + 0.06, col.e1 - 0.06, zf, B - 0.1)) do
			rail[#rail + 1] = p
		end

		rail[#rail + 1] = {col.e1 - 0.06, zf}
		railings.Add(h, h.railing, fy + 0.15, rail)
		slab.edge = outline
		slab.corners = {
			{outline[3][1], outline[3][2] + 0.2},
			{outline[11][1], outline[11][2] + 0.2},
		}
		h.anchors.ledges[#h.anchors.ledges + 1] = {cx + rng:Sign() * (cw / 2 - 0.65), fy + 0.15, zf, k, "balcony"}
	elseif front == "loggia" then
		m.walls:Box(cx, fy + 0.075, (zf + zw) / 2, cw, 0.15, zw - zf, 0, tile)
		m.walls:Box(cx, fy + fh - 0.12, (zf + zw) / 2, cw, 0.24, zw - zf, 0, tile)
		railings.Add(h, h.railing, fy + 0.15, {{col.x0, zf + 0.05}, {col.x1, zf + 0.05}})
		h.anchors.ledges[#h.anchors.ledges + 1] = {cx + rng:Sign() * (cw / 2 - 0.55), fy + 0.15, zw, k, "loggia"}
	else
		m.trim:Box(cx, fy + 0.08, zf - 0.04, col.e1 - col.e0, 0.16, 0.08, 0.01, tile)

		if front == "window" then
			h.anchors.ledges[#h.anchors.ledges + 1] = {cx + rng:Sign() * (cw / 2 - 0.45), fy + 0.35, zf, k, "wall"}
		end
	end

	if h.ornament.eaves and front ~= "slot" and rng:Next() < 0.75 then
		local reach = ((front == "balcony" or front == "bow") and B or 0) + 0.55
		local ey = fy + fh - 0.05
		local e0, e1 = col.e0 - 0.08, col.e1 + 0.08

		m.tiles:Slab(
			{{{e0, 0}, {e1, 0}, {e1, 1}, {e0, 1}}},
			0.04,
			function(u, v, w)
				return u, ey - v * reach * 0.45 + w, zf - v * reach
			end,
			1.5
		)

		m.walls:Box(cx, ey + 0.02, zf - 0.05, e1 - e0, 0.08, 0.12, 0.005, tile)
	end
end

return bays
