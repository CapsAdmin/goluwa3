local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local cos, sin, rad, max, floor, abs = math.cos, math.sin, math.rad, math.max, math.floor, math.abs
local OUT = Vec3(0, 0, -1)

local function rigid()
	return 1
end

foliage.AddGenerator(
	"creeper",
	{
		category = "plants",
		defaults = {
			width = 3,
			height = 5,
			stems = 4,
			root_spread = 0.25,
			step = 0.1,
			wander = 22,
			climb = 0.3,
			branch = 0.08,
			length = {6, 10},
			hang = 0.35,
			hang_length = {0.6, 1.8},
			cell = 0.25,
			crowding = 1.5,
			stem_radius = 0.007,
			gap = 0.015,
			density = 24,
			leaf_size = {0.24, 0.36},
			standoff = {0.03, 0.18},
			roll = 35,
			bend = 0.45,
			flowers = 0,
			flower_size = {0.16, 0.24},
			flex = 0.6,
			leaf_material = "creeper_leaves",
			flower_material = "creeper_flowers",
			stem_material = "creeper_stem",
		},
		build = function(config, rng)
			local wood = MeshBuilder.New()
			local cards, flowers = trees.NewCards(), trees.NewCards()
			local W, H, step = config.width, config.height, config.step
			local cell = config.cell
			local occupied = {}
			local tips = {}
			local grow = rng:Fork("grow")
			local leaf_rng = rng:Fork("leaves")

			local function crowd(x, y)
				return occupied[floor(x / cell) * 4096 + floor(y / cell)] or 0
			end

			for i = 1, config.stems do
				local x = (i - (config.stems + 1) / 2) / max(config.stems - 1, 1) * config.root_spread * 2
				tips[#tips + 1] = {
					x = x + grow:Range(-0.05, 0.05),
					y = 0,
					angle = 90 + grow:Range(-25, 25) + x * 40,
					budget = grow:Pick(config.length),
					radius = config.stem_radius,
					hanging = false,
				}
			end

			local stems = {}

			while tips[1] do
				local tip = table.remove(tips)
				local points = {{pos = Vec3(tip.x, tip.y, -config.gap), radius = tip.radius, reach = 0}}
				local travelled = 0
				local hang_left

				while travelled < tip.budget do
					local best, best_angle = math.huge, tip.angle

					for _, turn in ipairs{-1, 0, 1} do
						local angle = tip.angle + turn * config.wander + grow:Range(-config.wander, config.wander) * 0.5
						local a = rad(angle)
						local x, y = tip.x + cos(a) * step * 2, tip.y + sin(a) * step * 2
						local preferred = tip.hanging and -90 or 90
						local score = crowd(x, y) * config.crowding + (
								1 - cos(rad(angle - preferred))
							) * config.climb * 2 + grow:Next() * 0.5

						if abs(x) > W / 2 or y < 0.05 then score = score + 10 end

						if score < best then best, best_angle = score, angle end
					end

					tip.angle = best_angle
					local a = rad(tip.angle)
					tip.x, tip.y = tip.x + cos(a) * step, tip.y + sin(a) * step
					travelled = travelled + step
					local key = floor(tip.x / cell) * 4096 + floor(tip.y / cell)
					occupied[key] = (occupied[key] or 0) + 1
					local k = travelled / tip.budget
					points[#points + 1] = {
						pos = Vec3(tip.x, tip.y, -config.gap - sin(travelled * 3.1) * 0.004),
						radius = tip.radius * (1 - 0.7 * k),
						reach = travelled,
					}

					if tip.y > H and not tip.hanging then
						if grow:Next() < config.hang then
							tip.hanging, tip.angle = true, tip.angle > 90 and 200 or -20
							hang_left = grow:Pick(config.hang_length)
						else
							break
						end
					end

					if hang_left then
						hang_left = hang_left - step

						if hang_left <= 0 then break end
					end

					if tip.y < 0.05 and tip.hanging then break end

					if grow:Next() < config.branch and tip.budget - travelled > 0.5 then
						local side = grow:Sign()
						tips[#tips + 1] = {
							x = tip.x,
							y = tip.y,
							angle = tip.angle + side * grow:Range(35, 75),
							budget = (tip.budget - travelled) * grow:Range(0.4, 0.8),
							radius = points[#points].radius * 0.75,
							hanging = tip.hanging,
						}
					end
				end

				if #points > 2 then stems[#stems + 1] = points end
			end

			local tallest = 0.5

			for _, points in ipairs(stems) do
				local phase = leaf_rng:Next()
				trees.AddTube(wood, points, 4, 0.3, phase, rigid, false)
				local chain = trees.Chain(points)
				local along, next_leaf = 0, leaf_rng:Range(0, 1 / config.density)

				for i = 2, #points do
					local a, b = points[i - 1], points[i]
					along = along + (b.pos - a.pos):GetLength()
					tallest = max(tallest, b.pos.y)

					while along >= next_leaf do
						next_leaf = next_leaf + 1 / config.density * leaf_rng:Range(0.6, 1.4)
						local stand = leaf_rng:Pick(config.standoff)
						local base = b.pos + OUT * (stand * 0.3) + Vec3(leaf_rng:Range(-0.02, 0.02), 0, 0)
						local droop = b.pos.y > H and -0.7 or leaf_rng:Range(-0.3, 1)
						local up = Vec3(leaf_rng:Range(-0.7, 0.7), droop, -stand * 6)
						local size = leaf_rng:Pick(config.leaf_size)
						local tip = base + up:GetNormalized() * size
						trees.AddCard(
							cards,
							leaf_rng,
							base,
							up,
							OUT,
							size,
							config.roll,
							phase,
							0.85,
							config.flex,
							4,
							1,
							{
								b.pos.x,
								b.pos.y,
								b.pos.z,
								(
									base.x + tip.x
								) / 2,
								(
									base.y + tip.y
								) / 2,
								(
									base.z + tip.z
								) / 2,
								tip.x,
								tip.y,
								tip.z,
							}
						)

						if leaf_rng:Next() < config.flowers then
							local fsize = leaf_rng:Pick(config.flower_size)
							local fup = Vec3(leaf_rng:Range(-0.5, 0.5), -1, -0.4)
							local ftip = base + fup:GetNormalized() * fsize
							trees.AddCard(
								flowers,
								leaf_rng,
								base + OUT * 0.03,
								fup,
								OUT,
								fsize,
								config.roll,
								phase,
								0.85,
								config.flex,
								2,
								0.6,
								{
									b.pos.x,
									b.pos.y,
									b.pos.z,
									(
										base.x + ftip.x
									) / 2,
									(
										base.y + ftip.y
									) / 2,
									(
										base.z + ftip.z
									) / 2,
									ftip.x,
									ftip.y,
									ftip.z,
								}
							)
						end
					end
				end
			end

			local behind = {{{pos = Vec3(0, -2, 6)}, {pos = Vec3(0, H + 2, 6)}}}
			local parts = {
				{
					mesh = wood:Build{bend_height = tallest, name = "foliage_creeper_stems"},
					material = foliage.GetMaterial(config.stem_material),
				},
				{
					mesh = trees.BuildCards(
						cards,
						config.bend,
						behind,
						false,
						foliage.GetCardOutline(config.leaf_material, 4)
					):Build{bend_height = tallest, name = "foliage_creeper_leaves"},
					material = foliage.GetMaterial(config.leaf_material),
				},
			}

			if flowers[1] then
				parts[#parts + 1] = {
					mesh = trees.BuildCards(flowers, config.bend, behind, false):Build{bend_height = tallest, name = "foliage_creeper_flowers"},
					material = foliage.GetMaterial(config.flower_material),
				}
			end

			return parts
		end,
	}
)
foliage.AddPreset("plants", "creeper_a", "creeper", {seed = 1})
foliage.AddPreset(
	"plants",
	"creeper_flame",
	"creeper",
	{seed = 2, width = 4, height = 7, stems = 6, length = {8, 13}, flowers = 0.05}
)
foliage.AddPreset(
	"plants",
	"creeper_strip",
	"creeper",
	{
		seed = 3,
		width = 1.2,
		height = 9,
		stems = 2,
		length = {9, 12},
		climb = 0.6,
		hang = 0,
	}
)
