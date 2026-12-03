local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"berry_bush",
	{
		category = "plants",
		defaults = trees.species{
			height = {0.9, 1.3},
			trunk_radius = 0.012,
			flare = 0,
			lean = {20, 45},
			sink = 0.05,
			stems = 5,
			stem_spread = 0.1,
			crown_start = 0.05,
			crown_shape = "dome",
			trunk = {
				segments = 6,
				sides = 5,
				taper = 0.8,
				curve = -25,
				noise = 10,
				gravity = 0,
				up = 0,
			},
			levels = {
				trees.level{
					count = 6,
					start = 0.2,
					length = {0.4, 0.6},
					angle = {35, 60},
					noise = 18,
					up = 0.15,
					radius = 0.6,
					segments = 4,
					sides = 3,
				},
				trees.level{
					count = 3,
					start = 0.3,
					length = {0.4, 0.6},
					angle = {30, 50},
					noise = 15,
					radius = 0.6,
					segments = 2,
					sides = 3,
				},
			},
			flex = 0.4,
			min_radius = 0.003,
			bark = "twig_bark",
			bark_tile = 0.3,
			leaves = trees.leaves{
				material = "berry_leaves",
				level = 1,
				density = 8,
				start = 0.15,
				size = {0.28, 0.38},
				bend = 0.6,
				lift = 0.4,
				sky_facing = 0.7,
				sky_outward = 1.4,
				hull = true,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("plants", "berry_bush_a", "berry_bush", {seed = 1})
foliage.AddPreset("plants", "berry_bush_b", "berry_bush", {seed = 2})
