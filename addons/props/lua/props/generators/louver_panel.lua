local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
props.AddGenerator(
	"louver_panel",
	{
		category = "building",
		hangs = true,
		mounts = {"-x", "+x"},
		planar_card = function()
			return true
		end,
		defaults = {
			age = 0,
			count = 20,
			spacing = 0.055,
			slat = 0.012,
			depth = 0.05,
			material = "wood_varnished",
		},
		build = function(config)
			local mesh = MeshBuilder.New()

			for i = 0, config.count - 1 do
				mesh:Box(0, i * config.spacing, 0, 1, config.slat, config.depth, 0.002, 0.5)
			end

			local height = (config.count - 1) * config.spacing + config.slat
			local collision = Collision.New()
			collision:Box(0, height / 2 - config.slat / 2, 0, 1, height, config.depth)
			return {
				{
					mesh = mesh:Build{name = "props_louver_panel", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					SurfaceType = "wood_furniture",
				},
			}
		end,
	}
)
props.AddPreset("building", "louver_panel", "louver_panel", {})
