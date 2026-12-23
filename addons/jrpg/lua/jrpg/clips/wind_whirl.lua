return {
	Duration = 1.3,
	-- a strand that has no length yet is a fleck
	Tracks = {grown = {{0, 0}, {0.14, 1}, {1, 1}}},
	Events = {
		{0, Emitter = "wind_dust", Count = "10 * p.size", Direction = "up"},
		{0.12, Emitter = "wind_dust", Count = "7 * p.size", Direction = "up"},
		{0, Emitter = "wind_grit", Count = "50 * p.size", Direction = "up"},
		{0.15, Emitter = "wind_grit", Count = "40 * p.size", Direction = "up"},
		{0.05, Call = "jrpg_impact_debris"},
	},
	Layers = {
		{
			Type = "gpu_trail",
			Alpha = "grown",
			Color = {0.72, 0.98, 0.88, 1},
			Count = 16,
			Drift = 0,
			EndColor = {0.3, 0.6, 0.55, 1},
			ExposureCompensation = 1.1,
			Life = {0.5, 1.3},
			Points = 30,
			Radius = 0.055,
			RadiusJitter = 0.85,
			Script = "wind_whirl",
			Strength = 0.4,
			Taper = 0.5,
			Texture = "wisp",
			UVScale = 0.35,
		},
	},
	Preview = {
		Params = {
			color = {0.75, 1, 0.9, 1},
			size = 1.5,
			type_name = "wind",
			burst = {0, 1, 0},
			debris = 8,
			up = {0, 1, 0},
		},
	},
}
