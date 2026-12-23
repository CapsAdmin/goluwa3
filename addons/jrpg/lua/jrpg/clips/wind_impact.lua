return {
	Duration = 0.35,
	Tracks = {
		flare = {{0, 0.2, "outCubic"}, {1, 0.6}},
		flare_fade = {{0, 1, "1 - (1 - f) ^ 4"}, {1, 0}},
	},
	Events = {
		{0, Call = "wind_burst_wisps"},
		{0, Call = "wind_rise"},
		{
			0,
			Emitter = "wind_streaks",
			Count = "14 + 20 * p.strength",
			Direction = "burst",
		},
		{0.03, Emitter = "wind_puff", Count = "3 + 4 * p.strength", Direction = "burst"},
		{0.02, Call = "jrpg_impact_debris"},
		{0, Flash = true, Lumen = "p.lumen * 0.5", NormalOffset = 0.3, Time = 0.18},
		{0, Call = "wind_voice"},
	},
	Layers = {
		{
			Type = "sprite",
			Alpha = "flare_fade",
			Brightness = 0.04,
			Radius = "flare",
			ScaleBy = "strength",
			Texture = "glow",
			Tint = 0.8,
		},
	},
	Preview = {
		Params = {
			burst = "$normal",
			color = {0.75, 1, 0.9, 1},
			debris = 8,
			lumen = 30,
			normal = "$normal",
			spread = 26,
			strength = 1,
			type_name = "wind",
			up = {0, 1, 0},
			volume = 0.8,
		},
	},
}
