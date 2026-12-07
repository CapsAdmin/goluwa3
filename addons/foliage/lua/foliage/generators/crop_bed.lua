local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local cos, sin, rad, max, sqrt, floor, pi = math.cos, math.sin, math.rad, math.max, math.sqrt, math.floor, math.pi
local GOLDEN = rad(137.5)
local SEGMENTS = 5

local function leaf(mesh, base, yaw, pitch, length, width, droop, cup, phase)
	local hx, hz = cos(yaw), sin(yaw)
	local rx, rz = -hz, hx
	local cp, sp = cos(pitch), sin(pitch)
	local first = mesh:GetVertexCount()

	for i = 0, SEGMENTS do
		local t = i / SEGMENTS
		local reach, lift = length * t * cp, length * (t * sp - droop * t * t)
		local fx, fy = cp, sp - 2 * droop * t
		local fl = sqrt(fx * fx + fy * fy)
		fx, fy = fx / fl, fy / fl
		local blade = max((t - 0.12) / 0.88, 0)
		local half = blade > 0 and width * length * 0.5 * sin(pi * blade ^ 0.55) ^ 0.7 or 0.004
		local x, y, z = base[1] + hx * reach, base[2] + lift, base[3] + hz * reach
		local nx, ny, nz = -hx * fy, fx, -hz * fy
		mesh:SetColor(t, phase, 1 - 0.6 * t)

		for c = -1, 1 do
			local raise = cup * half * c * c
			mesh:Vertex(
				x + rx * half * c + nx * raise,
				y + ny * raise,
				z + rz * half * c + nz * raise,
				nx - rx * c * cup,
				ny,
				nz - rz * c * cup,
				0.5 + 0.5 * c,
				t
			)
		end
	end

	for i = 0, SEGMENTS - 1 do
		local a = first + i * 3

		for c = 0, 1 do
			mesh:Quad(a + c, a + c + 1, a + c + 4, a + c + 3)
		end
	end
end

foliage.AddGenerator(
	"crop_bed",
	{
		category = "plants",
		defaults = {
			length = 3,
			width = 0.9,
			spacing = {0.12, 0.12},
			jitter = 0.04,
			missing = 0.04,
			leaves = {6, 9},
			leaf_length = {0.12, 0.19},
			leaf_width = 0.62,
			pitch = {8, 50},
			droop = 0.35,
			cup = 0.25,
			size = {0.8, 1.15},
			old = 0.06,
			material = "greens_leaf",
			old_material = "greens_leaf_old",
		},
		build = function(config, rng)
			local young, old = MeshBuilder.New(), MeshBuilder.New()
			local across = max(1, floor(config.width / config.spacing[1]))
			local along = max(1, floor(config.length / config.spacing[2]))

			for i = 0, across - 1 do
				for j = 0, along - 1 do
					if rng:Next() >= config.missing then
						local x = (
								i + 0.5
							) / across * config.width - config.width / 2 + rng:Range(-config.jitter, config.jitter)
						local z = (j + 0.5) / along * config.length + rng:Range(-config.jitter, config.jitter)
						local scale = rng:Pick(config.size)
						local count = rng:Int(config.leaves[1], config.leaves[2])
						local spin = rng:Next() * pi * 2
						local phase = rng:Next()
						local top = config.leaf_length[2] * scale
						young:SetChain(x, 0, z, x, top * 0.5, z, x, top, z)
						old:SetChain(x, 0, z, x, top * 0.5, z, x, top, z)

						for k = 1, count do
							local outer = 1 - (k - 1) / max(count - 1, 1)
							local mesh = (k == 1 and rng:Next() < config.old) and old or young
							leaf(
								mesh,
								{x, 0, z},
								spin + k * GOLDEN + rng:Range(-0.2, 0.2),
								rad(config.pitch[2] + (config.pitch[1] - config.pitch[2]) * outer + rng:Range(-8, 8)),
								rng:Pick(config.leaf_length) * scale * (0.75 + 0.25 * outer),
								config.leaf_width * rng:Range(0.85, 1.1),
								config.droop * (0.5 + outer),
								config.cup,
								phase
							)
						end
					end
				end
			end

			local parts = {
				{
					mesh = young:Build{bend_height = 0.3, name = "foliage_crop_bed"},
					material = foliage.GetMaterial(config.material),
				},
			}

			if not old:IsEmpty() then
				parts[#parts + 1] = {
					mesh = old:Build{bend_height = 0.3, name = "foliage_crop_bed_old"},
					material = foliage.GetMaterial(config.old_material),
				}
			end

			return parts
		end,
	}
)
foliage.AddPreset("plants", "crop_mustard", "crop_bed", {seed = 1})
foliage.AddPreset(
	"plants",
	"crop_spinach",
	"crop_bed",
	{
		seed = 2,
		spacing = {0.08, 0.08},
		leaves = {5, 7},
		leaf_length = {0.09, 0.14},
		leaf_width = 0.45,
		pitch = {10, 45},
		droop = 0.25,
		cup = 0.1,
		missing = 0.02,
	}
)
foliage.AddPreset(
	"plants",
	"crop_herbs",
	"crop_bed",
	{
		seed = 3,
		spacing = {0.06, 0.06},
		jitter = 0.03,
		leaves = {3, 5},
		leaf_length = {0.05, 0.09},
		leaf_width = 0.55,
		pitch = {30, 80},
		droop = 0.15,
		missing = 0.02,
		old = 0.02,
	}
)
foliage.AddPreset(
	"plants",
	"crop_seedlings",
	"crop_bed",
	{
		seed = 4,
		spacing = {0.22, 0.14},
		jitter = 0.015,
		missing = 0.15,
		leaves = {2, 4},
		leaf_length = {0.04, 0.08},
		leaf_width = 0.6,
		pitch = {35, 60},
		droop = 0.2,
		old = 0,
	}
)
