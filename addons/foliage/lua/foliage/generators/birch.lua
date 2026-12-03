local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"birch",
	{
		category = "trees",
		defaults = trees.species{
			height = {12, 15},
			trunk_radius = 0.014,
			flare = 0.3,
			lean = {0, 3},
			crown_start = 0.34,
			crown_shape = "spherical",
			trunk = {
				segments = 20,
				sides = 12,
				taper = 0.85,
				curve = 0,
				noise = 1.5,
				wander = 2,
				wander_length = 3,
				gravity = 0,
				up = 0.01,
			},
			levels = {
				trees.level{
					count = 34,
					start = 0.34,
					stop = 0.96,
					length = {0.36, 0.48},
					shorten = 0.3,
					angle = {38, 58},
					curve = 0,
					noise = 3,
					wander = 25,
					wander_length = 1.5,
					gravity = 0.06,
					up = 0.02,
					radius = 0.5,
					segments = 12,
					sides = 6,
				},
				trees.level{
					count = 16,
					start = 0.15,
					length = {0.45, 0.65},
					shorten = 0.3,
					angle = {35, 60},
					noise = 6,
					wander = 30,
					wander_length = 0.6,
					gravity = 0.22,
					radius = 0.5,
					segments = 8,
					sides = 4,
				},
				trees.level{
					count = 9,
					start = 0.2,
					length = {0.5, 0.75},
					angle = {25, 45},
					noise = 6,
					gravity = 0.55,
					radius = 0.6,
					segments = 5,
					sides = 3,
				},
			},
			flex = 0.16,
			bark = "birch_bark",
			bark_tile = 0.5,
			young_radius = {0.012, 0.03},
			leaves = trees.leaves{
				material = "birch_leaves",
				level = 2,
				density = 7,
				start = 0.1,
				size = {0.36, 0.46},
				orientation = "hang",
				droop = 0.6,
				bend = 0.5,
				sky_facing = 0.6,
				sky_tilt = 15,
				hull = true,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("trees", "birch_a", "birch", {seed = 1})
foliage.AddPreset("trees", "birch_b", "birch", {seed = 2})
foliage.AddPreset("trees", "birch_c", "birch", {seed = 3})
