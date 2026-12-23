return {
	Duration = 1.2,
	-- a strand that has no length yet is a fleck
	Tracks = {grown = {{0, 0}, {0.1, 1}, {1, 1}}},
	Layers = {
		{
			Type = "gpu_trail",
			Alpha = "grown",
			Color = {0.72, 0.98, 0.88, 1},
			Count = 9,
			Drift = 0,
			EndColor = {0.3, 0.6, 0.55, 1},
			ExposureCompensation = 1.1,
			Life = {0.35, 1.2},
			Points = 26,
			Radius = 0.034,
			RadiusJitter = 0.8,
			Script = "wind_wisp",
			Strength = 0.3,
			Taper = 0.45,
			Texture = "wisp",
			UVScale = 0.35,
		},
	},
	Preview = {Params = {way = "$normal", reach = 4, wide = 0.6}},
}
