return {
	Duration = 0.34,
	Tracks = {
		flare = {{0, 0.45, "outCubic"}, {1, 0.1}},
		flare_fade = {{0, 1, "1 - (1 - f) ^ 0.6"}, {1, 0}},
		cut_length = {{0, 0.35, "outQuart"}, {1, 1.2}},
		cut_width = {{0, 0.03, "outCubic"}, {1, 0.002}},
	},
	Events = {
		{0, Emitter = "blade_sparks", Count = "32 * p.size", Direction = "direction"},
		{
			0,
			Flash = true,
			Color = "hot",
			Lumen = "p.size * 14",
			NormalOffset = 0.25,
			Time = 0.22,
		},
	},
	Layers = {
		{
			Type = "streak",
			Along = "cut",
			Alpha = "flare_fade",
			Brightness = 3,
			Length = "cut_length",
			ScaleBy = "size",
			Tint = 0.25,
			Width = "cut_width",
		},
		{
			Type = "sprite",
			Alpha = "flare_fade",
			Brightness = 1.2,
			Radius = "flare",
			ScaleBy = "size",
			Texture = "star",
			Tint = 0.25,
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			back = "$normal",
			color = {0.3, 0.85, 1, 1},
			cut = {1, 0.4, 0},
			direction = "$normal",
			forward = {0, 0, -1},
			hot = {1, 0.6, 0.3, 1},
			right = {1, 0, 0},
			size = 1,
		},
	},
}
