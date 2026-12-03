local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local household = import("lua/props/household.lua")

props.AddGenerator(
	"brick",
	{
		category = "household",
		defaults = {age = 0, size = {0.22, 0.065, 0.105}, mass = 2.3, material = "brick"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local s = config.size
			mesh:Box(0, s[2] / 2, 0, s[1], s[2], s[3], 0.006, 0.25)
			collision:Box(0, s[2] / 2, 0, s[1], s[2], s[3])
			return {
				{
					mesh = mesh:Build{name = "props_brick", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build(household.BodySettings(config.mass, "brick")),
			}
		end,
	}
)
props.AddPreset("household", "brick", "brick", {seed = 1, age = 0.75})
