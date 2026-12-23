return {
	Loop = true,
	Layers = {
		{Type = "emitter", At = "ahead", Emitter = "ice_dust_trail", Linger = 2},
		{Type = "emitter", At = "ahead", Emitter = "ice_core", Inputs = {Scale = "scale"}, Linger = 0.5},
	},
	Preview = {Params = {ahead = "$chest", color = {0.6, 0.82, 1, 1}, fade = 1, position = "$chest", scale = 1, size = 0.2}},
}
