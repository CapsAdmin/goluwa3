return {
	FadeIn = 0.25,
	FadeOut = 0.4,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 1,
	ColorA = {0.3, 0.85, 1, 1},
	ColorB = {1, 1, 1, 1},
	Params = {
		{Default = 13, Max = 60, Min = 0, Name = "Emissive"},
		{Default = 1.4, Max = 8, Min = 0, Name = "Flow"},
	},
	Source = [[
// u runs from the grip to the tip
float u = c.P.x;
float v = c.P.y;
float charge = saturate(l.intensity - 1.0);
float run = t * flow * (1.0 + charge);
float threads = overlay_fbm(float3(u * 26.0 - run * 6.0, v * 40.0, t * 0.7), 3);
float veins = smoothstep(0.42, 0.75, threads);
float pulse = frac(u * 1.3 - run * 0.55);
pulse = pow(pulse, 7.0) * smoothstep(1.0, 0.93, pulse) + pow(frac(u * 2.1 - run * 0.9 + 0.4), 24.0) * 0.4;
float breathe = 0.82 + 0.18 * sin(t * 2.3 + u * 5.0);
float level = (0.42 + veins * 0.55) * breathe + pulse * 1.6 + charge * 1.4;
float hot = saturate(pulse * 0.75 + veins * 0.22 + charge * 0.55);
s.emissive += lerp(l.color_a.rgb, l.color_b.rgb, hot) * level * emissive * fade;
s.albedo = lerp(s.albedo, l.color_a.rgb * 0.15, min(fade, 1.0));
overlay_cover(s, min(fade, 1.0));
]],
}
