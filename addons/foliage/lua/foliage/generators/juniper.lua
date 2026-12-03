local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"juniper",
	{
		category = "plants",
		defaults = trees.species{
			height = {1.4, 2.2},
			trunk_radius = 0.015,
			flare = 0,
			lean = {0, 10},
			sink = 0.05,
			stems = 1,
			crown_start = 0.05,
			crown_shape = "flame",
			trunk = {segments = 8, sides = 6, taper = 0.9, curve = 0, noise = 6, gravity = 0, up = 0},
			levels = {
				trees.level{
					count = 40,
					start = 0.05,
					length = {0.3, 0.45},
					angle = {35, 55},
					curve = 10,
					noise = 10,
					up = 0.1,
					radius = 0.5,
					segments = 4,
					sides = 3,
				},
			},
			flex = 0.3,
			bark = "pine_bark",
			bark_tile = 0.4,
			leaves = trees.leaves{
				material = "pine_needles",
				level = 1,
				density = 9,
				start = 0.1,
				size = {0.3, 0.4},
				roll = 70,
				atlas = 2,
				bend = 0.6,
				lift = 0.6,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("plants", "juniper_a", "juniper", {seed = 1})
