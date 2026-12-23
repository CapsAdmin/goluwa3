return {
	Columns = 4,
	Rows = 4,
	TileSize = 128,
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

float glob_field(float2 p, float turn) {
	float a = atan2(p.y, p.x);
	float radius = 0.7 + 0.1 * sin(a * 2.0 + 1.0) * sin(turn) + 0.07 * sin(a * 3.0 + 0.5) * cos(turn) + 0.05 * sin(a * 5.0) * sin(turn * 2.0 + 1.0) + 0.03 * sin(a * 8.0 + 2.0) * cos(turn * 2.0);
	return 1.0 - dot(p, p) / (radius * radius);
}

// a lump of water that wobbles, the frames repeat
float4 flipbook_frame(float2 local, float phase, float frame) {
	float turn = frame / 16.0 * 6.2831853;
	float2 p = local * 2.0 - 1.0;
	float e = 0.02;
	float field = glob_field(p, turn);
	float2 slope = (float2(glob_field(p + float2(e, 0.0), turn), glob_field(p + float2(0.0, e), turn)) - field) / e * 0.55;
	return water_shade(field * 0.9, slope * 1.3);
}
]],
}
