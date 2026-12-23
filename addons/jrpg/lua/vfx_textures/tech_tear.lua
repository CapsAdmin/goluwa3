-- where the picture gives out, the frames have nothing to do with each other: blown out white with black blocks in it, drawn out
-- to both sides into rows whose channels come apart
return {
	Columns = 8,
	Rows = 4,
	TileSize = 256,
	Source = [[
float tear_hash(float a, float b, float c) {
	return pcg3d_unorm(uint3(int3(int(a), int(b), int(c)) + 512)).x;
}

float tear_light(float2 p, float frame) {
	float band = floor(p.y * 12.0);
	float row = floor(p.y * 48.0);
	float shift = step(tear_hash(band, frame, 1.0), 0.4) * (tear_hash(band, frame, 2.0) - 0.5) * 0.5;
	float x = p.x + shift;
	float high = 1.0 - smoothstep(0.2, 0.85, abs(p.y));
	float2 cell = float2(floor(x * 9.0), band);
	float solid = step(tear_hash(cell.x, cell.y, frame + 40.0), (1.0 - abs(x) * 2.1) * 1.4 * high);
	float reach = tear_hash(row, frame, 3.0);
	float run = step(abs(x), reach * reach * high) * step(tear_hash(row, frame, 4.0), 0.7) * (0.4 + 0.6 * tear_hash(row, floor(x * 5.0), 5.0));
	return max(solid, run);
}

float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 p = local * 2.0 - 1.0;
	float apart = 0.03 + 0.09 * tear_hash(floor(p.y * 6.0), frame, 6.0);
	float3 rgb = float3(tear_light(p - float2(apart, 0.0), frame), tear_light(p, frame), tear_light(p + float2(apart, 0.0), frame));
	float2 block = floor(p * float2(7.0, 10.0));
	float black = step(tear_hash(block.x, block.y, frame + 80.0), 0.24) * step(length(p * float2(1.0, 1.25)), 0.72);
	rgb *= 1.0 - black;
	return float4(rgb, max(black, max(rgb.r, max(rgb.g, rgb.b))) * step(max(abs(p.x), abs(p.y)), 0.97));
}
]],
}
