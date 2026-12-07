local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"bush",
	{
		category = "plants",
		defaults = trees.species{
			height = {1.2, 1.8},
			trunk_radius = 0.012,
			flare = 0,
			lean = {15, 35},
			sink = 0.05,
			stems = 6,
			stem_spread = 0.12,
			crown_start = 0.05,
			crown_shape = "spherical",
			trunk = {
				segments = 6,
				sides = 5,
				taper = 0.8,
				curve = -15,
				noise = 10,
				gravity = 0,
				up = 0,
			},
			levels = {
				trees.level{
					count = 7,
					start = 0.15,
					length = {0.4, 0.6},
					angle = {35, 60},
					noise = 18,
					up = 0.2,
					radius = 0.6,
					segments = 4,
					sides = 3,
				},
				trees.level{
					count = 4,
					start = 0.2,
					length = {0.4, 0.6},
					angle = {30, 50},
					noise = 15,
					up = 0.1,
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
				material = "bush_leaves",
				level = 1,
				density = 7,
				start = 0.15,
				size = {0.3, 0.42},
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
foliage.AddPreset("plants", "bush_a", "bush", {seed = 1})
foliage.AddPreset("plants", "bush_b", "bush", {seed = 2})
foliage.AddPreset(
	"plants",
	"weed_bush",
	"bush",
	{
		seed = 3,
		height = {0.5, 0.85},
		trunk_radius = 0.008,
		lean = {20, 50},
		stems = 9,
		stem_spread = 0.2,
		leaves = trees.leaves{
			material = "weed_leaves",
			level = 1,
			density = 10,
			start = 0.05,
			size = {0.2, 0.3},
			bend = 0.6,
			lift = 0.4,
			sky_facing = 0.7,
			sky_outward = 1.4,
			hull = true,
		},
	}
)
