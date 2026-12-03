local foliage = import("lua/foliage/foliage.lua")
local grass = import("lua/foliage/grass.lua")
foliage.AddGenerator(
	"grass_dry",
	{
		category = "grass",
		defaults = grass.PatchDefaults{
			radius = 0.45,
			tufts = 3,
			blades = 70,
			height = {0.25, 0.55},
			width = {0.007, 0.011},
			lean = {0.4, 1.0},
			arch = {0.1, 0.5},
			twist = 120,
			material = "grass_dry",
			stems = 5,
			stem_height = {0.5, 0.8},
			head_size = {0.18, 0.24},
			head_material = "seed_timothy",
			head_hull = true,
		},
		build = function(config, rng)
			return grass.BuildPatch(config, rng)
		end,
	}
)
foliage.AddPreset("grass", "dry_a", "grass_dry", {seed = 1})
foliage.AddPreset("grass", "dry_b", "grass_dry", {seed = 2})
