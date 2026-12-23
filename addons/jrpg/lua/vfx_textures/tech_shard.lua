-- cut out pieces of other pictures, most of them crooked: stripes, dots, waves and plain black or white, some with a channel that has slipped
return {
	Columns = 4,
	Rows = 4,
	TileSize = 128,
	Source = [[
float tech_pattern(float2 p, float frame) {
	float kind = fmod(frame, 5.0);

	if (kind < 1.0) return step(0.5, frac(p.y * 7.0));

	if (kind < 2.0) return step(length(frac(p * 5.0) - 0.5), 0.33);

	if (kind < 3.0) return step(0.5, frac(p.y * 4.0 + sin(p.x * 5.0 + frame) * 0.5 + sin(p.x * 2.3 + p.y * 4.0) * 0.5));

	if (kind < 4.0) return step(frac(sin(floor(p.x * 22.0) * 12.99 + frame) * 43758.5), 0.55);

	return step(0.0, p.x * 0.7 + p.y);
}

float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 p = local * 2.0 - 1.0;
	float3 h = pcg3d_unorm(uint3(uint(frame), 7u, 11u));
	float2 half_size = float2(0.45 + 0.5 * h.x, h.y < 0.7 ? 0.9 : 0.12);
	float cover = step(max(abs(p.x) - half_size.x, abs(p.y) - half_size.y), 0.0);

	// cut off along two lines
	if (h.y < 0.7) {
		float3 k = pcg3d_unorm(uint3(uint(frame), 5u, 23u));
		cover *= step(dot(p, float2(cos(k.x * 6.28), sin(k.x * 6.28))), 0.25 * k.z) * step(dot(p, float2(cos(k.x * 6.28 + 1.4 + k.y), sin(k.x * 6.28 + 1.4 + k.y))), 0.35);
	}

	float slip = h.z < 0.6 ? 0.07 : 0.0;
	float3 rgb = float3(tech_pattern(p + float2(slip, slip * 0.5), frame), tech_pattern(p, frame), tech_pattern(p - float2(slip, slip * 0.5), frame));
	return float4(rgb, cover);
}
]],
}
