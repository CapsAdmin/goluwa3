return {
	Duration = 0.4,
	Tracks = {
		flare = {{0, 0.3, "outCubic"}, {1, 0.8}},
		flare_fade = {{0, 1, "1 - (1 - f) ^ 4"}, {1, 0}},
	},
	Events = {
		{0, Emitter = "ice_frost", Count = "8 + 14 * p.strength", Direction = "burst"},
		{0, Emitter = "ice_spikes", Count = "4 + 5 * p.strength", Direction = "burst"},
		{
			0.02,
			Emitter = "ice_spines",
			Count = "8 + 10 * p.strength",
			Direction = "burst",
		},
		{0, Emitter = "ice_chips", Count = "10 + 22 * p.strength", Direction = "burst"},
		{0, Emitter = "ice_dust", Count = "40 + 70 * p.strength", Direction = "up"},
		{0, Flash = true, Lumen = "p.lumen", NormalOffset = 0.3, Time = 0.35},
		{0, Sound = {Name = "ice_hit"}},
	},
	Layers = {
		{
			Type = "sprite",
			Alpha = "flare_fade",
			Brightness = 0.08,
			Radius = "flare",
			ScaleBy = "strength",
			Texture = "glow",
			Tint = 0.9,
		},
	},
	Preview = {
		Params = {
			color = {0.6, 0.82, 1, 1},
			burst = "$normal",
			lumen = 30,
			normal = "$normal",
			strength = 1,
			up = {0, 1, 0},
		},
	},
}
