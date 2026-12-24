-- the push of a nova: a wave that bends the picture out to its rim, and a ring of light when the element has none
return {
	Duration = 0.5,
	Events = {
		{0, Shake = {Amplitude = 0.045, Frequency = 1.3, Range = 14, Time = 0.4}},
		{
			0,
			Field = {
				Aberration = 4,
				Attack = 0.05,
				Blur = 6,
				Duration = 0.45,
				Radius = 5.5,
				Ring = 0.035,
				Thickness = 0.22,
			},
		},
		{
			0,
			Arc = {
				Color = "color",
				ExposureCompensation = 1.1,
				From = 0,
				Inner = 0.3,
				Life = 0.4,
				Outer = 0.6,
				Pitch = 0,
				Samples = 48,
				ScaleBy = "size",
				Spread = 1.6,
				Strength = 1.2,
				Taper = 0,
				Time = 0.01,
				To = 360,
			},
			When = "plain",
		},
	},
	Preview = {
		Params = {
			color = {0.9, 0.92, 1, 1},
			forward = {0, 0, -1},
			plain = true,
			position = "$target.position",
			right = {1, 0, 0},
			size = 4,
		},
	},
}
