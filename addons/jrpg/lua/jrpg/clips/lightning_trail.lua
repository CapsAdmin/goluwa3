return {
	Loop = true,
	Layers = {
		{Script = "lightning_path"},
		{
			Type = "emitter",
			At = "tip",
			Emitter = "lightning_tail",
			Inputs = {Power = "power"},
			Linger = 1.2,
		},
	},
	Preview = {
		Drive = {Type = "blade", From = 160, Length = 1.1, Reach = 0.3, Time = 0.5, To = 20},
		Exposure = "night",
		Params = {
			base = "$chest",
			center = "$chest",
			color = {0.7, 0.78, 1, 1},
			position = "$chest",
			power = 1,
			tip = "$chest",
		},
		Release = 1,
		Stage = "gizmo",
	},
}
