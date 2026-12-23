return {
	Duration = 0.45,
	Events = {
		{0, Sound = {Name = "dash"}, At = "center"},
		{0, Emitter = "blade_dust", At = "ground", Count = 9, Direction = "up"},
	},
	Layers = {{Type = "custom", Script = "blade_speed_lines"}},
	Preview = {
		Exposure = "night",
		Params = {
			back = {0, 0, 1},
			center = "$chest",
			color = {0.3, 0.85, 1, 1},
			forward = {0, 0, -1},
			ground = "$ground",
			right = {1, 0, 0},
			size = 1,
			up = {0, 1, 0},
		},
	},
}
