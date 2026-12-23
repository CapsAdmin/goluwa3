return {
	Duration = 0.7,
	Events = {
		{
			0,
			Emitter = "tech_tear",
			Count = "1",
			Direction = "up",
			Inputs = {Power = "power"},
		},
		{0, Emitter = "tech_rise", Count = "34 * p.power", Direction = "up"},
		{
			0,
			Corrupt = {
				Drain = 0.6,
				Duration = 0.5,
				Lag = 0.6,
				Pixels = 0.04,
				Radius = 1.1,
				Slip = 0.5,
				Split = 0.06,
			},
		},
		{
			0.24,
			Emitter = "tech_tear",
			Count = "1",
			Direction = "up",
			Inputs = {Power = "echo"},
		},
	},
	Preview = {Params = {echo = 0.6, power = 1, up = {0, 1, 0}}},
}
