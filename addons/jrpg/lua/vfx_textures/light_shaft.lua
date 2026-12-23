return {
	Size = 512,
	Source = [[
// a shaft of light along u, from where it lands (0) up to where it is lost (1)
float4 shade(float2 uv, float3 _cube_dir) {
	float across = abs(uv.y * 2.0 - 1.0);
	float strands = value_noise3(float3(uv.y * 9.0, uv.x * 0.35, 3.0)) * 0.6 + value_noise3(float3(uv.y * 27.0, uv.x * 0.6, 8.0)) * 0.4;
	float v = pow(saturate(1.0 - across), 1.6) * (0.35 + 0.9 * strands * strands);
	v *= smoothstep(0.0, 0.3, uv.x) * pow(1.0 - uv.x, 0.8);
	return float4(float3(v), v);
}
]],
}
