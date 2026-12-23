return {
	Name = "fire",
	Label = "BRN",
	Color = {1, 0.45, 0.08, 1},
	Think = {Attributes = {"fire"}, Damage = {Base = 1, PerAmount = 5}, Type = "magic"},
	Decay = 0.2,
	Max = 1,
	Negative = true,
	Overlay = "status_fire",
	-- what rises from all over the body, Rate a second at full strength
	BodyEmitters = {
		{Emitter = "fire_body", Rate = 80},
		{Emitter = "fire_cinders", Rate = 45},
		{Clip = "fire_lick", Rate = 9, Reach = 1.8},
		{Emitter = "fire_smoke", Rate = 7},
	},
	Rate = 0.4,
}
