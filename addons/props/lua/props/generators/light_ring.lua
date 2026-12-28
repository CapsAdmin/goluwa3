local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
-- a flat ring around the origin that faces -z
props.AddGenerator(
	"light_ring",
	{
		category = "studio",
		keep = 32,
		defaults = {inner = 0.14, outer = 0.22, material = "studio_diffuser"},
		build = function(config)
			local mesh = MeshBuilder.New()

			mesh:Patch(64, 1, function(s, t)
				local angle, r = s * math.pi * 2, config.inner + (config.outer - config.inner) * t
				return math.cos(angle) * r, math.sin(angle) * r, 0, s, t
			end)

			return {
				{
					mesh = mesh:Build{name = "props_light_ring", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
