return {
	FadeIn = 0.4,
	FadeOut = 0.8,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 0.8,
	ColorA = {1, 0.78, 0.42, 1},
	ColorB = {1, 0.96, 0.86, 1},
	Params = {{Default = 0.4, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// pale clean steel with a sheen of gold, and a light that passes over it slowly
float4 broad = overlay_noise(c, l.scale * 0.8);
float rim = pow(1.0 - c.ndv, 2.5);
float amount = min(fade, 1.0);
float wave = overlay_noise_at(c, float3(0.0, -t * 0.22, 0.0), l.scale * 0.9).r;
float pass = smoothstep(0.58, 0.8, wave);
float gold = saturate(rim * 0.8 + smoothstep(0.55, 0.85, broad.r) * 0.35);
s.albedo = lerp(s.albedo, lerp(l.color_b.rgb * 0.86, l.color_a.rgb, gold), 0.85 * amount);
overlay_set_roughness(s, 0.24, 0.7 * amount);
s.emissive += (l.color_a.rgb * (0.06 + rim * 0.55) + l.color_b.rgb * pass * 0.5) * emissive * fade;
overlay_cover(s, amount);
]],
}
