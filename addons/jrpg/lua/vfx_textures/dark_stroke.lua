return {
	Source = [[
// a root, repeating along v: black, frayed at both sides and thin in places, with a thread of light in some of it
float s = uv.x * 2.0 - 1.0;
float v = uv.y * 6.2831853;
float wander = sin(v * 3.0 + 1.0) * 0.16 + sin(v * 7.0 + 4.0) * 0.1 + sin(v * 17.0) * 0.05;
float grain = frac(sin(dot(floor(float2(s * 18.0, uv.y * 210.0)), float2(12.99, 78.23))) * 43758.55);
float fray = sin(v * 23.0 + s * 4.0) * 0.07 + sin(v * 47.0 + 2.0 - s * 7.0) * 0.06 + (grain - 0.5) * 0.25;
float wide = 0.3 + 0.16 * sin(v * 5.0 + 2.0) + fray;
float d = abs(s - wander);
float ink = 1.0 - smoothstep(wide - 0.06, wide, d);
float thread = exp(-abs(s - wander - 0.12 * sin(v * 11.0)) * 24.0) * smoothstep(0.1, 0.8, sin(v * 4.0 + 1.0) * sin(v * 9.0));
return float4(float3(0.36, 0.09, 0.85) * thread, ink);
]],
}
