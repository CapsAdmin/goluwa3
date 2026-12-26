return {
	note = "flat shoes of brown leather",
	material = "shoe_leather_brown",
	stiff = true,
	pieces = {
		{
			kind = "shell",
			name = "shoes",
			cell = 0.0042,
			outline = {
				{from = {-0.068, 0.083}, to = {-0.02, 0.081}, radius = {0.036, 0.034}},
				{from = {0.055, 0.077}, to = {0.126, 0.066}, radius = {0.051, 0.037}},
				{from = {-0.03, 0.082}, to = {0.055, 0.078}, radius = {0.034, 0.049}, blend = 0.02},
			},
			foot = {
				{kind = "ball", at = {-0.062, 0.058, 0.083}, size = {0.042, 0.066, 0.034}},
				{
					kind = "capsule",
					from = {-0.04, 0.086, 0.082},
					to = {0.062, 0.044, 0.076},
					radius = {0.04, 0.033},
					blend = 0.03,
				},
				{
					kind = "ball",
					at = {0.07, 0.033, 0.076},
					size = {0.06, 0.034, 0.048},
					blend = 0.03,
				},
				{
					kind = "ball",
					at = {0.12, 0.025, 0.066},
					size = {0.045, 0.025, 0.037},
					blend = 0.03,
				},
				{kind = "heel", x = 0.01, height = 0.066, inset = 0.004, blend = 0.03},
				{kind = "floor", y = 0.012},
				{kind = "toe_cap", at = {0.075, 0.074}, curve = 12, width = 0.004, amount = 0.0012},
				{kind = "sole", height = 0.018, arch = {-0.03, 0.045, 0.008}},
			},
			steps = {{kind = "top", y = 0.118}},
		},
	},
}
