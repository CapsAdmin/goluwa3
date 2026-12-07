local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local floor, sin, cos, rad = math.floor, math.sin, math.cos, math.rad
props.AddGenerator(
	"brick_stack",
	{
		category = "construction",
		defaults = {
			age = 0,
			brick = {0.22, 0.06, 0.105},
			gap = 0.01,
			length = 1.2,
			depth = 0.9,
			courses = 14,
			taken = 0.35,
			loose = 0.15,
			jitter = 0.005,
			turn = 1.5,
			material = "brick_clay",
		},
		build = function(config, rng)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local bl, bh, bw = config.brick[1], config.brick[2], config.brick[3]
			local gap = config.gap
			local columns = {floor(config.length / (bl + gap)), floor(config.depth / (bw + gap))}
			local length, depth = columns[1] * (bl + gap), columns[2] * (bw + gap)
			local courses = config.courses
			local corner_x, corner_z = rng:Sign() * length / 2, rng:Sign() * depth / 2
			local reach = math.sqrt(length * length + depth * depth) * rng:Range(0.5, 0.9)
			local taken = floor(config.taken * courses + 0.5)
			local loose = rng:Fork("loose")

			local function limit(x, z)
				local d = math.sqrt((x - corner_x) ^ 2 + (z - corner_z) ^ 2) / reach
				return courses - floor(taken * math.max(1 - d, 0) + 0.5)
			end

			local tallest, lowest = 0, courses
			local needed, above = {}, {}

			for k = courses - 1, 0, -1 do
				local along_x = k % 2 == 0
				local sx, sz = along_x and bl or bw, along_x and bw or bl
				local nx, nz = floor(length / (sx + gap)), floor(depth / (sz + gap))
				local px, pz = length / nx, depth / nz
				local course, held = {}, {}

				for i = 0, nx - 1 do
					for j = 0, nz - 1 do
						local x, z = -length / 2 + (i + 0.5) * px, -depth / 2 + (j + 0.5) * pz
						local top = limit(x, z)
						local need = k < top and
							(
								i == 0 or
								j == 0 or
								i == nx - 1 or
								j == nz - 1 or
								k >= top - 1 or
								limit(x + px, z) <= k or
								limit(x - px, z) <= k or
								limit(x, z + pz) <= k or
								limit(x, z - pz) <= k
							)

						if k < top and not need then
							for _, b in ipairs(above) do
								if
									math.abs(b[1] - x) < (
										b[3] + sx
									) / 2 + config.jitter * 2 and
									math.abs(b[2] - z) < (
										b[4] + sz
									) / 2 + config.jitter * 2
								then
									need = true

									break
								end
							end
						end

						if need then
							course[i * nz + j] = true
							held[#held + 1] = {x, z, sx, sz}
						end
					end
				end

				needed[k], above = course, held
			end

			for k = 0, courses - 1 do
				local along_x = k % 2 == 0
				local sx, sz = along_x and bl or bw, along_x and bw or bl
				local nx, nz = floor(length / (sx + gap)), floor(depth / (sz + gap))
				local px, pz = length / nx, depth / nz
				local y = k * (bh - 0.0005) + bh / 2

				for i = 0, nx - 1 do
					for j = 0, nz - 1 do
						local x, z = -length / 2 + (i + 0.5) * px, -depth / 2 + (j + 0.5) * pz
						local top = limit(x, z)

						if needed[k][i * nz + j] and not (k == top - 1 and loose:Next() < config.loose) then
							local a = rad(rng:Range(-config.turn, config.turn))
							local c, s = cos(a), sin(a)
							local first = mesh:Box(0, 0, 0, sx, bh, sz, 0.004, 0.25)
							mesh:Transform(
								first,
								{c, 0, -s},
								{0, 1, 0},
								{s, 0, c},
								{
									x + rng:Range(-config.jitter, config.jitter),
									y,
									z + rng:Range(-config.jitter, config.jitter),
								}
							)
							mesh:OffsetUV(first, rng:Range(0, 4), rng:Range(0, 4))
						end

						tallest, lowest = math.max(tallest, top), math.min(lowest, top)
					end
				end
			end

			local course = bh - 0.0005
			collision:Box(0, lowest * course / 2, 0, length, lowest * course, depth)

			for _, qx in ipairs{-1, 1} do
				for _, qz in ipairs{-1, 1} do
					local x, z = qx * length / 4, qz * depth / 4
					local top = math.max(
						limit(x, z),
						limit(x + qx * length / 4, z + qz * depth / 4),
						limit(x - qx * length / 4, z - qz * depth / 4)
					)

					if top > lowest then
						collision:Box(x, top * course / 2, z, length / 2, top * course, depth / 2)
					end
				end
			end

			local parts = building.Collect({{mesh, config.material}}, "props_brick_stack", config.age)
			parts.physics = collision:Build(building.WallBody("brick"))
			return parts
		end,
	}
)
props.AddPreset("construction", "brick_stack", "brick_stack", {seed = 1})
props.AddPreset(
	"construction",
	"brick_stack_long",
	"brick_stack",
	{seed = 2, length = 2.4, depth = 0.9, courses = 18, taken = 0.2}
)
props.AddPreset(
	"construction",
	"brick_stack_low",
	"brick_stack",
	{seed = 3, length = 1, depth = 0.7, courses = 6, taken = 0.5, age = 0.5}
)
