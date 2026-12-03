local foliage = import("lua/foliage/foliage.lua")
local grass = import("lua/foliage/grass.lua")
foliage.AddGenerator(
	"grass_wild",
	{
		category = "grass",
		defaults = grass.PatchDefaults{
			radius = 0.5,
			tufts = 2,
			blades = 60,
			height = {0.4, 0.75},
			width = {0.008, 0.013},
			lean = {0.25, 0.8},
			arch = {0.05, 0.3},
			material = "grass_wild",
			stems = 9,
			stem_height = {0.75, 1.05},
			head_size = {0.24, 0.32},
			head_material = "seed_oat",
			head_hull = true,
		},
		build = function(config, rng)
			return grass.BuildPatch(config, rng)
		end,
	}
)
foliage.AddPreset("grass", "wild_a", "grass_wild", {seed = 1})
foliage.AddPreset("grass", "wild_b", "grass_wild", {seed = 2})
