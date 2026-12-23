-- signs of an alphabet nobody knows, in thin strokes that are being eaten away. Every frame is another one, so played fast a
-- sign cannot make up its mind
return {
	Columns = 8,
	Rows = 8,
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

float sign_segment(float2 p, float2 a, float2 b) {
	float2 d = b - a;
	return length(p - a - d * saturate(dot(p - a, d) / max(dot(d, d), 1e-4)));
}

float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 p = local * 2.0 - 1.0;
	float2 bent = p + (float2(value_noise3(float3(p * 2.0, frame)), value_noise3(float3(p * 2.0 + 9.0, frame))) - 0.5) * 0.3;
	float3 s = pcg3d_unorm(uint3(uint(frame), 3u, 5u));
	float2 top = float2(-0.12 + 0.24 * s.x, 0.72);
	float d = s.x < 0.75 ? sign_segment(bent, top, float2(top.x, -0.72 + 0.4 * s.y)) : 9.0;
	float2 from = float2(top.x, (floor(s.x * 4.0) - 1.5) * 0.3);

	for (int i = 0; i < 7; i++) {
		float3 h = pcg3d_unorm(uint3(uint(frame), uint(i), 31u));
		float turn = floor(h.x * 8.0) * 0.7853982;
		float2 to = clamp(from + float2(cos(turn), sin(turn)) * (0.22 + 0.4 * h.y), float2(-0.55), float2(0.55, 0.7));

		if (h.z < 0.8) d = min(d, sign_segment(bent, from, to));

		from = h.z > 0.55 ? to : float2(top.x, (h.y - 0.5) * 1.1);
	}

	float rot = rot_fbm(float3(p * 4.0, frame + 20.0), 5);
	float by = 0.05 * smoothstep(0.32, 0.6, rot) - d;
	float ink = smoothstep(0.0, 0.018, by);
	float lit = smoothstep(0.45, 0.62, value_noise3(float3(p * 3.0, frame + 60.0)));
	return float4(lerp(float3(0.01, 0.002, 0.02), float3(0.36, 0.1, 0.85), lit * 0.8), ink * (1.0 - smoothstep(0.9, 1.0, max(abs(p.x), abs(p.y)))));
}
]],
}
