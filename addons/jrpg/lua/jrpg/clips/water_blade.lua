return {
	Loop = true,
	Layers = {
		{
			Type = "emitter",
			Along = {"base", "tip"},
			Emitter = "water_drip",
			Linger = 1.2,
			RateScale = "p.heat",
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			color = {0.25, 0.55, 1, 1},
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
