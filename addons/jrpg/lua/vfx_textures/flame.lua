return {
	Columns = 8,
	Rows = 8,
	TileSize = 256,
	Source = [[
float flame_fbm(float2 p, float z) {
	return value_noise3(float3(p, z)) * 0.5 + value_noise3(float3(p * 2.1, z * 1.5 + 4.0)) * 0.28 + value_noise3(float3(p * 4.4, z * 2.0 + 9.0)) * 0.15 + value_noise3(float3(p * 9.0, z * 2.5 + 15.0)) * 0.07;
}

// a puff of fire without a top or a bottom: it bursts out of the center, hot threads in a soft red glow, and is eaten into scraps
float4 flipbook_frame(float2 local, float phase, float frame) {
	float k = frame / 63.0;
	float2 p = local * 2.0 - 1.0;
	float grown = 1.0 - pow(1.0 - k, 3.0);
	float spread = 0.3 + 0.7 * grown;
	// the noise spreads with the puff
	float2 q = p / spread;
	float2 warp = float2(flame_fbm(q * 1.4, 3.0 + k * 1.2), flame_fbm(q * 1.4 + 17.0, 8.0 + k * 1.2)) - 0.5;
	float2 bent = q + warp * 1.1;
	// a few lobes that drift apart, so that the outline has bays in it
	float inside = 0.46 - length(bent);

	for (int i = 0; i < 5; i++) {
		float a = float(i) * 2.4 + 0.7;
		float away = 0.3 + 0.16 * sin(float(i) * 4.1);
		inside = max(inside, 0.17 + 0.11 * sin(float(i) * 2.7 + 1.0) - length(bent - float2(cos(a), sin(a)) * away * (0.7 + 0.5 * k)));
	}

	float lumps = flame_fbm(bent * 3.2, 20.0 + k * 2.0);
	inside += (lumps - 0.5) * 0.5;
	// no rim: it thins out into the glow
	float envelope = smoothstep(-0.22, 0.42, inside);
	envelope *= envelope * smoothstep(1.0, 0.7, length(p));
	float threads = pow(1.0 - abs(flame_fbm(bent * 2.4 + 5.0, 11.0 + k * 1.6) * 2.0 - 1.0), 6.0);
	float fine = pow(1.0 - abs(flame_fbm(bent * 5.0 + 23.0, 14.0 + k * 2.2) * 2.0 - 1.0), 5.0);
	float body = flame_fbm(bent * 2.6 + 40.0, 30.0 + k * 2.4);
	float eaten = smoothstep(k * 0.8 - 0.2, k * 0.8 + 0.25, body);
	float heat = envelope * (threads * 0.6 + fine * 0.25 + body * body * 0.9 + 0.12) * eaten * (1.15 - k * 0.7);
	float3 color = lerp(float3(0.42, 0.028, 0.02), float3(0.9, 0.17, 0.06), smoothstep(0.03, 0.3, heat));
	color = lerp(color, float3(1.0, 0.5, 0.17), smoothstep(0.25, 0.55, heat));
	color = lerp(color, float3(1.0, 0.86, 0.56), smoothstep(0.5, 0.85, heat));
	return float4(color, saturate(heat * 1.5) * smoothstep(0.0, 0.06, heat) * (1.0 - smoothstep(0.85, 1.0, k)));
}
]],
}
