-- flakes of something burnt: black, frayed, full of holes, a few with a grain of light left in them
return {
	Columns = 4,
	Rows = 4,
	TileSize = 128,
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
	float2 p = local * 2.0 - 1.0;
	float3 h = pcg3d_unorm(uint3(uint(frame), 3u, 11u));
	float turn = h.x * 6.28;
	float2 q = float2(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn)) * float2(1.0, 1.4 + 1.6 * h.y);
	float rot = rot_fbm(float3(p * 2.2 + h.z * 30.0, frame), 6);
	float by = rot * 1.1 - 0.2 - length(q) * 0.75;
	float cover = smoothstep(0.0, 0.035, by);
	float eats = exp(-abs(by - 0.02) * 60.0) * smoothstep(0.52, 0.7, value_noise3(float3(p * 5.0, frame + 40.0)));
	return float4(float3(0.008, 0.002, 0.014) + float3(0.35, 0.1, 0.8) * eats, cover);
}
]],
}
