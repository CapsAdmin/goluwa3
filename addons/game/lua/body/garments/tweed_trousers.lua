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
			trunk = {{kind = "over", part = "trunk", gap = 0.006, above = 0.78}},
			leg = {
				{kind = "over", part = "leg", gap = 0.007},
				{
					kind = "limb",
					note = "it falls straight from the widest place of the leg",
					limb = "thigh",
					blend = 0.03,
					stations = {
						{0.12, 0.024, -0.016, 0.092, 0.084},
						{0.2, 0.024, -0.012, 0.094, 0.086},
						{0.3, 0.014, -0.006, 0.088, 0.08},
						{0.4, 0.004, -0.002, 0.079, 0.073},
						{0.453, 0, 0, 0.076, 0.07},
						{0.5, 0, 0, 0.074, 0.069},
					},
				},
				{
					kind = "limb",
					limb = "shin",
					blend = 0.03,
					stations = {
						{-0.04, 0, 0, 0.075, 0.069},
						{0.05, -0.004, 0.002, 0.074, 0.068},
						{0.2, -0.004, 0.003, 0.073, 0.065},
						{0.35, 0.01, 0.002, 0.073, 0.062},
						{0.42, 0.018, 0, 0.075, 0.061},
						{0.52, 0.024, 0, 0.077, 0.061},
					},
				},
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
				{kind = "hem", y = 0.036, slope = 0.6, x = -0.03},
				{kind = "top", y = 1.02},
			},
		},
	},
}
