return {
	Name = "decay",
	Label = "DCY",
	Color = {0.55, 0.16, 1, 1},
	Think = {
		Attributes = {"dark"},
		Damage = {Base = 1, PerAmount = 3},
		DrainMana = 4,
		Type = "magic",
	},
	Decay = 0.1,
	Max = 1,
	Negative = true,
	Overlay = "status_decay",
	BodyEmitters = {
		{Emitter = "dark_smoke_body", Rate = 26},
		{Emitter = "dark_signs_body", Rate = 7},
	},
	Rate = 0.5,
}
