return {
	Loop = true,
	Layers = {
		{
			Type = "emitter",
			Along = {"base", "tip"},
			Emitter = "goo_fumes",
			Linger = 2,
			RateScale = "p.heat",
		},
		{
			Type = "emitter",
			Along = {"base", "tip"},
			Emitter = "goo_drip",
			Linger = 1.2,
			RateScale = "p.heat",
		},
		{
			Type = "emitter",
			Along = {"base", "tip"},
			Emitter = "goo_bubbles",
			Linger = 1,
			RateScale = "p.heat",
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.8, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			heat = 1,
			position = "$chest",
			tip = "$chest",
		},
		Release = 1,
		Stage = "gizmo",
	},
}
