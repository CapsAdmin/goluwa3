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
	return surface(albedo, 1.0, 0.5 + (brush - 0.5) * 0.05 * BRUSHED - scratch * 0.1, roughness, 0.0);
}
]],
	}
)
return textures
