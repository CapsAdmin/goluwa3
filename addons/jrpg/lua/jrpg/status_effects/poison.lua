return {
	Name = "poison",
	Label = "PSN",
	Color = {0.35, 1, 0.08, 1},
	Think = {
		Attributes = {"poison"},
		Damage = {Base = 1, PerAmount = 4},
		Spread = {Above = 0.75, Radius = 3},
		Type = "magic",
	},
	Decay = 0.08,
	Max = 1,
	Negative = true,
	Overlay = "status_poison",
	-- what comes off all over the body, Rate a second at full strength
	BodyEmitters = {
		{Emitter = "goo_body_drip", Rate = 34},
		{Emitter = "goo_body_bubbles", Rate = 26},
		{Emitter = "goo_body_fumes", Rate = 10},
	},
	Rate = 1,
}
