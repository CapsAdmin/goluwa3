return {
	Duration = 0.4,
	Events = {
		{
			0,
			Emitter = "goo_splash",
			Count = "3 + 4 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{
			0,
			Emitter = "goo_globs",
			Count = "10 + 16 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{
			0,
			Emitter = "goo_drops",
			Count = "14 + 24 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{0, Call = "goo_cut_strands"},
		{0.03, Emitter = "goo_mist", Count = "3 + 4 * p.strength", Direction = "up"},
		{0, Flash = true, Lumen = "p.lumen * 0.5", NormalOffset = 0.3, Time = 0.3},
		{0, Sound = {Name = "poison_hit"}},
	},
	Preview = {
		Params = {
			color = {0.4, 1, 0.35, 1},
			burst = "$normal",
			cut = {1, 0, 0},
			lean = {1, 0, 0},
			spread = 26,
			lumen = 30,
			normal = "$normal",
			strength = 1,
			up = {0, 1, 0},
		},
	},
}
