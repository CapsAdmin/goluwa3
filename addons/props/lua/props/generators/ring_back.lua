local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
-- the housing behind a light_ring
props.AddGenerator(
	"ring_back",
	{
		category = "studio",
		keep = 32,
		defaults = {inner = 0.14, outer = 0.22, depth = 0.05, material = "metal_iron_black"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local inner, outer = config.inner - 0.006, config.outer + 0.006
			mesh:Lathe(
				{
					{inner, 0},
					{outer, 0},
					{outer, config.depth},
					{inner, config.depth},
					{inner, 0},
				},
				64,
				0.3
			)
			mesh:Transform(0, {1, 0, 0}, {0, 0, 1}, {0, -1, 0}, {0, 0, -0.018})
			return {
				{
					mesh = mesh:Build{name = "props_ring_back", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
