return {
	Columns = 4,
	Rows = 4,
	TileSize = 128,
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

float glob_field(float2 p, float turn) {
	float a = atan2(p.y, p.x);
	float radius = 0.7 + 0.1 * sin(a * 2.0 + 1.0) * sin(turn) + 0.07 * sin(a * 3.0 + 0.5) * cos(turn) + 0.04 * sin(a * 5.0) * sin(turn * 2.0 + 1.0);
	return 1.0 - dot(p, p) / (radius * radius);
}

// a lump of slime that wobbles, the frames repeat
float4 flipbook_frame(float2 local, float phase, float frame) {
	float turn = frame / 16.0 * 6.2831853;
	float2 p = local * 2.0 - 1.0;
	float e = 0.02;
	float field = glob_field(p, turn);
	float2 slope = (float2(glob_field(p + float2(e, 0.0), turn), glob_field(p + float2(0.0, e), turn)) - field) / e * 0.55;
	return goo_shade(field * 0.9, slope);
}
]],
}
