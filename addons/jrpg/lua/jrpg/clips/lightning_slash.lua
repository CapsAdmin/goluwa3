return {
	Duration = 0.5,
	Tracks = {
		flash = {{0, 1}, {0.1, 0.25}, {0.16, 0.75}, {0.32, 0.1}, {0.38, 0.35}, {0.6, 0}, {1, 0}},
	},
	Events = {
		{0, Call = "lightning_discharge"},
		{
			0,
			Emitter = "lightning_sparks",
			Count = "26 + 46 * p.strength",
			Direction = "lean",
			Inputs = {Spread = "spread"},
		},
		{
			0.04,
			Emitter = "lightning_smoke",
			Count = "2 + 3 * p.strength",
			Direction = "up",
		},
		{0, Flash = true, Lumen = "p.lumen * 2.2", NormalOffset = 0.3, Time = 0.12},
		{0.16, Flash = true, Lumen = "p.lumen * 1.3", NormalOffset = 0.3, Time = 0.16},
		{0, Call = "lightning_voice"},
	},
	Layers = {
		{
			Type = "sprite",
			Alpha = "flash",
			Brightness = 0.03,
			Radius = 0.6,
			ScaleBy = "strength",
			Texture = "glow",
			Tint = 1,
		},
		{
			Type = "sprite",
			Alpha = "flash",
			Brightness = 0.35,
			Radius = 0.1,
			ScaleBy = "strength",
			Texture = "glow",
			Tint = 0.25,
		},
	},
	Preview = {
		Params = {
			color = {0.7, 0.78, 1, 1},
			burst = "$normal",
			cut = {1, 0, 0},
			lean = {1, 0, 0},
			lumen = 30,
			normal = "$normal",
			spread = 34,
			strength = 1,
			up = {0, 1, 0},
			volume = 0.8,
		},
	},
}
