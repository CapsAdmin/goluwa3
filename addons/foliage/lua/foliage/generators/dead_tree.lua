local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"dead_tree",
	{
		category = "trees",
		defaults = trees.species{
			height = {7, 10},
			trunk_radius = 0.03,
			flare = 0.5,
			lean = {0, 8},
			crown_start = 0.35,
			crown_shape = "tapered",
			trunk = {
				segments = 12,
				sides = 10,
				taper = 0.85,
				curve = 0,
				noise = 7,
				gravity = 0,
				up = 0,
			},
			levels = {
				trees.level{
					count = 16,
					start = 0.25,
					length = {0.2, 0.42},
					angle = {40, 75},
					noise = 22,
					up = 0.02,
					radius = 0.5,
					segments = 6,
					sides = 6,
				},
				trees.level{
					count = 7,
					start = 0.15,
					length = {0.3, 0.55},
					angle = {30, 60},
					noise = 25,
					radius = 0.5,
					segments = 4,
					sides = 4,
				},
				trees.level{
					count = 4,
					start = 0.3,
					length = {0.3, 0.5},
					angle = {30, 60},
					noise = 25,
					radius = 0.55,
					segments = 2,
					sides = 3,
				},
			},
			bark = "dead_bark",
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("trees", "dead_tree_a", "dead_tree", {seed = 1})
foliage.AddPreset("trees", "dead_tree_b", "dead_tree", {seed = 2})
