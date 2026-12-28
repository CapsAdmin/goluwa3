local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local TO_BACK = {{1, 0, 0}, {0, 0, 1}, {0, -1, 0}}
-- the lamp on a stand: it turns around the origin and shines toward -z, its front is at the origin
props.AddGenerator(
	"light_head",
	{
		category = "studio",
		keep = 32,
		defaults = {
			radius = 0.065,
			length = 0.3,
			reflector = false,
			reflector_radius = 0.09,
			reflector_depth = 0.12,
			material = "metal_iron_black",
		},
		build = function(config)
			local body, reflector = MeshBuilder.New(), MeshBuilder.New()
			local r, length = config.radius, config.length
			local first = body.vertex_count
			body:Lathe(
				{{0, 0}, {r, 0}, {r, length - 0.02}, {r * 0.85, length}, {0, length}},
				24,
				0.3
			)
			body:Transform(first, TO_BACK[1], TO_BACK[2], TO_BACK[3], {0, 0, 0})
			body:Box(0, -r - 0.02, length * 0.4, 0.05, 0.05, 0.07, 0.006, 0.3)
			local parts = {
				{
					mesh = body:Build{name = "props_light_head", static = true},
					material = props.GetMaterial(config.material),
				},
			}

			if config.reflector then
				local profile = {}

				for i = 0, 8 do
					local t = i / 8
					profile[#profile + 1] = {
						r * 0.8 + (
							config.reflector_radius - r * 0.8
						) * math.sqrt(t),
						-t * config.reflector_depth,
					}
				end

				reflector:Lathe(profile, 32, 0.3)
				reflector:Transform(0, TO_BACK[1], TO_BACK[2], TO_BACK[3], {0, 0, 0})
				parts[2] = {
					mesh = reflector:Build{name = "props_light_reflector", static = true},
					material = props.GetMaterial("studio_reflector"),
				}
			end

			return parts
		end,
	}
)
