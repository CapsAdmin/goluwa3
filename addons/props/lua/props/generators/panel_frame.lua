local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local BAR = 0.016
-- the frame of a sheet of cloth around the origin, on two feet
props.AddGenerator(
	"panel_frame",
	{
		category = "studio",
		keep = 32,
		defaults = {width = 1.5, length = 2, lift = 0.1, material = "metal_iron_black"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local x, y = config.width / 2 + BAR, config.length / 2 + BAR
			local floor = -config.length / 2 - config.lift

			for side = -1, 1, 2 do
				mesh:Tube(
					{{side * x, floor, 0, BAR, 0, 0, 1}, {side * x, y, 0, BAR, 0, 0, 1}},
					{sides = 10, v_length = 0.3}
				)
				mesh:Tube(
					{{-x, side * y, 0, BAR, 0, 1, 0}, {x, side * y, 0, BAR, 0, 1, 0}},
					{sides = 10, v_length = 0.3}
				)
				mesh:Box(side * x, floor + 0.012, 0, 0.05, 0.024, 0.7, 0.006, 0.3)
			end

			return {
				{
					mesh = mesh:Build{name = "props_panel_frame", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
