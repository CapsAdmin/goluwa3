local Color = import("goluwa/structs/color.lua")
local DRY_TIME = 40
local QUENCH = 0.85
return {
	name = "water",
	channels = {"wet"},
	apply = [[
		c.wet = min(max(c.wet, amount), 1.0);
		c.heat *= 1.0 - amount * ]] .. string.format("%.6f", QUENCH) .. [[;
		c.ignition = 0.0;
	]],
	step = [[
		if (c.heat > 0.0) c.wet = max(c.wet, sim_weather_wetness(c));

		if (c.wet <= 0.0) return false;

		if (c.frost <= 0.0) c.wet = max(c.wet - dt / ]] .. string.format("%.6f", DRY_TIME) .. [[ * (1.0 + c.heat * 4.0), 0.0);

		return c.wet > 0.0;
	]],
	site = [[
		return float4(min(c.wet, c.heat) * 2.0, 0.0, 0.0, 0.0);
	]],
	particles = {
		{
			Name = "steam",
			Count = 2048,
			Value = 0,
			Rate = 3,
			MaxRate = 150,
			Life = {1, 2.5},
			Size = {0.2, 1.2},
			Rise = {0.6, 1.5},
			Height = {0.02, 0.2},
			Jitter = 0.3,
			Buoyancy = 0.8,
			Drag = 1,
			Turbulence = 0.6,
			Wind = 1,
			ColorStart = Color(0.95, 0.95, 0.95, 0.2),
			ColorEnd = Color(1, 1, 1, 0),
		},
	},
	glsl = {
		surface = [[
			if (e.wet > 0.0) {
				apply_surface_wetness(s, w, e.wet * (1.0 - smoothstep(0.0, 0.3, e.frost)));
			}
		]],
	},
}
