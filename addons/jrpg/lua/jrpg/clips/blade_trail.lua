return {
	Loop = true,
	Layers = {
		{
			Type = "blade_ribbon",
			Bands = 2,
			BandReach = 0.4,
			BandWidth = 0.018,
			EndColor = "color_end",
			Life = 0.15,
			ScaleBy = "power",
			Sheet = 0.05,
			Streaks = 0.15,
			Strength = 0.4,
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			color = {0.3, 0.85, 1, 1},
			color_end = {0.1, 0.25, 1, 1},
			position = "$chest",
			power = 1,
			tip = "$chest",
		},
		Release = 1,
		Stage = "gizmo",
	},
}
