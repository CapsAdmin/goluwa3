return {
	FadeIn = 0.6,
	FadeOut = 0.8,
	Intensity = 1,
	Scale = 1.5,
	Speed = 1,
	Daylight = 1,
	ColorA = {0.22, 0.75, 0.03, 1},
	ColorB = {0.6, 1, 0.2, 1},
	Params = {
		{Default = 0.6, Max = 40, Min = 0, Name = "Emissive"},
		{Default = 1.1, Max = 4, Min = 0, Name = "BumpStrength"},
		{Default = 0.35, Max = 1, Min = 0, Name = "WarpAmount"},
	},
	Source = [[
// slime that runs down in thick tongues, with bubbles coming up in it
float4 broad = overlay_noise(c, l.scale * 0.5);
float4 bend = overlay_noise(c, l.scale * 1.3);
float3 warp = (float3(bend.r, bend.g, bend.b) - 0.5) * warp_amount;
float3 at = c.P * l.scale * float3(5.5, 1.5, 5.5) + warp + float3(0.0, t * 0.16, 0.0);
OverlayCell run = overlay_voronoi(at);
float lump = saturate(1.0 - run.nearest / 0.72);
float amount = lump * 0.75 + broad.r * 0.75 - lerp(0.9, 0.3, sqrt(saturate(fade)));
float coat = smoothstep(0.0, 0.05, amount);
float thick = saturate(amount * 2.6);
float rim = coat * (1.0 - smoothstep(0.0, 0.16, amount));
float3 gradient = run.offset * (coat * 2.2 * l.scale);

OverlayCell fizz = overlay_voronoi(c.P * l.scale * 9.0 + warp + float3(0.0, 0.0, 17.0));
float phase = frac(t * (0.25 + 0.35 * fizz.id.z) + fizz.id.y * 13.0);
float hosts = step(fizz.id.x, 0.4) * coat;
float size = 0.4 * (0.15 + 0.85 * smoothstep(0.0, 0.85, phase));
float bubble = (1.0 - smoothstep(size - 0.03, size, fizz.nearest)) * step(phase, 0.93) * hosts;
float skin = bubble * smoothstep(size * 0.55, size, fizz.nearest);
gradient += fizz.offset * (bubble * l.scale * 7.0);

overlay_bump_gradient(s, c, gradient * min(fade, 1.0), bump_strength);
float3 green = float3(0.2, 0.68, 0.025);
float3 slime = lerp(green * 0.8, green * 0.25, thick);
s.albedo = lerp(s.albedo, slime, coat * 0.94);
s.metallic *= 1.0 - coat;
overlay_set_roughness(s, 0.05, coat);
add_surface_film(w, coat, 0.02);
s.emissive += (green * (0.25 + rim * 0.8) * coat + green * skin * 0.5) * emissive * min(fade, 1.0);
overlay_cover(s, coat);
]],
}
