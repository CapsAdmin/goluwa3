return {
	Duration = 0.9,
	Layers = {
		{
			Type = "gpu_trail",
			Alpha = 1,
			Color = {1, 1, 1, 1},
			Count = 9,
			EndColor = {0.7, 0.85, 1, 1},
			ExposureCompensation = 1.1,
			Life = {0.3, 0.85},
			Points = 15,
			Radius = 0.04,
			RadiusJitter = 0.6,
			Script = "goo_strand",
			Strength = 0.35,
			Taper = 0.5,
			Texture = "water_strand",
			UVScale = 1.6,
		},
	},
	Preview = {Params = {way = "$normal", reach = 4, wide = 0.6}},
}
