-- the line of light over what a blade hit, along the cut
return {
	Duration = 0.2,
	Layers = {{Type = "custom", Script = "blade_mark"}},
	Preview = {
		Duration = 1,
		Params = {
			color = {0.3, 0.85, 1, 1},
			crossed = true,
			cut = {1, 0.4, 0},
			size = 1,
		},
	},
}
