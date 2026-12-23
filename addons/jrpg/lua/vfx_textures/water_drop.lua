return {
	Columns = 2,
	Rows = 2,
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

float drop_field(float2 p, float frame) {
	float y = p.y * 0.5 + 0.5;
	// the heavy end is the one that goes first
	float wide = y > 0.72 ? sqrt(max(1.0 - pow((y - 0.72) / 0.25, 2.0), 0.0)) : pow(y / 0.72, 1.2 + frame * 0.5);
	wide = wide * 0.75 + 0.02;
	return y > 0.97 || y < 0.02 ? -1.0 : 1.0 - p.x * p.x / (wide * wide);
}

// drops, another one in every frame
float4 flipbook_frame(float2 local, float phase, float frame) {
	float2 at = local * 2.0 - 1.0;
	at.x += (1.0 - local.y) * 0.12 * sin(local.y * 5.0 + frame * 2.0);
	float field = drop_field(at, frame);
	float2 slope = (float2(drop_field(at + float2(0.02, 0.0), frame), drop_field(at + float2(0.0, 0.02), frame)) - field) / 0.02 * 0.4;
	return water_shade(field * 0.7, clamp(slope, -3.0, 3.0));
}
]],
}
