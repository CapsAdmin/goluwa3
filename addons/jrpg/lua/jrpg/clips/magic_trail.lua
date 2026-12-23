return {
	Loop = true,
	Layers = {
		{
			Type = "blade_ribbon",
			Color = "color",
			CoreColor = {1, 1, 1, 1},
			EndColor = "color_end",
			ExposureCompensation = 1.1,
			Life = 0.4,
			Samples = 48,
			ScaleBy = "power",
			Strength = 0.35,
			Taper = 0.3,
			Veil = 1,
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			color = {0.9, 0.92, 1, 1},
			color_end = {0.3, 0.4, 1, 1},
			position = "$chest",
			power = 1,
			tip = "$chest",
		},
		Release = 1,
		Stage = "gizmo",
	},
}
