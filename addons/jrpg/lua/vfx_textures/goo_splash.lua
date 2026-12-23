return {
	Columns = 8,
	Rows = 8,
	TileSize = 256,
	Source = [[
// slime lit from the upper left: dark where it is thick, bright green where light comes through its thin rim, and wet
float4 goo_shade(float field, float2 slope) {
	float cover = smoothstep(0.0, 0.05, field);
	float thick = 1.0 - exp(-max(field, 0.0) * 2.2);
	float3 normal = normalize(float3(-slope * (1.0 - thick * 0.6), 1.1));
	float light = saturate(dot(normal, normalize(float3(-0.45, 0.7, 0.55))));
	float through = saturate(dot(normal, normalize(float3(0.5, -0.75, 0.35))));
	float wet = pow(saturate(dot(normal, normalize(float3(-0.3, 0.5, 0.95)))), 60.0);
	float3 color = lerp(float3(0.05, 0.2, 0.006), float3(0.2, 0.68, 0.025), light * light);
	color += float3(0.32, 0.8, 0.05) * through * through * 0.75;
	color *= 0.55 + 0.45 * smoothstep(0.0, 0.25, field);
	color += float3(0.85, 1.0, 0.6) * wet * 1.5;
	return float4(color, cover * 0.96);
}

float splash_ball(float2 p, float2 at, float radius) {
	float2 d = p - at;
	return radius * radius / max(dot(d, d), 1e-4);
}

float splash_field(float2 p, float k) {
	float out_ = 1.0 - pow(1.0 - k, 5.0);
	float left = 1.0 - smoothstep(0.45, 1.0, k);
	float sum = splash_ball(p, float2(0.0), 0.2 * (1.0 - smoothstep(0.02, 0.4, k)));

	for (int i = 0; i < 14; i++) {
		float n = float(i);
		float a = n * 0.449 + 0.5 * sin(n * 5.3);
		float2 way = float2(cos(a), sin(a));
		float reach = (0.25 + 0.55 * frac(n * 0.618 + 0.2)) * out_;
		float size = (0.03 + 0.055 * pow(frac(n * 0.381 + 0.6), 2.0)) * left;
		float2 bend = float2(-way.y, way.x) * 0.12 * sin(n * 3.1) * out_;
		sum += splash_ball(p, way * reach + bend, size);
		// the neck behind it thins out until it snaps
		float neck = 1.0 - smoothstep(0.05, 0.4, k + 0.2 * frac(n * 0.77));
		sum += splash_ball(p, way * reach * 0.68 + bend * 0.6, size * 0.75 * neck);
		sum += splash_ball(p, way * reach * 0.4 + bend * 0.2, size * 0.85 * neck);
	}

	return sum - 1.0;
}

// a blob that bursts into arms, whose necks snap and leave drops
float4 flipbook_frame(float2 local, float phase, float frame) {
	float k = frame / 63.0;
	float2 p = local * 2.0 - 1.0;
	p += (float2(value_noise3(float3(p * 3.0, k * 2.0)), value_noise3(float3(p * 3.0 + 9.0, k * 2.0))) - 0.5) * 0.3;
	float e = 0.012;
	float field = splash_field(p, k);
	float2 slope = float2(splash_field(p + float2(e, 0.0), k), splash_field(p + float2(0.0, e), k)) - field;
	// a ball gets steeper without end towards its middle
	slope = slope / e / (1.0 + field) / (1.0 + field) * 0.32;
	return goo_shade(field * 0.6, slope);
}
]],
}
