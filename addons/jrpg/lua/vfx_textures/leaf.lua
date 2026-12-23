return {
	Size = 256,
	Source = [[
// a small leaf, its stalk at v = 0. Alpha is how long a part of it lasts when it is worn away: the veins longest
float4 shade(float2 uv, float3 _cube_dir) {
	float x = (uv.x * 2.0 - 1.0) - 0.08 * sin(uv.y * 3.0);
	float ax = abs(x);
	float along = saturate((uv.y - 0.14) / 0.84);
	float wide = 0.86 * pow(sin(3.14159 * pow(along, 0.72)), 0.85);
	wide -= 0.05 * abs(frac(along * 13.0 - ax * 1.5) - 0.5);
	float blade = smoothstep(0.0, 0.04, wide - ax) * step(0.14, uv.y);
	float stalk = 1.0 - smoothstep(0.03, 0.06, ax);
	stalk *= step(uv.y, 0.9);
	float rib = abs(frac((along - ax * 0.35) * 7.0 + (x > 0.0 ? 0.5 : 0.0)) - 0.5);
	float vein = max(stalk, (1.0 - smoothstep(0.02, 0.09, rib)) * 0.7 * step(0.14, uv.y));
	float mottle = value_noise3(float3(uv * 9.0, 3.0)) * 0.6 + value_noise3(float3(uv * 30.0, 8.0)) * 0.4;
	float3 color = lerp(float3(0.13, 0.27, 0.045), float3(0.36, 0.48, 0.10), mottle);
	color = lerp(color, float3(0.55, 0.45, 0.12), smoothstep(0.55, 0.95, ax / max(wide, 0.05)) * mottle * 0.8);
	color = lerp(color, float3(0.52, 0.60, 0.24), vein * 0.6);
	float lasts = 0.5 + 0.3 * vein + 0.3 * (mottle - 0.5);
	return float4(color, max(blade * saturate(lasts), stalk * 0.95));
}
]],
}
