return {
	note = "a knitted sweater, its collar folded once",
	material = "knit_charcoal",
	tile = 0.11,
	weave = {
		kind = "ribs",
		neck = 0.068,
		arm = 0.036,
		width = 0.15,
		depth = 0.115,
		square = 2.2,
	},
	follow = {head = {1.55, 1.615}},
	pieces = {
		{
			kind = "shell",
			name = "sweater",
			cell = 0.0055,
			trunk = {
				{
					kind = "over",
					part = "trunk",
					neck = 0,
					gap = -0.00222,
					blend = 0,
					above = -1,
					fade = {0, 0, 0},
				},
				{
					kind = "collar",
					radius = 0.0658,
					blend = 0.04,
					amount = 0.002,
					bottom = 1.47,
					fold = 0.05,
					slope = 0.46,
					top = 1.6224,
				},
			},
			arm = {
				{kind = "over", part = "arm", gap = 0.0065},
				{kind = "cuff", limb = "lower_arm", at = 0.281},
			},
			steps = {{kind = "top", y = 1.6197, slope = 0.46}, {kind = "hem", y = 0.7949}},
		},
	},
}
