local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local household = import("lua/props/household.lua")
local floor = math.floor

props.AddGenerator(
	"crate",
	{
		category = "household",
		defaults = {
			age = 0,
			width = 0.5,
			depth = 0.34,
			height = 0.28,
			wall = 0.008,
			columns = 7,
			rows = 2,
			mass = 1.3,
			material = "rubber_black",
			tile = 0.25,
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local W, D, h, t = config.width, config.depth, config.height, config.wall
			local rim = 0.03

			local function wall(length, map)
				local margin = 0.035
				local columns = math.max(2, floor(config.columns * length / W + 0.5))
				local cell = (length - 2 * margin) / columns
				local band = (h - rim - 0.05) / config.rows
				local edges = {0}

				for i = 0, columns do
					edges[#edges + 1] = margin + i * cell
				end

				edges[#edges + 1] = length

				for k = 1, #edges - 1 do
					local u0, u1 = edges[k], edges[k + 1]
					local contours = {MeshBuilder.Subdivide({{u0, 0}, {u1, 0}, {u1, h - rim}, {u0, h - rim}}, 0.035)}

					if k > 1 and k < #edges - 1 then
						for j = 0, config.rows - 1 do
							local slot = {}
							local hu, hv = cell * 0.3, band * 0.34

							for _, p in ipairs(furniture.RoundedRect(hu, hv, math.min(hu, hv) * 0.6, 1)) do
								slot[#slot + 1] = {p[1] + (u0 + u1) / 2, p[2] + 0.035 + (j + 0.5) * band}
							end

							contours[#contours + 1] = slot
						end
					end

					mesh:Slab(
						contours,
						t,
						map,
						config.tile,
						{
							joined = function(a, b)
								return (
										a[1] == u0 and
										b[1] == u0 and
										k > 1
									)
									or
									(
										a[1] == u1 and
										b[1] == u1 and
										k < #edges - 1
									)
							end,
						}
					)
				end
			end

			for _, side in ipairs{-1, 1} do
				wall(W, function(u, v, w)
					return -W / 2 + u, v, side * (D / 2 - w)
				end)

				wall(D - 2 * t, function(u, v, w)
					return side * (W / 2 - w), v, -D / 2 + t + u
				end)

				mesh:Box(0, h - rim / 2, side * (D / 2 - t), W, rim, t * 2, 0.003, config.tile)
				mesh:Box(side * (W / 2 - t), h - rim / 2, 0, t * 2, rim, D - 4 * t, 0.003, config.tile)
				collision:Box(0, h / 2, side * (D / 2 - t / 2), W, h, t)
				collision:Box(side * (W / 2 - t / 2), h / 2, 0, t, h, D - 2 * t)
			end

			mesh:Box(0, 0.006, 0, W - 2 * t, 0.012, D - 2 * t, 0.002, config.tile)
			collision:Box(0, 0.006, 0, W - 2 * t, 0.012, D - 2 * t)
			return {
				{
					mesh = mesh:Build{name = "props_crate", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build(household.BodySettings(config.mass, "plastic")),
			}
		end,
	}
)
props.AddPreset("household", "crate_black", "crate", {seed = 1, age = 0.5})
props.AddPreset(
	"household",
	"crate_red",
	"crate",
	{seed = 2, material = "plastic_red", age = 0.75}
)
