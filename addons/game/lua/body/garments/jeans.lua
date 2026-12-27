return {
	note = "tight above and a little wider below",
	material = "denim_grey",
	tile = 0.11,
	weave = {kind = "panels", leg = 0.075},
	pieces = {
		{
			kind = "shell",
			name = "jeans",
			cell = 0.0075,
			smoothing = 6,
			trunk = {
				{kind = "over", part = "trunk", gap = 0.004, above = 0.7},
				{
					kind = "ball",
					name = "Between the legs",
					note = "the cloth goes straight across there, in front and behind",
					at = {0.066, 0.94, 0},
					size = {0.066, 0.075, 0.09},
					blend = 0.05,
				},
				{
					kind = "ball",
					name = "Between the legs, behind",
					at = {-0.03, 0.92, 0},
					size = {0.05, 0.065, 0.07},
					blend = 0.05,
				},
			},
			leg = {
				{kind = "over", part = "leg", gap = -0.00198},
				{
					kind = "limb",
					limb = "thigh",
					blend = 0.05,
					stations = {
						{0.14, 0.026, -0.005, 0.086, 0.083},
						{0.2, 0.026, -0.005, 0.09, 0.083},
						{0.3, 0.015, -0.006, 0.078, 0.07},
						{0.36, 0.006, -0.004, 0.07, 0.064},
						{0.405, 0, -0.002, 0.066, 0.062},
						{0.45, 0, 0, 0.064, 0.0514},
					},
				},
				{
					kind = "limb",
					limb = "shin",
					blend = 0.03,
					stations = {
						{-0.04, 0, 0, 0.065, 0.061},
						{0.05, -0.01, 0.003, 0.063, 0.058},
						{0.15, -0.014, 0.009, 0.065, 0.059},
						{0.25, -0.008, 0.01, 0.065, 0.057},
						{0.35, 0.002, 0.012, 0.069, 0.058},
						{0.447, 0.012, 0.015, 0.076, 0.06},
						{0.497, 0.016, 0.016, 0.08, 0.062},
					},
				},
			},
			steps = {
				{kind = "crease", limb = "shin", width = 0.004, amount = 0.0018, sides = true},
				{kind = "folds", limb = "shin", at = 0, amount = 0.0035, reach = 0.09},
				{kind = "folds", limb = "shin", at = 0.41, amount = 0.005, reach = 0.1},
				{kind = "hem", y = 0.03, slope = 0.6, x = -0.03},
				{kind = "top", y = 1.04},
			},
		},
	},
}
