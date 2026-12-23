return {
	Columns = 8,
	Rows = 8,
	TileSize = 128,
	Source = [[
float fumes_fbm(float3 p) {
	return value_noise3(p) * 0.52 + value_noise3(p * 2.1 + 4.0) * 0.28 + value_noise3(p * 4.3 + 9.0) * 0.2;
}

// thin vapor off something that eats what it touches, without an outline of its own
float4 flipbook_frame(float2 local, float phase, float frame) {
	float k = frame / 63.0;
	float2 p = local * 2.0 - 1.0;
	float2 warp = float2(fumes_fbm(float3(p * 1.4, k)), fumes_fbm(float3(p * 1.4 + 17.0, k))) - 0.5;
	float2 q = p + warp * 0.9;
	float body = fumes_fbm(float3(q * 1.9, 5.0 + k * 1.5));
	float wisps = pow(1.0 - abs(fumes_fbm(float3(q * 1.7 + 30.0, 9.0 + k * 1.5)) * 2.0 - 1.0), 4.0);
	float soft = pow(saturate(1.0 - length(p)), 1.4);
	float density = soft * (body * body * 1.2 + wisps * 0.45) * smoothstep(0.0, 0.15, k) * pow(1.0 - k, 1.3);
	return float4(lerp(float3(0.16, 0.42, 0.03), float3(0.5, 0.9, 0.2), saturate(density * 1.6)), saturate(density));
}
]],
}
