return {
	Loop = true,
	Layers = {
		{Script = "lightning_path"},
		{Script = "lightning_ball"},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.03,
			Radius = "p.size * 2.2",
			Texture = "glow",
			Tint = 1,
		},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.9,
			Radius = "p.size * 0.4",
			Texture = "glow",
			Tint = 0.2,
		},
	},
	Preview = {Params = {color = {0.7, 0.78, 1, 1}, fade = 1, position = "$chest", size = 0.2}},
}
