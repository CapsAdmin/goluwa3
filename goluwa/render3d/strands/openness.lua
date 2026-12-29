-- how much of the light from all around reaches the points of hairs (strands.New with IsFree) through the other hairs, and from which side most of
-- it comes, worked out once when the hair is made
local ffi = require("ffi")
local sqrt, floor, exp, min, max = math.sqrt, math.floor, math.exp, math.min, math.max
local CELL = 0.005
local STEPS = 12
-- hair lets most of the light go on that it scatters, so it takes more of it to be dark than what is in the way
local DENSITY = 0.5
local SOLID = 1e4
local DIRECTIONS = {}

for x = -1, 1 do
	for y = -1, 1 do
		for z = -1, 1 do
			local length = sqrt(x * x + y * y + z * z)

			if length > 0 then
				DIRECTIONS[#DIRECTIONS + 1] = {x / length, y / length, z / length}
			end
		end
	end
end

-- points is an array of {x, y, z, radius, last, normal, open} structs. get_height(x, y, z) is how far a place is from the skin. own is how much of the
-- normal that a point has is kept, and dense how much light the hair takes, 1 for what is usual
return function(points, count, get_height, own, dense)
	local low, high = {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}

	for i = 0, count - 1 do
		local p = points[i]
		low[1], low[2], low[3] = min(low[1], p.x), min(low[2], p.y), min(low[3], p.z)
		high[1], high[2], high[3] = max(high[1], p.x), max(high[2], p.y), max(high[3], p.z)
	end

	local ox, oy, oz = low[1] - CELL * 2, low[2] - CELL * 2, low[3] - CELL * 2
	local nx = floor((high[1] - ox) / CELL) + 3
	local ny = floor((high[2] - oy) / CELL) + 3
	local nz = floor((high[3] - oz) / CELL) + 3
	local total = nx * ny * nz
	local thick = ffi.new("float[?]", total)
	-- how open and the direction, for the cells that have hair in them or next to them
	local result = ffi.new("float[?]", total * 4)
	local filled = ffi.new("uint8_t[?]", total)
	local scale = DENSITY * (dense or 1) * 2 * 0.8 / CELL ^ 2

	for i = 0, count - 2 do
		local a, b = points[i], points[i + 1]

		if a.last == 0 then
			local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
			local length = sqrt(dx * dx + dy * dy + dz * dz)
			local pieces = floor(length / CELL * 1.5) + 1
			local amount = length / pieces * (a.radius + b.radius) * 0.5 * scale

			for k = 0, pieces - 1 do
				local t = (k + 0.5) / pieces
				local x = floor((a.x + dx * t - ox) / CELL)
				local y = floor((a.y + dy * t - oy) / CELL)
				local z = floor((a.z + dz * t - oz) / CELL)
				local at = (z * ny + y) * nx + x
				thick[at] = thick[at] + amount
			end
		end

		local x = floor((a.x - ox) / CELL - 0.5)
		local y = floor((a.y - oy) / CELL - 0.5)
		local z = floor((a.z - oz) / CELL - 0.5)

		for c = 0, 7 do
			filled[((z + floor(c / 4)) * ny + y + floor(c / 2) % 2) * nx + x + c % 2] = 1
		end
	end

	for z = 0, nz - 1 do
		for y = 0, ny - 1 do
			for x = 0, nx - 1 do
				if
					get_height(ox + (x + 0.5) * CELL, oy + (y + 0.5) * CELL, oz + (z + 0.5) * CELL) < -CELL * 0.5
				then
					thick[(z * ny + y) * nx + x] = SOLID
				end
			end
		end
	end

	for z = 1, nz - 2 do
		for y = 1, ny - 2 do
			for x = 1, nx - 2 do
				local at = (z * ny + y) * nx + x

				if filled[at] == 1 then
					local sum, bx, by, bz = 0, 0, 0, 0
					local inside = thick[at] < SOLID and thick[at] * 0.5 or 0

					for i = 1, #DIRECTIONS do
						local direction = DIRECTIONS[i]
						local dx, dy, dz = direction[1], direction[2], direction[3]
						local depth = inside

						for step = 1, STEPS do
							local px = floor(x + 0.5 + dx * step)
							local py = floor(y + 0.5 + dy * step)
							local pz = floor(z + 0.5 + dz * step)

							if px < 0 or py < 0 or pz < 0 or px >= nx or py >= ny or pz >= nz then break end

							depth = depth + thick[(pz * ny + py) * nx + px]

							if depth > 8 then break end
						end

						local through = exp(-depth)
						sum = sum + through
						bx, by, bz = bx + dx * through, by + dy * through, bz + dz * through
					end

					result[at * 4] = min(sum / #DIRECTIONS * 1.6, 1)
					local length = max(sqrt(bx * bx + by * by + bz * bz), 1e-6)
					result[at * 4 + 1], result[at * 4 + 2], result[at * 4 + 3] = bx / length, by / length, bz / length
				end
			end
		end
	end

	for i = 0, count - 1 do
		local p = points[i]
		local fx, fy, fz = (p.x - ox) / CELL - 0.5, (p.y - oy) / CELL - 0.5, (p.z - oz) / CELL - 0.5
		local x, y, z = floor(fx), floor(fy), floor(fz)
		fx, fy, fz = fx - x, fy - y, fz - z
		local open, bx, by, bz = 0, 0, 0, 0

		for c = 0, 7 do
			local cx, cy, cz = c % 2, floor(c / 2) % 2, floor(c / 4)
			local w = (
					cx == 1 and
					fx or
					1 - fx
				) * (
					cy == 1 and
					fy or
					1 - fy
				) * (
					cz == 1 and
					fz or
					1 - fz
				)
			local at = (((z + cz) * ny + y + cy) * nx + x + cx) * 4
			open = open + result[at] * w
			bx, by, bz = bx + result[at + 1] * w, by + result[at + 2] * w, bz + result[at + 3] * w
		end

		bx = bx * (1 - own) + (p.normal[0] / 127.5 - 1) * own
		by = by * (1 - own) + (p.normal[1] / 127.5 - 1) * own
		bz = bz * (1 - own) + (p.normal[2] / 127.5 - 1) * own
		local length = max(sqrt(bx * bx + by * by + bz * bz), 1e-6)
		p.normal[0] = floor((bx / length * 0.5 + 0.5) * 255 + 0.5)
		p.normal[1] = floor((by / length * 0.5 + 0.5) * 255 + 0.5)
		p.normal[2] = floor((bz / length * 0.5 + 0.5) * 255 + 0.5)
		p.open = floor(open * 255 + 0.5)
	end
end
