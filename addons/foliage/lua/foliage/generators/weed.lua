local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")

local function blossoms(material, chance, size, aspect)
	return {
		material = material,
		level = 1,
		chance = chance,
		count = {1, 2},
		size = size,
		aspect = aspect,
		lift = 1.2,
		spread = 0.4,
		offset = 0.05,
		roll = 20,
		atlas = 2,
		bend = 0.3,
	}
end

local function foliage_of(material, density, size)
	return trees.leaves{
		material = material,
		level = 0,
		density = density,
		start = 0.08,
		size = size,
		bend = 0.6,
		lift = 0.35,
		sky_facing = 0.7,
		sky_outward = 1.2,
		hull = true,
	}
end

foliage.AddGenerator(
	"weed",
	{
		category = "plants",
		defaults = trees.species{
			height = {0.45, 0.8},
			trunk_radius = 0.01,
			flare = 0,
			lean = {5, 25},
			sink = 0.02,
			stems = 3,
			stem_spread = 0.06,
			crown_start = 0.15,
			crown_shape = "spherical",
			trunk = {
				segments = 6,
				sides = 4,
				taper = 0.7,
				curve = 0,
				noise = 8,
				gravity = 0,
				up = 0.2,
			},
			levels = {
				trees.level{
					count = 6,
					start = 0.2,
					length = {0.35, 0.55},
					angle = {30, 55},
					noise = 14,
					up = 0.3,
					radius = 0.6,
					segments = 3,
					sides = 3,
				},
			},
			flex = 0.5,
			min_radius = 0.0025,
			bark = "herb_stem",
			bark_tile = 0.2,
			stubs = {
				level = 0,
				density = 0,
				start = 0.2,
				stop = 0.9,
				length = {0.02, 0.05},
				radius = {0.25, 0.5},
				angle = {50, 85},
				droop = 0.15,
			},
			leaves = foliage_of("weed_leaves", 40, {0.2, 0.28}),
		},
		build = function(config, rng)
			return trees.BuildTree(config, rng)
		end,
	}
)
foliage.AddPreset(
	"plants",
	"weed_bidens",
	"weed",
	{
		seed = 1,
		height = {0.55, 0.95},
		leaves = foliage_of("bidens_leaves", 40, {0.2, 0.28}),
		blossoms = blossoms("bidens_flowers", 0.35, {0.12, 0.17}, 1),
	}
)
foliage.AddPreset(
	"plants",
	"weed_ageratum",
	"weed",
	{
		seed = 2,
		height = {0.3, 0.55},
		stems = 5,
		stem_spread = 0.1,
		lean = {15, 40},
		leaves = foliage_of("ageratum_leaves", 45, {0.18, 0.24}),
		blossoms = blossoms("ageratum_flowers", 0.5, {0.1, 0.14}, 1),
	}
)
foliage.AddPreset(
	"plants",
	"weed_amaranth",
	"weed",
	{
		seed = 3,
		height = {0.6, 1.05},
		trunk_radius = 0.014,
		stems = 1,
		lean = {0, 10},
		bark = "herb_stem_red",
		leaves = foliage_of("amaranth_leaves", 30, {0.22, 0.32}),
		blossoms = blossoms("amaranth_spikes", 0.6, {0.16, 0.24}, 0.5),
	}
)
foliage.AddPreset(
	"plants",
	"weed_mimosa",
	"weed",
	{
		seed = 4,
		height = {0.25, 0.4},
		trunk_radius = 0.008,
		stems = 5,
		stem_spread = 0.15,
		lean = {45, 70},
		bark = "herb_stem_red",
		leaves = foliage_of("mimosa_leaves", 45, {0.15, 0.2}),
		blossoms = blossoms("mimosa_flowers", 0.25, {0.07, 0.1}, 1),
	}
)
foliage.AddPreset("plants", "weed_sida", "weed", {seed = 5, height = {0.4, 0.7}, stems = 4})
