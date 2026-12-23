return {
	Columns = 8,
	Rows = 8,
	TileSize = 256,
	Source = [[
// water lit from the upper left: clear and deep in the middle, bright where it bends the light at its rim, and wet
float4 water_shade(float field, float2 slope) {
	float cover = smoothstep(0.0, 0.05, field);
	float rim = exp(-max(field, 0.0) * 5.0);
	float3 normal = normalize(float3(-slope, 1.1));
	float through = saturate(dot(normal, normalize(float3(0.5, -0.75, 0.35))));
	float glint = pow(saturate(dot(normal, normalize(float3(-0.35, 0.55, 0.9)))), 50.0);
	float3 color = float3(0.02, 0.10, 0.2) + float3(0.16, 0.42, 0.62) * (through * through * 0.9 + rim * 0.6);
	float white = saturate(glint * 1.6);
	color += float3(0.9, 1.0, 1.0) * white;
	return float4(color, cover * max(lerp(0.4, 0.75, rim), white));
}

float splash_ball(float2 p, float2 at, float radius) {
	float2 d = p - at;
	return radius * radius / max(dot(d, d), 1e-4);
}

float splash_field(float2 p, float k) {
	float out_ = 1.0 - pow(1.0 - k, 5.0);
	float left = 1.0 - smoothstep(0.45, 1.0, k);
	float sum = splash_ball(p, float2(0.0), 0.17 * (1.0 - smoothstep(0.02, 0.3, k)));

	for (int i = 0; i < 22; i++) {
		float n = float(i);
		float a = n * 0.2856 + 0.4 * sin(n * 5.3);
		float2 way = float2(cos(a), sin(a));
		float reach = (0.25 + 0.55 * frac(n * 0.618 + 0.2)) * out_;
		float size = (0.016 + 0.045 * pow(frac(n * 0.381 + 0.6), 2.0)) * left;
		float2 bend = float2(-way.y, way.x) * 0.12 * sin(n * 3.1) * out_;
		sum += splash_ball(p, way * reach + bend, size);
		// the neck behind it thins out until it snaps
		float neck = 1.0 - smoothstep(0.05, 0.4, k + 0.2 * frac(n * 0.77));
		sum += splash_ball(p, way * reach * 0.68 + bend * 0.6, size * 0.75 * neck);
		sum += splash_ball(p, way * reach * 0.4 + bend * 0.2, size * 0.85 * neck);
	}

	return sum - 1.0;
}

// water that bursts into arms, whose necks snap and leave drops
float4 flipbook_frame(float2 local, float phase, float frame) {
	float k = frame / 63.0;
	float2 p = local * 2.0 - 1.0;
	p += (float2(value_noise3(float3(p * 3.0, k * 2.0)), value_noise3(float3(p * 3.0 + 9.0, k * 2.0))) - 0.5) * 0.3;
	float e = 0.012;
	float field = splash_field(p, k);
	float2 slope = float2(splash_field(p + float2(e, 0.0), k), splash_field(p + float2(0.0, e), k)) - field;
	// a ball gets steeper without end towards its middle
	slope = slope / e / (1.0 + field) / (1.0 + field) * 0.32;
	return water_shade(field * 0.6, slope * 1.2);
}
]],
}
