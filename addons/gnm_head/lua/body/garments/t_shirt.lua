return {
	note = "a plain shirt with short sleeves, sewn out of panels",
	slot = "top",
	material = "cotton_white",
	tile = 0.11,
	weave = {kind = "panels", width = 0.16, depth = 0.115, square = 2.2, arm = 0.045},
	pieces = {
		{
			kind = "shell",
			name = "shirt",
			cell = 0.0065,
			smoothing = 6,
			armpit = {blend = 0.03},
			trunk = {
				{kind = "over", part = "trunk", gap = 0.005, neck = 0.035},
				{
					kind = "profile",
					note = "it hangs from the chest and the shoulder blades",
					blend = 0.03,
					stations = {
						{0.84, 0.028, 0.184, 0.136, 0.13, 2.3},
						{0.95, 0.028, 0.182, 0.139, 0.134, 2.3},
						{1.05, 0.026, 0.175, 0.14, 0.134, 2.3},
						{1.15, 0.018, 0.167, 0.137, 0.129, 2.3},
						{1.28, 0.004, 0.166, 0.126, 0.124, 2.3},
						{1.38, -0.014, 0.168, 0.122, 0.126, 2.2},
						{1.45, -0.034, 0.13, 0.09, 0.105, 2},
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
			sewn = {
				cell = 0.007,
				fabric = {bend = 5e-6},
				panels = {
					{
						name = "front",
						on = "front",
						mirror = true,
						edges = {
							{name = "hem", points = {{0, 0.757}, {0.26, 0.757}}},
							{
								name = "side",
								points = {{0.26, 0.757}, {0.258, 0.86}, {0.246, 1.03}, {0.254, 1.262}},
							},
							{
								name = "armhole",
								points = {{0.254, 1.262}, {0.216, 1.284}, {0.196, 1.335}, {0.196, 1.395}, {0.206, 1.452}},
							},
							{name = "shoulder", points = {{0.206, 1.452}, {0.1, 1.482}}},
							{
								name = "neck",
								points = {{0.1, 1.482}, {0.092, 1.405}, {0.057, 1.35}, {0, 1.334}},
							},
						},
					},
					{
						name = "back",
						on = "back",
						mirror = true,
						edges = {
							{name = "hem", points = {{0, 0.757}, {0.26, 0.757}}},
							{
								name = "side",
								points = {{0.26, 0.757}, {0.258, 0.86}, {0.246, 1.03}, {0.254, 1.262}},
							},
							{
								name = "armhole",
								points = {{0.254, 1.262}, {0.221, 1.282}, {0.203, 1.335}, {0.201, 1.395}, {0.206, 1.452}},
							},
							{name = "shoulder", points = {{0.206, 1.452}, {0.1, 1.482}}},
							{
								name = "neck",
								points = {{0.1, 1.482}, {0.084, 1.459}, {0.046, 1.447}, {0, 1.445}},
							},
						},
					},
					{
						name = "sleeve",
						on = "arm",
						edges = {
							{name = "hem", points = {{-0.158, -0.225}, {0.158, -0.225}}},
							{name = "under_front", points = {{0.158, -0.225}, {0.172, -0.121}}},
							{
								name = "cap_front",
								points = {{0.172, -0.121}, {0.117, -0.0944}, {0.0602, -0.0218}, {0, 0}},
							},
							{
								name = "cap_back",
								points = {{0, 0}, {-0.0602, -0.0218}, {-0.117, -0.0944}, {-0.172, -0.121}},
							},
							{name = "under_back", points = {{-0.172, -0.121}, {-0.158, -0.225}}},
						},
					},
					{
						name = "collar",
						around = {"front.neck", "back.neck"},
						height = 0.02,
						share = 0.86,
					},
				},
				seams = {
					{"front.side", "back.side"},
					{"front.shoulder", "back.shoulder"},
					{"sleeve.cap_front", "front.armhole"},
					{"sleeve.cap_back", "back.armhole"},
					{"sleeve.under_front", "sleeve.under_back"},
				},
			},
			steps = {
				{kind = "neckline", front = 0.13, side = 0.1, back = 0.1},
				{kind = "hem", y = 0.93},
			},
		},
	},
}
