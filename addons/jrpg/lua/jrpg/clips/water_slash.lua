return {
	Duration = 0.4,
	Events = {
		{
			0,
			Emitter = "water_splash",
			Count = "2 + 3 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{
			0,
			Emitter = "water_sheets",
			Count = "7 + 9 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{
			0,
			Emitter = "water_drops",
			Count = "30 + 50 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{0, Call = "water_burst"},
		{0.03, Emitter = "water_mist", Count = "3 + 4 * p.strength", Direction = "up"},
		{0, Flash = true, Lumen = "p.lumen * 0.35", NormalOffset = 0.3, Time = 0.25},
	},
	Preview = {
		Params = {
			burst = "$normal",
			color = {0.25, 0.55, 1, 1},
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
