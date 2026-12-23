return {
	FadeIn = 0.3,
	FadeOut = 0.5,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 0.8,
	ColorA = {0.42, 0.5, 1, 1},
	ColorB = {0.9, 0.94, 1, 1},
	Params = {{Default = 0.5, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// clean steel with a corona that creeps over its edges and trembles
float rim = pow(1.0 - c.ndv, 3.0);
float4 fine = overlay_noise_at(c, float3(0.0, -t * 0.9, t * 0.6), l.scale * 5.0);
float creep = pow(1.0 - abs(fine.r * 2.0 - 1.0), 6.0);
float tremble = lerp(0.5, 1.0, overlay_hash(floor(t * 24.0) + 3.0));
s.albedo = lerp(s.albedo, s.albedo * lerp(float3(1.0), l.color_a.rgb * 1.4, 0.35), min(fade, 1.0));
overlay_set_roughness(s, 0.2, 0.5 * min(fade, 1.0));
s.emissive += (l.color_a.rgb * (rim * 0.7 + 0.03) + l.color_b.rgb * creep * rim * 1.6) * tremble * emissive * fade;
overlay_cover(s, fade * 0.5);
]],
}
