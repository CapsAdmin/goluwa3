return {
	Duration = 0.8,
	Events = {
		{0, Sound = {Name = "finish"}},
		{0, Flash = true, Lumen = "110", Time = 0.5},
		{0, Shake = {Amplitude = 0.12, Frequency = 1.6, Range = 14, Time = 0.4}},
		{
			0,
			Field = {
				Aberration = 4,
				Blur = 10,
				Duration = 0.55,
				Radius = 4,
				Ring = 0.04,
				Thickness = 0.4,
				Zoom = 0.04,
			},
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			color = {0.3, 0.85, 1, 1},
			color_end = {0.1, 0.25, 1, 1},
			cut = {1, 0.4, 0},
			direction = {1, 0.4, 0},
			forward = {0, 0, -1},
			right = {1, 0, 0},
			size = 1.2,
			up = {0, 1, 0},
		},
	},
}
