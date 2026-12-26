return {
	note = "a knitted sweater, its collar folded once",
	material = "knit_charcoal",
	tile = 0.11,
	weave = {
		kind = "ribs",
		width = 0.15,
		depth = 0.115,
		square = 2.2,
		neck = 0.068,
		arm = 0.036,
	},
	follow = {head = {1.55, 1.615}},
	pieces = {
		{
			kind = "shell",
			name = "sweater",
			cell = 0.0055,
			trunk = {
				{kind = "over", part = "trunk", gap = 0.006, neck = 0.03},
				{
					kind = "collar",
					radius = 0.0675,
					bottom = 1.47,
					top = 1.636,
					slope = 0.46,
					fold = 0.05,
					amount = 0.004,
					blend = 0.012,
				},
			},
			arm = {
				{kind = "over", part = "arm", gap = 0.0065},
				{kind = "cuff", limb = "lower_arm", at = 0.281},
			},
			steps = {{kind = "top", y = 1.636, slope = 0.46}, {kind = "hem", y = 0.76}},
		},
	},
}
