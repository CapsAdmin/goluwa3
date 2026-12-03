local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")

props.AddGenerator(
	"bench",
	{
		category = "furniture",
		defaults = {
			age = 0,
			length = 1.4,
			depth = 0.36,
			height = 0.45,
			planks = 3,
			gap = 0.012,
			plank_thickness = 0.028,
			leg = 0.05,
			overhang = 0.12,
			material = "wood_varnished",
			tile = 0.9,
		},
		build = function(config, rng)
			local mesh, collision = MeshBuilder.New(), Collision.New()

			local function box(x, y, z, sx, sy, sz, bevel)
				mesh:Box(x, y, z, sx, sy, sz, bevel, config.tile)
				collision:Box(x, y, z, sx, sy, sz)
			end

			local h = config.height - config.plank_thickness
			local plank_depth = (config.depth - config.gap * (config.planks - 1)) / config.planks
			local leg = config.leg

			for i = 0, config.planks - 1 do
				local z = -config.depth / 2 + plank_depth / 2 + i * (plank_depth + config.gap)
				local sag = rng:Range(-0.002, 0.002)
				box(
					rng:Range(-0.01, 0.01),
					h + config.plank_thickness / 2 + sag,
					z,
					config.length - rng:Range(0, 0.015),
					config.plank_thickness,
					plank_depth,
					0.003
				)
			end

			local x = config.length / 2 - config.overhang
			local leg_z = config.depth / 2 - leg / 2 - 0.01

			for _, sx in ipairs{-1, 1} do
				for _, sz in ipairs{-1, 1} do
					box(sx * x, h / 2, sz * leg_z, leg, h, leg, 0.004)
				end

				box(
					sx * x,
					h - leg * 0.6,
					0,
					leg * 0.8,
					leg * 1.2,
					config.depth - 0.02,
					0.003
				)
				box(sx * x, 0.1, 0, leg * 0.6, leg * 0.8, leg_z * 2, 0.003)
			end

			box(0, 0.1, 0, x * 2, leg * 0.8, leg * 0.6, 0.003)
			return {
				{
					mesh = mesh:Build{name = "props_bench", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					Mass = 18,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "wood_furniture",
				},
			}
		end,
	}
)
props.AddPreset("furniture", "bench_wood", "bench", {seed = 1})
props.AddPreset(
	"furniture",
	"bench_weathered",
	"bench",
	{seed = 2, material = "wood_weathered", length = 1.8}
)
