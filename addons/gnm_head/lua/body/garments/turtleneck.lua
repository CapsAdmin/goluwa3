return {
	note = "a close knit in thick ribs with a tall folded collar, after the one of cloud, sewn out of panels",
	slot = "under",
	material = "knit_slate",
	tile = 0.11,
	weave = {
		kind = "ribs",
		neck = 0.068,
		arm = 0.036,
		width = 0.15,
		depth = 0.115,
		square = 2.2,
	},
	follow = {neck = {1.52, 1.615}},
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
					gap = 0.0075,
					blend = 0,
					above = -1,
					fade = {0, 0, 0},
				},
				{
					kind = "collar",
					gap = 0.0065,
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
				{kind = "cuff", limb = "lower_arm", at = 0.262},
			},
			sewn = {
				cell = 0.007,
				thickness = 0.0028,
				fabric = {
					weight = 0.4,
					stretch = 0.006,
					squash = 0.006,
					bend = 6e-05,
					band = 4,
					gap = 0.002,
				},
				panels = {
					{
						name = "front",
						on = "front",
						mirror = true,
						fuller = {
							{at = {0.12, 1.06}, radius = 0.1, more = 0.05, angle = 80},
							{at = {0.05, 1.16}, radius = 0.09, more = 0.03, angle = 100},
						},
						edges = {
							{name = "hem", points = {{0, 0.93}, {0.244, 0.93}}},
							{
								name = "side",
								points = {
									{0.244, 0.93},
									{0.216, 1},
									{0.206, 1.07},
									{0.208, 1.14},
									{0.224, 1.22},
									{0.236, 1.27},
								},
							},
							{
								name = "armhole",
								points = {{0.236, 1.27}, {0.208, 1.282}, {0.186, 1.33}, {0.181, 1.39}, {0.186, 1.456}},
							},
							{name = "shoulder", points = {{0.186, 1.456}, {0.069, 1.508}}},
							{
								name = "neck",
								points = {{0.069, 1.508}, {0.06, 1.466}, {0.036, 1.442}, {0, 1.434}},
							},
						},
					},
					{
						name = "back",
						on = "back",
						mirror = true,
						fuller = {
							{at = {0.12, 1.06}, radius = 0.1, more = 0.05, angle = 80},
							{at = {0.05, 1.16}, radius = 0.09, more = 0.03, angle = 100},
						},
						edges = {
							{name = "hem", points = {{0, 0.93}, {0.244, 0.93}}},
							{
								name = "side",
								points = {
									{0.244, 0.93},
									{0.216, 1},
									{0.206, 1.07},
									{0.208, 1.14},
									{0.224, 1.22},
									{0.236, 1.27},
								},
							},
							{
								name = "armhole",
								points = {{0.236, 1.27}, {0.213, 1.28}, {0.193, 1.33}, {0.188, 1.39}, {0.186, 1.456}},
							},
							{name = "shoulder", points = {{0.186, 1.456}, {0.069, 1.508}}},
							{
								name = "neck",
								points = {{0.069, 1.508}, {0.052, 1.499}, {0.028, 1.494}, {0, 1.492}},
							},
						},
					},
					{
						name = "sleeve",
						on = "arm",
						fuller = {
							{at = {0.02, -0.28}, radius = 0.1, more = 0.06},
							{at = {0, -0.47}, radius = 0.08, more = 0.06, angle = 80},
						},
						edges = {
							{name = "hem", points = {{-0.1, -0.525}, {0.1, -0.525}}},
							{name = "under_front", points = {{0.1, -0.525}, {0.124, -0.33}, {0.152, -0.122}}},
							{
								name = "cap_front",
								points = {{0.152, -0.122}, {0.1034, -0.0952}, {0.0532, -0.022}, {0, 0}},
							},
							{
								name = "cap_back",
								points = {{0, 0}, {-0.0532, -0.022}, {-0.1034, -0.0952}, {-0.152, -0.122}},
							},
							{
								name = "under_back",
								points = {{-0.152, -0.122}, {-0.124, -0.33}, {-0.1, -0.525}},
							},
						},
					},
					{
						name = "cuff",
						on = "arm",
						hold = true,
						edges = {
							{name = "hem", points = {{-0.09, -0.57}, {0.09, -0.57}}},
							{name = "under_front", points = {{0.09, -0.57}, {0.09, -0.525}}},
							{name = "top", points = {{0.09, -0.525}, {-0.09, -0.525}}},
							{name = "under_back", points = {{-0.09, -0.525}, {-0.09, -0.57}}},
						},
					},
					{
						name = "collar",
						around = {"front.neck", "back.neck"},
						height = 0.088,
						share = 1,
					},
				},
				seams = {
					{"front.side", "back.side"},
					{"front.shoulder", "back.shoulder"},
					{"sleeve.cap_front", "front.armhole"},
					{"sleeve.cap_back", "back.armhole"},
					{"sleeve.under_front", "sleeve.under_back"},
					{"cuff.top", "sleeve.hem"},
					{"cuff.under_front", "cuff.under_back"},
				},
				ribs = {
					{panel = "cuff", width = 0.0079, depth = 0.0028, shade = 0.85, lift = 0.0006},
					{panel = "collar", width = 0.0079, depth = 0.0026, to = 0.4},
					{
						panel = "collar",
						width = 0.0079,
						depth = 0.003,
						shade = 0.85,
						from = 0.08,
						lift = 0.0045,
					},
				},
				tuck = {
					panels = {"front", "back"},
					line = {{0, 0.95}, {0.3, 0.95}},
					y = 1.026,
					around = true,
				},
				moving = false,
			},
			steps = {
				{kind = "top", y = 1.575, slope = 0.46},
				{kind = "hem", y = 1.06},
			},
		},
	},
}
