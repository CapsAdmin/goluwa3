-- a clump of thrown water: drops of many sizes, thick in the middle and ragged at the rim
return {
	Source = [[
float2 p = uv * 2.0 - 1.0;
float cover = 0.0;

for (int i = 0; i < 160; i++) {
	float3 a = frac(sin(float3(i) * float3(12.9898, 78.233, 37.719) + float3(1.3, 4.1, 7.7)) * 43758.5453);
	float3 b = frac(sin(float3(i) * float3(93.989, 67.345, 24.113) + float3(2.9, 8.3, 5.1)) * 24634.6345);
	float angle = a.x * 6.2831853;
	float2 centre = float2(cos(angle), sin(angle)) * pow(a.y, 0.8) * 0.85;
	float radius = lerp(0.008, 0.05, b.x * b.x * b.x);
	float drop = 1.0 - smoothstep(radius * 0.5, radius, length(p - centre));
	cover = max(cover, drop * lerp(0.5, 1.0, b.y));
}

float r = length(p);
float haze = 0.22 * exp(-r * r * 4.0);
float v = clamp(cover + haze, 0.0, 1.0) * (1.0 - smoothstep(0.8, 1.0, r));
return float4(float3(1.0), v);
]],
}
