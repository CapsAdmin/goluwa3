return {
	Duration = 0.35,
	Events = {
		{0, Call = "dark_burst_roots"},
		{
			0,
			Emitter = "dark_shards",
			Count = "44 * p.size",
			Direction = "burst",
			Inputs = {Spread = "wide"},
		},
		{
			0.02,
			Emitter = "dark_smoke",
			Count = "3 * p.size",
			Direction = "burst",
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			burst = {0, 1, 0},
			color = {0.55, 0.16, 1, 1},
			color_end = {0.1, 0.01, 0.25, 1},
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
