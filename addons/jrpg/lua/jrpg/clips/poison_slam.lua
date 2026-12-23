return {
	Duration = 0.6,
	Events = {
		{
			0,
			Emitter = "goo_splash",
			Count = "8 * p.size",
			Direction = "up",
			Inputs = {Spread = "wide"},
		},
		{
			0,
			Emitter = "goo_globs",
			Count = "24 * p.size",
			Direction = "up",
			Inputs = {Spread = "wide"},
		},
		{
			0,
			Emitter = "goo_drops",
			Count = "44 * p.size",
			Direction = "up",
			Inputs = {Spread = "wide"},
		},
		{
			0.08,
			Emitter = "goo_mist",
			Count = "5 * p.size",
			Direction = "up",
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			burst = {0, 1, 0},
			color = {0.4, 1, 0.35, 1},
			color_end = {0.05, 0.2, 0.006, 1},
			forward = {0, 0, -1},
			right = {1, 0, 0},
			size = 1.2,
			strength = 1.2,
			up = {0, 1, 0},
			wide = 80,
		},
	},
}
