return {
	Duration = 0.5,
	Tracks = {
		flare = {{0, 0.35, "outCubic"}, {1, 0.9}},
		flare_fade = {{0, 1, "1 - (1 - f) ^ 4"}, {1, 0}},
	},
	Events = {
		{0, Emitter = "fire_burst", Count = "10 + 18 * p.strength", Direction = "burst"},
		{0, Call = "fire_burst_tendrils"},
		{0, Emitter = "fire_cinders", Count = "40 + 60 * p.strength", Direction = "up"},
		{
			0,
			Emitter = "fire_embers",
			Count = "20 + 40 * p.strength",
			Direction = "normal",
		},
		{0.08, Emitter = "fire_smoke", Count = "3 + 5 * p.strength", Direction = "up"},
		{0, Flash = true, Lumen = "p.lumen", NormalOffset = 0.3, Time = 0.5},
		{0, Field = {Duration = 0.9, Haze = 0.5, Radius = 0.9}, ScaleBy = "strength"},
		{0, Sound = {Name = "fire_hit"}},
	},
	Layers = {
		{
			Type = "sprite",
			Alpha = "flare_fade",
			Brightness = 0.12,
			Radius = "flare",
			ScaleBy = "strength",
			Texture = "glow",
			Tint = 0.9,
		},
	},
	Preview = {
		Params = {
			color = {1, 0.49, 0.1, 1},
			burst = "$normal",
			lumen = 45,
			normal = "$normal",
			strength = 1,
			up = {0, 1, 0},
		},
	},
}
