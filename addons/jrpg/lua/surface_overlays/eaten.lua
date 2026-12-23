return {
	FadeIn = 0.05,
	FadeOut = 1,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 0.8,
	ColorA = {0.42, 0.07, 0.95, 1},
	ColorB = {0.8, 0.5, 1, 1},
	Params = {{Default = 0.5, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// skin and cloth that rot away and close again: holes with frayed edges, and roots under the surface around them
float amount = min(fade, 1.0);
float3 p = c.P * l.scale;
float rot = overlay_fbm(p * 7.0 + float3(0.0, t * 0.1, 0.0), 4) * 0.6 + overlay_fbm(p * 49.0 + 7.0, 5) * 0.4;
rot = (rot - 0.48) * 1.3 + 0.48;
float grain = overlay_hash2(floor(float2(p.x + p.z * 1.7, p.y) * 330.0));
float by = rot + (grain - 0.5) * 0.05 - lerp(0.95, 0.53, amount);
float black = smoothstep(0.0, 0.02, by);
float eats = exp(-abs(by) * 120.0) * smoothstep(0.5, 0.7, value_noise3(p * 23.0 + t * 0.6));
float root = abs(value_noise3(p * 12.0 + rot * 2.0) - 0.5) + abs(value_noise3(p * 31.0) - 0.5) * 0.4;
root = (1.0 - smoothstep(0.02, 0.07, root)) * smoothstep(-0.16, 0.0, by) * (1.0 - black);
s.albedo = lerp(s.albedo * (1.0 - root * 0.85), float3(0.004, 0.002, 0.008), black);
s.metallic *= 1.0 - black;
overlay_set_roughness(s, 0.8, black);
s.emissive += l.color_a.rgb * eats * emissive;
overlay_cover(s, black);
]],
}
