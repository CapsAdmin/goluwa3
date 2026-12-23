return {
	Columns = 8,
	Rows = 8,
	TileSize = 256,
	Source = [[
float crystal_fbm(float2 p, float z) {
	return value_noise3(float3(p, z)) * 0.55 + value_noise3(float3(p * 2.3, z + 7.0)) * 0.3 + value_noise3(float3(p * 5.1, z + 19.0)) * 0.15;
}

float crystal_line(float x, float width) {
	return exp(-x * x / (width * width));
}

// a spike of ice that shoots up from the bottom, stands, and crumbles from the tip down
float4 flipbook_frame(float2 local, float phase, float frame) {
	float k = frame / 63.0;
	float height = 1.0 - pow(1.0 - saturate(k / 0.22), 4.0);
	float x = local.x * 2.0 - 1.0;
	float y = local.y / max(height, 0.02);
	float2 at = float2(x, y);
	// it leans, and its tip is off its middle
	float middle = 0.1 * (y - 0.5) + 0.05 * sin(y * 4.0);
	float shoulder = 0.62 + 0.14 * sign(x - middle);
	// broad at the bottom: one that is thin at both ends is a leaf
	float wide = lerp(0.72, 0.42, smoothstep(0.0, 0.8, y)) * saturate((0.985 - y) / (0.985 - shoulder));
	float side = (x - middle) / max(wide, 1e-3);
	float inside = (1.0 - abs(side)) * wide;
	float shape = smoothstep(0.0, 0.035, inside) * smoothstep(0.0, 0.05, y);
	// three faces that catch the light differently
	float ridge_a = -0.28 + 0.12 * sin(y * 3.0);
	float ridge_b = 0.42 - 0.2 * y;
	float face = side < ridge_a ? 0.2 : (side < ridge_b ? 0.62 : 0.34);
	float veil = crystal_fbm(float2(x * 2.2, local.y * 3.0), 3.0);
	float cracks = pow(1.0 - abs(crystal_fbm(float2(x * 3.0 + local.y * 2.0, local.y * 5.0), 40.0) * 2.0 - 1.0), 10.0);
	float light = face * (0.45 + 0.9 * veil);
	light += crystal_line(side - ridge_a, 0.05) * 0.4 + crystal_line(side - ridge_b, 0.05) * 0.55;
	light += crystal_line(inside, 0.03) * 0.5;
	light += cracks * 0.35;
	light += smoothstep(0.6, 1.0, y) * 0.35;
	// cold and white while it grows
	light += (1.0 - smoothstep(0.1, 0.35, k)) * 0.45;
	float crumble = crystal_fbm(float2(x * 3.5, local.y * 6.0), 60.0) + (1.0 - local.y) * 0.45;
	float gone = smoothstep(0.5, 1.0, k) * 1.35;
	float left = smoothstep(gone - 0.06, gone + 0.02, crumble);
	light += (1.0 - smoothstep(0.0, 0.12, crumble - gone)) * step(0.51, k) * 0.7;
	float3 color = lerp(float3(0.03, 0.12, 0.3), float3(0.18, 0.5, 0.85), smoothstep(0.05, 0.45, light));
	color = lerp(color, float3(0.72, 0.93, 1.0), smoothstep(0.4, 1.0, light));
	return float4(color * (0.35 + light), shape * left * lerp(0.6, 0.97, saturate(light)));
}
]],
}
