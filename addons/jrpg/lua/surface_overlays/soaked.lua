return {
	FadeIn = 0.4,
	FadeOut = 0.8,
	Intensity = 1,
	Scale = 1,
	Speed = 1,
	Daylight = 0.8,
	ColorA = {0.25, 0.6, 1, 1},
	ColorB = {0.85, 0.96, 1, 1},
	Params = {{Default = 0.3, Max = 40, Min = 0, Name = "Emissive"}},
	Source = [[
// steel under running water: a film that streams over it, with ripples that catch the light
float amount = min(fade, 1.0);
float rim = pow(1.0 - c.ndv, 3.0);
float4 flow = overlay_noise_at(c, float3(0.0, t * 0.5, t * 0.15), l.scale * 3.0);
float4 fine = overlay_noise_at(c, float3(0.0, t * 0.9, -t * 0.2), l.scale * 8.0);
float ripple = pow(1.0 - abs(flow.r * 2.0 - 1.0), 5.0);
float caustic = ripple * pow(1.0 - abs(fine.g * 2.0 - 1.0), 3.0);
s.albedo = lerp(s.albedo, s.albedo * lerp(float3(0.8), l.color_a.rgb * 1.2, 0.45), amount);
overlay_set_roughness(s, 0.06, 0.8 * amount);
overlay_bump(s, ripple * 0.012 * amount, 6.0);
add_surface_film(w, amount * (0.5 + 0.5 * flow.g), 0.02);
s.emissive += (l.color_a.rgb * (rim * 0.5 + ripple * 0.12) + l.color_b.rgb * caustic * 0.7) * emissive * fade;
overlay_cover(s, amount * 0.6);
]],
}
