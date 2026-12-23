return {
	Loop = true,
	Layers = {
		{Type = "emitter", Emitter = "goo_core", Linger = 0.3},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.015,
			Radius = "p.size * 1.7",
			Texture = "glow",
			Tint = 1,
		},
	},
	Preview = {Params = {color = {0.4, 1, 0.35, 1}, fade = 1, position = "$chest", size = 0.2}},
}
