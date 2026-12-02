local windows = {}
local floor = math.floor

-- a window filling the opening from `sill` to `head` above `y0`, `width` wide, its frame plane at `z`
function windows.Add(h, kind, y0, sill, head, width, z, louvered)
	local m = h.m
	local x0 = -width / 2
	m.panes:Box(0, y0 + (sill + head) / 2, z + 0.03, width, head - sill, 0.02, 0, 1)

	if kind == "sliding" then
		local t = 0.035
		local panels = width > 1.6 and 4 or 2

		for _, y in ipairs{y0 + sill + t / 2, y0 + head - t / 2} do
			m.alu:Box(0, y, z, width, t, 0.06, 0.003, 0.5)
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

	local t = kind == "french" and 0.08 or 0.06
	local transom = kind == "french" and head - 0.5 or head - 0.55

	for _, y in ipairs{y0 + sill + t / 2, y0 + head - t / 2, y0 + transom} do
		m.frames:Box(0, y, z, width, t, 0.08, 0.005, 0.5)
	end

	local leaves = kind == "french" and 2 or h.config.leaves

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

	if kind == "french" then
		for i = 0, leaves - 1 do
			local cx = x0 + t / 2 + (i + 0.5) * (width - t) / leaves
			m.frames:Box(
				cx,
				y0 + sill + (transom - sill) * 0.55,
				z,
				(width - t) / leaves - t,
				0.04,
				0.06,
				0.003,
				0.5
			)
		end
	end

	if louvered then
		local leaf = (width - t) / leaves

		for i = 0, leaves - 1 do
			local x = x0 + t / 2 + (i + 0.5) * leaf

			for y = y0 + sill + t + 0.03, y0 + transom - 0.05, 0.055 do
				m.frames:Box(x, y, z + 0.005, leaf - t, 0.012, 0.05, 0.002, 0.5)
			end
		end
	end
end

-- a moulded surround around an opening, standing `out` proud of the wall plane `z`, with a keystone
function windows.Surround(h, y0, sill, head, width, z, shutters)
	local m, tile = h.m, h.config.tile
	local band, out = 0.12, 0.05
	m.trim:Box(0, y0 + head + band / 2, z - out / 2, width + band * 2, band, out, 0.01, tile)
	m.trim:Box(
		0,
		y0 + head + band + 0.04,
		z - out,
		width + band * 2 + 0.1,
		0.08,
		out * 2,
		0.01,
		tile
	)
	m.trim:Box(0, y0 + head + 0.06, z - out - 0.02, 0.16, 0.22, out, 0.01, tile)

	for _, side in ipairs{-1, 1} do
		m.trim:Box(
			side * (width / 2 + band / 2),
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
		m.trim:Box(0, y0 + sill - 0.04, z - out, width + band * 2 + 0.06, 0.08, out * 2, 0.01, tile)
	end

	if shutters then
		local leaf = width / 2

		for _, side in ipairs{-1, 1} do
			local cx = side * (width / 2 + band + leaf / 2 + 0.02)
			m.frames:Box(cx, y0 + (sill + head) / 2, z - out - 0.02, leaf, head - sill, 0.03, 0.004, 0.5)

			for y = y0 + sill + 0.08, y0 + head - 0.08, 0.06 do
				m.frames:Box(cx, y, z - out - 0.04, leaf - 0.08, 0.015, 0.025, 0.002, 0.5)
			end
		end
	end
end

return windows
