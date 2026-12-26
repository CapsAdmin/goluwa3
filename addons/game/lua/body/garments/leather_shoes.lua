return {
	note = "shoes with a cap on the toe",
	material = "shoe_leather",
	stiff = true,
	pieces = {
		{
			kind = "shell",
			name = "shoes",
			cell = 0.0045,
			-- the sole from above: rods from {x, side} to {x, side}
			outline = {
				{from = {-0.07, 0.102}, to = {-0.02, 0.106}, radius = {0.043, 0.036}},
				{from = {0.075, 0.114}, to = {0.142, 0.113}, radius = {0.053, 0.043}},
				{from = {-0.03, 0.105}, to = {0.07, 0.113}, radius = {0.037, 0.05}, blend = 0.02},
			},
			foot = {
				{kind = "ball", at = {-0.066, 0.06, 0.102}, size = {0.046, 0.07, 0.038}},
				{
					kind = "capsule",
					from = {-0.04, 0.09, 0.103},
					to = {0.07, 0.045, 0.112},
					radius = {0.044, 0.035},
					blend = 0.03,
				},
				{
					kind = "ball",
					at = {0.085, 0.034, 0.114},
					size = {0.066, 0.035, 0.05},
					blend = 0.03,
				},
				{
					kind = "ball",
					at = {0.14, 0.026, 0.113},
					size = {0.05, 0.026, 0.042},
					blend = 0.03,
				},
				{kind = "heel", x = 0.02, height = 0.07, inset = 0.005, blend = 0.03},
				{kind = "floor", y = 0.012},
				{
					kind = "toe_cap",
					at = {0.105, 0.113},
					curve = 9,
					width = 0.005,
					amount = 0.0014,
				},
				{kind = "sole", height = 0.021, arch = {-0.03, 0.05, 0.008}},
			},
			steps = {{kind = "top", y = 0.125}},
		},
	},
}
