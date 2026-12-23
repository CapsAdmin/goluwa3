return {
	Source = [[
// a rope of fire, repeating along v: it swells into white hot clumps and thins to frayed red threads between them
float a = uv.y * 6.2831853;
float s = uv.x * 2.0 - 1.0;
float swell = 0.5 + 0.24 * sin(a + 1.0) + 0.2 * sin(a * 3.0 + 2.6 + sin(a * 2.0)) + 0.14 * sin(a * 7.0 + 0.7 + 2.0 * sin(a * 2.0));
swell = smoothstep(0.35, 0.95, swell);
float bend = 0.16 * sin(a * 2.0 + 0.4 + sin(a)) + 0.09 * sin(a * 7.0 + 2.0 + sin(a * 3.0)) + 0.045 * sin(a * 17.0 + 1.3 + 2.0 * sin(a * 5.0));
float fray = 0.5 + 0.5 * sin(a * 23.0 + s * 9.0 + 3.0 * sin(a * 4.0));
float d = abs(s + bend);
float side = 1.0 - smoothstep(0.6, 1.0, abs(s));
float width = 0.035 + swell * swell * 0.3;
float line = exp(-pow(d / width, 1.5)) * (0.3 + 0.7 * swell);
float split = abs(s + bend * -1.4 + 0.22 * sin(a * 5.0 + 1.0));
float second = exp(-pow(split / 0.05, 1.6)) * 0.32 * (0.4 + 0.6 * fray);
float glow = exp(-d * 4.0) * (0.08 + 0.3 * swell);
float heat = (line * (0.75 + 0.25 * fray) + second + glow) * side;
float3 color = lerp(float3(0.55, 0.035, 0.022), float3(1.0, 0.17, 0.06), smoothstep(0.08, 0.5, heat));
color = lerp(color, float3(1.0, 0.62, 0.26), smoothstep(0.5, 1.05, heat));
return float4(color * heat, heat);
]],
}
