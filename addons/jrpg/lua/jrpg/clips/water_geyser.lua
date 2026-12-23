return {
	Duration = 0.5,
	Events = {
		{0, Emitter = "water_column", Count = "15 * p.size", Direction = "up"},
		{0.07, Emitter = "water_column", Count = "13 * p.size", Direction = "up"},
		{0.15, Emitter = "water_column", Count = "9 * p.size", Direction = "up"},
		{0, Emitter = "water_skirt", Count = "16 * p.size", Direction = "up"},
		{
			0.03,
			Emitter = "water_drops",
			Count = "90 * p.size",
			Direction = "up",
			Inputs = {Spread = "spread"},
		},
		{0.1, Emitter = "water_mist", Count = "7 * p.size", Direction = "up"},
	},
	Preview = {Params = {size = 1.5, spread = 24, up = {0, 1, 0}}},
}
