return {
	Loop = true,
	Layers = {
		{
			Type = "emitter",
			Along = {"base", "tip"},
			Emitter = "dark_smoke_blade",
			Linger = 1,
			RateScale = "p.heat",
		},
		{
			Type = "emitter",
			Along = {"base", "tip"},
			Emitter = "dark_signs_blade",
			Linger = 0.6,
			RateScale = "p.heat",
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			color = {0.55, 0.16, 1, 1},
			heat = 1,
			position = "$chest",
			power = 1,
			tip = "$chest",
		},
		Release = 1,
		Stage = "gizmo",
	},
}
