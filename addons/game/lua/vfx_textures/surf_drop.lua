-- a single drop: solid in the middle with a soft rim, so that it stays crisp when small
return {
	Source = [[
float r = length(uv * 2.0 - 1.0);
return float4(float3(1.0), 1.0 - smoothstep(0.55, 1.0, r));
]],
}
