return {
	Size = 256,
	Float = true,
	Source = [[
// thick close to the hit and drawn out to a point
float width = smoothstep(0.0, 0.16, uv.x) * pow(saturate(1.0 - uv.x), 0.8);
float across = abs(uv.y * 2.0 - 1.0) / max(width, 1e-3);
float v = exp(-across * across * 5.0) * smoothstep(0.0, 0.1, uv.x) * smoothstep(1.0, 0.7, uv.x) * (1.0 - smoothstep(0.85, 1.0, abs(uv.y * 2.0 - 1.0)));
return float4(float3(v), v);
]],
}
