local foliage = import("lua/foliage/foliage.lua")
local grass = import("lua/foliage/grass.lua")
foliage.AddGenerator(
	"grass_rank",
	{
		category = "grass",
		defaults = grass.PatchDefaults{
			radius = 0.45,
			tufts = 4,
			blades = 150,
			clump = 0.5,
			height = {0.3, 0.65},
			width = {0.009, 0.016},
			lean = {0.3, 0.8},
			arch = {0.1, 0.45},
			twist = 70,
			segments = 5,
			material = "grass_lush",
		},
		build = function(config, rng)
			return grass.BuildPatch(config, rng)
		end,
	}
)
foliage.AddPreset("grass", "rank_a", "grass_rank", {seed = 1})
foliage.AddPreset("grass", "rank_b", "grass_rank", {seed = 2, height = {0.2, 0.45}, blades = 180})
foliage.AddPreset(
	"grass",
	"rank_tall",
	"grass_rank",
	{
		seed = 3,
		radius = 0.3,
		tufts = 2,
		blades = 120,
		clump = 1.2,
		spread = 0.8,
		height = {1.2, 2},
		width = {0.012, 0.02},
		lean = {0.25, 0.7},
		arch = {0.3, 0.7},
		segments = 7,
		material = "grass_cane",
	}
)
foliage.AddPreset(
	"grass",
	"rank_clump",
	"grass_rank",
	{
		seed = 4,
		radius = 0.12,
		tufts = 1,
		blades = 45,
		clump = 1.6,
		spread = 0.5,
		height = {0.8, 1.3},
		width = {0.014, 0.022},
		lean = {0.5, 1.1},
		arch = {0.4, 0.8},
		twist = 30,
		segments = 7,
		material = "grass_cane",
	}
)
