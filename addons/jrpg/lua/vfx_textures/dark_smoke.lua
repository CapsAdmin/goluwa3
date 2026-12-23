-- soot: black shreds that thin out into threads and grains
return {
	Columns = 8,
	Rows = 4,
	TileSize = 256,
	Source = [[
float rot_fbm(float3 p, int octaves) {
	float value = 0.0;
	float weight = 0.5;

	for (int i = 0; i < octaves; i++) {
		value += weight * value_noise3(p);
		p = float3(p.x * 1.7 - p.y * 1.2, p.x * 1.2 + p.y * 1.7, p.z) + float3(1.7, 9.2, 3.1);
		weight *= 0.56;
	}

	return value;
}

float4 flipbook_frame(float2 local, float phase, float frame) {
	float k = frame / 31.0;
	float2 p = local * 2.0 - 1.0;
	float2 drag = float2(rot_fbm(float3(p * 1.3, k), 3), rot_fbm(float3(p * 1.3 + 17.0, k), 3)) - 0.5;
	float2 q = p + drag * 1.3;
	float rot = rot_fbm(float3(q * float2(1.5, 2.8), 5.0 + k), 5) * 0.6 + rot_fbm(float3(q * float2(9.0, 16.0), 7.0 + k), 5) * 0.4;
	float thread = abs(value_noise3(float3(q * float2(3.0, 7.0) + 30.0, 9.0 + k)) - 0.5);
	float soft = 1.0 - smoothstep(0.05, 0.95, length(p + drag * 0.8));
	float by = rot + 0.12 * exp(-thread * 14.0) - lerp(0.98, 0.42 + k * 0.3, soft);
	float cover = smoothstep(0.0, 0.16, by) * smoothstep(0.0, 0.12, k) * (1.0 - k * k);
	return float4(lerp(float3(0.035, 0.008, 0.08), float3(0.003, 0.0, 0.008), smoothstep(0.0, 0.2, by)), cover * 0.85);
}
]],
}
