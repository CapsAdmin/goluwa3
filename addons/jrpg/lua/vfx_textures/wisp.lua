return {
	Source = [[
// a strand of moving air, repeating along v: soft threads that run together and apart
float a = uv.y * 6.2831853;
float s = uv.x * 2.0 - 1.0;
float bend = 0.12 * sin(a + 0.4);
float main_shown = 0.65 + 0.35 * sin(a + 2.0);
float up_shown = 0.5 + 0.5 * sin(a * 2.0 + 4.1);
float low_shown = 0.5 + 0.5 * sin(a + 5.6);
float heat = exp(-pow(abs(s - bend) / (0.1 + 0.07 * main_shown), 1.7)) * main_shown;
heat += exp(-pow(abs(s - bend - 0.3 - 0.14 * sin(a + 1.9)) / 0.08, 1.7)) * up_shown * 0.45;
heat += exp(-pow(abs(s - bend + 0.34 + 0.12 * sin(a + 3.4)) / 0.07, 1.7)) * low_shown * 0.35;
heat += exp(-abs(s - bend) * 3.5) * 0.06;
heat *= 1.0 - smoothstep(0.7, 1.0, abs(s));
return float4(float3(heat), heat);
]],
}
