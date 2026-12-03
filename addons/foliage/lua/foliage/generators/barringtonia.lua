local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"barringtonia",
	{
		category = "trees",
		defaults = trees.species{
			height = {6.5, 8.5},
			trunk_radius = 0.036,
			flare = 0.6,
			lean = {2, 9},
			split = {
				height = 0.32,
				count = {3, 3},
				angle = {25, 45},
				length = {0.45, 0.55},
				radius = 0.72,
			},
			crown_start = 0.42,
			crown_shape = "dome",
			trunk = {
				segments = 20,
				sides = 20,
				taper = 0.35,
				curve = 0,
				noise = 2,
				wander = 10,
				wander_length = 1.2,
				gravity = 0,
				up = 0.08,
			},
			levels = {
				trees.level{
					count = 8,
					start = 0.3,
					length = {0.42, 0.55},
					angle = {40, 65},
					noise = 2,
					wander = 30,
					wander_length = 1.2,
					up = 0.16,
					radius = 0.55,
					segments = 16,
					sides = 12,
				},
				trees.level{
					count = 13,
					start = 0.15,
					length = {0.4, 0.6},
					angle = {40, 70},
					noise = 4,
					wander = 50,
					wander_length = 0.6,
					up = 0.12,
					radius = 0.55,
					segments = 9,
					sides = 7,
				},
				trees.level{
					count = 8,
					start = 0.2,
					length = {0.4, 0.6},
					angle = {35, 60},
					noise = 6,
					wander = 60,
					wander_length = 0.3,
					up = 0.1,
					radius = 0.6,
					segments = 5,
					sides = 4,
				},
			},
			sides_per_meter = 150,
			bark = "barringtonia_bark",
			bark_tile = 1.2,
			leaves = trees.leaves{
				material = "barringtonia_leaves",
				level = 2,
				density = 5,
				start = 0.35,
				size = {0.8, 1.0},
				sky_facing = 0.85,
				sky_outward = 1.1,
				hull = true,
			},
			hanging = {
				material = "barringtonia_raceme",
				level = 2,
				chance = 0.9,
				count = {3, 7},
				length = {0.35, 0.9},
				min_length = 0.15,
				clearance = 1.6,
				spread = 0.15,
				flare = 0.08,
				sway = 0.04,
				width = 0.13,
				atlas = 4,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("trees", "barringtonia_a", "barringtonia", {seed = 1})
foliage.AddPreset("trees", "barringtonia_b", "barringtonia", {seed = 2})
foliage.AddPreset(
	"trees",
	"barringtonia_bloom",
	"barringtonia",
	{
		seed = 3,
		hanging = table.merge(
			table.shallow_copy(foliage.generators.barringtonia.defaults.hanging),
			{material = "barringtonia_raceme_bloom", chance = 0.7}
		),
		litter = {
			material = "barringtonia_litter",
			count = 120,
			reach = 0.75,
			size = {0.8, 1.3},
			lift = 0.01,
			atlas = 2,
		},
	}
)
foliage.AddPreset(
	"trees",
	"barringtonia_whitewash",
	"barringtonia",
	{
		seed = 4,
		whitewash = {
			material = "barringtonia_bark_whitewash",
			height = 1.3,
			fade = 0.3,
			wave = 0.12,
			falloff = 0,
		},
	}
)
