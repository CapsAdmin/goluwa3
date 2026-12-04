local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
foliage.AddGenerator(
	"delonix",
	{
		category = "trees",
		defaults = trees.species{
			height = {8, 11},
			trunk_radius = 0.03,
			flare = 0.9,
			flare_height = 0.05,
			lean = {3, 10},
			split = {
				height = {0.22, 0.32},
				count = {2, 4},
				angle = {25, 45},
				length = {0.45, 0.55},
				radius = 0.66,
			},
			crown_start = 0.35,
			crown_shape = "dome",
			trunk = {
				segments = 20,
				sides = 20,
				taper = 0.3,
				curve = 0,
				noise = 2,
				wander = 15,
				wander_length = 1.5,
				gravity = 0,
				up = 0.14,
			},
			levels = {
				trees.level{
					count = 9,
					start = 0.3,
					length = {0.5, 0.65},
					angle = {35, 55},
					noise = 2,
					wander = 25,
					wander_length = 1.2,
					up = 0.3,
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
					up = 0.25,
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
			bark = "delonix_bark",
			bark_tile = 1,
			leaves = trees.leaves{
				material = "delonix_leaves",
				level = 2,
				density = 3.5,
				start = 0.3,
				size = {0.8, 1.0},
				bend = 0.55,
				sky_facing = 0.8,
				sky_outward = 1.1,
			},
			blossoms = {
				material = "delonix_flowers",
				level = 2,
				chance = 0.95,
				count = {3, 5},
				size = {0.6, 0.85},
				aspect = 0.5,
				lift = 1,
				spread = 0.5,
				offset = 0.25,
				roll = 25,
				atlas = 2,
				bend = 0.35,
			},
			hanging = {
				material = "delonix_pods",
				level = 2,
				chance = 0.1,
				count = {1, 2},
				length = {0.35, 0.55},
				min_length = 0.2,
				clearance = 1.8,
				spread = 0.2,
				flare = 0.05,
				sway = 0.02,
				width = 0.1,
				atlas = 4,
			},
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset("trees", "delonix_a", "delonix", {seed = 1})
foliage.AddPreset(
	"trees",
	"delonix_b",
	"delonix",
	{
		seed = 2,
		litter = {
			material = "delonix_litter",
			count = 100,
			reach = 0.7,
			size = {0.8, 1.3},
			lift = 0.01,
			atlas = 2,
		},
	}
)
foliage.AddPreset(
	"trees",
	"delonix_whitewash",
	"delonix",
	{
		seed = 5,
		whitewash = {
			material = "delonix_bark_whitewash",
			height = 1.3,
			fade = 0.3,
			wave = 0.12,
			falloff = 0,
		},
	}
)
foliage.AddPreset(
	"trees",
	"delonix_green",
	"delonix",
	{
		seed = 3,
		blossoms = false,
		leaves = table.merge(table.shallow_copy(foliage.generators.delonix.defaults.leaves), {density = 5.5}),
	}
)

do
	local defaults = foliage.generators.delonix.defaults
	local levels = table.copy(defaults.levels)
	levels[1] = table.merge(levels[1], {count = 13, length = {0.42, 0.58}, angle = {35, 65}, start = 0.1})
	foliage.AddPreset(
		"trees",
		"delonix_old",
		"delonix",
		{
			seed = 4,
			height = {15, 19},
			trunk_radius = 0.028,
			lean = {2, 6},
			split = {
				height = {0.12, 0.22},
				count = {2, 3},
				angle = {15, 28},
				length = {0.72, 0.85},
				radius = 0.68,
			},
			crown_start = 0.55,
			trunk = table.merge(table.copy(defaults.trunk), {wander = 6, wander_length = 4, noise = 1, taper = 0.3}),
			levels = levels,
			blossoms = false,
			leaves = table.merge(table.shallow_copy(defaults.leaves), {density = 7, size = {0.85, 1.05}}),
		}
	)
end
