local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local railings = import("lua/props/house/railings.lua")
props.AddGenerator(
	"railing_segment",
	{
		category = "building",
		planar_card = function()
			return true
		end,
		defaults = {age = 0, kind = "bars", length = 1.1, material = "metal_polished"},
		build = function(config)
			local mesh = MeshBuilder.New()
			railings.Metal(mesh, config.kind, -config.length / 2, 0, config.length / 2, 0, 0)
			local collision = Collision.New()
			collision:Box(0, railings.HEIGHT / 2, 0, config.length, railings.HEIGHT, 0.06)
			return {
				{
					mesh = mesh:Build{name = "props_railing_segment", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					SurfaceType = "metal",
				},
			}
		end,
	}
)
props.AddPreset("building", "railing_segment", "railing_segment", {})
