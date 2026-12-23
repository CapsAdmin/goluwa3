return {
	Columns = 4,
	Rows = 4,
	TileSize = 128,
	Source = [[
float chip_hash(float n) {
	return frac(sin(n * 91.345) * 47453.5453);
}

// splinters of ice, another one in every frame
float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 p = (local * 2.0 - 1.0) * float2(1.0, 0.55 + 0.35 * chip_hash(frame + 3.0));
	float inside = 1.0;
	float2 lit = float2(0.0);

	for (int i = 0; i < 5; i++) {
		float a = (float(i) + (chip_hash(frame * 7.0 + float(i)) - 0.5) * 0.8) * 1.2566;
		float2 way = float2(cos(a), sin(a));
		float edge = 0.22 + 0.32 * chip_hash(frame * 13.0 + float(i) * 3.0) - dot(p, way);

		if (edge < inside) {
			inside = edge;
			lit = way;
		}
	}

	float shape = smoothstep(0.0, 0.03, inside);
	float ridge = dot(p, float2(cos(frame * 2.1), sin(frame * 2.1)));
	float light = 0.3 + 0.3 * step(0.0, ridge) + 0.3 * dot(lit, float2(0.5, 0.8)) + 0.45 * exp(-inside * 26.0) + 0.5 * exp(-abs(ridge) * 38.0);
	float3 color = lerp(float3(0.06, 0.2, 0.42), float3(0.75, 0.94, 1.0), saturate(light));
	return float4(color * (0.35 + light), shape * (0.55 + 0.4 * saturate(light)));
}
]],
}
