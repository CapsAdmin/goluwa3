local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local TO_BACK = {{1, 0, 0}, {0, 0, 1}, {0, -1, 0}}
local STEPS = 12
-- the inside and the shaft of an umbrella that is shot through, see umbrella_glow for its outside
props.AddGenerator(
	"umbrella",
	{
		category = "studio",
		keep = 32,
		defaults = {
			radius = 0.5,
			bulge = 0.2,
			shaft = 0.45,
			lining_material = "studio_white_fabric",
			material = "metal_iron_black",
		},
		build = function(config)
			local lining, metal = MeshBuilder.New(), MeshBuilder.New()
			local sphere = (config.radius ^ 2 + config.bulge ^ 2) / (2 * config.bulge)
			local widest = math.atan2(config.radius, sphere - config.bulge)
			local inside = {}

			for i = 0, STEPS do
				local angle = i / STEPS * widest
				local r, y = math.sin(angle) * sphere, sphere - config.bulge - math.cos(angle) * sphere
				inside[STEPS + 1 - i] = {r, y + 0.004}
			end

			lining:Lathe(inside, 48, 0.3)
			lining:Transform(0, TO_BACK[1], TO_BACK[2], TO_BACK[3], {0, 0, 0})
			metal:Tube(
				{
					{0, 0, -config.bulge - 0.03, 0.004, 0, 1, 0},
					{0, 0, config.shaft, 0.004, 0, 1, 0},
				},
				{sides = 8, v_length = 0.3}
			)
			return {
				{
					mesh = lining:Build{name = "props_umbrella_lining", static = true},
					material = props.GetMaterial(config.lining_material),
				},
				{
					mesh = metal:Build{name = "props_umbrella_shaft", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
