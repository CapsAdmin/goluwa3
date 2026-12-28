local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
-- the two posts and the roll that a sweep hangs from
props.AddGenerator(
	"backdrop_stand",
	{
		category = "studio",
		keep = 32,
		defaults = {width = 2.7, height = 2.8, roll = 0.045, material = "metal_iron_black"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local x = config.width / 2 + 0.12
			local z = -config.roll

			for side = -1, 1, 2 do
				mesh:Tube(
					{{side * x, 0, z, 0.018, 0, 0, 1}, {side * x, config.height, z, 0.018, 0, 0, 1}},
					{sides = 12, v_length = 0.3}
				)
				mesh:Box(side * x, 0.012, z, 0.08, 0.024, 0.8, 0.006, 0.3)
			end

			mesh:Tube(
				{
					{-x, config.height, z, config.roll, 0, 1, 0},
					{x, config.height, z, config.roll, 0, 1, 0},
				},
				{sides = 20, v_length = 0.3}
			)
			return {
				{
					mesh = mesh:Build{name = "props_backdrop_stand", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
