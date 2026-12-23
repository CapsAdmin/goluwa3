return {
	Duration = 0.3,
	Tracks = {
		fade = {{0, 1, "1 - (1 - f) ^ 0.7"}, {1, 0}},
		flare = {{0, 0.3, "outCubic"}, {1, 0.9}},
		length = {{0, 1.2, "outQuart"}, {1, 5}},
		width = {{0, 0.025, "outCubic"}, {1, 0.002}},
	},
	Layers = {
		{
			Type = "streak",
			Along = "forward",
			Alpha = "fade",
			Brightness = 0.35,
			Extra = {ExposureCompensation = 1.1},
			Length = "length",
			ScaleBy = "size",
			Tint = 0.8,
			Width = "width",
		},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.06,
			Radius = "flare",
			ScaleBy = "size",
			Texture = "glow",
			Tint = 0.8,
		},
	},
	Preview = {
		Exposure = "night",
		Params = {color = {0.9, 0.92, 1, 1}, forward = {0, 0, -1}, position = "$chest", size = 1},
	},
}
