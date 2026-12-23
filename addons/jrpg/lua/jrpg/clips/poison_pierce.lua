return {
	Duration = 0.35,
	Events = {
		{
			0,
			Emitter = "goo_drops",
			Count = "46 * p.size",
			Direction = "burst",
			Inputs = {Spread = "wide"},
		},
		{
			0,
			Emitter = "goo_globs",
			Count = "14 * p.size",
			Direction = "burst",
			Inputs = {Spread = "wide"},
		},
		{0, Call = "goo_burst_strands"},
	},
	Preview = {
		Exposure = "night",
		Params = {
			burst = {0, 1, 0},
			color = {0.4, 1, 0.35, 1},
			color_end = {0.05, 0.2, 0.006, 1},
			cut = {1, 0.4, 0},
			direction = {1, 0.4, 0},
			forward = {0, 0, -1},
			right = {1, 0, 0},
			size = 1.2,
			strength = 1.2,
			tip = "$chest",
			up = {0, 1, 0},
			wide = 14,
		},
	},
}
