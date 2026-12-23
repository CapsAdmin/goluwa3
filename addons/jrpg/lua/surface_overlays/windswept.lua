return {
	FadeIn = 0.4,
	FadeOut = 0.6,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 0.8,
	ColorA = {0.6, 0.95, 0.82, 1},
	ColorB = {0.95, 1, 0.98, 1},
	Params = {{Default = 0.35, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// steel polished by the air, which is only seen as thin streaks that run over it
float amount = min(fade, 1.0);
float rim = pow(1.0 - c.ndv, 3.0);
float4 flow = overlay_noise_at(c, float3(0.0, -t * 1.6, t * 0.2), l.scale * 2.2);
float streak = pow(1.0 - abs(flow.r * 2.0 - 1.0), 14.0) * smoothstep(0.45, 0.7, flow.g);
s.albedo = lerp(s.albedo, s.albedo * lerp(float3(1.0), l.color_a.rgb * 1.3, 0.3), amount);
overlay_set_roughness(s, 0.18, 0.6 * amount);
s.emissive += (l.color_a.rgb * rim * 0.4 + l.color_b.rgb * streak * 0.8) * emissive * fade;
overlay_cover(s, amount * 0.5);
]],
}
