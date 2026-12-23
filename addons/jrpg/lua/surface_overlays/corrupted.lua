return {
	FadeIn = 0.4,
	FadeOut = 0.6,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 0.8,
	ColorA = {0.42, 0.07, 0.95, 1},
	ColorB = {0.8, 0.5, 1, 1},
	Params = {{Default = 0.6, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// steel that is eaten away: black where it is gone, with frayed edges that creep and a hair of light where it still eats
float amount = min(fade, 1.0);
float3 p = c.P * l.scale;
float rot = overlay_fbm(p * 9.0 + float3(0.0, t * 0.1, 0.0), 4) * 0.6 + overlay_fbm(p * 63.0 + 7.0, 5) * 0.4;
rot = (rot - 0.48) * 1.3 + 0.48;
float grain = overlay_hash2(floor(float2(p.x + p.z * 1.7, p.y) * 330.0));
float by = rot + (grain - 0.5) * 0.05 - lerp(1.0, 0.5, amount);
float black = smoothstep(0.0, 0.02, by);
float eats = exp(-abs(by) * 120.0) * smoothstep(0.5, 0.7, value_noise3(p * 23.0 + t * 0.6));
s.albedo = lerp(s.albedo * lerp(float3(1.0), float3(0.66, 0.58, 0.8), amount), float3(0.004, 0.002, 0.008), black);
s.metallic *= 1.0 - black;
overlay_set_roughness(s, 0.75, black);
s.emissive += lerp(l.color_a.rgb, l.color_b.rgb, eats * 0.4) * eats * emissive * fade;
overlay_cover(s, amount * 0.6);
]],
}
