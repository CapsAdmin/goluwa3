local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local street = import("lua/props/street.lua")
local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt
props.AddGenerator(
	"garden_beds",
	{
		category = "garden",
		defaults = {
			age = 0,
			size = {4, 8},
			bed_width = 0.9,
			path = 0.3,
			rise = 0.16,
			slope = 0.28,
			wander = 0.06,
			end_slope = 0.22,
			margin = 0.2,
			lumps = 0.03,
			worked = {0.75, 1},
			trodden = 0.1,
			cell = {0.06, 0.1},
			material = "soil_bed",
		},
		build = function(config, rng)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local W, L = config.size[1], config.size[2]
			local margin, path, slope, end_slope = config.margin, config.path, config.slope, config.end_slope
			local count = max(1, floor((W - 2 * margin + path) / (config.bed_width + path)))
			local span = count * config.bed_width + (count - 1) * path
			local beds = {}

			for i = 0, count - 1 do
				beds[i + 1] = {
					x = -span / 2 + i * (
							config.bed_width + path
						) + config.bed_width / 2 + rng:Range(-0.04, 0.04),
					width = config.bed_width * rng:Range(0.9, 1.05),
					z0 = margin + rng:Range(0, 0.3),
					z1 = L - margin - rng:Range(0, 0.3),
					rise = config.rise * rng:Range(0.75, 1.1),
					worked = rng:Range(config.worked[1], config.worked[2]),
				}
			end

			local seed = rng:Next() * 1000

			local function ground(x, z)
				local height, blend = 0, config.trodden

				for _, bed in ipairs(beds) do
					local center = bed.x + street.Noise(bed.x * 3, z * 0.4, seed + 7) * config.wander
					local ex = max(abs(x - center) - bed.width / 2, 0) / slope
					local ez = max(bed.z0 - z, z - bed.z1, 0) / end_slope
					local e = sqrt(ex * ex + ez * ez)

					if e < 1 then
						local k = 1 - e
						k = k * k * (3 - 2 * k)

						if bed.rise * k > height then
							height, blend = bed.rise * k, config.trodden + (bed.worked - config.trodden) * k
						end
					end
				end

				local edge = min(1, (W / 2 - abs(x)) / 0.2, z / 0.2, (L - z) / 0.2)
				local n = street.Noise(x * 9, z * 9, seed) * 0.5 + 0.5
				local lump = config.lumps * n * (height > 0.02 and 1 or 0.4)
				return height + lump * max(edge, 0),
				blend + street.Noise(x * 2, z * 2, seed + 3) * 0.15
			end

			local tile = props.paving[config.material]
			local columns, rows = floor(L / config.cell[2] + 0.5), floor(W / config.cell[1] + 0.5)
			local first = mesh:Patch(columns, rows, function(s, t)
				local x, z = (t - 0.5) * W, s * L
				return x, ground(x, z), z, x / tile, z / tile
			end)

			for j = 0, rows do
				for i = 0, columns do
					local _, blend = ground((j / rows - 0.5) * W, i / columns * L)
					mesh:SetVertexTextureBlend(first + j * (columns + 1) + i, blend)
				end
			end

			collision:Box(0, 0.01, L / 2, W, 0.02, L)
			local anchors = {beds = {}}

			for i, bed in ipairs(beds) do
				collision:Box(bed.x, bed.rise / 2, (bed.z0 + bed.z1) / 2, bed.width, bed.rise, bed.z1 - bed.z0)
				anchors.beds[i] = {x = bed.x, z0 = bed.z0, z1 = bed.z1, width = bed.width, top = bed.rise}
			end

			local parts = building.Collect({{mesh, config.material}}, "props_garden_beds", config.age)
			parts.anchors = anchors
			parts.physics = collision:Build(building.WallBody("dirt"))
			return parts
		end,
	}
)
props.AddPreset("garden", "garden_beds", "garden_beds", {seed = 1})
props.AddPreset(
	"garden",
	"garden_beds_wide",
	"garden_beds",
	{seed = 2, size = {5, 10}, bed_width = 1.3, path = 0.4, rise = 0.25}
)
