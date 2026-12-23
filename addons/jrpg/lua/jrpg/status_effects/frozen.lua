return {
	Name = "frozen",
	Label = "FRZ",
	Color = {0.6, 0.85, 1, 1},
	AnimationSlope = 0.8,
	Decay = 0.12,
	-- what falls off all over the body, Rate a second at full strength
	BodyEmitters = {
		{Emitter = "ice_body", Rate = 26},
		{Emitter = "ice_dust_body", Rate = 34},
	},
	Max = 1,
	Negative = true,
	Overlay = "status_frozen",
	Particles = {Emitter = "frozen_snow"},
	Rate = 0.5,
	SlowSlope = 1,
	Solid = 0.75,
}
