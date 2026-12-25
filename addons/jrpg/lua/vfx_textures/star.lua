return {
	Size = 512,
	-- it is drawn so bright that the last steps of 8 bits show as rings and a hard edge
	Float = true,
	Source = [[
float2 p = uv * 2.0 - 1.0;
float r = length(p);
float v = exp(-r * r * 60.0) * 0.9 + exp(-r * 9.0) * 0.35;
v += exp(-abs(p.y) * 95.0) * exp(-abs(p.x) * 2.6) * 1.0;
v += exp(-abs(p.x) * 150.0) * exp(-abs(p.y) * 5.5) * 0.7;
float2 q = float2(p.x + p.y, p.x - p.y) * 0.7071;
v += exp(-abs(q.x) * 190.0) * exp(-abs(q.y) * 9.0) * 0.35;
v += exp(-abs(q.y) * 190.0) * exp(-abs(q.x) * 9.0) * 0.35;
// runs out over the whole radius, a late end shows as an edge
float window = saturate(1.0 - r * r);
v = saturate(v) * window * window;
return float4(float3(v), v);
]],
}
