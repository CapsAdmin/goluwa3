-- blade_hit with a few thin jets of fine sparks and a core that flashes where they come from. What a sword plays when it hits, in the color of its element, blade_hit is what it played before
return {
	Duration = 0.34,
	Tracks = {
		-- the sparks are 750000 and one of these is 2000. It goes by shrinking: taa keeps the faint edge of a glow that dims
		core_light = {{0, 30}, {1, 30}},
		core_fade = {{0, 1}, {0.35, 1, "hold"}, {0.351, 0}},
		core_radius = {{0, 0.75}, {0.1, 0.75}, {0.35, 0.03}},
		cut_fade = {{0, 1, "1 - (1 - f) ^ 0.6"}, {1, 0}},
		cut_length = {{0, 0.35, "outQuart"}, {1, 1.2}},
		cut_width = {{0, 0.03, "outCubic"}, {1, 0.002}},
	},
	Events = {
		{
			0,
			Emitter = "spark_jets",
			Count = "240 * p.size",
			Direction = "spew",
			Side = "swing",
			Tint = "element",
		},
		{
			0,
			Flash = true,
			Color = "hot",
			Lumen = "p.size * 14",
			NormalOffset = 0.25,
			Time = 0.1,
		},
	},
	Layers = {
		{
			Type = "streak",
			Color = "glow",
			Along = "cut",
			Alpha = "cut_fade",
			Brightness = 3,
			Length = "cut_length",
			ScaleBy = "size",
			Width = "cut_width",
		},
		{
			Type = "sprite",
			Color = "glow",
			Alpha = "core_fade",
			Brightness = "core_light",
			Radius = "core_radius",
			ScaleBy = "size",
			Texture = "star",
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
			glow = {0.95, 0.97, 1, 1},
			hot = {1, 0.6, 0.3, 1},
			right = {1, 0, 0},
			size = 1,
			spew = "$normal",
			swing = {1, 0.4, 0},
		},
	},
}
