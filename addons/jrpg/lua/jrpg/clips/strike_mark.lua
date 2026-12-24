-- it is written, fills with light from the middle and is due when the light is at the rim, at 0.6 of the clip
return {
	Duration = 1,
	Tracks = {
		burst = {{0, 0}, {0.6, 0, "outCubic"}, {1, 1}},
		charge = {{0, 0}, {0.12, 0, "inQuad"}, {0.6, 1}, {1, 1}},
		dissolve = {{0, 0}, {0.64, 0}, {1, 1}},
		fade = {{0, 0.6, "outQuad"}, {0.1, 1}, {0.7, 1}, {1, 0.4}},
		flare = {{0, 0}, {0.54, 0, "inQuad"}, {0.61, 1, "outQuad"}, {0.95, 0}, {1, 0}},
		reveal = {{0, 0, "outQuad"}, {0.36, 1}, {1, 1}},
	},
	Layers = {
		{
			Type = "sigil",
			Alpha = "v.fade * p.light * 0.8",
			Charge = "charge",
			Dissolve = "dissolve",
			Figure = {8, 3, 0.6},
			Flare = "flare",
			Radius = "p.radius * (1 + p.grow * v.burst)",
			Reveal = "reveal",
		},
	},
	Preview = {
		Params = {
			color = {0.5, 0.7, 1, 1},
			grow = 0,
			light = 1,
			normal = {0, 1, 0},
			position = "$target.position",
			radius = 2.5,
		},
	},
}
