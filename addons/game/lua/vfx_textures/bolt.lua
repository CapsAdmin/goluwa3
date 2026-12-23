return {
	Size = 64,
	Source = [[
// a stretch of a glowing channel along u, even from end to end so that stretches join
float across = abs(uv.y * 2.0 - 1.0);
float v = smoothstep(0.75, 0.2, across) + exp(-across * across * 7.0) * 0.35 * (1.0 - across);
return float4(float3(v), v);
]],
}
