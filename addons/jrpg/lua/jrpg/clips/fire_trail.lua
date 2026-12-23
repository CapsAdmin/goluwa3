return {
	Loop = true,
	Layers = {
		{
			Type = "blade_ribbon",
			Color = {1, 0.3, 0.09, 1},
			CoreColor = {1, 0.8, 0.5, 1},
			EndColor = {0.75, 0.06, 0.035, 1},
			Flame = 1,
			Grain = 1.8,
			Life = 0.42,
			Samples = 40,
			ScaleBy = "power",
			ExposureCompensation = 1.1,
			Strength = 0.85,
			Taper = 0.3,
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			color = {1, 0.49, 0.1, 1},
			position = "$chest",
			power = 1,
			tip = "$chest",
		},
		Release = 1,
		Stage = "gizmo",
	},
}
