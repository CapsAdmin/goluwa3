return {
	Duration = 0.6,
	Events = {
		{0, Call = "lightning_ground"},
		{0.09, Call = "lightning_ground"},
		{
			0,
			Emitter = "lightning_sparks",
			Count = "90 * p.size",
			Direction = "up",
			Inputs = {Spread = "wide"},
		},
		{
			0.05,
			Emitter = "lightning_smoke",
			Count = "6 * p.size",
			Direction = "up",
		},
		{0, Flash = true, Lumen = "p.size * 90", NormalOffset = 0.4, Time = 0.12},
	},
	Preview = {
		Exposure = "night",
		Params = {
			burst = {0, 1, 0},
			color = {0.7, 0.78, 1, 1},
			color_end = {0.2, 0.25, 0.9, 1},
			forward = {0, 0, -1},
			right = {1, 0, 0},
			size = 1.2,
			strength = 1.2,
			up = {0, 1, 0},
			wide = 80,
		},
	},
}
