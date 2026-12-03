local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"pine",
	{
		category = "trees",
		defaults = trees.species{
			height = {14, 19},
			trunk_radius = 0.016,
			flare = 0.4,
			lean = {0, 2},
			crown_start = 0.22,
			crown_shape = "conical",
			trunk = {
				segments = 18,
				sides = 10,
				taper = 0.95,
				curve = 0,
				noise = 1.5,
				gravity = 0,
				up = 0,
			},
			levels = {
				trees.level{
					count = 60,
					whorl = 5,
					start = 0.22,
					stop = 0.98,
					length = {0.24, 0.3},
					angle = {75, 95},
					angle_by_height = 20,
					rotate = 30,
					curve = 18,
					noise = 6,
					gravity = 0.03,
					radius = 0.45,
					segments = 7,
					sides = 5,
					jitter = 0.2,
				},
				trees.level{
					count = 14,
					start = 0.1,
					length = {0.35, 0.5},
					angle = {50, 70},
					rotate = 180,
					rotate_variation = 30,
					noise = 10,
					gravity = 0.1,
					radius = 0.5,
					segments = 3,
					sides = 3,
				},
			},
			flex = 0.15,
			bark = "pine_bark",
			bark_tile = 0.7,
			leaves = trees.leaves{
				material = "pine_needles",
				level = 1,
				density = 3.5,
				start = 0.1,
				size = {0.8, 1.1},
				orientation = "flat",
				roll = 30,
				cross = true,
				atlas = 2,
				bend = 0.4,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("trees", "pine_a", "pine", {seed = 1})
foliage.AddPreset("trees", "pine_b", "pine", {seed = 2})
foliage.AddPreset("trees", "pine_c", "pine", {seed = 3})
