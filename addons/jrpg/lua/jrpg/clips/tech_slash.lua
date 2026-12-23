return {
	Duration = 0.4,
	Events = {
		{
			0,
			Emitter = "tech_shards",
			Count = "10 + 16 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{
			0,
			Emitter = "tech_bits",
			Count = "8 + 10 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{0, Call = "tech_burst"},
		{
			0,
			Corrupt = {
				Drain = 0.9,
				Duration = 0.4,
				Lag = 0.6,
				Pixels = 0.035,
				Radius = 0.85,
				Slip = 0.3,
				Split = 0.03,
			},
		},
		{0, Flash = true, Lumen = "p.lumen * 0.4", NormalOffset = 0.3, Time = 0.2},
	},
	Preview = {
		Params = {
			burst = "$normal",
			color = {1, 1, 1, 1},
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
