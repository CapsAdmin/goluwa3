return {
	note = "trousers with a pressed crease",
	material = "tweed_brown_sewn",
	tile = 0.11,
	weave = {kind = "panels", leg = 0.082},
	pieces = {
		{
			kind = "shell",
			name = "trousers",
			cell = 0.0085,
			smoothing = 6,
			trunk = {{kind = "over", part = "trunk", gap = 0.003, above = 0.78}},
			leg = {
				{
					kind = "limb",
					limb = "thigh",
					stations = {
						{-0.09, -0.01, -0.03, 0.04, 0.035},
						{-0.03, -0.01, -0.012, 0.09, 0.075},
						{0.05, -0.006, -0.004, 0.1, 0.086},
						{0.15, 0, 0, 0.097, 0.085},
						{0.3, 0.002, 0, 0.084, 0.077},
						{0.453, 0, 0, 0.073, 0.069},
						{0.5, 0, 0, 0.072, 0.068},
					},
				},
				{
					kind = "limb",
					limb = "shin",
					blend = 0.03,
					stations = {
						{-0.04, 0, 0, 0.072, 0.068},
						{0.05, -0.002, 0, 0.071, 0.067},
						{0.2, 0.002, 0, 0.069, 0.063},
						{0.35, 0.012, 0, 0.071, 0.061},
						{0.42, 0.018, 0, 0.074, 0.061},
						{0.4412, 0.022, 0, 0.076, 0.061},
					},
				},
				{kind = "over", part = "leg", gap = 0.009, blend = 0.02},
			},
			steps = {
				{kind = "crease", limb = "shin", width = 0.006, amount = 0.0035},
				{
					kind = "folds",
					note = "behind the knee, and where the cloth rests on the shoe",
					limb = "shin",
					at = 0,
					amount = 0.004,
					reach = 0.1,
				},
				{kind = "folds", limb = "shin", at = 0.4, amount = 0.006, reach = 0.1},
				{kind = "hem", y = 0.036, slope = 0.35, x = -0.03},
				{kind = "top", y = 1.02},
			},
		},
	},
}
