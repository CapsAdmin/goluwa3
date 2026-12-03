local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"willow",
	{
		category = "trees",
		defaults = trees.species{
			height = {8, 11},
			trunk_radius = 0.045,
			flare = 0.5,
			lean = {0, 5},
			split = {
				height = 0.3,
				count = {4, 4},
				angle = {30, 50},
				length = {0.45, 0.55},
				radius = 0.68,
			},
			crown_start = 0.3,
			crown_shape = "dome",
			trunk = {
				segments = 8,
				sides = 14,
				taper = 0.4,
				curve = 0,
				noise = 8,
				gravity = 0,
				up = 0.03,
			},
			levels = {
				trees.level{
					count = 8,
					start = 0.3,
					length = {0.28, 0.38},
					angle = {40, 65},
					curve = -25,
					noise = 10,
					up = 0.04,
					radius = 0.5,
					segments = 8,
					sides = 6,
				},
				trees.level{
					count = 10,
					start = 0.25,
					stop = 1,
					length = {1.2, 1.7},
					shorten = 0.2,
					angle = {20, 40},
					noise = 4,
					gravity = 0.9,
					radius = 0.35,
					taper = 0.6,
					segments = 10,
					sides = 3,
					min_length = 0.5,
				},
			},
			flex = 0.12,
			bark = "willow_bark",
			bark_tile = 0.7,
			leaves = trees.leaves{
				material = "willow_leaves",
				level = 2,
				density = 2.8,
				start = 0.15,
				size = {0.5, 0.7},
				orientation = "hang",
				droop = 2,
				bend = 0.4,
				roll = 60,
				hull = true,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("trees", "willow_a", "willow", {seed = 1})
foliage.AddPreset("trees", "willow_b", "willow", {seed = 2})
