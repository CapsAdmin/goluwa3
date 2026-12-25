return {
	Loop = true,
	Layers = {
		{Script = "wind_shed"},
		{
			Type = "blade_ribbon",
			Color = {0.62, 0.95, 0.82, 1},
			CoreColor = {0.95, 1, 0.98, 1},
			EndColor = {0.16, 0.4, 0.36, 1},
			ExposureCompensation = 1.1,
			Life = 0.42,
			Samples = 48,
			ScaleBy = "power",
			Strength = 0.45,
			Taper = 0.3,
			Wind = 1,
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Params = {
			base = "$chest",
			center = "$chest",
			color = {0.75, 1, 0.9, 1},
			heat = 1,
			position = "$chest",
			power = 1,
			tip = "$chest",
			wind = 1,
		},
		Release = 1,
		Stage = "gizmo",
	},
}
