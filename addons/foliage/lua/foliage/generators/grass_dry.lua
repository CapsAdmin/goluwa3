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
foliage.AddPreset(
	"grass",
	"dead_flat_a",
	"grass_dry",
	{
		seed = 3,
		radius = 0.4,
		tufts = 3,
		blades = 90,
		height = {0.22, 0.34},
		width = {0.006, 0.011},
		lean = {0.7, 1.2},
		arch = {0.75, 0.95},
		spread = 0.9,
		twist = 60,
		stems = 0,
		material = "grass_dead",
	}
)
foliage.AddPreset(
	"grass",
	"dead_flat_b",
	"grass_dry",
	{
		seed = 4,
		radius = 0.3,
		tufts = 2,
		blades = 70,
		height = {0.2, 0.3},
		width = {0.007, 0.012},
		lean = {0.5, 0.9},
		arch = {0.6, 0.85},
		spread = 0.9,
		twist = 90,
		stems = 0,
		material = "grass_dead",
	}
)
