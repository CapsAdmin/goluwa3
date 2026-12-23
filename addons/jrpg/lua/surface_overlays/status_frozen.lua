return {
	FadeIn = 0.6,
	FadeOut = 0.8,
	Intensity = 1,
	Scale = 1.3,
	Speed = 1,
	Daylight = 0.9,
	ColorA = {0.45, 0.78, 1, 1},
	ColorB = {0.8, 0.93, 1, 1},
	Params = {{Default = 0.6, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// rime that creeps over it in patches, and where it is thick a skin of clear ice with cracks in it
float4 broad = overlay_noise(c, l.scale * 0.5);
float4 fine = overlay_noise(c, l.scale * 4.0);
float amount = sqrt(saturate(fade));
float edge = lerp(0.95, 0.3, amount);
float at = broad.r + (fine.g - 0.5) * 0.22;
float rime = smoothstep(edge - 0.1, edge + 0.12, at);
float ice = smoothstep(edge + 0.08, edge + 0.22, at);
float ferns = pow(1.0 - abs(fine.r * 2.0 - 1.0), 4.0);
OverlayCell cell = overlay_voronoi(c.P * l.scale * 5.0);
float crack = 1.0 - smoothstep(0.0, 0.07, cell.edge);
float front = rime * (1.0 - rime) * 4.0;
float rim = pow(1.0 - c.ndv, 2.5);
s.albedo = lerp(s.albedo, l.color_b.rgb * (0.5 + 0.35 * ferns), rime * 0.7);
s.albedo = lerp(s.albedo, l.color_a.rgb * 0.45, ice * 0.6);
overlay_tilt(s, cell.id - 0.5, ice * 0.35);
overlay_set_roughness(s, 0.6, rime);
overlay_set_roughness(s, 0.12, ice);
s.metallic *= 1.0 - rime;
s.emissive += lerp(l.color_a.rgb, l.color_b.rgb, crack) * (rim * rime * 0.9 + front * 0.18 + crack * ice * 0.35 + ice * 0.06) * emissive * amount;
overlay_cover(s, rime * amount);
]],
}
