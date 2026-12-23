return {
	Size = 1024,
	Source = [[
float crack_hash(float n) {
	return frac(sin(n * 91.3458) * 47453.5453);
}

float crack_noise(float2 p) {
	float2 i = floor(p);
	float2 f = frac(p);
	f = f * f * (3.0 - 2.0 * f);
	float n = i.x + i.y * 57.0;
	return lerp(lerp(crack_hash(n), crack_hash(n + 1.0), f.x), lerp(crack_hash(n + 57.0), crack_hash(n + 58.0), f.x), f.y);
}

float4 shade(float2 uv, float3 _cube_dir) {
	float2 p = uv * 2.0 - 1.0;
	float r = length(p);
	float2 bent = p + (float2(crack_noise(p * 7.0), crack_noise(p * 7.0 + 31.0)) - 0.5) * 0.16 + (float2(crack_noise(p * 23.0), crack_noise(p * 23.0 + 9.0)) - 0.5) * 0.05;
	float a = atan2(bent.y, bent.x) / 6.2831853 + 0.5;
	float br = length(bent);
	float v = 0.0;
	float halo = 0.0;

	for (int i = 0; i < 3; i++) {
		float arms = 7.0 + float(i) * 6.0;
		float cell = floor(a * arms);
		float shift = (crack_hash(cell + float(i) * 40.0) - 0.5) * 0.7;
		float reach = 0.45 + 0.5 * crack_hash(cell + 7.0 + float(i) * 13.0) - float(i) * 0.08;
		float from = i == 0 ? 0.0 : 0.16 + 0.3 * crack_hash(cell + 77.0 + float(i));
		float across = abs(frac(a * arms) - 0.5 - shift * 0.5) / arms * 6.2831853 * max(br, 0.02);
		float left = saturate(1.0 - br / reach);
		float width = (0.003 + 0.011 * left) * (i == 0 ? 1.0 : 0.6);
		float on = step(from, br);
		v = max(v, (1.0 - smoothstep(width * 0.4, width, across)) * smoothstep(0.0, 0.12, left) * on);
		halo += exp(-across * across / (width * width * 12.0)) * left * on * 0.12;
	}

	v = saturate(v + halo + exp(-r * r * 60.0) * 0.5) * (1.0 - smoothstep(0.9, 1.0, r));
	return float4(float3(v), v);
}
]],
}
