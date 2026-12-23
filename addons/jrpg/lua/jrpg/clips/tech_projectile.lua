return {
	Loop = true,
	Layers = {
		{Type = "emitter", At = "ahead", Emitter = "tech_shards_small", Linger = 0.5},
		{Type = "emitter", At = "ahead", Emitter = "tech_core", Inputs = {Scale = "scale"}, Linger = 0.5},
	},
	Preview = {Params = {ahead = "$chest", color = {1, 1, 1, 1}, fade = 1, position = "$chest", scale = 1, size = 0.2}},
}
