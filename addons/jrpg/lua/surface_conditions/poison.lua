local Color = import("goluwa/structs/color.lua")
local DECAY_TIME = 90
local FLOW_RATE = 0.3
local FLOW_SHARE = 0.25
local BURN_OFF = 0.6

local function f(v)
	return string.format("%.6f", v)
end

return {
	name = "poison",
	channels = {"poison"},
	state = {"poison_volume"},
	inbox = {poison = "max", poison_volume = "add"},
	apply = [[
		c.poison = min(max(c.poison, amount), 1.0);
		c.poison_volume += amount;
	]],
	receive = [[
		c.poison_volume += m.poison_volume;
		c.poison = min(max(c.poison, m.poison), 1.0);
	]],
	step = [[
		float poison = c.poison;

		if (poison <= 0.0) return false;

		poison -= dt / ]] .. f(DECAY_TIME) .. [[ + c.heat * ]] .. f(BURN_OFF) .. [[ * dt;

		if (c.poison_volume > 0.3 && sim_random() < dt * ]] .. f(FLOW_RATE) .. [[) {
			int neighbor = sim_reach(c, sim_random_tangent(c, float3(0.0, -1.5, 0.0)));

			if (neighbor >= 0) {
				SurfaceCell n = sim_load(uint(neighbor));

				if (n.position.y <= c.position.y + 0.05 && n.poison < poison) {
					float moved = c.poison_volume * ]] .. f(FLOW_SHARE) .. [[;
					c.poison_volume -= moved;
					send_poison_volume(neighbor, moved);
					send_poison(neighbor, poison * 0.85);
				}
			}
		}

		c.poison = max(poison, 0.0);
		return c.poison > 0.0;
	]],
	site = [[
		return float4(smoothstep(0.1, 0.6, c.poison) * (1.0 + c.heat * 3.0), 0.0, 0.0, 0.0);
	]],
	particles = {
		{
			Name = "gas",
			Count = 6144,
			Value = 0,
			Rate = 0.5,
			MaxRate = 150,
			Life = {3, 7},
			Size = {0.3, 1.3},
			Rise = {0.05, 0.3},
			Height = {0.02, 0.25},
			Jitter = 0.3,
			Buoyancy = 0.05,
			Drag = 1.2,
			Turbulence = 0.3,
			Wind = 0.8,
			ColorStart = Color(0.25, 0.55, 0.05, 0.1),
			ColorEnd = Color(0.35, 0.5, 0.12, 0),
			Glow = 4,
		},
	},
	glsl = {
		common = [[
			float3 poison_bubbles(float3 P, float time) {
				float3 slope = float3(0.0);

				for (int layer = 0; layer < 2; layer++) {
					float2 q = P.xz / 0.11 + float2(float(layer) * 0.43, float(layer) * 0.71);
					float2 cell = floor(q);

					for (int y = -1; y <= 1; y++) {
						for (int x = -1; x <= 1; x++) {
							float2 c = cell + float2(x, y);
							float3 r = pcg3d_unorm(uint3(uint2(int2(c) + 32768), uint(layer) + 5u));
							float cycle = time / lerp(1.5, 4.0, r.z) + r.x * 7.0;
							float age = frac(cycle);
							float3 r2 = pcg3d_unorm(uint3(uint2(int2(c) + 32768), uint(floor(cycle)) * 4u + uint(layer)));
							float2 delta = q - c - (0.2 + r2.xy * 0.6);
							float radius = lerp(0.05, 0.4, r2.z) * smoothstep(0.0, 0.85, age) * (1.0 - smoothstep(0.92, 1.0, age));
							float d2 = dot(delta, delta);

							if (radius <= 0.0 || d2 >= radius * radius) continue;

							float h = sqrt(radius * radius - d2);
							slope.xz += delta / max(h, radius * 0.15);
							slope.y = max(slope.y, 1.0 - sqrt(d2) / radius);
						}
					}
				}

				return slope;
			}
		]],
		surface = [[
			if (e.poison > 0.0) {
				float4 broad = effect_noise(e.P, e.N, 0.42);
				float threshold = lerp(0.1, 0.75, broad.r);
				float cover = smoothstep(threshold - 0.05, threshold + 0.05, e.poison * 1.1);
				float depth = smoothstep(threshold, threshold + 0.45, e.poison);
				float3 sludge = lerp(float3(0.12, 0.25, 0.02), float3(0.025, 0.07, 0.008), depth);
				s.albedo = lerp(s.albedo, sludge, cover);
				s.metallic *= 1.0 - cover;
				s.roughness_alpha = lerp(s.roughness_alpha, 0.25, cover);
				add_surface_film(w, cover * lerp(0.6, 1.0, depth), 0.002);

				float flat_surface = smoothstep(0.6, 0.9, s.geometric_N.y);
				float3 bubbles = poison_bubbles(e.P, BLOCK.effect_time) * depth * flat_surface;
				s.coat_smooth_N = normalize(s.coat_smooth_N - float3(bubbles.x, 0.0, bubbles.z) * 0.6);
				float pulse = effect_noise(e.P + float3(BLOCK.effect_time * 0.05, 0.0, 0.0), e.N, 0.7).g;
				s.emissive += float3(0.25, 1.0, 0.06) * cover * (0.015 + 0.06 * pulse * depth + bubbles.y * 0.25);
			}
		]],
	},
}
