return {
	FadeIn = 0.5,
	FadeOut = 0.6,
	Intensity = 2,
	Scale = 1.6,
	Speed = 0.7,
	Daylight = 1.2,
	ColorA = {1, 0.24, 0.02, 1},
	ColorB = {1, 0.7, 0.25, 1},
	Params = {{Default = 1.1, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// burnt patches that creep over it, split by cracks that glow, and a heat that licks upwards over them
float4 broad = overlay_noise(c, l.scale * 0.45);
float4 veins = overlay_noise(c, l.scale * 2.2);
float4 rising = overlay_noise_at(c, float3(0.0, -t * 0.9, t * 0.25), l.scale * 0.8);
float amount = sqrt(saturate(fade));
float edge = lerp(0.95, 0.25, amount);
float burnt = smoothstep(edge - 0.12, edge + 0.12, broad.r);
float crack = 1.0 - smoothstep(0.01, 0.1, veins.b);
float ember = smoothstep(0.35, 0.75, rising.r);
float hot = crack * ember * ember;
float front = burnt * (1.0 - burnt) * 4.0;
float glow = burnt * hot + front * (0.25 + 0.75 * ember) * 0.45;
s.albedo = lerp(s.albedo, float3(0.03, 0.022, 0.018), burnt * 0.85);
s.emissive += lerp(l.color_a.rgb, l.color_b.rgb, hot * ember * 0.7) * glow * emissive * amount;
overlay_set_roughness(s, 0.9, burnt);
s.metallic *= 1.0 - burnt;
overlay_cover(s, burnt * amount);
]],
}
