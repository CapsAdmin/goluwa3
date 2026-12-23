return {
	Size = 512,
	Source = [[
// a thin ring of light with a soft one around it
float2 p = uv * 2.0 - 1.0;
float r = length(p);
float a = atan2(p.y, p.x);
float d = r - 0.72;
float v = exp(-d * d * 9000.0) + exp(-abs(d) * 26.0) * 0.22;
v *= 0.75 + 0.25 * sin(a * 2.0 + 0.7);
v *= 1.0 - smoothstep(0.85, 1.0, r);
return float4(float3(v), v);
]],
}
