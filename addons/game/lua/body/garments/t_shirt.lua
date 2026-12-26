return {
	note = "a plain shirt with short sleeves",
	material = "cotton_white",
	tile = 0.11,
	weave = {kind = "panels", width = 0.16, depth = 0.115, square = 2.2, arm = 0.045},
	pieces = {
		{
			kind = "shell",
			name = "shirt",
			cell = 0.0065,
			smoothing = 6,
			trunk = {
				{kind = "over", part = "trunk", gap = 0.005, neck = 0.035},
				{
					kind = "profile",
					note = "it hangs from the chest and the shoulder blades",
					blend = 0.03,
					stations = {
						{0.84, 0, 0.172, 0.122, 0.118, 2.3},
						{1, -0.002, 0.168, 0.124, 0.12, 2.3},
						{1.15, -0.01, 0.168, 0.126, 0.122, 2.3},
						{1.28, -0.018, 0.17, 0.126, 0.122, 2.3},
						{1.38, -0.024, 0.16, 0.11, 0.112, 2.2},
						{1.45, -0.034, 0.12, 0.08, 0.09, 2},
					},
				},
			},
			arm = {
				{kind = "over", part = "arm", gap = 0.007},
				{
					kind = "limb",
					limb = "upper_arm",
					blend = 0.03,
					stations = {
						{-0.02, 0, 0, 0.045, 0.042},
						{0.04, 0, 0, 0.06, 0.05},
						{0.12, 0, -0.004, 0.064, 0.055},
						{0.2, 0, -0.006, 0.064, 0.056},
					},
				},
				{kind = "cuff", limb = "upper_arm", at = 0.165},
			},
			steps = {
				{kind = "noise", amount = 0.0025, scale = {11, 7, 11}, offset = 9},
				{kind = "neckline", front = 1.482, side = 1.538, back = 1.545},
				{kind = "hem", y = 0.87},
			},
		},
	},
}
