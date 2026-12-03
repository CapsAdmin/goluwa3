local foliage = import("lua/foliage/foliage.lua")
local grass = import("lua/foliage/grass.lua")
foliage.AddGenerator(
	"grass_meadow",
	{
		category = "grass",
		defaults = grass.PatchDefaults{
			radius = 0.45,
			tufts = 3,
			blades = 90,
			height = {0.25, 0.5},
			width = {0.009, 0.015},
			lean = {0.2, 0.6},
			arch = {0, 0.2},
			material = "grass_meadow",
		},
		build = function(config, rng)
			return grass.BuildPatch(config, rng)
		end,
	}
)
foliage.AddPreset("grass", "meadow_a", "grass_meadow", {seed = 1})
foliage.AddPreset("grass", "meadow_b", "grass_meadow", {seed = 2})
