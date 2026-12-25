-- pale splinters that stay behind after a blow, drift in threads and glitter
return {
	Color = {
		Keys = {
			{0, {1, 1, 1, 1}},
			{0.3, {0.8, 0.93, 1, 1}},
			{0.92, {0.65, 0.88, 1, 1}},
			{1, {0.6, 0.85, 1, 0}},
		},
	},
	Drag = 5,
	Emissive = {Keys = {{0, 450000}, {0.15, 160000}, {0.4, 55000}, {1, 35000}}},
	GravityScale = {0, 0.06},
	Lifetime = {0.8, 2.6},
	Lit = false,
	MaxParticles = 4096,
	Rate = 0,
	Shader = "spark",
	ShaderParams = {
		Clump = 0.7,
		FlowForce = 25,
		FlowSize = 0.5,
		FlowSpeed = 4,
		Gather = 100,
		Glint = 0.92,
		GlintSharpness = 24,
		JetSpread = 9,
		Jets = 12,
		Tumble = 3,
	},
	Size = {Keys = {{0, 0.002}, {1, 0.002}}, MaxKeys = {{0, 0.008}, {1, 0.007}}},
	Speed = {1, 13},
	Spread = 80,
}
