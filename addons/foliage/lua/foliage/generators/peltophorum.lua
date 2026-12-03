local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"peltophorum",
	{
		category = "trees",
		defaults = trees.species{
			height = {9, 12},
			trunk_radius = 0.026,
			flare = 0.4,
			lean = {0, 5},
			split = {
				height = 0.28,
				count = {4, 4},
				angle = {28, 48},
				length = {0.4, 0.5},
				radius = 0.68,
			},
			crown_start = 0.38,
			crown_shape = "dome",
			trunk = {
				segments = 18,
				sides = 18,
				taper = 0.3,
				curve = 0,
				noise = 1.5,
				wander = 6,
				wander_length = 2,
				gravity = 0,
				up = 0.05,
			},
			levels = {
				trees.level{
					count = 9,
					start = 0.3,
					length = {0.45, 0.6},
					angle = {35, 60},
					noise = 2,
					wander = 25,
					wander_length = 1.2,
					up = 0.25,
					radius = 0.55,
					segments = 14,
					sides = 10,
				},
				trees.level{
					count = 12,
					start = 0.2,
					length = {0.4, 0.6},
					angle = {35, 60},
					noise = 4,
					wander = 40,
					wander_length = 0.6,
					up = 0.2,
					radius = 0.55,
					segments = 8,
					sides = 6,
				},
				trees.level{
					count = 7,
					start = 0.25,
					length = {0.4, 0.6},
					angle = {30, 55},
					noise = 6,
					up = 0.1,
					radius = 0.6,
					segments = 4,
					sides = 4,
				},
			},
			sides_per_meter = 140,
			bark = "peltophorum_bark",
			bark_tile = 1,
			leaves = trees.leaves{
				material = "peltophorum_leaves",
				level = 2,
				density = 6,
				start = 0.3,
				size = {0.75, 0.95},
				bend = 0.55,
				sky_facing = 0.8,
				sky_outward = 1.1,
			},
			blossoms = {
				material = "peltophorum_flowers",
				level = 2,
				chance = 0.9,
				count = {1, 3},
				size = {0.6, 0.8},
				aspect = 0.5,
				lift = 1.5,
				spread = 0.3,
				offset = 0.1,
				roll = 15,
				atlas = 2,
				bend = 0.3,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("trees", "peltophorum_a", "peltophorum", {seed = 1})
foliage.AddPreset(
	"trees",
	"peltophorum_b",
	"peltophorum",
	{
		seed = 5,
		litter = {
			material = "peltophorum_litter",
			count = 60,
			reach = 0.6,
			size = {0.8, 1.3},
			lift = 0.01,
			atlas = 2,
		},
	}
)
foliage.AddPreset(
	"trees",
	"peltophorum_whitewash",
	"peltophorum",
	{
		seed = 3,
		whitewash = {
			material = "peltophorum_bark_whitewash",
			height = 1.3,
			fade = 0.3,
			wave = 0.12,
			falloff = 0,
		},
	}
)
