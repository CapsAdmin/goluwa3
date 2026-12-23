return {
	Columns = 2,
	Rows = 2,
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
	return goo_shade(field * 0.7, clamp(slope, -3.0, 3.0));
}
]],
}
