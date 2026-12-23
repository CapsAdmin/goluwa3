return {
	Duration = 1.5,
	Tracks = {
		crack = {{0, 0.5, "outQuint"}, {0.12, 1, "linear"}, {1, 1.04}},
		crack_fade = {{0, 1, "outQuad"}, {0.2, 0.32, "linear"}, {1, 0}},
	},
	Debris = {
		blade_rocks = {
			Emitter = {
				Collision = "rays",
				Drag = 0.2,
				GravityScale = 1.3,
				Lifetime = {1, 2.2},
				MaxParticles = 128,
				Mesh = "shard",
				Restitution = 0.35,
				Shape = "disc",
				ShapeSize = {0.8, 0.8, 0.8},
				Size = {
					Keys = {{0, 0.022}, {0.8, 0.02}, {1, 0}},
					MaxKeys = {{0, 0.085}, {0.8, 0.08}, {1, 0}},
				},
				Speed = {2, 7.5},
				Spin = {-600, 600},
				Spread = 48,
			},
			Material = {Color = {0.13, 0.14, 0.16, 1}, Metallic = 0, Roughness = 0.85},
		},
	},
	Events = {
		{0, Sound = {Name = "slam"}},
		{0, Emitter = "blade_dust", Count = "26 * p.size", Direction = "up"},
		{0, Debris = "blade_rocks", Count = 26, Direction = "up"},
		{0, Flash = true, Lumen = "p.size * 70", NormalOffset = 0.5, Time = 0.45},
		{0, Shake = {Amplitude = 0.16, Frequency = 1.3, Range = 14, Time = 0.45}},
		{
			0,
			Field = {
				Aberration = 3,
				Blur = 8,
				Duration = 0.5,
				Radius = 5,
				Ring = 0.05,
				Thickness = 0.3,
				Zoom = 0.015,
			},
		},
	},
	Layers = {
		{
			Type = "sprite",
			Alpha = "crack_fade",
			Brightness = 0.06,
			Flat = true,
			Lift = 0.015,
			Radius = "crack",
			ScaleBy = "crack_size",
			Texture = "ground_crack",
			Tint = 0.9,
		},
	},
	Preview = {
		Exposure = "night",
		Params = {
			color = {1, 0.42, 0.08, 1},
			color_end = {0.7, 0.05, 0.02, 1},
			crack_size = 3.6,
			forward = {0, 0, -1},
			right = {1, 0, 0},
			size = 1.2,
			up = {0, 1, 0},
		},
	},
}
