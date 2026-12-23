return {
	Duration = 0.35,
	Events = {
		{0, Call = "lightning_lance"},
		{0.07, Call = "lightning_lance"},
		{
			0,
			Emitter = "lightning_sparks",
			Count = "50 * p.size",
			Direction = "burst",
			Inputs = {Spread = "wide"},
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			burst = {0, 1, 0},
			color = {0.7, 0.78, 1, 1},
			color_end = {0.2, 0.25, 0.9, 1},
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
