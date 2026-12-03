local foliage = import("lua/foliage/foliage.lua")
local grass = import("lua/foliage/grass.lua")
foliage.AddGenerator(
	"grass_lawn",
	{
		category = "grass",
		defaults = grass.PatchDefaults{
			radius = 0.3,
			tufts = 4,
			blades = 140,
			clump = 0.5,
			height = {0.07, 0.15},
			width = {0.006, 0.01},
			lean = {0.05, 0.3},
			material = "grass_lawn",
		},
		build = function(config, rng)
			return grass.BuildPatch(config, rng)
		end,
	}
)
foliage.AddPreset("grass", "lawn_a", "grass_lawn", {seed = 1})
foliage.AddPreset("grass", "lawn_b", "grass_lawn", {seed = 2})
