return {
	Loop = true,
	Layers = {
		{
			Type = "emitter",
			Along = {"base", "tip"},
			Emitter = "holy_motes",
			Linger = 2.2,
			RateScale = "p.heat",
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			color = {1, 0.82, 0.55, 1},
			heat = 1,
			position = "$chest",
			power = 1,
			tip = "$chest",
		},
		Release = 1,
		Stage = "gizmo",
	},
}
