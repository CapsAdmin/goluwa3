local Color = import("goluwa/structs/color.lua")
local media = import("goluwa/render3d/media/media.lua")
local charcoal = media.presets.charcoal
local ash = media.presets.ash
local BURN_TIME = 40
local THIN_SPEED = 5
local GROW_RATE = 0.7
local SMOLDER_TIME = 14
local CHAR_TIME = 9
local IGNITION_COOLING = 0.25
local SPREAD = 0.11
local CONVECTION = 0.08
local FLAME_HEIGHT = 1.5
local WIND_BIAS = 0.25
local CLIMB_BIAS = 0.9

local function f(v)
	return string.format("%.6f", v)
end

return {
	name = "fire",
	channels = {"heat", "burnt"},
	state = {"fuel", "ignition"},
	inbox = {ignite = "add"},
	init = [[
		c.fuel = c.flammability;
	]],
	apply = [[
		c.fuel = max(c.fuel, amount * 0.35);
		c.ignition += amount * 2.0;
		c.heat = max(c.heat, amount * 0.3);
	]],
	-- heat from burning neighbours, scaled by how readily this cell takes it
	receive = [[
		if (m.ignite > 0.0) {
			float damp = max(max(c.wet, c.frost), sim_weather_wetness(c));
			c.ignition += m.ignite * (0.15 + c.flammability) * (c.thin ? 3.0 : 1.0) * (1.0 - damp);
		}
	]],
	step = [[
		float heat = c.heat;
		float fuel = c.fuel;

		if (c.ignition >= 1.0 && fuel > 0.02 && heat < 0.1) heat = 0.1;

		c.ignition = max(c.ignition - ]] .. f(IGNITION_COOLING) .. [[ * dt, 0.0);

		if (heat <= 0.0) {
			c.ignition = min(c.ignition, 1.0);
			return c.ignition > 0.0;
		}

		float speed = c.thin ? ]] .. f(THIN_SPEED) .. [[ : 1.0;

		if (c.frost > 0.0) {
			c.frost = max(c.frost - heat * dt * 1.5, 0.0);
			c.wet = min(c.wet + heat * dt * 1.2, 1.0);
			heat -= c.frost * dt * 2.0;
		}

		if (c.wet > 0.0) {
			c.wet = max(c.wet - heat * dt * 0.4, 0.0);
			heat -= c.wet * dt * 0.6;
		}

		if (fuel > 0.0) {
			float target = min(1.0, 0.25 + fuel * 2.5);
			heat += (target - heat) * min(dt * ]] .. f(GROW_RATE) .. [[ * speed, 1.0);
			c.fuel = max(fuel - dt * heat * speed / ]] .. f(BURN_TIME) .. [[, 0.0);
			c.burnt = min(c.burnt + dt * heat * speed / ]] .. f(CHAR_TIME) .. [[, 1.0);
		} else {
			heat -= dt * speed / ]] .. f(SMOLDER_TIME) .. [[;
		}

		heat = clamp(heat, 0.0, 1.0);
		c.heat = heat;

		if (heat > 0.2 && fuel > 0.0) {
			float up = abs(c.normal.y) < 0.7 ? ]] .. f(CLIMB_BIAS) .. [[ : 0.0;
			int reaches = sim_random() < heat ? 2 : 1;

			for (int k = 0; k < reaches; k++) {
				float3 t = sim_random_tangent(c, float3(sim_wind.x * ]] .. f(WIND_BIAS) .. [[, up, sim_wind.z * ]] .. f(WIND_BIAS) .. [[));
				int neighbor = sim_reach(c, t);

				if (neighbor >= 0) send_ignite(neighbor, heat * ]] .. f(SPREAD) .. [[ * (1.0 + max(t.y, 0.0)));
			}

			if (sim_random() < heat * 0.4) {
				int above = sim_above(c, ]] .. f(FLAME_HEIGHT) .. [[ * heat);

				if (above >= 0) send_ignite(above, heat * ]] .. f(CONVECTION) .. [[);
			}
		}

		return heat > 0.0 || c.ignition > 0.0;
	]],
	-- flame, smoke and embers
	site = [[
		float flame = smoothstep(0.15, 0.55, c.heat) * smoothstep(0.0, 0.06, c.fuel);
		return float4(flame, c.heat * (1.0 - flame * 0.4), flame * 0.8 + c.heat * 0.05, 0.0);
	]],
	light = {
		color = Color(1, 0.5, 0.18, 1),
		lumen = 300,
		height = 0.7,
		flicker = 0.3,
		value = 0,
	},
	sheet = {
		Count = 2,
		Height = 1.7,
		Width = 0.9,
		Lift = 0.02,
		Spread = 0.3,
		Value = 0,
		glsl = [[
			float rise = time * 2.0;
			float2 base_uv = float2(uv.x * 0.3 + seed * 5.31, uv.y * 0.4);
			float warp = sheet_noise(base_uv * 0.7 + float2(seed * 2.7, -rise * 0.12)).r - 0.5;
			float coarse = sheet_noise(base_uv + float2(warp * 0.15, -rise * 0.3)).r;
			float fine = sheet_noise(base_uv * 2.1 + float2(warp * 0.3, -rise * 0.6)).g;
			float n = clamp(coarse * 0.6 + fine * 0.5 - 0.05, 0.0, 1.0);
			float flicker = sheet_noise(float2(seed * 9.1, time * 0.45)).r;
			float tall = lerp(0.55, 1.0, value) * lerp(0.75, 1.15, flicker);
			float y = max(uv.y - 0.1, 0.0) / (0.75 * tall);
			float x = (uv.x * 1.3 + warp * 0.9 * y) / max(1.0 - y * 0.65, 0.1);
			float envelope = clamp(1.0 - y, 0.0, 1.0) * clamp(1.0 - x * x, 0.0, 1.0);
			float flame = envelope * lerp(0.5, 1.7, n * n);
			float density = smoothstep(0.18, 0.5, flame) * smoothstep(0.02, 0.1 + fine * 0.3, uv.y);
			float core = smoothstep(0.45, 1.0, flame);
			float kelvin = lerp(1150.0, 2300.0, core);
			float luminance = lerp(900.0, 15000.0, core * core) * density;
			return float4(effect_blackbody(kelvin) * luminance * value, density);
		]],
	},
	particles = {
		{
			Name = "smoke",
			Count = 16384,
			Value = 1,
			Rate = 2,
			MaxRate = 350,
			Life = {3, 6.5},
			Size = {0.25, 2.2},
			Rise = {0.8, 1.6},
			Height = {0.7, 1.5},
			Jitter = 0.3,
			Buoyancy = 0.35,
			Drag = 0.5,
			Turbulence = 0.5,
			Wind = 1,
			ColorStart = Color(0.06, 0.055, 0.05, 0.24),
			ColorEnd = Color(0.25, 0.24, 0.23, 0),
		},
		{
			Name = "embers",
			Count = 4096,
			Value = 2,
			Rate = 4,
			MaxRate = 250,
			Life = {1, 2.8},
			Size = {0.014, 0.004},
			Rise = {1.2, 3.5},
			Height = {0.05, 0.8},
			Jitter = 0.35,
			Buoyancy = 1.6,
			Drag = 0.9,
			Turbulence = 2.6,
			Wind = 1,
			ColorStart = Color(1, 1, 1, 1),
			ColorEnd = Color(1, 1, 1, 0),
			Temperature = {1800, 950},
			Emissive = 2e5,
			Sparkle = 0.6,
		},
	},
	glsl = {
		weather = [[
			w.snow_scale *= (1.0 - smoothstep(0.02, 0.3, e.heat)) * (1.0 - smoothstep(0.4, 1.0, e.burnt) * 0.6);
			w.wet_scale *= 1.0 - smoothstep(0.1, 0.5, e.heat);
		]],
		surface = string.format(
			[[
			float3 CHARCOAL_COLOR = medium_body_reflectance(float3(%.5f, %.5f, %.5f), float3(%.5f, %.5f, %.5f), %.4f);
			float3 ASH_COLOR = medium_body_reflectance(float3(%.5f, %.5f, %.5f), float3(%.5f, %.5f, %.5f), %.4f);

			if (e.heat > 0.0 || e.burnt > 0.0) {
				float4 broad = effect_noise(e.P, e.N, 0.31);
				float4 cracks = effect_noise(e.P, e.N, 1.9);
				float burnt = e.burnt * 1.2;
				float threshold = lerp(0.12, 0.85, broad.r);
				float charred = smoothstep(threshold - 0.07, threshold + 0.07, burnt);
				float scorch = smoothstep(threshold - 0.5, threshold - 0.02, burnt) * (1.0 - charred);
				float crack = 1.0 - smoothstep(0.02, 0.16, cracks.b);
				float cold = 1.0 - smoothstep(0.0, 0.2, e.heat);
				float ash = smoothstep(0.7, 1.0, e.burnt) * cold * smoothstep(0.35, 0.8, cracks.a);
				float3 charcoal = CHARCOAL_COLOR * lerp(0.55, 1.5, cracks.a);
				s.albedo = lerp(s.albedo, s.albedo * float3(0.42, 0.3, 0.2), scorch * 0.85);
				s.albedo = lerp(s.albedo, lerp(charcoal, ASH_COLOR, ash * 0.75), charred);
				s.roughness_alpha = lerp(s.roughness_alpha, 0.8, charred);
				s.metallic *= 1.0 - charred;
				float3 crack_tilt = (float3(cracks.a, frac(cracks.a * 7.31), frac(cracks.a * 13.7)) - 0.5) * 0.5;
				s.N = normalize(s.N + (crack_tilt - s.geometric_N * dot(crack_tilt, s.geometric_N)) * charred * (1.0 - crack));
				float pulse = effect_noise(e.P + float3(0.0, -BLOCK.effect_time * 0.25, 0.0), e.N, 0.8).g;
				float glow = smoothstep(0.0, 0.7, e.heat) * lerp(0.35, 1.0, pulse);
				float front = (1.0 - smoothstep(0.0, 0.12, abs(burnt - threshold))) * smoothstep(0.1, 0.4, e.heat);
				float embers = crack * charred * glow;
				float kelvin = lerp(850.0, 1350.0, clamp(e.heat * pulse * 1.3, 0.0, 1.0));
				s.emissive += effect_blackbody(kelvin) * (embers * 2.5 + front * 5.0) * e.heat;
				consumed = max(consumed, charred * smoothstep(0.55, 0.95, e.burnt));
			}
		]],
			charcoal.Absorption.x,
			charcoal.Absorption.y,
			charcoal.Absorption.z,
			charcoal.Scattering.x,
			charcoal.Scattering.y,
			charcoal.Scattering.z,
			charcoal.PhaseG,
			ash.Absorption.x,
			ash.Absorption.y,
			ash.Absorption.z,
			ash.Scattering.x,
			ash.Scattering.y,
			ash.Scattering.z,
			ash.PhaseG
		),
	},
}
