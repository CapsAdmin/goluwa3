return {
	Duration = 0.3,
	Tracks = {
		length = {{0, 1.2, "outQuart"}, {1, 5.5}},
		width = {{0, 0.055, "outCubic"}, {1, 0.002}},
		fade = {{0, 1, "1 - (1 - f) ^ 0.7"}, {1, 0}},
		flare = {{0, 0.7, "outCubic"}, {1, 0.1}},
	},
	Events = {
		{0, Sound = {Name = "pierce"}, At = "tip"},
		{0, Emitter = "blade_sparks", At = "tip", Count = 8, Direction = "forward"},
		{0, Call = "blade_cone"},
	},
	Layers = {
		{
			Type = "streak",
			Along = "forward",
			Alpha = "fade",
			Brightness = 5,
			Length = "length",
			ScaleBy = "size",
			Tint = 0.45,
			Width = "width",
		},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 1.5,
			Radius = "flare",
			ScaleBy = "size",
			Texture = "star",
			Tint = 0.45,
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			color = {0.85, 0.35, 1, 1},
			color_end = {0.25, 0.1, 0.9, 1},
			forward = {0, 0, -1},
			right = {1, 0, 0},
			size = 1,
			tip = "$chest",
		},
	},
}
