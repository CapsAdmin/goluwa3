local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local street = import("lua/props/street.lua")
local sin, cos, pi, abs, max, min, floor = math.sin, math.cos, math.pi, math.abs, math.max, math.min, math.floor

local function sign(x)
	return x < 0 and -1 or 1
end

props.AddGenerator(
	"tarp",
	{
		category = "construction",
		defaults = {
			age = 0,
			shape = "flat",
			size = {3, 4},
			box = {1.2, 1, 0.9},
			fold = 0.35,
			skew = 12,
			crumple = 0.1,
			folds = 0.05,
			fold_length = 0.45,
			wrinkles = 0.012,
			cell = 0.05,
			material = "tarp_blue",
		},
		build = function(config, rng)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local W, L = config.size[1], config.size[2]
			local seed = rng:Next() * 1000
			local wrinkle = config.wrinkles
			local surface

			if config.shape == "flat" then
				local crumple = config.crumple
				local fold_at = L / 2 - config.fold * L
				local skew = math.tan(math.rad(config.skew * rng:Sign()))
				local radius = 0.025

				local function heap(x, z)
					local ex = max(1 - abs(2 * x / W), 0)
					local ez = max(1 - abs(2 * z / L), 0)
					local n = street.Noise(x * 1.3, z * 1.3, seed) * 0.5 + 0.5
					local ridge = 1 - abs(street.Noise(x * 3, z * 3, seed + 7))
					return crumple * min(ex * 3, 1) * min(ez * 3, 1) * (
							n * 0.7 + ridge * 0.3
						) + wrinkle * (
							street.Noise(x * 9, z * 9, seed + 3) * 0.5 + 0.5
						) * min(ex * 8, ez * 8, 1)
				end

				surface = function(s, t)
					local x, z = (t - 0.5) * W, (s - 0.5) * L
					local line = fold_at + x * skew
					local q = z - line

					if q <= 0 then return x, heap(x, z), z, t, s end

					local y, zz

					if q < pi * radius then
						zz, y = line + radius * sin(q / radius), radius * (1 - cos(q / radius))
					else
						zz, y = line - (q - pi * radius), radius * 2
					end

					return x, heap(x, zz) + y, zz, t, s
				end
			else
				local bx, by, bz = config.box[1], config.box[2], config.box[3]
				local hx, hz = bx / 2, bz / 2
				local radius = 0.04
				local wave = config.fold_length

				local function fold(along, drop)
					return sin(along / wave * pi * 2 + street.Noise(along * 0.8, drop * 0.5, seed + 11) * 2) * 0.5 + 0.5
				end

				surface = function(s, t)
					local u, v = (t - 0.5) * W, (s - 0.5) * L
					local ex, ez = max(abs(u) - hx, 0), max(abs(v) - hz, 0)
					local x, z = sign(u) * min(abs(u), hx), sign(v) * min(abs(v), hz)

					if ex == 0 and ez == 0 then
						return x,
						by + 0.006 + wrinkle * (street.Noise(u * 4, v * 4, seed) * 0.5 + 0.5),
						z,
						t,
						s
					end

					local drop = max(ex, ez)
					local excess = min(ex, ez)
					local nx, nz = sign(u) * ex, sign(v) * ez
					local nl = math.sqrt(nx * nx + nz * nz)
					nx, nz = nx / nl, nz / nl
					local out, down

					if drop < pi / 2 * radius then
						out, down = radius * sin(drop / radius), radius * (1 - cos(drop / radius))
					else
						out, down = radius, radius + drop - pi / 2 * radius
					end

					local k = math.clamp(0.5 + (ex - ez) / 0.2, 0, 1)
					out = out + config.folds * min(max(drop - 0.05, 0) / 0.4, 1) * (
							fold(v, drop) * k + fold(u, drop) * (
								1 - k
							)
						) + excess * 0.35
					local y = by + 0.006 - down

					if y < 0 then out, y = out - y, 0 end

					y = y + wrinkle * 0.5 * (
							street.Noise(u * 5, v * 5, seed + 5) * 0.5 + 0.5
						) * (
							y > 0 and
							1 or
							0
						)
					return x + nx * out, y, z + nz * out, t, s
				end
				collision:Box(0, (by + 0.02) / 2, 0, bx + 0.04, by + 0.02, bz + 0.04)
			end

			mesh:Patch(floor(L / config.cell + 0.5), floor(W / config.cell + 0.5), surface)

			if config.shape == "flat" then
				local top = 0

				for i = 0, mesh:GetVertexCount() - 1 do
					local _, y = mesh:GetPosition(i)
					top = max(top, y)
				end

				collision:Box(0, top / 2, -config.fold * L / 2, W, top, L * (1 - config.fold))
			end

			local parts = building.Collect({{mesh, config.material}}, "props_tarp", config.age)
			parts.physics = collision:Build(building.WallBody("plastic"))
			return parts
		end,
	}
)
props.AddPreset("construction", "tarp_crumpled", "tarp", {seed = 1, size = {2.4, 3}, age = 0.5})
props.AddPreset(
	"construction",
	"tarp_draped",
	"tarp",
	{seed = 2, shape = "draped", size = {3.4, 3.2}, box = {1.2, 1, 0.9}, age = 0.25}
)
props.AddPreset(
	"construction",
	"tarp_draped_orange",
	"tarp",
	{
		seed = 3,
		shape = "draped",
		size = {3.6, 3.2},
		box = {1.6, 0.8, 1.2},
		material = "tarp_orange",
		age = 0.5,
	}
)
