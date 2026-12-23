-- a scrap of a broken picture: a few rows of pixels, drawn out, whose channels are not in the same place, and black where some
-- are lost. Every frame is another one
return {
	Columns = 8,
	Rows = 8,
	TileSize = 128,
	Source = [[
float tech_rows(float2 p, float frame) {
	float row = floor(p.y * 9.0);
	float3 h = pcg3d_unorm(uint3(int3(int(row), int(frame), 3) + 512));
	float3 k = pcg3d_unorm(uint3(int3(int(row), int(frame), 9) + 512));
	float middle = (h.x - 0.5) * 0.7;
	return step(abs(p.x - middle), 0.08 + 0.65 * h.y * h.y) * step(k.x, 0.6 * (1.0 - abs(p.y))) * step(abs(p.y), 0.85);
}

float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 p = local * 2.0 - 1.0;
	float3 rgb = float3(tech_rows(p - float2(0.13, 0.0), frame), tech_rows(p, frame), tech_rows(p + float2(0.13, 0.0), frame));
	float lost = tech_rows(p * float2(1.4, 1.0) + float2(0.1, 0.23), frame + 100.0) * step(frac(frame * 0.37), 0.6);
	rgb *= 1.0 - lost;
	return float4(rgb * 1.2, max(lost, max(rgb.r, max(rgb.g, rgb.b)) * 0.95) * step(max(abs(p.x), abs(p.y)), 0.95));
}
]],
}
