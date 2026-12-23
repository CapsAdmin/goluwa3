-- a hole that eats at what is around it, the frames repeat: black, its edge frayed into threads that are drawn in, and hairs of
-- light where it still eats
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
	float turn = frame / 32.0 * 6.2831853;
	float2 p = local * 2.0 - 1.0;
	float r = length(p);
	float2 orbit = float2(cos(turn), sin(turn)) * 0.5;
	// threads that wind towards the middle
	float wind = 1.6 * (1.0 - r);
	float2 way = p / max(r, 1e-3);
	way = float2(way.x * cos(wind) - way.y * sin(wind), way.x * sin(wind) + way.y * cos(wind));
	float thread = value_noise3(float3(way * 7.0, r * 1.5 + orbit.x)) * 0.5 + value_noise3(float3(way * 17.0, r * 2.5 + orbit.y)) * 0.3 + value_noise3(float3(way * 37.0, r * 4.0 - orbit.x)) * 0.2;
	float rot = rot_fbm(float3(p * 2.6 + orbit, 4.0), 4) * 0.5 + rot_fbm(float3(way * r * 13.0 - orbit, 9.0), 5) * 0.5;
	float by = rot * 0.55 + thread * 0.6 - 0.12 - r * 0.85;
	float black = smoothstep(0.0, 0.03, by);
	float eats = exp(-abs(by - 0.02) * 130.0) * smoothstep(0.5, 0.75, value_noise3(float3(p * 8.0 - orbit, 30.0)));
	float end = 1.0 - smoothstep(0.85, 1.0, r);
	float alpha = max(black, eats * 0.8);
	return float4(float3(0.4, 0.1, 0.9) * eats / max(alpha, 1e-3), saturate(alpha) * end);
}
]],
}
