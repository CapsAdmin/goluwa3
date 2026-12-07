local windows = {}
local floor, sin, cos, pi = math.floor, math.sin, math.cos, math.pi

-- the outline of an opening in wall plane coordinates (x, y), arched openings get a half circle head
function windows.Outline(o)
	local x0, x1, y0 = o.x - o.width / 2, o.x + o.width / 2, o.y + o.sill

	if not o.arch then
		return {{x0, y0}, {x1, y0}, {x1, o.y + o.head}, {x0, o.y + o.head}}
	end

	local r, spring = o.width / 2, o.y + o.head - o.width / 2
	local outline = {{x0, y0}, {x1, y0}}

	for i = 0, 12 do
		local angle = i / 12 * pi
		outline[#outline + 1] = {o.x + cos(angle) * r, spring + sin(angle) * r}
	end

	return outline
end

local function arc(cx, cy, r0, r1, steps)
	local ring = {}

	if r0 == 0 then
		for i = 0, steps do
			local angle = i / steps * pi
			ring[#ring + 1] = {cx + cos(angle) * r1, cy + sin(angle) * r1}
		end

		return ring
	end

	for i = 0, steps do
		local angle = i / steps * pi
		ring[#ring + 1] = {cx + cos(angle) * r1, cy + sin(angle) * r1}
	end

	for i = steps, 0, -1 do
		local angle = i / steps * pi
		ring[#ring + 1] = {cx + cos(angle) * r0, cy + sin(angle) * r0}
	end

	return ring
end

local function plane(z)
	return function(u, v, w)
		return u, v, z + w
	end
end

-- a frame, glazing bars and panes in the opening `o`, the frame plane at `z`
function windows.Add(h, o, z, louvered)
	local m, kind, x, y0, sill, width = h.m, o.kind, o.x, o.y, o.sill, o.width
	local x0 = x - width / 2
	local head = o.arch and o.head - width / 2 or o.head
	m.panes:Box(x, y0 + (sill + head) / 2, z + 0.03, width, head - sill, 0.02, 0, 1)

	if o.arch then
		local r = width / 2
		m.panes:Slab({arc(x, y0 + head, 0, r, 12)}, 0.02, plane(z + 0.02), 1)
		m.frames:Slab({arc(x, y0 + head, r - 0.07, r, 12)}, 0.08, plane(z - 0.04), 0.5)

		for _, angle in ipairs{pi / 4, pi / 2, pi * 3 / 4} do
			local c, s = cos(angle), sin(angle)
			local nx, ny = -s * 0.02, c * 0.02
			m.frames:Slab(
				{
					{
						{x + nx, y0 + head + ny},
						{
							x + c * (
								r - 0.05
							) + nx,
							y0 + head + s * (
								r - 0.05
							) + ny,
						},
						{
							x + c * (
								r - 0.05
							) - nx,
							y0 + head + s * (
								r - 0.05
							) - ny,
						},
						{x - nx, y0 + head - ny},
					},
				},
				0.05,
				plane(z - 0.025),
				0.5
			)
		end
	end

	if kind == "sliding" then
		local t = 0.035
		local panels = width > 1.6 and 4 or 2

		for _, y in ipairs{y0 + sill + t / 2, y0 + head - t / 2} do
			m.alu:Box(x, y, z, width, t, 0.06, 0.003, 0.5)
		end

		for i = 0, panels do
			m.alu:Box(
				x0 + t / 2 + i * (width - t) / panels,
				y0 + (sill + head) / 2,
				z + (i % 2) * 0.025,
				t,
				head - sill,
				0.04,
				0.003,
				0.5
			)
		end

		return
	end

	local t = kind == "grid" and 0.06 or 0.08
	local transom = o.arch and
		head or
		kind == "door" and
		head - 0.4 or
		kind == "french" and
		head - 0.5 or
		head - 0.55
	local leaves = kind == "grid" and
		h.config.leaves or
		kind == "door" and
		(
			width > 1.2 and
			2 or
			1
		)
		or
		2

	for _, y in ipairs{y0 + sill + t / 2, y0 + head - t / 2, y0 + transom} do
		m.frames:Box(x, y, z, width, t, 0.08, 0.005, 0.5)
	end

	for i = 0, leaves do
		m.frames:Box(
			x0 + t / 2 + i * (width - t) / leaves,
			y0 + (sill + head) / 2,
			z,
			t,
			head - sill,
			0.08,
			0.005,
			0.5
		)
	end

	if kind ~= "grid" and transom - sill > 2 * t + 0.04 then
		for i = 0, leaves - 1 do
			local cx = x0 + t / 2 + (i + 0.5) * (width - t) / leaves
			local leaf = (width - t) / leaves - t

			if kind == "door" then
				m.frames:Box(cx, y0 + sill + 0.55, z + 0.01, leaf, 1, 0.05, 0.005, 0.5)
				m.frames:Box(cx, y0 + sill + 0.55, z - 0.02, leaf - 0.16, 0.8, 0.02, 0.003, 0.5)
			else
				m.frames:Box(cx, y0 + sill + (transom - sill) * 0.55, z, leaf, 0.04, 0.06, 0.003, 0.5)
			end
		end
	end

	if louvered and kind ~= "door" then
		local leaf = (width - t) / leaves
		local first = y0 + sill + t + 0.03

		for i = 0, leaves - 1 do
			h.anchors.louvers[#h.anchors.louvers + 1] = {
				x = x0 + t / 2 + (i + 0.5) * leaf,
				y = first,
				z = z + 0.005,
				width = leaf - t + 0.01,
				count = floor((y0 + transom - 0.05 - first) / 0.055) + 1,
				spacing = 0.055,
				slat = 0.012,
				depth = 0.05,
				material = h.config.frame_material,
			}
		end
	end
end

-- a moulded surround around the opening `o`, standing proud of the wall plane `z`: a keystone, or an archivolt on arched openings
function windows.Surround(h, o, z, shutters)
	local m, tile, x, y0, sill, width = h.m, h.config.tile, o.x, o.y, o.sill, o.width
	local band, out = 0.12, 0.05
	local head = o.arch and o.head - width / 2 or o.head

	if o.arch then
		m.trim:Slab({arc(x, y0 + head, width / 2, width / 2 + band, 12)}, out, plane(z - out), tile)
		m.trim:Box(x, y0 + o.head + band / 2, z - out - 0.01, 0.16, band + 0.1, out, 0.01, tile)
	else
		m.trim:Box(x, y0 + head + band / 2, z - out / 2, width + band * 2, band, out, 0.01, tile)
		m.trim:Box(
			x,
			y0 + head + band + 0.04,
			z - out,
			width + band * 2 + 0.1,
			0.08,
			out * 2,
			0.01,
			tile
		)
		m.trim:Box(x, y0 + head + 0.06, z - out - 0.02, 0.16, 0.22, out, 0.01, tile)
	end

	for _, side in ipairs{-1, 1} do
		m.trim:Box(
			x + side * (width / 2 + band / 2),
			y0 + (sill + head) / 2,
			z - out / 2,
			band,
			head - sill,
			out,
			0.01,
			tile
		)
	end

	if sill > 0.3 then
		m.trim:Box(x, y0 + sill - 0.04, z - out, width + band * 2 + 0.06, 0.08, out * 2, 0.01, tile)
	end

	if shutters then
		local leaf = width / 2

		for _, side in ipairs{-1, 1} do
			local cx = x + side * (width / 2 + band + leaf / 2 + 0.02)
			m.frames:Box(cx, y0 + (sill + head) / 2, z - out - 0.02, leaf, head - sill, 0.03, 0.004, 0.5)
			h.anchors.louvers[#h.anchors.louvers + 1] = {
				x = cx,
				y = y0 + sill + 0.08,
				z = z - out - 0.04,
				width = leaf - 0.08,
				count = floor((head - sill - 0.16) / 0.06) + 1,
				spacing = 0.06,
				slat = 0.015,
				depth = 0.025,
				material = h.config.frame_material,
			}
		end
	end
end

-- a hood over the opening `o` on the wall whose front is at `z`: "tile" a red tile pent roof on two brackets, "slab" a
-- concrete shelf with a fascia
function windows.Hood(h, o, z, kind)
	local m, tile = h.m, h.config.tile
	local x0, x1 = o.x - o.width / 2 - 0.15, o.x + o.width / 2 + 0.15
	local y = o.y + o.head + (h.ornament.surrounds and 0.3 or 0.12)

	if kind == "tile" then
		local reach, drop = 0.55, 0.3

		m.tiles:Slab(
			{{{x0, 0}, {x1, 0}, {x1, 1}, {x0, 1}}},
			0.04,
			function(u, v, w)
				return u, y + drop - v * drop + w, z - v * reach
			end,
			1.5
		)

		m.trim:Box(o.x, y + drop + 0.05, z - 0.03, x1 - x0, 0.08, 0.06, 0.005, tile)

		for _, x in ipairs{x0 + 0.1, x1 - 0.1} do
			local out = reach - 0.1

			m.trim:Slab(
				{{{0, drop}, {out, drop - out / reach * drop}, {0, 0}}},
				0.05,
				function(u, v, w)
					return x - 0.025 + w, y + v, z - u
				end,
				tile
			)
		end
	else
		assert(kind == "slab", "unknown hood " .. tostring(kind))
		m.walls:Box(o.x, y + 0.05, z - 0.2, x1 - x0, 0.1, 0.4, 0.01, tile)
		m.trim:Box(o.x, y + 0.03, z - 0.41, x1 - x0 + 0.02, 0.1, 0.04, 0.005, tile)
	end
end

return windows
