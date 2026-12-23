return {
	Loop = true,
	Layers = {
		{Script = "orb_holy"},
		{
			Type = "emitter",
			At = "ahead",
			Emitter = "orb_glow",
			Inputs = {Color = "color", Scale = "scale", Size = 1, Strength = 3.5},
			Linger = 0.2,
		},
		{
			Type = "emitter",
			At = "ahead",
			Emitter = "orb_glow",
			Inputs = {Color = "color", Scale = "scale", Size = 3.2, Strength = 0.12},
			Linger = 0.2,
		},
	},
	Preview = {Params = {ahead = "$chest", color = {1, 0.82, 0.55, 1}, fade = 1, position = "$chest", scale = 1, size = 0.2}},
}
