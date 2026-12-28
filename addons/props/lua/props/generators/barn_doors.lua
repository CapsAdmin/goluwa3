local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
-- four flaps in front of a lamp that shines toward -z. at 0 degrees they stand straight out
props.AddGenerator(
	"barn_doors",
	{
		category = "studio",
		keep = 32,
		defaults = {
			radius = 0.1,
			length = 0.2,
			open = 25,
			flare = 0.05,
			material = "studio_black_fabric",
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local out, ahead = math.sin(math.rad(config.open)), math.cos(math.rad(config.open))

			for side = 0, 3 do
				local angle = side * math.pi / 2
				local cos, sin = math.cos(angle), math.sin(angle)

				mesh:Patch(1, 1, function(s, t)
					local along = (s * 2 - 1) * (config.radius + config.flare * t)
					local away = config.radius + out * config.length * t
					return cos * away - sin * along,
					sin * away + cos * along,
					-ahead * config.length * t,
					s,
					t
				end)
			end

			return {
				{
					mesh = mesh:Build{name = "props_barn_doors", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
