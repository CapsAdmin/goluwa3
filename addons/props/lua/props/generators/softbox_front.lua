local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local studio = import("lua/props/studio.lua")
props.AddGenerator(
	"softbox_front",
	{
		category = "studio",
		keep = 32,
		choices = {
			shape = function()
				return {"rectangle", "octagon"}
			end,
		},
		defaults = {shape = "rectangle", width = 1, height = 1, material = "studio_diffuser"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local points = {}

			for i, point in ipairs(studio.Outline(config.shape, config.width, config.height)) do
				points[i] = {point[1], point[2], 0}
			end

			mesh:Polygon(points, MeshBuilder.BoxUV(1, 1), {0, 0, 1})
			return {
				{
					mesh = mesh:Build{name = "props_softbox_front", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
