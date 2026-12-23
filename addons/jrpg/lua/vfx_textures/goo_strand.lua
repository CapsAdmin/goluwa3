return {
	Source = [[
// a string of slime, repeating along v: beads on a thread, lit like the lumps in goo_glob
float a = uv.y * 6.2831853;
float s = uv.x * 2.0 - 1.0 + 0.1 * sin(a * 2.0 + 0.6);
float beads = 0.5 + 0.28 * sin(a + 1.0) + 0.22 * sin(a * 3.0 + 2.6 + sin(a * 2.0)) + 0.14 * sin(a * 5.0 + 0.7);
float wide = 0.1 + 0.62 * smoothstep(0.35, 1.0, beads);
float side = s / wide;
float field = 1.0 - side * side;
float cover = smoothstep(0.0, 0.12, field);
float light = saturate(0.55 - side * 0.55);
float through = saturate(side) * saturate(side);
float wet = exp(-pow((side + 0.35) / 0.14, 2.0)) * smoothstep(0.45, 0.9, beads);
float3 color = lerp(float3(0.05, 0.2, 0.006), float3(0.2, 0.68, 0.025), light * light) + float3(0.25, 0.65, 0.04) * through + float3(0.85, 1.0, 0.6) * wet;
return float4(color * cover, cover);
]],
}
