return {
	Source = [[
// a jet of water, repeating along v: it swells and thins, clear inside with bright edges
float a = uv.y * 6.2831853;
float s = uv.x * 2.0 - 1.0 + 0.12 * sin(a * 2.0 + 0.6);
float swell = 0.5 + 0.26 * sin(a + 1.0) + 0.2 * sin(a * 3.0 + 2.6 + sin(a * 2.0)) + 0.1 * sin(a * 5.0 + 0.7);
float wide = 0.12 + 0.6 * smoothstep(0.2, 1.0, swell);
float side = s / wide;
float cover = 1.0 - smoothstep(0.8, 1.0, abs(side));
float edge = pow(saturate(abs(side)), 3.0);
float glint = exp(-pow((side + 0.4) / 0.13, 2.0)) * smoothstep(0.35, 0.8, swell);
float3 color = float3(0.03, 0.12, 0.22) + float3(0.2, 0.5, 0.7) * edge + float3(0.85, 1.0, 1.0) * glint;
return float4(color * cover, cover);
]],
}
