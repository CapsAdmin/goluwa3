local textures = import("goluwa/render3d/procedural/textures.lua")
textures.AddKind(
	"blade_alloy",
	{
		wrap = true,
		defaults = {
			color = {0.62, 0.64, 0.68},
			color_deep = {0.2, 0.22, 0.26},
			roughness = 0.24,
			brushed = 1,
			panels = 0,
			circuits = 0,
			scratches = 0.35,
			heat = 0,
			bump = 0.0025,
		},
		glsl = [[
float2 panel_at(float2 uv, float cells, float seed) {
	float row = floor(uv.y * cells);
	float shift = rand(int(row) + 7, int(seed)) * 3.0;
	float split = 1.0 + floor(rand(int(row) + 91, int(seed)) * 3.0);
	float x = uv.x * split + shift;
	float2 cell = float2(frac(x), frac(uv.y * cells));
	float2 edge = min(cell, 1.0 - cell) / float2(split, cells);
	// one corner of each plate is cut off
	float2 corner = float2(cell.x / split, (1.0 - cell.y) / cells);
	float cut = (corner.x + corner.y) - 0.045;
	float d = min(min(edge.x, edge.y), cut * 0.7071);
	return float2(d, hash1(int2(wrap(int2(int(floor(x)), int(row)), int2(int(split), int(cells))) + int2(int(row) * 13, int(seed)))));
}

float circuit_at(float2 uv, float cells, float seed) {
	float2 p = uv * cells;
	int2 c = int2(floor(p));
	float2 f = frac(p) - 0.5;
	int2 w = wrap(c, int2(int(cells)));
	float pick = hash1(w + int2(int(seed), 3));
	float line = 9.0;

	if (pick < 0.42) line = abs(f.y);
	else if (pick < 0.62) line = abs(f.x + f.y) * 0.7071;
	else if (pick < 0.8) line = max(abs(f.y), -f.x - 0.02);
	else if (pick < 0.88) line = abs(length(f) - 0.2);

	return 1.0 - smoothstep(0.05, 0.09, line);
}

Surface surface_at(float2 uv) {
	float brush = gnoise(float2(uv.x * 4.0, uv.y * 420.0), int2(4, 420)) * 0.5 + 0.5;
	float brush2 = gnoise(float2(uv.x * 9.0 + 3.0, uv.y * 160.0), int2(9, 160)) * 0.5 + 0.5;
	float tone = fbm(uv * 5.0, int2(5), 4);
	float3 albedo = COLOR * (1.0 + ((brush - 0.5) * 0.16 + (brush2 - 0.5) * 0.1) * BRUSHED + tone * 0.05);
	float roughness = ROUGHNESS + ((brush - 0.5) * 0.14 + (brush2 - 0.5) * 0.08) * BRUSHED + tone * 0.04;
	float height = 0.5 + (brush - 0.5) * 0.05 * BRUSHED;

	if (PANELS > 0.0) {
		float2 large = panel_at(uv, 3.0, 5.0);
		float2 small = panel_at(uv + 0.13, 9.0, 17.0);
		float use_small = step(0.62, large.y);
		float groove = 1.0 - smoothstep(0.0015, 0.0042, large.x);
		groove = max(groove, (1.0 - smoothstep(0.0008, 0.0024, small.x)) * use_small);
		albedo = lerp(albedo, COLOR_DEEP, (0.25 + 0.5 * step(0.5, frac(large.y * 7.3))) * 0.55 * PANELS);
		roughness += (frac(large.y * 11.7) - 0.4) * 0.2 * PANELS;
		roughness += (frac(small.y * 5.1) - 0.5) * 0.12 * use_small * PANELS;
		// light catches the rims next to the grooves, where the paint has worn off
		float rim = smoothstep(0.0042, 0.006, large.x) * (1.0 - smoothstep(0.006, 0.012, large.x));
		float wear = rim * smoothstep(0.0, 0.5, fbm(uv * 24.0, int2(24), 3) + 0.15);
		albedo = lerp(albedo, COLOR * 1.7 + 0.12, wear * 0.7 * PANELS);
		albedo = lerp(albedo, albedo * 0.12, groove * PANELS);
		roughness = lerp(roughness, 0.8, groove * PANELS);
		height -= groove * 0.42 * PANELS;
		float2 q = frac(uv * float2(12.0, 12.0)) - 0.5;
		float bolt = (1.0 - smoothstep(0.075, 0.095, length(q))) * step(0.9, hash1(wrap(int2(floor(uv * 12.0)), int2(12)) + int2(41, 5)));
		height += bolt * 0.2 * PANELS;
		albedo = lerp(albedo, COLOR * 1.5, bolt * 0.6 * PANELS);
	}

	if (CIRCUITS > 0.0) {
		float mask = smoothstep(0.05, 0.25, fbm(uv * 4.0 + 9.0, int2(4), 3));
		float line = max(circuit_at(uv, 26.0, 3.0), circuit_at(uv, 52.0, 9.0) * 0.6) * mask * CIRCUITS;
		albedo = lerp(albedo, COLOR_DEEP, line * 0.85);
		roughness += line * 0.25;
		height -= line * 0.22;
	}

	float scratch = 0.0;

	for (int i = 0; i < 4; i++) {
		float2 q = uv * float2(5.0 + float(i) * 3.0, 16.0 + float(i) * 6.0) + float(i) * 13.0;
		float line = 1.0 - smoothstep(0.0, 0.018, abs(gnoise(q, int2(5 + i * 3, 16 + i * 6))));
		scratch = max(scratch, line * smoothstep(0.5, 0.75, fbm(uv * 3.0 + float(i) * 7.0, int2(3), 3) * 0.5 + 0.5));
	}

	scratch *= SCRATCHES;
	albedo = lerp(albedo, min(albedo * 1.3 + 0.03, float3(1.0)), scratch);
	roughness += scratch * 0.12;
	height -= scratch * 0.06;

	if (HEAT > 0.0) {
		float phase = fbm(uv * 3.0 + 3.0, int2(3), 4) * 3.0 + uv.x * TAU;
		float3 sheen = 0.5 + 0.5 * cos(phase + float3(0.0, 2.1, 4.2));
		albedo = lerp(albedo, albedo * (0.55 + sheen), HEAT);
	}

	return surface(saturate(albedo), 1.0, height, clamp(roughness, 0.05, 1.0), 0.0);
}
]],
	}
)
textures.AddKind(
	"blade_grip",
	{
		wrap = true,
		defaults = {
			color = {0.035, 0.037, 0.042},
			color_cord = {0.09, 0.095, 0.11},
			wraps = 14,
			roughness = 0.55,
			bump = 0.006,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 p = float2(uv.x + uv.y * 0.5, uv.x - uv.y * 0.5) * WRAPS;
	float2 f = abs(frac(p) - 0.5);
	float over = frac((floor(p.x) + floor(p.y)) * 0.5) * 2.0;
	float band = lerp(f.x, f.y, over);
	float round_band = sqrt(saturate(1.0 - band * band * 4.0));
	float thread = gnoise(float2((over > 0.5 ? p.x : p.y) * 6.0, band * 30.0)) * 0.5 + 0.5;
	float3 albedo = lerp(COLOR, COLOR_CORD, round_band * (0.6 + 0.4 * thread));
	return surface(albedo, 1.0, 0.3 + round_band * 0.5 + thread * 0.06, ROUGHNESS + (1.0 - round_band) * 0.3, 0.0);
}
]],
	}
)
return textures
