return {
	FadeIn = 0.4,
	FadeOut = 0.8,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 0.8,
	ColorA = {0.55, 0.82, 1, 1},
	ColorB = {0.86, 0.95, 1, 1},
	Params = {{Default = 0.35, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// steel out of the cold: rime that grows in from the edges, with a glint that wanders over it
float4 broad = overlay_noise(c, l.scale * 1.1);
float4 fine = overlay_noise(c, l.scale * 6.0);
float ferns = pow(1.0 - abs(fine.r * 2.0 - 1.0), 4.0);
float rim = pow(1.0 - c.ndv, 2.0);
// a thin even bloom that is thicker in places, patches with an edge look like camouflage
float rime = saturate(0.3 + smoothstep(0.2, 0.9, broad.r) * 0.6 + rim * 0.3) * (0.7 + 0.3 * fine.g) * min(fade, 1.0);
float glint = overlay_noise_at(c, float3(0.0, -t * 0.25, t * 0.1), l.scale * 2.0).r;
s.albedo = lerp(s.albedo, l.color_b.rgb * (0.55 + 0.4 * ferns), rime * 0.75);
overlay_set_roughness(s, 0.45, rime);
s.metallic *= 1.0 - rime * 0.8;
s.emissive += l.color_a.rgb * (rime * (0.15 + ferns * 0.6) * (0.3 + glint * glint * 1.6) + rim * 0.5) * emissive * fade;
overlay_cover(s, rime);
]],
}
