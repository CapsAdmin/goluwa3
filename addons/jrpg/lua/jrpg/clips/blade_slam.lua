return {
	Duration = 0.5,
	Events = {
		{0, Sound = {Name = "slam"}},
		{0, Flash = true, Lumen = "p.size * 70", NormalOffset = 0.5, Time = 0.45},
		{0, Shake = {Amplitude = 0.16, Frequency = 1.3, Range = 14, Time = 0.45}},
		{
			0,
			Field = {
				Aberration = 3,
				Blur = 8,
				Duration = 0.5,
				Radius = 5,
				Ring = 0.05,
				Thickness = 0.3,
				Zoom = 0.015,
			},
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			color = {1, 0.42, 0.08, 1},
			color_end = {0.7, 0.05, 0.02, 1},
			forward = {0, 0, -1},
			right = {1, 0, 0},
			size = 1.2,
			up = {0, 1, 0},
		},
	},
}
