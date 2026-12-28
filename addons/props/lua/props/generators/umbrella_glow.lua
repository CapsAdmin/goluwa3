local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local STEPS = 12
-- the outside of a white umbrella that is shot through, a cap of a sphere: it bulges toward -z and its rim is at the origin
props.AddGenerator(
	"umbrella_glow",
	{
		category = "studio",
		keep = 32,
		defaults = {radius = 0.5, bulge = 0.2, material = "studio_diffuser"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local sphere = (config.radius ^ 2 + config.bulge ^ 2) / (2 * config.bulge)
			local widest = math.atan2(config.radius, sphere - config.bulge)
			local profile = {}

			for i = 0, STEPS do
				local angle = i / STEPS * widest
				profile[i + 1] = {math.sin(angle) * sphere, sphere - config.bulge - math.cos(angle) * sphere}
			end

			mesh:Lathe(profile, 48, 0.3)
			mesh:Transform(0, {1, 0, 0}, {0, 0, 1}, {0, -1, 0}, {0, 0, 0})
			return {
				{
					mesh = mesh:Build{name = "props_umbrella_glow", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
