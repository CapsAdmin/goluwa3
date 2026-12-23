return {
	Loop = true,
	Layers = {
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.05,
			Radius = "p.size * 2.4",
			Texture = "glow",
			Tint = 1,
		},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.6,
			Radius = "p.size * 0.7",
			Texture = "glow",
			Tint = 0.3,
		},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.3,
			Radius = "p.size * 2",
			Texture = "halo",
			Tint = 0.6,
		},
	},
	Preview = {
		Params = {color = {1, 0.82, 0.55, 1}, fade = 1, position = "$chest", size = 0.2},
	},
}
