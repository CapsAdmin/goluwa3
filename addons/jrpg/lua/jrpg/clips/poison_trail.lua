return {
	Loop = true,
	Layers = {
		{
			Type = "emitter",
			At = "tip",
			Emitter = "goo_fling",
			Inputs = {Power = "power"},
			Linger = 1.6,
		},
		{
			Type = "blade_ribbon",
			Color = {0.2, 0.68, 0.025, 1},
			CoreColor = {0.85, 1, 0.6, 1},
			EndColor = {0.05, 0.2, 0.006, 1},
			ExposureCompensation = 1.1,
			Goo = 1,
			Life = 0.5,
			Samples = 48,
			ScaleBy = "power",
			Strength = 0.32,
			Taper = 0.3,
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			color = {0.4, 1, 0.35, 1},
			power = 1,
			position = "$chest",
			tip = "$chest",
		},
		Release = 1,
		Stage = "gizmo",
	},
}
