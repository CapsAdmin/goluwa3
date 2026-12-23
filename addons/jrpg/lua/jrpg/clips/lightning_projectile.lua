return {
	Loop = true,
	Layers = {
		{Script = "lightning_path"},
		{Script = "lightning_ball"},
		{
			Type = "emitter",
			At = "ahead",
			Emitter = "orb_glow",
			Inputs = {Color = "color", Scale = "scale", Size = 0.7, Strength = 1.5},
			Linger = 0.2,
		},
	},
	Preview = {Params = {ahead = "$chest", color = {0.7, 0.78, 1, 1}, fade = 1, position = "$chest", scale = 1, size = 0.2}},
}
