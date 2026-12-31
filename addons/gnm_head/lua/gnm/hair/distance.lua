local ffi = require("ffi")
local floor, sqrt, min, max, abs = math.floor, math.sqrt, math.min, math.max, math.abs
-- how far places are from a surface, on a grid: what hair lies on and does not go into
local distance = {}
local META = {}
META.__index = META
local Floats = ffi.typeof("float[?]")
-- what is this many cells away from the surface is only about right
local EDGE = 2

-- puts samples of the triangles on the grid: each cell knows the nearest sample it was told of
local function put_samples(self, surface, pause)
	local points, normals, triangles = surface.points, surface.normals, surface.triangles
	local lo, step, nx, ny, nz = self.lo, self.step, self.nx, self.ny, self.nz
	local places, count = self.places, self.count

	for i = 0, surface.count - 1, 3 do
		if i % 768 == 0 then pause() end

		local a, b, c = triangles[i] * 3, triangles[i + 1] * 3, triangles[i + 2] * 3
		local ax, ay, az = points[a], points[a + 1], points[a + 2]
		local ux, uy, uz = points[b] - ax, points[b + 1] - ay, points[b + 2] - az
		local vx, vy, vz = points[c] - ax, points[c + 1] - ay, points[c + 2] - az
		local longest = sqrt(max(ux * ux + uy * uy + uz * uz, vx * vx + vy * vy + vz * vz))

		if
			ax > lo[1] and
			ay > lo[2] and
			az > lo[3] and
			ax < lo[1] + nx * step and
			ay < lo[2] + ny * step and
			az < lo[3] + nz * step
		then
			local pieces = min(max(floor(longest / step * 1.5) + 1, 1), 48)

			for j = 0, pieces - 1 do
				for k = 0, pieces - 1 - j do
					local v, w = (j + 1 / 3) / pieces, (k + 1 / 3) / pieces
					local u = 1 - v - w

					if count == self.room then
						local more = Floats(self.room * 2 * 6)
						ffi.copy(more, places, self.room * 24)
						places, self.room = more, self.room * 2
						self.places = more
					end

					local x, y, z = ax + ux * v + vx * w, ay + uy * v + vy * w, az + uz * v + vz * w
					local o = count * 6
					places[o], places[o + 1], places[o + 2] = x, y, z
					places[o + 3] = normals[a] * u + normals[b] * v + normals[c] * w
					places[o + 4] = normals[a + 1] * u + normals[b + 1] * v + normals[c + 1] * w
					places[o + 5] = normals[a + 2] * u + normals[b + 2] * v + normals[c + 2] * w
					local cx, cy, cz = floor((x - lo[1]) / step + 0.5),
					floor((y - lo[2]) / step + 0.5),
					floor((z - lo[3]) / step + 0.5)

					for gz = max(cz - 1, 0), min(cz + 1, nz - 1) do
						for gy = max(cy - 1, 0), min(cy + 1, ny - 1) do
							for gx = max(cx - 1, 0), min(cx + 1, nx - 1) do
								local at = gx + nx * (gy + ny * gz)
								local dx, dy, dz = lo[1] + gx * step - x, lo[2] + gy * step - y, lo[3] + gz * step - z
								local d = dx * dx + dy * dy + dz * dz

								if d < self.far[at] then self.far[at], self.nearest[at] = d, count end
							end
						end
					end

					count = count + 1
				end
			end
		end
	end

	self.count = count
end

-- the cells further away get theirs from those next to them
local function spread(self, pause)
	local lo, step, nx, ny, nz = self.lo, self.step, self.nx, self.ny, self.nz
	local far, nearest, places = self.far, self.nearest, self.places
	local across = nx * ny

	local function sweep(from, to, by)
		for z = from == 0 and 0 or nz - 1, from == 0 and nz - 1 or 0, by do
			pause()

			for y = from == 0 and 0 or ny - 1, from == 0 and ny - 1 or 0, by do
				for x = from == 0 and 0 or nx - 1, from == 0 and nx - 1 or 0, by do
					local at = x + nx * y + across * z
					local px, py, pz = lo[1] + x * step, lo[2] + y * step, lo[3] + z * step

					for side = 1, 6 do
						local other = -1

						if side == 1 and x > 0 then
							other = at - 1
						elseif side == 2 and x < nx - 1 then
							other = at + 1
						elseif side == 3 and y > 0 then
							other = at - nx
						elseif side == 4 and y < ny - 1 then
							other = at + nx
						elseif side == 5 and z > 0 then
							other = at - across
						elseif side == 6 and z < nz - 1 then
							other = at + across
						end

						if other >= 0 and nearest[other] >= 0 then
							local o = nearest[other] * 6
							local dx, dy, dz = px - places[o], py - places[o + 1], pz - places[o + 2]
							local d = dx * dx + dy * dy + dz * dz

							if d < far[at] then far[at], nearest[at] = d, nearest[other] end
						end
					end
				end
			end
		end
	end

	sweep(0, 1, 1)
	sweep(1, 0, -1)
	sweep(0, 1, 1)
end

local function blur(values, nx, ny, nz, pause)
	local out = Floats(nx * ny * nz)

	for _, by in ipairs{1, nx, nx * ny} do
		pause()
		ffi.copy(out, values, ffi.sizeof(out))

		for at = 2 * by, nx * ny * nz - 1 - 2 * by do
			values[at] = (out[at - 2 * by] + out[at - by] + out[at] + out[at + by] + out[at + 2 * by]) / 5
		end
	end
end

-- pause is called now and then, for a coroutine. surfaces is a list of {points, normals, triangles, count}, low and high are corners of the box that it is for
function distance.New(surfaces, low, high, step, pause)
	local nx = math.ceil((high[1] - low[1]) / step) + 1
	local ny = math.ceil((high[2] - low[2]) / step) + 1
	local nz = math.ceil((high[3] - low[3]) / step) + 1
	local total = nx * ny * nz
	local self = setmetatable(
		{
			lo = low,
			x = low[1],
			y = low[2],
			z = low[3],
			step = step,
			nx = nx,
			ny = ny,
			nz = nz,
			room = 65536,
			places = Floats(65536 * 6),
			count = 0,
			far = Floats(total),
			nearest = ffi.new("int32_t[?]", total),
			values = Floats(total),
			even = Floats(total),
		},
		META
	)

	for i = 0, total - 1 do
		self.far[i], self.nearest[i] = 1e9, -1
	end

	for _, surface in ipairs(surfaces) do
		put_samples(self, surface, pause)
	end

	spread(self, pause)
	local places, values, at = self.places, self.values, 0

	for z = 0, nz - 1 do
		pause()

		for y = 0, ny - 1 do
			for x = 0, nx - 1 do
				local o = self.nearest[at] * 6
				local dx = low[1] + x * step - places[o]
				local dy = low[2] + y * step - places[o + 1]
				local dz = low[3] + z * step - places[o + 2]
				local height = dx * places[o + 3] + dy * places[o + 4] + dz * places[o + 5]
				local d = sqrt(self.far[at])

				-- what is not right below the surface is next to where it ends, as below the shoulders of a head without a body
				if height < 0 and d > step * 1.5 and -height < d * 0.6 then height = d end

				-- close to it by the plane that is there, which is exact
				if d > EDGE * step then height = height < 0 and -d or d end

				values[at] = height
				at = at + 1
			end
		end
	end

	ffi.copy(self.even, values, ffi.sizeof(values))
	blur(self.even, nx, ny, nz, pause)
	self.far, self.nearest, self.places = nil, nil, nil
	return self
end

-- how far a place is from the surface, less than 0 inside, and the way out from there. is_even is without the small things
function META:Get(x, y, z, is_even)
	local values = is_even and self.even or self.values
	local nx, ny = self.nx, self.ny
	local fx = min(max((x - self.x) / self.step, 0), nx - 1.001)
	local fy = min(max((y - self.y) / self.step, 0), ny - 1.001)
	local fz = min(max((z - self.z) / self.step, 0), self.nz - 1.001)
	local ix, iy, iz = floor(fx), floor(fy), floor(fz)
	fx, fy, fz = fx - ix, fy - iy, fz - iz
	local at = ix + nx * (iy + ny * iz)
	local across = nx * ny
	local a, b, c, d = values[at], values[at + 1], values[at + nx], values[at + nx + 1]
	local e, f, g, h = values[at + across],
	values[at + across + 1],
	values[at + across + nx],
	values[at + across + nx + 1]
	local ab, cd, ef, gh = a + (b - a) * fx, c + (d - c) * fx, e + (f - e) * fx, g + (h - g) * fx
	local low, high = ab + (cd - ab) * fy, ef + (gh - ef) * fy
	local gx = (
			(
				b - a
			) * (
				1 - fy
			) + (
				d - c
			) * fy
		) * (
			1 - fz
		) + (
			(
				f - e
			) * (
				1 - fy
			) + (
				h - g
			) * fy
		) * fz
	local gy = (cd - ab) * (1 - fz) + (gh - ef) * fz
	local gz = high - low
	local length = 1 / sqrt(gx * gx + gy * gy + gz * gz + 1e-18)
	return low + gz * fz, gx * length, gy * length, gz * length
end

return distance
