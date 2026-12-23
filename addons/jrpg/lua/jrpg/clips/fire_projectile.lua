return {
	Loop = true,
	Layers = {
		{Type = "emitter", At = "ahead", Emitter = "fire_core", Inputs = {Scale = "scale"}, Linger = 0.5},
		{
			Type = "gpu_trail",
			Alpha = "fade",
			Color = {1, 1, 1, 1},
			Count = 3,
			EndColor = {0.7, 0.25, 0.25, 1},
			ExposureCompensation = 1.1,
			Points = 14,
			Radius = 0.04,
			RadiusJitter = 0.5,
			Script = "fire_orbit",
			Strength = 0.7,
			Taper = 0.5,
			Texture = "tendril",
			UVScale = 1.8,
		},
	},
	Preview = {Params = {ahead = "$chest", color = {1, 0.49, 0.1, 1}, fade = 1, position = "$chest", scale = 1, size = 0.2}},
}
