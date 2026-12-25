-- hot metal where two blades meet: many jets, white where they are dense and orange at the tips
return {
	Color = {
		Keys = {
			{0, {1, 0.7, 0.36, 1}},
			{0.04, {1, 0.42, 0.13, 1}},
			{0.2, {1, 0.25, 0.06, 1}},
			{0.92, {1, 0.17, 0.035, 1}},
			{1, {1, 0.1, 0.02, 0}},
		},
	},
	Drag = 4.5,
	-- a slow spark no longer spreads its light over a streak
	Emissive = {Keys = {{0, 750000}, {0.08, 420000}, {0.2, 90000}, {1, 40000}}},
	GravityScale = {0.05, 0.15},
	Lifetime = {1.8, 3.9},
	Lit = false,
	MaxParticles = 8192,
	-- as many as a sword hit has, and time for them to burn out
	Preview = {Count = 240, Duration = 4, Stage = "gizmo"},
	Rate = 0,
	Shader = "spark",
	ShaderParams = {
		Clump = 0.6,
		FlowForce = 6,
		FlowSize = 1.1,
		FlowSpeed = 3,
		Gather = 25,
		Glint = 0.7,
		GlintSharpness = 14,
		Hold = 1.1,
		JetSpread = 0.8,
		Jets = 6,
		Tumble = 4,
		Uneven = 1,
	},
	Size = {Keys = {{0, 0.005}, {1, 0.003}}, MaxKeys = {{0, 0.0145}, {1, 0.0095}}},
	Speed = {2, 26},
	Spread = 60,
}
