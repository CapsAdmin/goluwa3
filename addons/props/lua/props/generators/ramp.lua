local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")

props.AddGenerator(
	"ramp",
	{
		category = "street",
		defaults = {
			age = 0,
			width = 1.1,
			depth = 0.9,
			height = 0.3,
			lip = 0.012,
			material = "concrete_grey",
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local d, h, lip = config.depth, config.height, config.lip
			local profile = {{0, 0}, {0, lip}, {d, h}, {d, 0}}
			local hw = config.width / 2

			local function map(u, v, w)
				return -hw + w, v, u - d
			end

			mesh:Slab({profile}, config.width, map, 0.5)
			local points = {}

			for _, p in ipairs(profile) do
				for _, w in ipairs{0, config.width} do
					points[#points + 1] = {map(p[1], p[2], w)}
				end
			end

			collision:Points(points)
			return {
				{
					mesh = mesh:Build{name = "props_ramp", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.8,
					SurfaceType = "concrete",
				},
			}
		end,
	}
)
props.AddPreset("street", "ramp_house", "ramp", {seed = 1})
props.AddPreset(
	"street",
	"ramp_curb",
	"ramp",
	{seed = 2, width = 1.4, depth = 0.6, height = 0.14}
)
