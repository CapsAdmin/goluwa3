return {
	note = "polished black shoes with wing tips and laces",
	material = "shoe_leather_black",
	stiff = true,
	pieces = {
		{
			kind = "shell",
			name = "shoes",
			cell = 0.0026,
			wall = 0.003,
			-- the sole from above: rods from {x, side} to {x, side}
			outline = {
				{from = {-0.072, 0.104}, to = {-0.02, 0.107}, radius = {0.045, 0.038}},
				{from = {0.06, 0.111}, to = {0.137, 0.107}, radius = {0.056, 0.046}},
				{
					from = {-0.03, 0.107},
					to = {0.06, 0.111},
					radius = {0.039, 0.052},
					blend = 0.02,
				},
			},
			foot = {
				{
					kind = "last",
					stations = {
						{-0.12, 0.104, 0.05, 0.125},
						{-0.06, 0.108, 0.051, 0.135},
						{-0.02, 0.109, 0.05, 0.135},
						{0.01, 0.109, 0.048, 0.122},
						{0.03, 0.11, 0.051, 0.099},
						{0.05, 0.11, 0.054, 0.082},
						{0.075, 0.11, 0.057, 0.068},
						{0.1, 0.109, 0.058, 0.058},
						{0.13, 0.107, 0.056, 0.051},
						{0.16, 0.106, 0.052, 0.046},
						{0.19, 0.105, 0.047, 0.042},
					},
				},
				{kind = "floor", y = 0.008},
				{
					kind = "panel",
					name = "Flaps for the laces",
					line = {{0, 0.054}, {15, 0.053}, {30, 0.046}, {50, 0.03}, {75, 0.012}, {100, 0.002}},
					gap = 0.0065,
					amount = 0.0016,
				},
				{
					kind = "panel",
					name = "Wing tip",
					line = {
						{0, 0.078},
						{8, 0.081},
						{20, 0.095},
						{35, 0.102},
						{50, 0.09},
						{70, 0.055},
						{100, 0.026},
					},
					ahead = true,
					holes = 0.0055,
				},
				{
					kind = "panel",
					name = "Around the heel",
					line = {{0, -0.052}, {40, -0.052}, {70, -0.058}, {100, -0.05}},
					holes = 0.0055,
				},
			},
			steps = {
				{
					kind = "opening",
					stations = {
						{-0.12, 0.09},
						{-0.09, 0.086},
						{-0.055, 0.073},
						{-0.02, 0.071},
						{0, 0.083},
						{0.012, 0.1},
						{0.022, 0.116},
						{0.05, 0.15},
					},
				},
			},
		},
		{kind = "soles", name = "soles", material = "shoe_sole"},
		{
			kind = "laces",
			name = "laces",
			material = "lace_black",
			from = 0.049,
			to = 0.024,
		},
	},
}
