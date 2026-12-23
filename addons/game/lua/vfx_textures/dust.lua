return {
	Columns = 6,
	Rows = 6,
	TileSize = 128,
	Source = [[
float dust_fbm(float3 q, float phase) {
	float sum = 0.0;
	float amplitude = 0.5;
	float norm = 0.0;

	for (int i = 0; i < 5; i++) {
		float a = phase * (i % 2 == 0 ? 1.0 : -1.0) + float(i) * 1.7;
		sum += value_noise3(q + float3(cos(a), sin(a), float(i) * 5.3) * 0.5) * amplitude;
		norm += amplitude;
		amplitude *= 0.55;
		q *= 2.03;
	}

	return sum / norm;
}

float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 p = local * 2.0 - 1.0;
	float n = dust_fbm(float3(p * 1.7, 0.0), phase);
	float r = length(p) + (n - 0.5) * 0.9;
	float body = 1.0 - smoothstep(0.0, 0.85, r);
	float edge = 1.0 - smoothstep(0.7, 0.98, length(p));
	return float4(float3(1.0), body * body * edge * smoothstep(0.2, 0.65, n) * 1.5);
}
]],
}
