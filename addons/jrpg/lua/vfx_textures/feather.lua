return {
	Size = 512,
	Source = [[
float line(float d, float w) {
	return 1.0 - smoothstep(0.0, w, abs(d));
}

// the quill at v = 0. Alpha is how long a part of it lasts when it is worn away: the spine longest, then the vane from
// the middle out along its barbs
float4 shade(float2 uv, float3 _cube_dir) {
	float2 p = float2(uv.x * 2.0 - 1.0, uv.y);
	float bend = 0.10 * sin(p.y * 2.6 + 0.3) - 0.05;
	float x = p.x - bend;
	float side = x > 0.0 ? 1.0 : -1.0;
	float ax = abs(x);
	// barbs leave the spine at an angle and curve up to the tip
	float barb = p.y - ax * (0.16 + 0.10 * ax);
	float along = saturate((barb - 0.13) / 0.8);
	float wide = pow(sin(3.14159 * pow(along, 0.62)), 0.7) * (side > 0.0 ? 0.74 : 0.56);
	wide *= along < 1.0 && barb > 0.13 ? 1.0 : 0.0;
	// a few places where the vane has come apart
	float clump = value_noise3(float3(barb * 15.0, side * 3.0, 2.0));
	float slit = smoothstep(0.70, 0.80, value_noise3(float3(barb * 34.0, side * 7.0, 9.0))) * smoothstep(0.35, 0.8, ax / max(wide, 0.01));
	float ragged = wide * (0.90 + 0.10 * clump + 0.05 * (value_noise3(float3(barb * 90.0, side, 4.0)) - 0.5)) - slit * wide * 0.4;
	float vane = smoothstep(0.0, 0.05, ragged - ax);
	// down by the quill: loose threads instead of a closed vane
	float loose = 1.0 - smoothstep(0.16, 0.34, barb);
	float threads = smoothstep(0.35, 0.6, value_noise3(float3(barb * 70.0 + ax * 6.0, side * 5.0 + ax * 3.0, 1.0)));
	vane *= lerp(1.0, threads, loose * smoothstep(0.05, 0.3, ax));
	float spine = line(x, 0.05 - 0.036 * p.y) * step(p.y, 0.96) * step(0.01, p.y);
	float fine = value_noise3(float3(barb * 170.0, side * 9.0, 7.0));
	float body = 0.90 + 0.10 * fine - 0.13 * exp(-ax * 16.0) * (1.0 - spine) - 0.10 * smoothstep(0.55, 0.45, clump);
	float lasts = 0.52 + 0.30 * (1.0 - ax) * (0.4 + 0.6 * along) + 0.17 * (fine - 0.5);
	float alpha = max(vane * saturate(lasts), spine);
	return float4(lerp(float3(body), float3(1.0, 0.97, 0.90), spine * 0.8), alpha);
}
]],
}
