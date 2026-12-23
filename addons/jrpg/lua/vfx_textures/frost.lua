return {
	Columns = 8,
	Rows = 8,
	TileSize = 256,
	Source = [[
float frost_fbm(float3 p) {
	return value_noise3(p) * 0.5 + value_noise3(p * 2.1 + 4.0) * 0.28 + value_noise3(p * 4.4 + 9.0) * 0.15 + value_noise3(p * 9.0 + 15.0) * 0.07;
}

// powder blown out from the center: a cold haze with threads in it, that thins out evenly instead of breaking up like fire
float4 flipbook_frame(float2 local, float phase, float frame) {
	float k = frame / 63.0;
	float2 p = local * 2.0 - 1.0;
	float grown = 1.0 - pow(1.0 - k, 3.5);
	float spread = 0.3 + 0.7 * grown;
	float2 q = p / spread;
	float2 warp = float2(frost_fbm(float3(q * 1.3, 3.0 + k * 0.6)), frost_fbm(float3(q * 1.3 + 17.0, 8.0 + k * 0.6))) - 0.5;
	float2 bent = q + warp * 1.2;
	float r = length(bent);
	float2 way = bent / max(r, 1e-3);
	float reach = 0.35 + frost_fbm(float3(way * 1.6, 1.0)) * 0.9;
	float cloud = frost_fbm(float3(bent * 2.2, 30.0 + k));
	float wisps = pow(1.0 - abs(frost_fbm(float3(bent * 2.0 + warp * 2.0, 50.0 + k * 1.4)) * 2.0 - 1.0), 4.0);
	// blown outwards at the rim
	float needles = pow(1.0 - abs(frost_fbm(float3(way * 5.0, r * 1.4 - grown + 20.0)) * 2.0 - 1.0), 4.0) * smoothstep(0.25, 0.7, r);
	float envelope = smoothstep(reach, 0.0, r);
	envelope *= smoothstep(1.0, 0.6, length(p));
	float grains = smoothstep(0.78, 0.97, value_noise3(float3(p * 38.0, 3.0 + k * 5.0))) * envelope;
	float body = envelope * (cloud * cloud * 1.3 + wisps * 0.35 + needles * 0.3) + grains * 0.4;
	body *= pow(1.0 - k, 1.2) * 1.3;
	float3 color = lerp(float3(0.16, 0.3, 0.5), float3(0.42, 0.68, 0.95), smoothstep(0.02, 0.3, body));
	color = lerp(color, float3(0.88, 0.97, 1.0), smoothstep(0.25, 0.8, body));
	return float4(color, saturate(body * 0.95));
}
]],
}
