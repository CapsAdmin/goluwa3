return {
	Loop = true,
	Layers = {
		{Type = "emitter", Emitter = "dark_core", Linger = 0.2},
		{Type = "emitter", Emitter = "dark_smoke_blade", Linger = 0.9},
		{
			Type = "gpu_trail",
			Alpha = "fade",
			Color = {1, 1, 1, 1},
			Count = 3,
			EndColor = {0.7, 0.6, 1, 1},
			ExposureCompensation = 1.1,
			Hide = 1,
			Points = 12,
			Radius = 0.03,
			RadiusJitter = 0.4,
			Script = "fire_orbit",
			Strength = 0.4,
			Taper = 0.4,
			Texture = "dark_stroke",
			UVScale = 1,
		},
	},
	Preview = {
		Params = {color = {0.55, 0.16, 1, 1}, fade = 1, position = "$chest", size = 0.2},
	},
}
