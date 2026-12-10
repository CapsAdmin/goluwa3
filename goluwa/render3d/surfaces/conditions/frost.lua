local Color = import("goluwa/structs/color.lua")
local media = import("goluwa/render3d/media/media.lua")
local ice = media.presets.ice
local frost_scattering = ice.Scattering + ice.PorousScattering
local FROST_THIN_DEPTH = 0.01
local GROW_RATE = 0.8
local SPREAD_RATE = 0.6
local SPREAD_FALLOFF = 0.82
local MELT_RATE = 0.0015

local function f(v)
	return string.format("%.6f", v)
end

return {
	name = "frost",
	channels = {"frost"},
	state = {"frost_target"},
	inbox = {frost_target = "max"},
	apply = [[
		c.frost_target = min(max(c.frost_target, amount), 1.0);
		c.frost = max(c.frost, amount * 0.25);
	]],
	receive = [[
		c.frost_target = max(c.frost_target, m.frost_target);
	]],
	step = [[
		float frost = c.frost;

		if (frost <= 0.0 && c.frost_target <= 0.0) return false;

		float melt = max(sim_temperature, 0.0) * ]] .. f(MELT_RATE) .. [[ + c.heat * 1.5;

		if (c.frost_target > 0.0) {
			frost += (c.frost_target - frost) * min(dt * ]] .. f(GROW_RATE) .. [[, 1.0);

			if (c.frost_target > 0.15 && sim_random() < dt * ]] .. f(SPREAD_RATE) .. [[) {
				int neighbor = sim_reach(c, sim_random_tangent(c, float3(0.0)));

				if (neighbor >= 0) send_frost_target(neighbor, c.frost_target * ]] .. f(SPREAD_FALLOFF) .. [[);
			}

			c.frost_target = max(c.frost_target - melt * dt, 0.0);
		}

		if (melt > 0.0 && frost > 0.0) {
			float melted = min(frost, melt * dt);
			frost -= melted;
			c.wet = min(c.wet + melted * 1.5, 1.0);
		}

		c.frost = frost;
		return frost > 0.0 || c.frost_target > 0.0;
	]],
	site = [[
		return float4(smoothstep(0.3, 0.9, c.frost) * (c.frost_target > 0.0 ? 1.0 : 0.3), 0.0, 0.0, 0.0);
	]],
	particles = {
		{
			Name = "mist",
			Count = 4096,
			Value = 0,
			Rate = 0.5,
			MaxRate = 120,
			Life = {3, 6},
			Size = {0.25, 1.1},
			Rise = {0.02, 0.12},
			Height = {0.02, 0.15},
			Jitter = 0.3,
			Buoyancy = -0.04,
			Drag = 1.4,
			Turbulence = 0.12,
			Wind = 0.6,
			ColorStart = Color(0.82, 0.9, 1, 0.06),
			ColorEnd = Color(0.9, 0.95, 1, 0),
		},
	},
	glsl = {
		weather = [[
			w.wet_scale *= 1.0 - smoothstep(0.1, 0.6, e.frost);
		]],
		surface = string.format(
			[[
			float3 FROST_ABSORPTION = float3(%.5f, %.5f, %.5f);
			float3 FROST_SCATTERING = float3(%.5f, %.5f, %.5f);
			float3 FROST_THICK_COLOR = medium_body_reflectance(FROST_ABSORPTION, FROST_SCATTERING, %.4f);
			float3 FROST_THIN_COLOR = FROST_THICK_COLOR * medium_scatter_probability(FROST_SCATTERING, %.5f);

			if (e.frost > 0.0) {
				float4 broad = effect_noise(e.P, e.N, 0.53);
				float4 fine = effect_noise(e.P, e.N, 3.7);
				float4 micro = effect_noise(e.P, e.N, 11.0);
				float cover = smoothstep(0.0, 0.3, e.frost - (broad.g * 0.6 + fine.r * 0.4 - 0.5) * 0.4);
				float feather = 1.0 - abs(fine.g * 2.0 - 1.0);
				feather *= feather;
				float thick = smoothstep(0.55, 1.0, e.frost + (broad.r - 0.5) * 0.3);
				float density = cover * lerp(0.4 + 0.5 * feather, 0.95, thick);
				s.albedo = lerp(s.albedo, lerp(FROST_THIN_COLOR, FROST_THICK_COLOR, feather), density);
				s.roughness_alpha = lerp(s.roughness_alpha, lerp(0.4, 0.06, thick * (1.0 - feather * 0.5)), cover);
				s.metallic *= 1.0 - cover;
				float3 tilt = (micro.rgb - 0.5) * lerp(0.3, 0.9, feather);
				s.N = normalize(lerp(s.N, normalize(s.geometric_N + tilt - s.geometric_N * dot(tilt, s.geometric_N)), cover * 0.7));
				w.rain *= 1.0 - cover;
			}

		]],
			ice.Absorption.x,
			ice.Absorption.y,
			ice.Absorption.z,
			frost_scattering.x,
			frost_scattering.y,
			frost_scattering.z,
			ice.PhaseG,
			FROST_THIN_DEPTH
		),
	},
}
