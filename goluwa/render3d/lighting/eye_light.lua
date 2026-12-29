local ffi = require("ffi")
-- how much light the cornea lets onto each place of the iris, for a lamp from each direction: it is a lens, and gathers the light of a
-- lamp to the side on the other side of the iris. Rays are followed through it once, so what reads this has no noise.
-- Lengths are in radii of the iris, z is out of the eye and 0 at the edge of the cornea. The lamp is always on the side of x.
-- What Build returns, for textures/render/eye_light.lua, which material/features/eye.lua reads:
-- x of a slice is the place on the iris along that way from -1 to 1, y the one across it from 0 to 1, and the slices lie below each
-- other, by how much the lamp is in front of the eye, from LOW to 1. r is the light of a small lamp compared to what falls on a surface that
-- faces it, g that of a large one, b and a how far from the place on the iris it came through the cornea, along and across
local eye_light = {WIDTH = 48, HEIGHT = 24, SLICES = 28, LOW = -0.35}
local WIDTH, HEIGHT, SLICES, LOW = eye_light.WIDTH, eye_light.HEIGHT, eye_light.SLICES, eye_light.LOW
local RAYS = 384
-- the radius of the ball of the cornea and how far the iris is behind its edge: 7.8 and 1 mm, for an iris of 5.9 mm
local CORNEA, IRIS = 7.8 / 5.9, -1 / 5.9
local MIDDLE = -math.sqrt(CORNEA * CORNEA - 1)
-- of the water behind it, whose surface it is as far as the light goes
local REFRACTION = 1.336
-- how wide the edge is where the cornea gets clear
local EDGE = 0.08
-- how wide the two lamps are, in radians: of the small one it is what the fibers and the edge blur anyway
local SMALL, LARGE = 0.05, 0.3
-- the share that goes on within the iris to all of it
local SPREAD = 0.12
local floor, sqrt, min, max, abs = math.floor, math.sqrt, math.min, math.max, math.abs
local COUNT = WIDTH * HEIGHT * SLICES

local function trace()
	local light, from_x, from_y = ffi.new("double[?]", COUNT),
	ffi.new("double[?]", COUNT),
	ffi.new("double[?]", COUNT)
	local step = 2 * CORNEA / RAYS
	local texel = 2 / (WIDTH - 1) / (HEIGHT - 1)

	for slice = 0, SLICES - 1 do
		local lz = LOW + (1 - LOW) * slice / (SLICES - 1)
		local lx = sqrt(max(1 - lz * lz, 0))

		for i = 0, RAYS - 1 do
			local u = -CORNEA + (i + 0.5) * step

			-- the other half is the same
			for j = 0, RAYS / 2 - 1 do
				local y = (j + 0.5) * step
				local depth = CORNEA * CORNEA - u * u - y * y

				if depth > 0 then
					depth = sqrt(depth)
					local x, height = u * lz + lx * depth, lz * depth - u * lx
					local z = MIDDLE + height

					if z > 0 then
						local facing = depth / CORNEA
						local bend = facing / REFRACTION - sqrt(1 - (1 - facing * facing) / (REFRACTION * REFRACTION))
						local dz = -lz / REFRACTION + height / CORNEA * bend

						if dz < -0.02 then
							local way = (IRIS - z) / dz
							local at_x = x + (-lx / REFRACTION + x / CORNEA * bend) * way
							local at_y = abs(y + y / CORNEA * bend * way)

							if at_x * at_x + at_y * at_y < 1.1 then
								local clear = min(max((1 - sqrt(x * x + y * y)) / EDGE, 0), 1)
								local amount = (
										0.9793 - 0.9793 * (
											1 - facing
										) ^ 5
									) * clear * clear * (
										3 - 2 * clear
									) * step * step / texel
								local column, row = (at_x + 1) / 2 * (WIDTH - 1), at_y * (HEIGHT - 1)
								local a, b = floor(column), floor(row)
								column, row = column - a, row - b

								for k = 0, 3 do
									local c, d = a + k % 2, b + floor(k / 2)

									if c >= 0 and c < WIDTH and d < HEIGHT then
										local share = amount * (c > a and column or 1 - column) * (d > b and row or 1 - row)

										-- what lies on the line between the halves gets it from both
										if d == 0 then share = share * 2 end

										local o = (slice * HEIGHT + d) * WIDTH + c
										light[o] = light[o] + share
										from_x[o] = from_x[o] + share * (x - at_x)
										from_y[o] = from_y[o] + share * (y - at_y)
									end
								end
							end
						end
					end
				end
			end
		end
	end

	for o = 0, COUNT - 1 do
		if light[o] > 1e-6 then
			from_x[o], from_y[o] = from_x[o] / light[o], from_y[o] / light[o]
		end
	end

	return light, from_x, from_y
end

local function sample(light, x, y, lz)
	local a = min(max((x + 1) / 2 * (WIDTH - 1), 0), WIDTH - 1.001)
	local b = min(abs(y) * (HEIGHT - 1), HEIGHT - 1.001)
	local c = (lz - LOW) / (1 - LOW) * (SLICES - 1)

	if c < 0 then return 0 end

	c = min(c, SLICES - 1.001)
	local a0, b0, c0 = floor(a), floor(b), floor(c)
	a, b, c = a - a0, b - b0, c - c0
	local o, down = (c0 * HEIGHT + b0) * WIDTH + a0, WIDTH * HEIGHT
	local near = (
			light[o] * (
				1 - a
			) + light[o + 1] * a
		) * (
			1 - b
		) + (
			light[o + WIDTH] * (
				1 - a
			) + light[o + WIDTH + 1] * a
		) * b
	o = o + down
	local far = (
			light[o] * (
				1 - a
			) + light[o + 1] * a
		) * (
			1 - b
		) + (
			light[o + WIDTH] * (
				1 - a
			) + light[o + WIDTH + 1] * a
		) * b
	return near * (1 - c) + far * c
end

-- the mean of lamps in rings around each direction
local function widen(light, width)
	local out = ffi.new("double[?]", COUNT)
	local offsets, total = {}, 0

	for ring = 0, 3 do
		local far = ring * 0.62
		local spokes = ring == 0 and 1 or ring * 6

		for spoke = 0, spokes - 1 do
			local turn = (spoke + 0.5) / spokes * math.pi * 2
			local share = math.exp(-0.5 * far * far)
			total = total + share
			offsets[#offsets + 1] = {math.cos(turn) * far * width, math.sin(turn) * far * width, share}
		end
	end

	for slice = 0, SLICES - 1 do
		local lz = LOW + (1 - LOW) * slice / (SLICES - 1)
		local lx = sqrt(max(1 - lz * lz, 0))

		for _, offset in ipairs(offsets) do
			local x, y, z = lx + lz * offset[1], offset[2], lz - lx * offset[1]
			local length = sqrt(x * x + y * y + z * z)
			local side = sqrt(x * x + y * y)
			z = z / length
			local c, s = 1, 0

			if side > 1e-6 then c, s = x / side, y / side end

			for row = 0, HEIGHT - 1 do
				local at_y = row / (HEIGHT - 1)

				for column = 0, WIDTH - 1 do
					local at_x = column / (WIDTH - 1) * 2 - 1
					local o = (slice * HEIGHT + row) * WIDTH + column
					out[o] = out[o] + sample(light, at_x * c + at_y * s, at_y * c - at_x * s, z) * offset[3] / total
				end
			end
		end
	end

	return out
end

local function spread(light)
	for slice = 0, SLICES - 1 do
		local sum, count = 0, 0

		for row = 0, HEIGHT - 1 do
			for column = 0, WIDTH - 1 do
				local x, y = column / (WIDTH - 1) * 2 - 1, row / (HEIGHT - 1)

				if x * x + y * y < 1 then
					sum = sum + light[(slice * HEIGHT + row) * WIDTH + column]
					count = count + 1
				end
			end
		end

		for o = slice * HEIGHT * WIDTH, (slice + 1) * HEIGHT * WIDTH - 1 do
			light[o] = light[o] * (1 - SPREAD) + sum / count * SPREAD
		end
	end

	return light
end

function eye_light.Build()
	local light, from_x, from_y = trace()
	local small, large = spread(widen(light, SMALL)), spread(widen(light, LARGE))
	local pixels = ffi.new("float[?]", COUNT * 4)

	for o = 0, COUNT - 1 do
		pixels[o * 4], pixels[o * 4 + 1], pixels[o * 4 + 2], pixels[o * 4 + 3] = small[o], large[o], from_x[o], from_y[o]
	end

	return pixels
end

function eye_light.GetConstantsGLSL()
	return (
		[[
		static const float EYE_LIGHT_WIDTH = %d.0;
		static const float EYE_LIGHT_HEIGHT = %d.0;
		static const float EYE_LIGHT_SLICES = %d.0;
		static const float EYE_LIGHT_LOW = %.4f;
		static const float EYE_LIGHT_LARGE = %.4f;
	]]
	):format(WIDTH, HEIGHT, SLICES, LOW, LARGE)
end

return eye_light
