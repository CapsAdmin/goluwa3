return {
	Duration = 0.45,
	Tracks = {
		width = {{0, 0.05, "outCubic"}, {1, 0.002}},
		fade = {{0, 1, "outQuad"}, {1, 0}},
	},
	Events = {
		{0, Sound = {Name = "draw"}},
	},
	Layers = {
		{
			Type = "streak",
			Along = "along",
			Alpha = "fade",
			Brightness = 2.5,
			Length = 0.75,
			ScaleBy = "size",
			Tint = 0.6,
			Width = "width",
		},
	},
	Preview = {
		Exposure = "night",
		Params = {along = {0, 1, 0}, color = {0.3, 0.85, 1, 1}, size = 1, up = {0, 1, 0}},
	},
}
