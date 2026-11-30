local textures = import("lua/procedural/textures.lua")
textures.AddKind(
	"plastic",
	{
		wrap = true,
		defaults = {
			color = {0.72, 0.07, 0.05},
			roughness = 0.42,
			bump = 0.004,
			scuffs = 0.35,
			dirt = 0.25,
			color_dirt = {0.3, 0.26, 0.2},
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	float peel = gnoise(uv * 120.0, ivec2(120)) * 0.5 + 0.5;
	float tone = fbm(uv * 3.0, ivec2(3), 4);
	vec3 albedo = COLOR * (1.0 + tone * 0.06);
	float scratch = 0.0;

	for (int i = 0; i < 3; i++) {
		vec2 q = uv * vec2(18.0 + float(i) * 7.0, 5.0 + float(i) * 3.0) + float(i) * 11.0;
		float line = 1.0 - smoothstep(0.0, 0.025, abs(gnoise(q, ivec2(18 + i * 7, 5 + i * 3))));
		float patch_mask = smoothstep(0.55, 0.8, fbm(uv * 4.0 + float(i) * 5.0, ivec2(4), 3) * 0.5 + 0.5);
		scratch = max(scratch, line * patch_mask);
	}

	scratch *= SCUFFS;
	albedo = mix(albedo, min(albedo * 1.35 + 0.06, vec3(1.0)), scratch);
	float grime = smoothstep(0.2, 0.7, fbm(uv * 5.0 + 7.0, ivec2(5), 5) * 0.5 + 0.5) * DIRT;
	albedo = mix(albedo, COLOR_DIRT * (albedo + 0.3), grime * 0.5);
	return surface(albedo, 1.0, 0.5 + peel * 0.03 - scratch * 0.08, ROUGHNESS + scratch * 0.2 + grime * 0.25 + (1.0 - peel) * 0.04, 0.0);
}
]],
	}
)
textures.AddKind(
	"wood",
	{
		wrap = true,
		defaults = {
			rings = 26,
			color_early = {0.62, 0.43, 0.26},
			color_late = {0.42, 0.26, 0.14},
			knots = 0.25,
			grey = 0,
			color_grey = {0.55, 0.53, 0.5},
			roughness = 0.6,
			bump = 0.012,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	float warp = fbm(vec2(uv.x * 2.0, uv.y * 3.0), ivec2(2, 3), 4);
	float wave = fbm(vec2(uv.x * 6.0, uv.y * 12.0) + 3.0, ivec2(6, 12), 3);
	vec3 knot_cells = voronoi(uv * vec2(3.0, 5.0), ivec2(3, 5), 0.8);
	float knot = step(1.0 - KNOTS, knot_cells.z) * (1.0 - smoothstep(0.08, 0.2, knot_cells.x));
	float ring = fract(uv.y * RINGS + warp * 2.5 + wave * 0.35 + knot_cells.z * 3.0 * step(1.0 - KNOTS, knot_cells.z) * (1.0 - smoothstep(0.1, 0.45, knot_cells.x)) * 2.0);
	float late = smoothstep(0.55, 0.9, ring) * (1.0 - smoothstep(0.92, 1.0, ring));
	float pores = gnoise(vec2(uv.x * 8.0, uv.y * 260.0), ivec2(8, 260)) * 0.5 + 0.5;
	vec3 albedo = mix(COLOR_EARLY, COLOR_LATE, late) * (0.92 + 0.12 * pores) * (1.0 + 0.1 * fbm(uv * vec2(1.0, 4.0) + 9.0, ivec2(1, 4), 3));
	albedo = mix(albedo, COLOR_LATE * 0.45, knot * 0.85);
	float weather = GREY * (0.7 + 0.3 * (fbm(uv * vec2(3.0, 9.0) + 2.0, ivec2(3, 9), 4) * 0.5 + 0.5));
	albedo = mix(albedo, COLOR_GREY * (0.8 + 0.3 * pores) * mix(1.0, 0.75, late), weather);
	float height = 0.5 - late * 0.06 * (1.0 + GREY * 3.0) - (1.0 - pores) * 0.03 - knot * 0.05;
	return surface(albedo, 1.0, height, ROUGHNESS + late * 0.05 + GREY * 0.25 + knot * 0.1, 0.0);
}
]],
	}
)
textures.AddKind(
	"metal",
	{
		wrap = true,
		defaults = {
			color = {0.62, 0.62, 0.6},
			brushed = 1,
			roughness = 0.35,
			bump = 0.003,
			scratches = 0.4,
			stains = 0.2,
			color_stain = {0.35, 0.3, 0.25},
			knurl = 0,
			knurl_center = 0.12,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	float brush = gnoise(vec2(uv.x * 3.0, uv.y * 400.0), ivec2(3, 400)) * 0.5 + 0.5;
	float scratch = 0.0;

	for (int i = 0; i < 4; i++) {
		vec2 q = uv * vec2(9.0 + float(i) * 5.0, 9.0 + float(i) * 4.0) + float(i) * 13.0;
		float line = 1.0 - smoothstep(0.0, 0.02, abs(gnoise(q, ivec2(9 + i * 5, 9 + i * 4))));
		scratch = max(scratch, line * smoothstep(0.5, 0.75, fbm(uv * 3.0 + float(i) * 7.0, ivec2(3), 3) * 0.5 + 0.5));
	}

	scratch *= SCRATCHES;
	float stain = smoothstep(0.3, 0.75, fbm(uv * 4.0 + 5.0, ivec2(4), 5) * 0.5 + 0.5) * STAINS;
	vec3 albedo = COLOR * (1.0 + (brush - 0.5) * 0.12 * BRUSHED);
	albedo = mix(albedo, albedo * COLOR_STAIN * 1.6, stain);
	albedo = mix(albedo, min(albedo * 1.15, vec3(1.0)), scratch);
	float roughness = ROUGHNESS + (brush - 0.5) * 0.15 * BRUSHED + stain * 0.25 - scratch * 0.1;
	float height = 0.5 + (brush - 0.5) * 0.05 * BRUSHED - scratch * 0.1;

	if (KNURL > 0.0) {
		vec2 diamond = vec2(uv.x + uv.y, uv.x - uv.y) * KNURL;
		vec2 cell = abs(fract(diamond) - 0.5);
		float bump = smoothstep(0.42, 0.12, max(cell.x, cell.y));
		float r = length(uv - floor(uv + 0.5));
		float plain = smoothstep(KNURL_CENTER, KNURL_CENTER + 0.01, r);
		float groove = 1.0 - smoothstep(0.0, 0.006, abs(r - KNURL_CENTER + 0.012));
		height += (bump * 0.6 * plain - groove * 0.4) * 1.0;
		roughness += bump * plain * 0.08;
	}

	return surface(albedo, 1.0, height, roughness, 0.0);
}
]],
	}
)
textures.AddKind(
	"terrazzo",
	{
		wrap = true,
		defaults = {
			color = {0.55, 0.2, 0.15},
			color_chip = {0.92, 0.9, 0.85},
			color_chip2 = {0.75, 0.72, 0.66},
			color_chip3 = {0.25, 0.22, 0.2},
			chips = 0.55,
			small = 150,
			large = 55,
			roughness = 0.42,
			bump = 0.004,
			grime = 0.25,
			color_grime = {0.35, 0.32, 0.28},
		},
		glsl = [[
float chip_layer(vec2 uv, float cells, float fill, float seed, out float pick) {
	ivec2 period = ivec2(int(cells));
	vec2 q = uv * cells + vec2(fbm(uv * 6.0 + seed, ivec2(6), 3), fbm(uv * 6.0 + seed + 9.0, ivec2(6), 3)) * 0.35;
	vec3 cell = voronoi(q, period, 0.95);
	pick = fract(cell.z * 17.31 + seed);
	float size = mix(0.18, 0.42, fract(cell.z * 5.7 + seed * 0.3));
	float edge = size * (0.85 + 0.3 * gnoise(q * 3.0 + seed, period * 3));
	return step(1.0 - fill, cell.z) * (1.0 - smoothstep(edge - 0.04, edge, cell.x));
}

Surface surface_at(vec2 uv) {
	float tone = fbm(uv * 4.0, ivec2(4), 4);
	vec3 albedo = COLOR * (0.94 + 0.1 * tone);
	float pick_small, pick_large;
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, pick_small);
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.35, 11.0, pick_large);
	vec3 chip_small = pick_small < 0.85 ? COLOR_CHIP : (pick_small < 0.97 ? COLOR_CHIP2 : COLOR_CHIP3);
	vec3 chip_large = pick_large < 0.75 ? COLOR_CHIP : (pick_large < 0.95 ? COLOR_CHIP2 : COLOR_CHIP3);
	albedo = mix(albedo, chip_small * (0.92 + 0.12 * tone), small_chip);
	albedo = mix(albedo, chip_large * (0.9 + 0.14 * tone), large_chip);
	float chip = max(small_chip, large_chip);
	float dirt = smoothstep(0.25, 0.75, fbm(uv * 3.0 + 5.0, ivec2(3), 5) * 0.5 + 0.5) * GRIME;
	albedo = mix(albedo, albedo * COLOR_GRIME * 1.8, dirt * 0.6);
	float pits = smoothstep(0.75, 0.95, gnoise(uv * 140.0, ivec2(140)) * 0.5 + 0.5);
	return surface(albedo, 1.0, 0.5 + chip * 0.02 - pits * 0.05, ROUGHNESS - chip * 0.08 + dirt * 0.25 + pits * 0.2, 0.0);
}
]],
	}
)
textures.AddKind(
	"canvas",
	{
		wrap = true,
		defaults = {
			color = {0.86, 0.85, 0.82},
			fade = 0.3,
			stains = 0.35,
			color_stain = {0.45, 0.42, 0.36},
			roughness = 0.82,
			bump = 0.004,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	vec2 p = fract(uv);
	float warp = abs(fract(uv.x * 260.0) - 0.5);
	float weft = abs(fract(uv.y * 260.0) - 0.5);
	float weave = mix(warp, weft, step(0.5, fract(floor(uv.x * 260.0) * 0.5 + floor(uv.y * 260.0) * 0.5)));
	float tone = fbm(uv * vec2(3.0, 5.0), ivec2(3, 5), 4);
	vec3 albedo = COLOR * (0.95 + 0.08 * tone) * (0.96 + 0.06 * weave);
	float fade = smoothstep(0.2, 0.9, 1.0 - p.y + tone * 0.3) * FADE;
	albedo = mix(albedo, vec3(dot(albedo, vec3(0.33))) * 1.15, fade * 0.6);
	float runs = smoothstep(0.55, 0.85, fbm(vec2(uv.x * 14.0, uv.y * 2.0) + 7.0, ivec2(14, 2), 4) * 0.5 + 0.5);
	float blotch = smoothstep(0.62, 0.8, fbm(uv * 6.0 + 3.0, ivec2(6), 5) * 0.5 + 0.5);
	float stain = max(runs * smoothstep(0.3, 1.0, p.y), blotch) * STAINS;
	albedo = mix(albedo, albedo * COLOR_STAIN * 1.4, stain);
	float seam = 1.0 - smoothstep(0.004, 0.012, min(p.x, 1.0 - p.x));
	float hem = smoothstep(0.955, 0.965, p.y) * (1.0 - smoothstep(0.985, 0.995, p.y));
	albedo *= 1.0 - (seam + hem) * 0.18;
	float height = 0.5 + weave * 0.15 - seam * 0.2 + hem * 0.1;
	return surface(albedo, 1.0, height, ROUGHNESS + stain * 0.1 - seam * 0.1, 0.0);
}
]],
	}
)
return textures
