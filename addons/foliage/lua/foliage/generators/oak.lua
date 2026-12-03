local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"oak",
	{
		category = "trees",
		defaults = trees.species{
			height = {9, 12},
			trunk_radius = 0.045,
			flare = 0.7,
			split = {
				height = 0.38,
				count = {4, 4},
				angle = {30, 50},
				length = {0.45, 0.58},
				radius = 0.72,
			},
			crown_start = 0.35,
			crown_shape = "dome",
			trunk = {
				segments = 26,
				sides = 22,
				taper = 0.3,
				curve = 0,
				noise = 2,
				wander = 12,
				wander_length = 1.5,
				gravity = 0,
				up = 0.1,
			},
			levels = {
				trees.level{
					count = 9,
					start = 0.15,
					length = {0.32, 0.45},
					angle = {50, 75},
					curve = 0,
					noise = 2,
					wander = 35,
					wander_length = 1.4,
					up = 0.16,
					radius = 0.55,
					segments = 18,
					sides = 14,
				},
				trees.level{
					count = 10,
					start = 0.12,
					length = {0.4, 0.6},
					angle = {35, 70},
					noise = 3,
					wander = 60,
					wander_length = 0.6,
					up = 0.14,
					radius = 0.55,
					segments = 10,
					sides = 8,
				},
				trees.level{
					count = 8,
					start = 0.2,
					length = {0.4, 0.6},
					angle = {35, 60},
					noise = 6,
					wander = 70,
					wander_length = 0.3,
					up = 0.12,
					radius = 0.6,
					segments = 5,
					sides = 4,
				},
			},
			sides_per_meter = 160,
			bark = "oak_bark",
			bark_tile = 1.5,
			leaves = trees.leaves{
				material = "oak_leaves",
				level = 2,
				density = 3.2,
				start = 0.4,
				size = {0.95, 1.25},
				sky_facing = 0.85,
				hull = true,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("trees", "oak_a", "oak", {seed = 1})
foliage.AddPreset("trees", "oak_b", "oak", {seed = 2})
foliage.AddPreset("trees", "oak_c", "oak", {seed = 3})
foliage.AddPreset(
	"trees",
	"oak_whitewash",
	"oak",
	{
		seed = 4,
		whitewash = {
			material = "oak_bark_whitewash",
			height = 1.1,
			fade = 0.3,
			wave = 0.12,
			falloff = 0,
		},
	}
)
