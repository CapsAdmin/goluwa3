local foliage = import("lua/foliage/foliage.lua")
local grass = import("lua/foliage/grass.lua")
foliage.AddGenerator(
	"grass_tussock",
	{
		category = "grass",
		defaults = grass.PatchDefaults{
			radius = 0.18,
			tufts = 1,
			blades = 110,
			clump = 1.5,
			spread = 0.6,
			height = {0.45, 0.8},
			width = {0.007, 0.012},
			lean = {0.5, 1.1},
			arch = {0.3, 0.75},
			twist = 40,
			segments = 6,
			material = "grass_sedge",
		},
		build = function(config, rng)
			return grass.BuildPatch(config, rng)
		end,
	}
)
foliage.AddPreset("grass", "tussock_a", "grass_tussock", {seed = 1})
foliage.AddPreset("grass", "tussock_b", "grass_tussock", {seed = 2})
