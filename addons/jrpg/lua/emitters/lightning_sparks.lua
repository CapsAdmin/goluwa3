return {
	Collision = "scene_depth",
	-- metal that burns: white, then yellow and red as it cools
	Color = {
		Keys = {
			{0, {0.9, 0.94, 1, 1}},
			{0.12, {1, 0.92, 0.74, 1}},
			{0.4, {1, 0.62, 0.22, 1}},
			{0.8, {0.9, 0.22, 0.04, 1}},
			{1, {0.5, 0.05, 0.01, 0}},
		},
	},
	Drag = {0.8, 2.5},
	Emissive = 2600,
	ExposureCompensation = 1.1,
	Friction = 0.3,
	GravityScale = {0.8, 1.2},
	Inputs = {Spread = {Default = 70, Targets = {{"Spread", "set"}}}},
	Lifetime = {0.15, 1.1},
	MaxParticles = 1536,
	Rate = 0,
	Shape = "point",
	Size = {Keys = {{0, 0.002}, {1, 0.0006}}, MaxKeys = {{0, 0.0045}, {1, 0.001}}},
	Speed = {0.8, 8},
	Spread = 70,
	Lit = false,
	Restitution = 0.5,
	Stretch = 0.02,
}
