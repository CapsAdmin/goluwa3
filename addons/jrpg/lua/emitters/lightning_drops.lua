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
	Drag = {0.5, 1.5},
	Emissive = 2600,
	ExposureCompensation = 1.1,
	Friction = 0.3,
	GravityScale = 1,
	Lifetime = {0.12, 0.5},
	MaxParticles = 128,
	Rate = 5,
	Shape = "point",
	Size = {Keys = {{0, 0.0015}, {1, 0.0005}}, MaxKeys = {{0, 0.0028}, {1, 0.0008}}},
	Speed = {0.3, 2},
	Spread = 180,
	Lit = false,
	Restitution = 0.5,
	Stretch = 0.02,
}
