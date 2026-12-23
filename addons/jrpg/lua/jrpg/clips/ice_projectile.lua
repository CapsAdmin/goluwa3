return {
	Loop = true,
	Layers = {
		{
			Type = "emitter",
			Emitter = "ice_dust_trail",
			Linger = 2,
		},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.02,
			Radius = "p.size * 1.7",
			Texture = "glow",
			Tint = 1,
		},
		{
			Type = "sprite",
			Alpha = "fade",
			Brightness = 0.3,
			Radius = "p.size * 0.6",
			Texture = "glow",
			Tint = 0.6,
		},
	},
	Preview = {Params = {color = {0.6, 0.82, 1, 1}, fade = 1, position = "$chest", size = 0.2}},
}
