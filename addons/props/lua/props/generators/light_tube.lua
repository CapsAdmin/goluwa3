local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
props.AddGenerator(
	"light_tube",
	{
		category = "studio",
		keep = 32,
		defaults = {radius = 0.025, length = 1.2, material = "studio_diffuser"},
		build = function(config)
			local mesh = MeshBuilder.New()
			mesh:Lathe(
				{{config.radius, -config.length / 2}, {config.radius, config.length / 2}},
				24,
				0.3
			)
			return {
				{
					mesh = mesh:Build{name = "props_light_tube", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
