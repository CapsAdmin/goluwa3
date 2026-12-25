-- blade_hit with jets of fine sparks and a core that is bright enough to be where they come from
return {
	Duration = 1,
	Tracks = {
		-- the sparks are 750000 and one of these is 2000
		core_light = {{0, 40, "outCubic"}, {0.5, 9, "outQuad"}, {1, 1.5}},
		core_fade = {{0, 1}, {0.6, 1}, {1, 0}},
		core_radius = {{0, 0.5, "outQuad"}, {1, 0.14}},
		cut_fade = {{0, 1, "1 - (1 - f) ^ 0.6"}, {0.34, 0}},
		cut_length = {{0, 0.35, "outQuart"}, {0.34, 1.2}},
		cut_width = {{0, 0.03, "outCubic"}, {0.34, 0.002}},
	},
	Events = {
		{0, Emitter = "spark_jets", Count = "660 * p.size", Direction = "direction"},
		{
			0,
			Flash = true,
			Color = "hot",
			Lumen = "p.size * 14",
			NormalOffset = 0.25,
			Time = 0.22,
		},
	},
	Layers = {
		{
			Type = "streak",
			Along = "cut",
			Alpha = "cut_fade",
			Brightness = 3,
			Length = "cut_length",
			ScaleBy = "size",
			Tint = 0.25,
			Width = "cut_width",
		},
		{
			Type = "sprite",
			Alpha = "core_fade",
			Brightness = "core_light",
			Radius = "core_radius",
			ScaleBy = "size",
			Texture = "star",
			Tint = 0.25,
		},
	},
	Preview = {
		Duration = 4,
		Stage = "gizmo",
		Params = {
			back = "$normal",
			color = {0.8, 0.88, 1, 1},
			cut = {1, 0.4, 0},
			direction = "$normal",
			forward = {0, 0, -1},
			hot = {1, 0.6, 0.3, 1},
			right = {1, 0, 0},
			size = 1,
		},
	},
}
