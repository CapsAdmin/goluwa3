local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
props.AddGenerator(
	"snoot",
	{
		category = "studio",
		keep = 32,
		defaults = {radius = 0.1, opening = 0.04, length = 0.25, material = "studio_black_fabric"},
		build = function(config)
			local mesh = MeshBuilder.New()
			mesh:Lathe({{config.radius, 0}, {config.opening, config.length}}, 32, 0.3)
			mesh:Transform(0, {1, 0, 0}, {0, 0, -1}, {0, 1, 0}, {0, 0, 0})
			return {
				{
					mesh = mesh:Build{name = "props_snoot", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
