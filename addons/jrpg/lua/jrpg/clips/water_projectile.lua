return {
	Loop = true,
	Layers = {
		{Type = "emitter", At = "ahead", Emitter = "water_core", Inputs = {Scale = "scale"}, Linger = 0.5},
		{
			Type = "gpu_trail",
			Alpha = "fade",
			Color = {1, 1, 1, 1},
			Count = 3,
			EndColor = {0.7, 0.85, 1, 1},
			ExposureCompensation = 1.1,
			Points = 8,
			Radius = 0.03,
			RadiusJitter = 0.5,
			Script = "fire_orbit",
			Strength = 0.35,
			Taper = 0.5,
			Texture = "water_strand",
			UVScale = 1.6,
		},
	},
	Preview = {Params = {ahead = "$chest", color = {0.25, 0.55, 1, 1}, fade = 1, position = "$chest", scale = 1, size = 0.2}},
}
