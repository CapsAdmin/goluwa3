return {
	Duration = 0.6,
	Events = {
		{0, Call = "dark_ground"},
		{
			0,
			Emitter = "dark_shards",
			Count = "50 * p.size",
			Direction = "up",
			Inputs = {Spread = "wide"},
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			burst = {0, 1, 0},
			color = {0.55, 0.16, 1, 1},
			color_end = {0.1, 0.01, 0.25, 1},
			forward = {0, 0, -1},
			right = {1, 0, 0},
			size = 1.2,
			strength = 1.2,
			up = {0, 1, 0},
			wide = 80,
		},
	},
}
