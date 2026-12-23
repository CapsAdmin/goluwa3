return {
	Duration = 0.4,
	Events = {
		{
			0,
			Emitter = "dark_shards",
			Count = "26 + 40 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{
			0,
			Emitter = "dark_signs",
			Count = "3 + 5 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{0, Emitter = "dark_smoke", Count = "3 + 4 * p.strength", Direction = "up"},
		{0, Call = "dark_burst"},
		{
			0,
			Corrupt = {Drain = 0.9, Duration = 0.5, Lag = 0.5, Radius = 0.85, Slip = 0.12},
		},
		{0, Flash = true, Lumen = "p.lumen * 0.4", NormalOffset = 0.3, Time = 0.2},
	},
	Preview = {
		Params = {
			burst = "$normal",
			color = {0.55, 0.16, 1, 1},
			cut = {1, 0, 0},
			lean = {1, 0, 0},
			lumen = 30,
			normal = "$normal",
			spread = 26,
			strength = 1,
			up = {0, 1, 0},
			volume = 0.8,
		},
	},
}
