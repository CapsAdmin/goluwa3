return {
	Loop = true,
	Layers = {
		{Type = "emitter", Emitter = "water_core", Linger = 0.3},
		{
			Type = "gpu_trail",
			Alpha = "fade",
			Color = {1, 1, 1, 1},
			Count = 3,
			EndColor = {0.7, 0.85, 1, 1},
			ExposureCompensation = 1.1,
			Points = 8,
			Radius = 0.035,
			RadiusJitter = 0.6,
			Script = "fire_orbit",
			Strength = 0.35,
			Taper = 0.5,
			Texture = "water_strand",
			UVScale = 1.6,
		},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.015,
			Radius = "p.size * 1.7",
			Texture = "glow",
			Tint = 1,
		},
	},
	Preview = {
		Params = {color = {0.25, 0.55, 1, 1}, fade = 1, position = "$chest", size = 0.2},
	},
}
