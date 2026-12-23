return {
	Duration = 0.6,
	Follow = "blade_follow",
	Tracks = {
		glow_fade = {{0, 0, "inQuad"}, {0.8, 1, "linear"}, {1, 0}},
		flare = {{0, 0.02}, {0.8, 0.12, "outQuad"}, {0.9, 0.5, "outQuad"}, {1, 0.05}},
	},
	Events = {
		{0, Sound = {Name = "charge"}},
		{0.85, Flash = true, Lumen = "20", Time = 0.2},
	},
	Layers = {
		{
			Type = "sprite",
			Alpha = "glow_fade",
			Brightness = 1,
			Radius = "flare",
			ScaleBy = "size",
			Texture = "star",
			Tint = 0.5,
		},
	},
	Preview = {
		Exposure = "night",
		Params = {color = {1, 0.42, 0.08, 1}, ground = "$ground", size = 0.7, up = {0, 1, 0}},
	},
}
