return {
	FadeIn = 0.4,
	FadeOut = 0.6,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 0.8,
	ColorA = {1, 1, 1, 1},
	ColorB = {1, 0.1, 0.6, 1},
	Params = {{Default = 0.6, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// steel whose picture has faults: thin rows that are black, white or have lost two of their channels, in patches that move
float amount = min(fade, 1.0);
float3 p = c.P * l.scale;
float beat = floor(t * 9.0);
float row = floor(p.y * 210.0);
float patch_id = floor(p.y * 7.0 + t * 0.7);
float bad = step(overlay_hash(patch_id * 7.31 + floor(t * 2.5)), 0.35);
float h = overlay_hash(row * 3.17 + beat);
float cell = overlay_hash(row * 12.99 + floor(dot(p, float3(38.0, 0.0, 38.0))) * 78.23 + beat);
float on = step(h, 0.06 + bad * 0.4) * step(cell, 0.7) * amount;
float kind = overlay_hash(row * 5.71 + beat + 9.0);
float3 tint = kind < 0.45 ? float3(1.0) : kind < 0.62 ? l.color_b.rgb : kind < 0.76 ? float3(0.1, 1.0, 0.35) : kind < 0.86 ? float3(0.0, 0.7, 1.0) : float3(0.0);
s.albedo = lerp(lerp(s.albedo, float3(dot(s.albedo, float3(0.333))), 0.7 * amount), float3(0.01), on);
s.metallic *= 1.0 - on;
s.emissive += tint * on * emissive * fade;
overlay_cover(s, amount * 0.5);
]],
}
