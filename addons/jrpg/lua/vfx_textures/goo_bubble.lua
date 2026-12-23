return {
	Columns = 8,
	Rows = 4,
	TileSize = 128,
	Source = [[
// a bubble that swells, trembles and pops into a ring of spray
float4 flipbook_frame(float2 local, float phase, float frame) {
	float k = frame / 31.0;
	float2 p = local * 2.0 - 1.0;
	float pop = smoothstep(0.82, 1.0, k);
	float a = atan2(p.y, p.x);
	float radius = 0.72 * (1.0 - pow(1.0 - saturate(k / 0.8), 2.5)) + 0.03 * sin(a * 2.0 + k * 30.0) + pop * 0.2;
	float r = length(p) / max(radius, 0.02);
	float skin = (1.0 - smoothstep(0.96, 1.0, r)) * (1.0 - step(0.82, k));
	float rim = pow(saturate(r), 5.0) * skin;
	float glint = exp(-dot(p / radius - float2(-0.38, 0.45), p / radius - float2(-0.38, 0.45)) * 40.0) * skin;
	float far = exp(-dot(p / radius - float2(0.4, -0.45), p / radius - float2(0.4, -0.45)) * 14.0) * skin;
	float beads = smoothstep(0.1, 0.8, sin(a * 11.0 + 2.0 * sin(a * 3.0))) * exp(-abs(r - 1.0) * 14.0) * step(0.82, k) * (1.0 - pop);
	float3 color = float3(0.1, 0.36, 0.015) * skin + float3(0.3, 0.85, 0.05) * (rim + far * 0.5) + float3(0.9, 1.0, 0.7) * glint * 1.6 + float3(0.4, 1.0, 0.1) * beads;
	return float4(color, saturate(skin * 0.4 + rim * 0.5 + glint + beads));
}
]],
}
