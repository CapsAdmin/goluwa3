return {
	FadeIn = 0.8,
	FadeOut = 1,
	Intensity = 1,
	Scale = 1.4,
	Speed = 1,
	Daylight = 0.9,
	ColorA = {0.45, 0.1, 0.95, 1},
	ColorB = {0.06, 0.02, 0.08, 1},
	Params = {
		{Default = 0.6, Max = 40, Min = 0, Name = "Emissive"},
	},
	Source = [[
// rot that creeps over it: frayed patches, roots that run ahead of them, and a hair of light where it still eats
float3 p = c.P * l.scale;
float rot = overlay_fbm(p * 4.5 + float3(0.0, t * 0.1, 0.0), 4) * 0.6 + overlay_fbm(p * 31.5 + 7.0, 5) * 0.4;
rot = (rot - 0.48) * 1.3 + 0.48;
float grain = overlay_hash2(floor(float2(p.x + p.z * 1.7, p.y) * 330.0));
float by = rot + (grain - 0.5) * 0.05 - lerp(1.0, 0.55, smoothstep(0.0, 1.0, grow) * outro * min(l.intensity, 1.0));
float black = smoothstep(0.0, 0.02, by);
float eats = exp(-abs(by) * 120.0) * smoothstep(0.5, 0.7, value_noise3(p * 23.0 + t * 0.6));
float root = abs(value_noise3(p * 9.0 + rot * 2.0) - 0.5) + abs(value_noise3(p * 24.0) - 0.5) * 0.4;
root = (1.0 - smoothstep(0.02, 0.07, root)) * smoothstep(-0.2, 0.0, by) * (1.0 - black);
s.albedo = lerp(s.albedo * (1.0 - root * 0.85), l.color_b.rgb * (0.05 + 0.25 * rot), black * 0.95);
s.metallic *= 1.0 - black;
overlay_set_roughness(s, 0.6, black);
s.emissive += l.color_a.rgb * eats * emissive * fade;
overlay_cover(s, black);
]],
}
