local foliage = import("lua/foliage/foliage.lua")
local grass = import("lua/foliage/grass.lua")
foliage.AddGenerator(
	"reeds",
	{
		category = "grass",
		defaults = grass.PatchDefaults{
			radius = 0.35,
			tufts = 2,
			blades = 36,
			clump = 1,
			spread = 0.8,
			height = {1.2, 1.8},
			width = {0.014, 0.022},
			lean = {0.05, 0.3},
			arch = {0, 0.1},
			twist = 30,
			segments = 5,
			material = "grass_reed",
			stems = 6,
			stem_height = {1.6, 2.1},
			stem_width = 0.006,
			head_size = {0.4, 0.5},
			head_material = "seed_plume",
			head_hull = true,
		},
		build = function(config, rng)
			return grass.BuildPatch(config, rng)
		end,
	}
)
foliage.AddPreset("plants", "reeds_a", "reeds", {seed = 1})
foliage.AddPreset("plants", "reeds_b", "reeds", {seed = 2})
