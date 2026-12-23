return {
	Duration = 0.34,
	Tracks = {
		flare_fade = {{0, 1, "1 - (1 - f) ^ 0.6"}, {1, 0}},
		cut_length = {{0, 0.35, "outQuart"}, {1, 1.2}},
		cut_width = {{0, 0.03, "outCubic"}, {1, 0.002}},
	},
	Events = {
		{
			0,
			Flash = true,
			Color = "color",
			Lumen = "p.size * 3",
			NormalOffset = 0.25,
			Time = 0.22,
		},
	},
	Layers = {
		{
			Type = "streak",
			Along = "cut",
			Alpha = "flare_fade",
			Brightness = 0.08,
			Length = "cut_length",
			ScaleBy = "size",
			Tint = 0.7,
			Width = "cut_width",
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			back = "$normal",
			color = {0.55, 0.16, 1, 1},
			cut = {1, 0.4, 0},
			direction = "$normal",
			forward = {0, 0, -1},
			hot = {1, 0.6, 0.3, 1},
			right = {1, 0, 0},
			size = 1,
		},
	},
}
