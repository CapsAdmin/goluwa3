local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local pi = math.pi
-- a sheet of stiff paper that stands on its edge in folds, with a top that rises and falls
props.AddGenerator(
	"paper_wave",
	{
		category = "studio",
		keep = 32,
		defaults = {
			width = 3.4,
			height = 1.6,
			swell = 0.45,
			folds = 5,
			depth = 0.12,
			phase = 0,
			material = "studio_paper",
		},
		build = function(config)
			local mesh = MeshBuilder.New()

			mesh:Patch(96, 16, function(s, t)
				local top = config.height + config.swell * math.sin((s * 1.5 + config.phase) * 2 * pi)
				local y = t * top
				local lean = config.depth * (0.4 + 0.6 * t)
				return (s - 0.5) * config.width,
				y,
				lean * math.sin((s * config.folds + config.phase + t * 0.25) * 2 * pi),
				s * config.width,
				y
			end)

			return {
				{
					mesh = mesh:Build{name = "props_paper_wave", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
