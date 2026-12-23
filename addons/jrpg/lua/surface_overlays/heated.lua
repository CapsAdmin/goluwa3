return {
	FadeIn = 0.4,
	FadeOut = 0.8,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 1,
	ColorA = {1, 0.2, 0.02, 1},
	ColorB = {1, 0.62, 0.2, 1},
	Params = {{Default = 0.5, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// steel out of a forge: heat that moves through it, hottest at the edges
float4 slow = overlay_noise_at(c, float3(0.0, -t * 0.35, t * 0.2), l.scale * 1.3);
float4 fine = overlay_noise_at(c, float3(t * 0.3, -t * 0.9, 0.0), l.scale * 4.0);
float heat = saturate(slow.r * 0.8 + fine.r * 0.35 - 0.25) + pow(1.0 - c.ndv, 2.5) * 0.6;
s.emissive += lerp(l.color_a.rgb, l.color_b.rgb, saturate(heat * heat)) * heat * heat * emissive * fade;
overlay_cover(s, saturate(heat) * 0.5 * min(fade, 1.0));
]],
}
