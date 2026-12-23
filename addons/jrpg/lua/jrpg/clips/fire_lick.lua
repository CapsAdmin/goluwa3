return {
	Duration = 1.4,
	Layers = {
		{
			Type = "gpu_trail",
			Alpha = 1,
			Color = {1, 1, 1, 1},
			Count = 1,
			Drift = 0.35,
			EndColor = {0.75, 0.3, 0.3, 1},
			ExposureCompensation = 0.95,
			Life = {0.4, 1.4},
			Points = 26,
			Radius = 0.055,
			RadiusJitter = 0.6,
			Script = "fire_tendril",
			Strength = 0.75,
			Taper = 0.4,
			Texture = "tendril",
			UVScale = 1.8,
		},
	},
	Preview = {Params = {burst = "$normal", reach = 1.6}},
}
