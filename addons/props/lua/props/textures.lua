local textures = import("goluwa/render3d/procedural/textures.lua")
local CHIPS = [[
float chip_layer(vec2 uv, float cells, float fill, float seed, float scale, out float pick) {
	ivec2 period = ivec2(int(cells));
	vec2 q = uv * cells + vec2(fbm(uv * 6.0 + seed, ivec2(6), 3), fbm(uv * 6.0 + seed + 9.0, ivec2(6), 3)) * 0.35;
	vec3 cell = voronoi(q, period, 0.95);
	pick = fract(cell.z * 17.31 + seed);
	float size = mix(0.18, 0.42, fract(cell.z * 5.7 + seed * 0.3)) * scale;
	float edge = size * (0.85 + 0.3 * gnoise(q * 3.0 + seed, period * 3));
	return step(1.0 - fill, cell.z) * (1.0 - smoothstep(edge - 0.04, edge, cell.x));
}
]]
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
			emboss = 0,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	float peel = gnoise(uv * 120.0, ivec2(120)) * 0.5 + 0.5;
	float raised = 0.0;

	if (EMBOSS > 0.0) {
		vec2 cell = abs(fract(uv * EMBOSS) - 0.5);
		vec2 diamond = abs(fract(vec2(uv.x + uv.y, uv.x - uv.y) * EMBOSS) - 0.5);
		raised = (1.0 - smoothstep(0.015, 0.035, 0.5 - max(cell.x, cell.y))) + (1.0 - smoothstep(0.01, 0.03, abs(min(diamond.x, diamond.y)))) * step(max(cell.x, cell.y), 0.42) * 0.6;
	}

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
	return surface(albedo, 1.0, 0.5 + peel * 0.03 - scratch * 0.08 + raised * 0.25, ROUGHNESS + scratch * 0.2 + grime * 0.25 + (1.0 - peel) * 0.04, 0.0);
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
			waves = 0,
			wave_slope = 0,
			wave_axis = 0,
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

	if (WAVES > 0.0) height += WAVE_SLOPE / (TAU * WAVES * BUMP) * sin((WAVE_AXIS > 0.5 ? uv.y : uv.x) * WAVES * TAU);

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
			chip_size = 1,
			small = 150,
			large = 55,
			roughness = 0.42,
			bump = 0.004,
			grime = 0.25,
			color_grime = {0.35, 0.32, 0.28},
			blend_soft = 0.25,
		},
		glsl = CHIPS .. [[
vec2 blend_at(vec2 uv) {
	float clumps = fbm(uv * 6.0 + 31.0, ivec2(6), 4);
	float grit = gnoise(uv * 300.0, ivec2(300));
	return vec2(BLEND_SOFT, clamp(0.5 + clumps * 0.3 + grit * 0.08, 0.0, 1.0));
}

Surface surface_at(vec2 uv) {
	float tone = fbm(uv * 4.0, ivec2(4), 4);
	vec3 albedo = COLOR * (0.94 + 0.1 * tone);
	float pick_small, pick_large;
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick_small);
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.35, 11.0, CHIP_SIZE, pick_large);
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
textures.AddKind(
	"paving",
	{
		wrap = true,
		width = 2048,
		height = 2048,
		defaults = {
			style = 0,
			tiles = 4,
			mirror = true,
			color = {0.58, 0.57, 0.55},
			color_chip = {0.9, 0.89, 0.85},
			color_chip2 = {0.7, 0.68, 0.64},
			color_chip3 = {0.3, 0.28, 0.26},
			chips = 0.85,
			chip_size = 1.25,
			small = 280,
			large = 95,
			ring_start = 0.13,
			ring_width = 0.135,
			rings = 6,
			cell = 0.13,
			grid = 0.135,
			grout = 0,
			rows = 0,
			bond = 0,
			veins = 0,
			color_grout = {0.76, 0.74, 0.7},
			variation = 1,
			paver = {0.25, 0.125, 0.012},
			circle_radius = 0.4,
			inner_radius = 0.24,
			petal = 0.24,
			petal_arm = 0.74,
			arc_center = 0.6,
			arc_radii = {0.13, 0.29, 0.45},
			octagon = 0.23,
			octagon_cut = 0.06,
			groove = 0.011,
			joint = 0.006,
			grime = 0.3,
			color_grime = {0.3, 0.27, 0.23},
			roughness = 0.62,
			bump = 0.0035,
		},
		glsl = CHIPS .. [[
#if STYLE == 0
vec2 fan_cell(vec2 p) {
	float r = length(p);
	float a = atan(p.y, p.x);
	float outer = RING_START + RINGS * RING_WIDTH;

	if (r < RING_START) {
		return vec2(RING_START - r, 1.0);
	}

	if (r < outer) {
		float ring = floor((r - RING_START) / RING_WIDTH);
		float r0 = RING_START + ring * RING_WIDTH;
		float n = max(2.0, floor(PI * 0.5 * (r0 + RING_WIDTH * 0.5) / CELL + 0.5));
		float seg = a / (PI * 0.5) * n;
		float k = floor(seg);
		float along = min(fract(seg), 1.0 - fract(seg)) * (PI * 0.5 / n) * r;
		float across = min(r - r0, r0 + RING_WIDTH - r);
		return vec2(min(along, across), 10.0 + ring * 50.0 + k);
	}

	vec2 g = (vec2(1.0) - p) / GRID;
	vec2 f = fract(g);
	float d = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) * GRID;
	return vec2(min(d, r - outer), 500.0 + floor(g.x) * 13.0 + floor(g.y));
}
#endif

#if STYLE == 2
vec2 circle_cell(vec2 p) {
	vec2 center = vec2(0.5);
	vec2 inner_center = center - normalize(vec2(1.0)) * (CIRCLE_RADIUS - INNER_RADIUS);
	float r = length(p - center);
	float ri = length(p - inner_center);
	float big = abs(r - CIRCLE_RADIUS);

	if (r < CIRCLE_RADIUS) return vec2(min(big, abs(ri - INNER_RADIUS)), ri < INNER_RADIUS ? 2.0 : 1.0);

	vec2 g = p / GRID;
	vec2 f = fract(g);
	float d = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) * GRID;
	return vec2(min(d, big), 500.0 + floor(g.x) * 13.0 + floor(g.y));
}
#endif

#if STYLE == 3
vec2 petal_cell(vec2 q) {
	vec2 a = abs(q - 0.5) * 2.0;
	float d = min(min(a.x, a.y), min(abs(a.x - PETAL), abs(a.y - PETAL)));
	d = min(d, segment(a, vec2(0.0, PETAL_ARM), vec2(PETAL, PETAL_ARM)).x);
	d = min(d, segment(a, vec2(PETAL_ARM, 0.0), vec2(PETAL_ARM, PETAL)).x);
	vec2 c = a - PETAL;
	float petal = length(max(c, 0.0));

	if (c.x >= 0.0 && c.y >= 0.0) d = min(d, abs(petal - (PETAL_ARM - PETAL)));

	float id = step(PETAL, a.x) + 2.0 * step(PETAL, a.y) + 4.0 * step(PETAL_ARM, a.x) + 8.0 * step(PETAL_ARM, a.y) + 16.0 * step(PETAL_ARM - PETAL, petal) + 32.0 * step(0.5, q.x) + 64.0 * step(0.5, q.y);
	return vec2(d * 0.5, id);
}
#endif

#if STYLE == 4
vec2 arc_cell(vec2 q) {
	vec2 v = q - ARC_CENTER;
	float r = length(v);
	bool open_side = v.x > 0.0 && v.y > 0.0;
	float radial = min(abs(v.x), abs(v.y));

	if (r < ARC_RADII.x) return vec2(ARC_RADII.x - r, 1.0);

	if (!open_side && r < ARC_RADII.z) {
		float d = min(min(r - ARC_RADII.x, abs(r - ARC_RADII.y)), min(ARC_RADII.z - r, radial));
		return vec2(d, 2.0 + step(ARC_RADII.y, r) + 2.0 * step(0.0, v.x) + 4.0 * step(0.0, v.y));
	}

	vec2 g = q / GRID;
	vec2 f = fract(g);
	float d = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) * GRID;
	d = min(d, r - ARC_RADII.x);

	if (open_side && r < ARC_RADII.z) d = min(d, radial);

	if (!open_side) d = min(d, r - ARC_RADII.z);

	return vec2(d, 500.0 + floor(g.x) * 13.0 + floor(g.y));
}
#endif

#if STYLE == 5
vec2 octagon_cell(vec2 q) {
	vec2 v = abs(q - 0.5);
	float k = (2.0 * OCTAGON - OCTAGON_CUT) * 0.70710678;
	float sd = max(max(v.x, v.y) - OCTAGON, (v.x + v.y) * 0.70710678 - k);

	if (sd < 0.0) return vec2(-sd, 1.0);

	vec2 g = q * 3.0;
	vec2 f = fract(g);
	float d = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) / 3.0;
	return vec2(min(d, sd), 10.0 + floor(g.x) + floor(g.y) * 3.0);
}
#endif

#if STYLE == 7
vec3 hex_cell(vec2 uv) {
	const vec2 s = vec2(1.0, 1.7320508);
	vec2 q = uv * vec2(TILES, ROWS * s.y);
	vec4 c = floor(vec4(q, q - vec2(0.5, 0.8660254)) / s.xyxy) + 0.5;
	vec4 h = vec4(q - c.xy * s, q - (c.zw + 0.5) * s);
	vec4 pick = dot(h.xy, h.xy) < dot(h.zw, h.zw) ? vec4(h.xy, c.xy) : vec4(h.zw, c.zw + 0.5);
	vec2 a = abs(pick.xy);
	float edge = 0.5 - max(a.x, dot(a, vec2(0.5, 0.8660254)));
	return vec3(edge / TILES, mod(pick.z * 2.0, TILES * 2.0), mod(pick.w * 2.0, ROWS * 2.0));
}
#endif

#if STYLE == 6
vec3 paver_cell(vec2 uv) {
	float length_ = PAVER.x;
	float height = PAVER.y;
	float wave = PAVER.z;
	float k = TAU / (length_ * 0.5);
	float shift = wave * sin(uv.x * k);
	float slope = wave * k * cos(uv.x * k);
	float y = uv.y - shift;
	float row = floor(y / height);
	float fy = y - row * height;
	float across = min(fy, height - fy) / sqrt(1.0 + slope * slope);
	float x = uv.x + mod(row, 2.0) * length_ * 0.5;
	float col = floor(x / length_);
	float fx = x - col * length_;
	float along = min(fx, length_ - fx);
	return vec3(min(across, along), col, row);
}
#endif

Surface surface_at(vec2 uv) {
#if STYLE == 6
	vec3 paver = paver_cell(uv);
	vec2 tile = paver.yz;
	vec2 p = vec2(0.5);
	vec2 cell = vec2(paver.x, paver.y * 31.0 + paver.z);
#elif STYLE == 7
	vec3 hex = hex_cell(uv);
	vec2 tile = hex.yz;
	vec2 p = vec2(0.5);
	vec2 cell = vec2(hex.x, hex.y * 31.0 + hex.z);
#elif STYLE == 0 || STYLE == 2
	vec2 p = MIRROR ? abs(uv - 0.5) * 2.0 : fract(uv);
	vec2 tile = MIRROR ? step(vec2(0.5), uv) : vec2(0.0);
#if STYLE == 0
	vec2 cell = fan_cell(p);
#else
	vec2 cell = circle_cell(p);
#endif
#else
	vec2 grid = vec2(TILES, ROWS > 0.0 ? ROWS : TILES);
	vec2 g = uv * grid;
	g.x += BOND * floor(g.y);
	vec2 tile = floor(g);
	vec2 p = fract(g);

	if (MIRROR) p = mix(p, 1.0 - p, mod(tile, 2.0));

#if STYLE == 1
	vec2 cell = vec2(1.0, 0.0);
#elif STYLE == 3
	vec2 cell = petal_cell(p);
#elif STYLE == 4
	vec2 cell = arc_cell(p);
#else
	vec2 cell = octagon_cell(p);
#endif
#endif
	float tile_tone = rand(int(tile.x + tile.y * 17.0), 3) - 0.5;
	float joint = min(min(p.x, p.y), min(1.0 - p.x, 1.0 - p.y));
	float top = smoothstep(GROOVE * 0.35, GROOVE * 1.1, cell.x) * smoothstep(JOINT * 0.5, JOINT * 1.6, joint);
	float cell_tone = rand(int(cell.y) + int(tile.x * 7.0 + tile.y * 13.0) * 1000, 5) - 0.5;
	float tone = fbm(uv * 4.0, ivec2(4), 4);
	vec3 albedo = COLOR * (1.0 + 0.05 * tone + (0.06 * cell_tone + 0.05 * tile_tone) * VARIATION);

	if (VEINS > 0.0) {
		vec2 q = uv * 3.0 + tile * 1.7;
		float warp = fbm(q * 1.5 + 4.0, ivec2(1 << 20), 4);
		float vein = 1.0 - smoothstep(0.0, 0.08, abs(fbm(q + warp * 0.8, ivec2(1 << 20), 4)));
		float cloud = fbm(q * 1.2 + 9.0, ivec2(1 << 20), 5);
		albedo *= 1.0 + cloud * 0.18 * VEINS;
		albedo = mix(albedo, albedo * 1.15 + 0.015, vein * VEINS * 0.35);
	}
	float pick_small, pick_large;
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick_small);
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.35, 11.0, CHIP_SIZE, pick_large);
	vec3 chip_small = pick_small < 0.85 ? COLOR_CHIP : (pick_small < 0.97 ? COLOR_CHIP2 : COLOR_CHIP3);
	vec3 chip_large = pick_large < 0.75 ? COLOR_CHIP : (pick_large < 0.95 ? COLOR_CHIP2 : COLOR_CHIP3);
	albedo = mix(albedo, chip_small * (0.92 + 0.1 * tone), small_chip * top);
	albedo = mix(albedo, chip_large * (0.9 + 0.12 * tone), large_chip * top);
	float dirt = smoothstep(0.3, 0.8, fbm(uv * 3.0 + 5.0, ivec2(3), 5) * 0.5 + 0.5) * GRIME;
	albedo = mix(mix(albedo * 0.55, COLOR_GROUT * (0.95 + 0.1 * tone), GROUT), albedo, top);
	albedo = mix(albedo, albedo * COLOR_GRIME * 1.6, max(dirt * 0.5, (1.0 - top) * min(GRIME * 1.5, 1.0) * 0.7));
	float dome = smoothstep(0.0, 0.03, cell.x) * 0.06;
	float height = 0.2 + (0.7 + tile_tone * 0.12) * top + dome + max(small_chip, large_chip) * 0.01 * top;
	return surface(albedo, 1.0, height, mix(0.92, ROUGHNESS + dirt * 0.2, top), 0.0);
}
]],
	}
)
textures.AddKind(
	"weave",
	{
		wrap = true,
		defaults = {
			rows = 8,
			stakes = 8,
			twill = 0,
			color = {0.82, 0.58, 0.22},
			color_stake = {0.2, 0.13, 0.08},
			roughness = 0.6,
			bump = 0.01,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	vec2 g = vec2(uv.x * STAKES, uv.y * ROWS);
	vec2 cell = floor(g);
	vec2 f = fract(g);
	bool over = TWILL > 0.5 ? mod(cell.x + cell.y, 4.0) < 2.0 : mod(cell.x + cell.y, 2.0) < 1.0;

	float strand = smoothstep(0.0, 0.12, f.y) * smoothstep(1.0, 0.88, f.y);
	float stake = smoothstep(0.25, 0.35, f.x) * smoothstep(0.75, 0.65, f.x);
	float round_y = sqrt(max(1.0 - pow(f.y * 2.0 - 1.0, 2.0), 0.0));
	float round_x = sqrt(max(1.0 - pow((f.x - 0.5) * 4.0, 2.0), 0.0));
	float fibre = gnoise(vec2(uv.x * 160.0, uv.y * ROWS * 3.0), ivec2(160, int(ROWS) * 3)) * 0.5 + 0.5;
	float tone = rand(int(cell.y) * 31 + int(cell.x), 7) - 0.5;
	vec3 weft = COLOR * (0.88 + 0.16 * fibre + 0.1 * tone) * (0.75 + 0.25 * round_y);
	vec3 warp = COLOR_STAKE * (0.85 + 0.3 * round_x);
	vec3 gap = COLOR_STAKE * 0.35;
	vec3 albedo;
	float height;

	if (over) {
		albedo = mix(gap, weft, strand);
		height = 0.55 + 0.35 * round_y * strand;
	} else {
		albedo = mix(mix(gap, weft * 0.8, strand), warp, stake);
		height = mix(0.35 + 0.25 * round_y * strand, 0.6 + 0.2 * round_x, stake);
	}

	return surface(albedo, 1.0, height, ROUGHNESS + (1.0 - strand) * 0.2, 0.0);
}
]],
	}
)
textures.AddKind(
	"asphalt",
	{
		wrap = true,
		width = 2048,
		height = 2048,
		defaults = {
			color = {0.16, 0.16, 0.16},
			color_oxidized = {0.33, 0.33, 0.33},
			color_chip = {0.47, 0.47, 0.46},
			color_chip2 = {0.36, 0.36, 0.36},
			color_chip3 = {0.2, 0.2, 0.2},
			color_dust = {0.52, 0.52, 0.5},
			chips = 0.75,
			chip_size = 1.0,
			small = 800,
			large = 260,
			wear = 0.5,
			dust = 0.3,
			mottle = 0.5,
			dust_soft = 0.35,
			roughness = 0.88,
			bump = 0.003,
		},
		glsl = CHIPS .. [[
float asphalt_stones(vec2 uv) {
	float pick;
	return max(chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick), chip_layer(uv, LARGE, CHIPS * 0.3, 11.0, CHIP_SIZE, pick));
}

vec2 blend_at(vec2 uv) {
	float drift = fbm(uv * 5.0 + 21.0, ivec2(5), 4);
	float grit = gnoise(uv * 1400.0, ivec2(1400)) * 0.5 + 0.5;
	return vec2(DUST_SOFT, clamp(0.5 + asphalt_stones(uv) * 0.2 + drift * 0.1 + (grit - 0.5) * 0.12, 0.0, 1.0));
}

Surface surface_at(vec2 uv) {
	float broad = fbm(uv * 2.0 + 3.0, ivec2(2), 5);
	float blotch = fbm(uv * 6.0 + 11.0, ivec2(6), 4);
	float wear = clamp(WEAR + broad * 0.35 * MOTTLE, 0.0, 1.0);
	vec3 binder = mix(COLOR, COLOR_OXIDIZED, wear) * (1.0 + blotch * 0.12 * MOTTLE);
	float pick_small, pick_large;
	float exposed = mix(0.35, 1.0, wear);
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick_small) * exposed;
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.3, 11.0, CHIP_SIZE, pick_large) * exposed;
	vec3 chip_small = pick_small < 0.4 ? COLOR_CHIP : (pick_small < 0.8 ? COLOR_CHIP2 : COLOR_CHIP3);
	vec3 chip_large = pick_large < 0.5 ? COLOR_CHIP : (pick_large < 0.85 ? COLOR_CHIP2 : COLOR_CHIP3);
	float coat = mix(0.6, 0.0, wear);
	float grit = gnoise(uv * 1400.0, ivec2(1400)) * 0.5 + 0.5;
	vec3 albedo = binder * (0.9 + 0.2 * grit);
	albedo = mix(albedo, mix(chip_small, binder, coat), small_chip);
	albedo = mix(albedo, mix(chip_large, binder, coat), large_chip);
	float chip = max(small_chip, large_chip);
	float pores = smoothstep(0.62, 0.9, gnoise(uv * 700.0, ivec2(700)) * 0.5 + 0.5) * (1.0 - chip) * wear;
	float low = 1.0 - chip;
	float dust_field = smoothstep(0.2, 0.8, fbm(uv * 4.0 + 7.0, ivec2(4), 5) * 0.5 + 0.5 + DUST - 0.5);
	float dust = clamp(dust_field * DUST * 1.2, 0.0, 1.0) * mix(0.35, 1.0, low);
	albedo = mix(albedo * (1.0 - pores * 0.5), COLOR_DUST * (0.92 + 0.12 * blotch) * (0.9 + 0.2 * grit), dust * 0.6);
	float height = 0.45 + chip * mix(0.15, 0.5, wear) + grit * 0.12 - pores * 0.3 + dust * 0.05;
	return surface(albedo, 1.0, height, ROUGHNESS + dust * 0.08 - chip * 0.05 * (1.0 - wear), 0.0);
}
]],
	}
)
textures.AddKind(
	"concrete",
	{
		wrap = true,
		width = 2048,
		height = 2048,
		defaults = {
			slabs = 2,
			color = {0.6, 0.6, 0.58},
			color_chip = {0.68, 0.67, 0.64},
			color_chip2 = {0.5, 0.49, 0.47},
			color_chip3 = {0.36, 0.35, 0.33},
			color_patch = {0.5, 0.5, 0.49},
			color_stain = {0.22, 0.21, 0.2},
			color_dust = {0.64, 0.62, 0.58},
			chips = 0.55,
			chip_size = 0.9,
			small = 1100,
			large = 360,
			joint = 0.0012,
			spall = 0.5,
			broom = 0.5,
			cracks = 0.5,
			patches = 0.25,
			stains = 0.35,
			wear = 0.3,
			dust = 0.15,
			dust_soft = 0.35,
			roughness = 0.88,
			bump = 0.003,
		},
		glsl = CHIPS .. [[
float concrete_stones(vec2 uv) {
	float pick;
	return max(chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick), chip_layer(uv, LARGE, CHIPS * 0.3, 11.0, CHIP_SIZE, pick));
}

vec2 blend_at(vec2 uv) {
	float drift = fbm(uv * 5.0 + 21.0, ivec2(5), 4);
	float grit = gnoise(uv * 1400.0, ivec2(1400)) * 0.5 + 0.5;
	return vec2(DUST_SOFT, clamp(0.5 + concrete_stones(uv) * 0.15 + drift * 0.1 + (grit - 0.5) * 0.12, 0.0, 1.0));
}

float crack_line(vec2 p, int id, int n) {
	float side = rand(id, n);
	float t0 = rand(id, n + 1);
	float t1 = rand(id, n + 2);
	vec2 a = side < 0.5 ? vec2(t0, 0.0) : vec2(0.0, t0);
	vec2 b = side < 0.5 ? vec2(t1, 1.0) : vec2(1.0, t1);

	if (rand(id, n + 3) < 0.35) b = side < 0.5 ? vec2(1.0, t1) : vec2(t1, 1.0);

	vec2 warp = vec2(fbm(p * 7.0 + float(n), 4), fbm(p * 7.0 + float(n) + 13.0, 4)) * 0.05;
	warp += vec2(gnoise(p * 60.0 + float(n)), gnoise(p * 60.0 + float(n) + 7.0)) * 0.004;
	return segment(p + warp, a, b).x;
}

Surface surface_at(vec2 uv) {
	vec2 g = uv * SLABS;
	vec2 slab = floor(g);
	vec2 f = g - slab;
	int id = int(mod(slab.x, SLABS) + mod(slab.y, SLABS) * 17.0);
	vec2 edge2 = min(f, 1.0 - f) / SLABS;
	float edge = min(edge2.x, edge2.y);
	float spall = smoothstep(0.55, 0.85, fbm(uv * 90.0, ivec2(90), 3) * 0.5 + 0.5) * SPALL;
	float width = JOINT * (1.0 + spall * 4.0);
	float joint = 1.0 - smoothstep(width * 0.5, width, edge);
	float chipped = (1.0 - smoothstep(width, width * 2.5, edge)) * spall;
	float crack = 0.0;

	for (int i = 0; i < 2; i++) {
		if (rand(id, 10 + i * 7) < CRACKS) {
			float d = crack_line(f, id, 20 + i * 11) / SLABS;
			crack = max(crack, 1.0 - smoothstep(0.0002, 0.0007, d));
		}
	}

	float patched = 0.0;

	if (rand(id, 50) < PATCHES) {
		vec2 lo = vec2(rand(id, 51), rand(id, 52)) * 0.6 + 0.05;
		vec2 size = vec2(rand(id, 53), rand(id, 54)) * 0.3 + 0.1;
		vec2 q = f + vec2(fbm(f * 9.0, 3), fbm(f * 9.0 + 5.0, 3)) * 0.015;
		vec2 d = min(q - lo, lo + size - q);
		patched = smoothstep(0.0, 0.004, min(d.x, d.y));
	}

	float broad = fbm(uv * 3.0 + 3.0, ivec2(3), 5);
	float blotch = fbm(uv * 8.0 + 11.0, ivec2(8), 4);
	float grit = gnoise(uv * 1400.0, ivec2(1400)) * 0.5 + 0.5;
	float broom = gnoise(vec2(uv.x * 24.0, uv.y * 1600.0), ivec2(24, 1600)) * BROOM;
	float wear = clamp(WEAR + broad * 0.4, 0.0, 1.0);
	float pick_small, pick_large;
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick_small) * mix(0.3, 1.0, wear);
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.3, 11.0, CHIP_SIZE, pick_large) * wear;
	vec3 chip_small = pick_small < 0.5 ? COLOR_CHIP : (pick_small < 0.85 ? COLOR_CHIP2 : COLOR_CHIP3);
	vec3 chip_large = pick_large < 0.5 ? COLOR_CHIP : (pick_large < 0.85 ? COLOR_CHIP2 : COLOR_CHIP3);
	vec3 base = mix(COLOR * (1.0 + (rand(id, 3) - 0.5) * 0.1), COLOR_PATCH, patched);
	vec3 albedo = base * (1.0 + broad * 0.08 + blotch * 0.05) * (0.94 + 0.12 * grit) * (1.0 + broom * 0.04);
	albedo = mix(albedo, chip_small, small_chip * 0.8);
	albedo = mix(albedo, chip_large, large_chip * 0.8);
	float stain = smoothstep(0.62, 0.85, fbm(uv * 10.0 + 31.0, ivec2(10), 5) * 0.5 + 0.5) * STAINS;
	albedo = mix(albedo, albedo * COLOR_STAIN * 2.2, stain * 0.7);
	float grime = 1.0 - smoothstep(width, width * 14.0, edge);
	albedo *= 1.0 - grime * 0.18 - joint * 0.55 - crack * 0.5 - chipped * 0.12;
	float dust_field = smoothstep(0.2, 0.8, fbm(uv * 4.0 + 7.0, ivec2(4), 5) * 0.5 + 0.5 + DUST - 0.5);
	float dust = clamp(dust_field * DUST * 1.2 + joint * 0.6 + crack * 0.4, 0.0, 1.0);
	albedo = mix(albedo, COLOR_DUST * (0.9 + 0.15 * blotch) * (0.9 + 0.2 * grit), dust * 0.5 * (1.0 - joint * 0.6));
	float chip = max(small_chip, large_chip);
	float height = 0.5 + chip * 0.12 * wear + grit * 0.08 + broom * 0.06 + patched * 0.04 - joint * 0.45 - crack * 0.3 - chipped * 0.15;
	return surface(albedo, 1.0, height, ROUGHNESS + stain * -0.15 + joint * 0.05 + patched * 0.02 - chip * 0.04, 0.0);
}
]],
	}
)
textures.AddKind(
	"soil",
	{
		wrap = true,
		width = 2048,
		height = 2048,
		defaults = {
			color = {0.56, 0.52, 0.46},
			color_dark = {0.45, 0.41, 0.36},
			color_dry = {0.66, 0.63, 0.57},
			color_stone = {0.6, 0.57, 0.52},
			color_stone2 = {0.48, 0.46, 0.43},
			color_straw = {0.66, 0.6, 0.46},
			clods = 18,
			clod_amount = 0.3,
			crumbs = 55,
			crumb_amount = 0.85,
			grains = 150,
			grain_amount = 0.85,
			stones = 30,
			stone_amount = 0.06,
			straw = 0.12,
			moisture = 0.15,
			blend_soft = 0.3,
			roughness = 0.9,
			bump = 0.012,
		},
		glsl = [[
vec2 lump(vec2 uv, float cells, float amount, float seed, out float id) {
	ivec2 period = ivec2(int(cells));
	vec2 q = uv * cells + vec2(fbm(uv * 8.0 + seed, ivec2(8), 3), fbm(uv * 8.0 + seed + 7.0, ivec2(8), 3)) * 0.5;
	vec3 v = voronoi(q, period, 0.9);
	id = v.z;
	float on = step(1.0 - amount, fract(v.z * 7.13 + seed));
	float r = mix(0.3, 0.62, fract(v.z * 3.7 + seed));
	float squash = 1.0 + 0.25 * gnoise(q * 3.0, period * 3);
	float d = v.x * squash / r;
	return vec2(sqrt(max(1.0 - d * d, 0.0)) * on * mix(0.5, 1.0, fract(v.z * 5.3)), on * (1.0 - smoothstep(0.9, 1.15, d)));
}

float straw_at(vec2 uv) {
	float cells = 14.0;
	vec2 g = uv * cells;
	vec2 c = floor(g);
	float best = 0.0;

	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 cell = wrap(ivec2(c) + ivec2(x, y), ivec2(14));

			if (hash1(cell + ivec2(31, 17)) > STRAW) continue;

			vec2 center = c + vec2(x, y) + hash2(cell);
			float angle = hash1(cell + ivec2(5, 9)) * TAU;
			vec2 dir = vec2(cos(angle), sin(angle)) * mix(0.1, 0.3, hash1(cell + ivec2(3, 3)));
			float d = segment(g, center - dir, center + dir).x / cells;
			best = max(best, 1.0 - smoothstep(0.0003, 0.0007, d));
		}
	}

	return best;
}

vec2 blend_at(vec2 uv) {
	float id;
	float clod = lump(uv, CLODS, 0.8, 3.0, id).x;
	float drift = fbm(uv * 5.0 + 21.0, ivec2(5), 4);
	float grit = gnoise(uv * 700.0, ivec2(700)) * 0.5 + 0.5;
	return vec2(BLEND_SOFT, clamp(0.5 + clod * 0.2 + drift * 0.15 + (grit - 0.5) * 0.15, 0.0, 1.0));
}

Surface surface_at(vec2 uv) {
	float broad = fbm(uv * 3.0, ivec2(3), 5);
	float wet = clamp(MOISTURE * (0.75 + 0.6 * fbm(uv * 4.0 + 13.0, ivec2(4), 4)), 0.0, 1.0);
	float clod_id, crumb_id, grain_id, stone_id;
	vec2 clod = lump(uv, CLODS, CLOD_AMOUNT, 3.0, clod_id);
	vec2 crumb = lump(uv, CRUMBS, CRUMB_AMOUNT, 11.0, crumb_id);
	vec2 grain = lump(uv, GRAINS, GRAIN_AMOUNT, 17.0, grain_id);
	vec2 stone = lump(uv, STONES, STONE_AMOUNT, 23.0, stone_id);
	float fine = gnoise(uv * 700.0, ivec2(700)) * 0.5 + 0.5;
	float rough = 0.75 + 0.5 * (gnoise(uv * 260.0, ivec2(260)) * 0.5 + 0.5);
	float matrix = 0.2 + broad * 0.1 + fine * 0.03 + grain.x * 0.12 * rough;
	float lumps = max(clod.x * 0.22, crumb.x * 0.14) * rough;
	float height = max(matrix, 0.2 + broad * 0.1 + lumps);
	float top = max(clod.y, crumb.y);
	vec3 albedo = mix(COLOR, COLOR_DARK, clamp(0.3 + broad * 0.7, 0.0, 1.0)) * (0.88 + 0.24 * fine);
	albedo *= 0.9 + 0.2 * fract((clod.y > 0.5 ? clod_id : crumb_id) * 13.1) * top;
	albedo = mix(albedo, COLOR_DRY, lumps * (1.0 - wet) * 0.7);
	float roughness = ROUGHNESS;

	if (stone.x > 0.0) {
		vec3 rock = mix(COLOR_STONE, COLOR_STONE2, fract(stone_id * 17.7)) * (0.85 + 0.25 * gnoise(uv * 500.0 + stone_id * 9.0, ivec2(500)));
		float cover = smoothstep(0.0, 0.2, stone.x);
		albedo = mix(albedo, rock, cover);
		height = max(height, 0.3 + stone.x * 0.4);
		roughness = mix(roughness, 0.72, cover);
	}

	float straw = straw_at(uv);
	albedo = mix(albedo, COLOR_STRAW * (0.85 + 0.3 * fine), straw * 0.8);
	height += straw * 0.05;
	float damp = wet * (0.55 + 0.45 * (1.0 - top));
	albedo *= mix(1.0, 0.62, damp);
	roughness -= damp * 0.28;
	return surface(albedo, 1.0, height, roughness, 0.0);
}
]],
	}
)
textures.AddKind(
	"thatch",
	{
		wrap = true,
		width = 2048,
		height = 2048,
		defaults = {
			color = {0.55, 0.48, 0.35},
			color_pale = {0.68, 0.63, 0.5},
			color_old = {0.36, 0.33, 0.28},
			color_soil = {0.33, 0.3, 0.26},
			color_green = {0.36, 0.44, 0.16},
			color_straw = {0.74, 0.62, 0.34},
			straw = 0.35,
			cells = 11,
			layers = 4,
			blades = 6,
			blade_length = 1.1,
			blade_width = 0.05,
			lay = 0.6,
			gaps = 0.25,
			green = 0.04,
			blend_soft = 0.25,
			roughness = 0.85,
			bump = 0.01,
		},
		glsl = [[
Surface surface_at(vec2 uv);

vec2 blend_at(vec2 uv) {
	float drift = fbm(uv * 4.0 + 61.0, ivec2(4), 3);
	return vec2(BLEND_SOFT, clamp(0.75 - surface_at(uv).height * 0.45 + drift * 0.1, 0.0, 1.0));
}

Surface surface_at(vec2 uv) {
	float lay_angle = fbm(uv * 2.0 + 3.0, ivec2(2), 3) * 3.0;
	vec2 base = vec2(cos(lay_angle), sin(lay_angle));
	float soil_gap = smoothstep(0.55, 0.75, fbm(uv * 5.0 + 17.0, ivec2(5), 4) * 0.5 + 0.5) * GAPS * 2.0;
	vec3 albedo = COLOR_SOIL * (0.85 + 0.3 * (gnoise(uv * 300.0, ivec2(300)) * 0.5 + 0.5));
	float height = 0.0;
	float roughness = 0.95;
	float mottle = fbm(uv * 3.0 + 29.0, ivec2(3), 4);
	float weathered = smoothstep(-0.2, 0.5, fbm(uv * 6.0 + 41.0, ivec2(6), 4));

	for (int layer = 0; layer < int(LAYERS); layer++) {
		float cells = CELLS * (1.0 + float(layer) * 0.37);
		ivec2 period = ivec2(int(cells));
		vec2 g = uv * cells;
		vec2 c = floor(g);
		float depth = float(layer) / max(LAYERS - 1.0, 1.0);

		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				ivec2 cell = wrap(ivec2(c) + ivec2(x, y), period);

				for (int k = 0; k < int(BLADES); k++) {
					ivec2 key = cell * 7 + ivec2(k * 13 + layer * 101, k * 5);
					vec2 center = c + vec2(x, y) + hash2(key);
					float a = (hash1(key + ivec2(3, 1)) - 0.5) * 6.2831 * (1.0 - LAY);
					vec2 dir = vec2(base.x * cos(a) - base.y * sin(a), base.x * sin(a) + base.y * cos(a));
					float len = BLADE_LENGTH * mix(0.5, 1.2, hash1(key + ivec2(9, 4)));
					vec2 q = g - center;
					float along = dot(q, dir);

					if (abs(along) > len) continue;

					vec2 side = vec2(-dir.y, dir.x);
					float t = along / len * 0.5 + 0.5;
					float bend = sin(t * 3.14159) * (hash1(key + ivec2(2, 8)) - 0.5) * 0.4;
					float across = dot(q, side) - bend;
					float w = BLADE_WIDTH * (1.0 - t * 0.7);
					float d = abs(across);

					if (d > w) continue;

					float h = 0.25 + depth * 0.6 + (1.0 - d / w) * 0.12;

					if (h > height) {
						float pick = hash1(key + ivec2(11, 6));
						float tone = hash1(key + ivec2(1, 13));
						vec3 c0 = tone < STRAW ? COLOR_STRAW : (tone < STRAW + (1.0 - STRAW) * 0.5 ? COLOR_PALE : COLOR_OLD);
						c0 = pick < GREEN ? COLOR_GREEN : c0;
						c0 *= 0.85 + 0.3 * hash1(key + ivec2(17, 2));
						c0 = mix(c0, COLOR, 0.12);
						c0 = mix(c0, COLOR_OLD, weathered * 0.3) * (1.0 + mottle * 0.2);
						c0 *= mix(0.45, 1.0, depth) * (0.85 + 0.3 * t) * (1.0 - (d / w) * 0.25);
						albedo = c0;
						height = h;
						roughness = mix(0.8, 0.65, depth);
					}
				}
			}
		}

		if (soil_gap > 0.5 && layer >= 1) break;
	}

	return surface(albedo, 1.0, height, roughness, 0.0);
}
]],
	}
)
textures.AddKind(
	"plaster",
	{
		wrap = true,
		defaults = {
			color = {0.86, 0.8, 0.62},
			color_grime = {0.4, 0.37, 0.32},
			color_mould = {0.22, 0.24, 0.2},
			patches = 0.5,
			grime = 0.12,
			mould = 0.05,
			cracks = 0.15,
			roughness = 0.86,
			bump = 0.003,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	float tone = fbm(uv * 3.0, ivec2(3), 4);
	vec3 albedo = COLOR * (0.95 + 0.08 * tone);
	float patches = smoothstep(0.56, 0.62, fbm(uv * 2.0 + 4.0, ivec2(2), 4) * 0.5 + 0.5) * PATCHES;
	albedo = mix(albedo, min(albedo * 1.05 + 0.015, vec3(1.0)), patches);
	float grime = smoothstep(0.3, 0.85, fbm(uv * 5.0 + 9.0, ivec2(5), 5) * 0.5 + 0.5) * GRIME;
	albedo = mix(albedo, albedo * COLOR_GRIME * 1.7, grime * 0.7);
	float mould = smoothstep(0.62, 0.85, fbm(uv * 7.0 + 2.0, ivec2(7), 5) * 0.5 + 0.5) * MOULD;
	albedo = mix(albedo, COLOR_MOULD, mould * 0.7);
	float crack = (1.0 - smoothstep(0.0, 0.012, abs(fbm(uv * 4.0 + 13.0, ivec2(4), 4)))) * smoothstep(0.5, 0.7, fbm(uv * 3.0 + 31.0, ivec2(3), 3) * 0.5 + 0.5) * CRACKS;
	albedo *= 1.0 - crack * 0.35;
	float grain = gnoise(uv * 380.0, ivec2(380)) * 0.5 + 0.5;
	float edge = patches * (1.0 - smoothstep(0.0, 0.06, abs(fbm(uv * 2.0 + 4.0, ivec2(2), 4) * 0.5 + 0.5 - 0.59)));
	return surface(albedo, 1.0, 0.5 + grain * 0.06 - crack * 0.25 + edge * 0.08, ROUGHNESS + grime * 0.06 - patches * 0.04, 0.0);
}
]],
	}
)
textures.AddKind(
	"ceramic",
	{
		wrap = true,
		defaults = {
			color = {0.9, 0.9, 0.88},
			color_paint = {0.12, 0.22, 0.55},
			paint = 1,
			bands = 3,
			roughness = 0.1,
			bump = 0.002,
			dirt = 0.2,
			color_dirt = {0.35, 0.3, 0.24},
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	float tone = fbm(uv * 3.0, ivec2(3), 4);
	vec3 albedo = COLOR * (0.97 + 0.05 * tone);
	float band = fract(uv.y * BANDS);
	float rings = 1.0 - smoothstep(0.012, 0.025, min(abs(band - 0.08), abs(band - 0.14)));
	float field = smoothstep(0.2, 0.24, band) * (1.0 - smoothstep(0.9, 0.94, band));
	vec2 warp = vec2(fbm(uv * 4.0 + 3.0, ivec2(4), 3), fbm(uv * 4.0 + 8.0, ivec2(4), 3)) * 0.12;
	float petals = smoothstep(0.08, 0.22, fbm(uv * 10.0 + warp * 10.0, ivec2(10), 4));
	float strokes = 1.0 - smoothstep(0.02, 0.06, abs(fbm(uv * 6.0 + warp * 6.0 + 17.0, ivec2(6), 4)));
	float motif = max(petals, strokes * 0.8) * field;
	float paint = clamp(max(rings, motif), 0.0, 1.0) * PAINT;
	albedo = mix(albedo, COLOR_PAINT * (0.75 + 0.4 * tone), paint);
	float dirt = smoothstep(0.35, 0.9, fbm(uv * 5.0 + 21.0, ivec2(5), 5) * 0.5 + 0.5) * DIRT;
	albedo = mix(albedo, albedo * COLOR_DIRT * 1.8, dirt * 0.6);
	return surface(albedo, 1.0, 0.5 + paint * 0.04, ROUGHNESS + dirt * 0.4, 0.0);
}
]],
	}
)
textures.AddKind(
	"wire_guard",
	{
		cutout = true,
		width = 1024,
		height = 1024,
		defaults = {
			style = 0,
			color = {0.05, 0.05, 0.05},
			roughness = 0.45,
			bump = 0.002,
			rings = 18,
			twist = 5,
			spokes = 12,
			spoke_curve = 1,
			wire = 0.0075,
			spoke_wire = 0.009,
			hole = 0.17,
			soft = 0.002,
		},
		glsl = [[
float wire_cover(float d, float half_width) {
	return 1.0 - smoothstep(half_width - SOFT, half_width + SOFT, d);
}

float wire_height(float d, float half_width) {
	return sqrt(max(0.0, 1.0 - (d * d) / (half_width * half_width)));
}

Surface surface_at(vec2 uv) {
	vec2 p = (uv - 0.5) * 2.0;
	float r = length(p);
	float theta = atan(p.y, p.x);
	float span = 1.0 - HOLE;
	float ring_d;
#if STYLE == 0
	ring_d = abs(fract((r - HOLE) / span * RINGS + 0.5) - 0.5) * span / RINGS;
#else
	ring_d = 1e9;
	float g = TWIST / 6.2831853;

	for (int k = -1; k <= 1; k += 2) {
		float f = (r - HOLE) / span * RINGS + float(k) * theta * g;
		float grad = sqrt(pow(RINGS / span, 2.0) + pow(g / max(r, 1e-3), 2.0));
		ring_d = min(ring_d, abs(fract(f + 0.5) - 0.5) / grad);
	}
#endif
	float inner_d = abs(r - HOLE);
	float spoke_d = abs(fract((theta + SPOKE_CURVE * r) * SPOKES / 6.2831853 + 0.5) - 0.5) * 6.2831853 / SPOKES * r;
	float inside = step(HOLE, r) * step(r, 1.0);
	float ring = wire_cover(ring_d, WIRE * 0.5) * inside;
	float spoke = wire_cover(spoke_d, SPOKE_WIRE * 0.5) * step(HOLE * 0.8, r) * step(r, 1.0);
	float inner = wire_cover(inner_d, SPOKE_WIRE * 0.6) * step(r, 1.0);
	float height = max(max(ring * wire_height(ring_d, WIRE * 0.5), spoke * wire_height(spoke_d, SPOKE_WIRE * 0.5)), inner * wire_height(inner_d, SPOKE_WIRE * 0.6));
	float alpha = max(max(ring, spoke), inner);
	return surface(COLOR * (0.8 + 0.3 * height), alpha, 0.5 + height * 0.5, ROUGHNESS - height * 0.1, 0.0);
}
]],
	}
)
textures.AddKind(
	"flag",
	{
		width = 768,
		height = 512,
		defaults = {
			style = 0,
			color = {0.78, 0.05, 0.04},
			color_emblem = {1.0, 0.82, 0.0},
			roughness = 0.8,
			bump = 0.0015,
			weave = 220,
			fade = 0.15,
			aspect = 1.5,
		},
		glsl = [[
float star5(vec2 p, float r, float rf) {
	const vec2 k1 = vec2(0.809016994375, -0.587785252292);
	const vec2 k2 = vec2(-k1.x, k1.y);
	p.x = abs(p.x);
	p -= 2.0 * max(dot(k1, p), 0.0) * k1;
	p -= 2.0 * max(dot(k2, p), 0.0) * k2;
	p.x = abs(p.x);
	p.y -= r;
	vec2 ba = rf * vec2(-k1.y, k1.x) - vec2(0.0, 1.0);
	float h = clamp(dot(p, ba) / dot(ba, ba), 0.0, r);
	return length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
}

#if STYLE == 1
static const vec2 HAMMER_SICKLE[123] = vec2[](vec2(-0.25120, -0.06371), vec2(-0.23468, -0.08104), vec2(-0.21692, -0.09709), vec2(-0.19801, -0.11179), vec2(-0.17808, -0.12507), vec2(-0.15724, -0.13686), vec2(-0.13559, -0.14709), vec2(-0.11325, -0.15570), vec2(-0.09033, -0.16261), vec2(-0.07519, -0.16616), vec2(-0.05988, -0.16894), vec2(-0.04445, -0.17090), vec2(-0.02894, -0.17202), vec2(-0.01341, -0.17224), vec2(0.00208, -0.17152), vec2(0.01750, -0.16984), vec2(0.03279, -0.16715), vec2(0.04788, -0.16339), vec2(0.06267, -0.15857), vec2(0.07708, -0.15268), vec2(0.09100, -0.14576), vec2(0.10432, -0.13779), vec2(0.11696, -0.12881), vec2(0.12880, -0.11882), vec2(0.13976, -0.10784), vec2(0.15049, -0.09490), vec2(0.15995, -0.08104), vec2(0.16815, -0.06639), vec2(0.17510, -0.05107), vec2(0.18079, -0.03520), vec2(0.18523, -0.01892), vec2(0.18841, -0.00234), vec2(0.19035, 0.01441), vec2(0.19107, 0.03122), vec2(0.19066, 0.04801), vec2(0.18916, 0.06476), vec2(0.18666, 0.08140), vec2(0.18319, 0.09790), vec2(0.17883, 0.11419), vec2(0.17363, 0.13025), vec2(0.16765, 0.14601), vec2(0.15518, 0.17333), vec2(0.14051, 0.19953), vec2(0.12376, 0.22445), vec2(0.10505, 0.24795), vec2(0.08453, 0.26988), vec2(0.06232, 0.29009), vec2(0.03854, 0.30843), vec2(0.01334, 0.32475), vec2(0.03439, 0.32223), vec2(0.05520, 0.31822), vec2(0.07569, 0.31276), vec2(0.09574, 0.30587), vec2(0.11527, 0.29761), vec2(0.13417, 0.28801), vec2(0.15234, 0.27710), vec2(0.16970, 0.26492), vec2(0.18613, 0.25153), vec2(0.20157, 0.23701), vec2(0.21595, 0.22143), vec2(0.22921, 0.20488), vec2(0.24129, 0.18746), vec2(0.25212, 0.16923), vec2(0.26164, 0.15029), vec2(0.26979, 0.13072), vec2(0.27651, 0.11061), vec2(0.28178, 0.09008), vec2(0.28559, 0.06922), vec2(0.28794, 0.04815), vec2(0.28882, 0.02697), vec2(0.28822, 0.00578), vec2(0.28613, -0.01532), vec2(0.28254, -0.03621), vec2(0.27746, -0.05680), vec2(0.27092, -0.07696), vec2(0.26299, -0.09662), vec2(0.25370, -0.11568), vec2(0.24311, -0.13405), vec2(0.23126, -0.15163), vec2(0.21820, -0.16833), vec2(0.20399, -0.18406), vec2(0.18130, -0.20506), vec2(0.15654, -0.22355), vec2(0.13001, -0.23942), vec2(0.10201, -0.25255), vec2(0.07284, -0.26281), vec2(0.04279, -0.27008), vec2(0.01217, -0.27424), vec2(-0.01873, -0.27517), vec2(-0.04955, -0.27278), vec2(-0.07995, -0.26718), vec2(-0.10962, -0.25850), vec2(-0.13827, -0.24687), vec2(-0.16562, -0.23243), vec2(-0.19137, -0.21533), vec2(-0.21523, -0.19568), vec2(-0.23690, -0.17364), vec2(-0.33327, -0.27001), vec2(-0.39538, -0.20790), vec2(0.03859, 0.20391), vec2(-0.03397, 0.13135), vec2(0.29217, -0.19479), vec2(0.21848, -0.26921), vec2(-0.10802, 0.05730), vec2(-0.16532, -0.00000), vec2(-0.25000, 0.08468), vec2(-0.10718, 0.22750), vec2(-0.10051, 0.22694), vec2(-0.09383, 0.22663), vec2(-0.08714, 0.22657), vec2(-0.08045, 0.22675), vec2(-0.07377, 0.22718), vec2(-0.06712, 0.22786), vec2(-0.06049, 0.22878), vec2(-0.05390, 0.22996), vec2(-0.04752, 0.23133), vec2(-0.04119, 0.23295), vec2(-0.03492, 0.23478), vec2(-0.02873, 0.23685), vec2(-0.02261, 0.23913), vec2(-0.01657, 0.24164), vec2(-0.01064, 0.24436), vec2(-0.00480, 0.24730));

float polygon(vec2 p, int first, int count) {
	float d = dot(p - HAMMER_SICKLE[first], p - HAMMER_SICKLE[first]);
	float inside = 1.0;

	for (int i = 0, j = count - 1; i < count; j = i, i++) {
		vec2 a = HAMMER_SICKLE[first + i], b = HAMMER_SICKLE[first + j];
		vec2 e = b - a, w = p - a;
		vec2 c = w - e * clamp(dot(w, e) / dot(e, e), 0.0, 1.0);
		d = min(d, dot(c, c));
		bvec3 cross = bvec3(p.y >= a.y, p.y < b.y, e.x * w.y > e.y * w.x);

		if (all(cross) || all(not(cross))) inside = -inside;
	}

	return inside * sqrt(d);
}
#endif

float emblem(vec2 p) {
	float size = min(ASPECT, 1.0);
	vec2 center = vec2(ASPECT * 0.5, 0.5);
#if STYLE == 0
	return star5(p - center, 0.3 * size, 0.382);
#else
	vec2 q = (p - center) / size;
	return min(polygon(q, 0, 99), polygon(q, 99, 24)) * size;
#endif
}

Surface surface_at(vec2 uv) {
	vec2 p = vec2(uv.x * ASPECT, 1.0 - uv.y);
	float d = emblem(p);
	float ink = 1.0 - smoothstep(-0.002, 0.002, d);
	vec2 threads = sin(uv * vec2(WEAVE * ASPECT, WEAVE) * 3.14159);
	float weave = threads.x * threads.y;
	float tone = fbm(uv * vec2(3.0, 2.0), ivec2(3, 2), 4);
	vec3 albedo = mix(COLOR, COLOR_EMBLEM, ink) * (0.95 + 0.05 * weave + 0.06 * tone);
	albedo = mix(albedo, vec3(dot(albedo, vec3(0.33))) * 1.2, FADE * (0.6 + 0.4 * tone));
	return surface(albedo, 1.0, 0.5 + weave * 0.25 + ink * 0.05, ROUGHNESS - ink * 0.1, 0.4);
}
]],
	}
)
textures.AddKind(
	"foam",
	{
		wrap = true,
		defaults = {
			color = {0.93, 0.93, 0.91},
			color_dirt = {0.42, 0.38, 0.32},
			color_yellow = {0.86, 0.8, 0.62},
			beads = 70,
			roughness = 0.85,
			bump = 0.0025,
			dirt = 0.12,
			yellow = 0,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	vec3 cell = voronoi(uv * BEADS, ivec2(BEADS), 0.85);
	float edge = cell.y - cell.x;
	float bead = sqrt(clamp(edge * 3.0, 0.0, 1.0));
	float groove = 1.0 - smoothstep(0.0, 0.12, edge);
	float tone = fbm(uv * 4.0, ivec2(4), 4);
	float grime = smoothstep(0.25, 0.8, fbm(uv * 3.0 + 9.0, ivec2(3), 5) * 0.5 + 0.5 + tone * 0.2) * DIRT;
	vec3 albedo = mix(COLOR, COLOR_YELLOW, YELLOW * (0.7 + 0.3 * tone)) * (0.96 + 0.05 * cell.z);
	albedo = mix(albedo, COLOR_DIRT, clamp(grime * (0.5 + groove * 0.8), 0.0, 1.0));
	return surface(albedo, 1.0, 0.5 + bead * 0.35 + cell.z * 0.05, ROUGHNESS + groove * 0.1, 0.15);
}
]],
	}
)
textures.AddKind(
	"tape",
	{
		wrap = true,
		defaults = {
			color = {0.95, 0.72, 0.04},
			opacity = 0.72,
			roughness = 0.1,
			bump = 0.0015,
			wrinkles = 0.6,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	float crease = gnoise(vec2(uv.x * 6.0, uv.y * 60.0), ivec2(6, 60)) * 0.5 + 0.5;
	vec3 bubble = voronoi(uv * 30.0, ivec2(30), 1.0);
	float spot = (1.0 - smoothstep(0.0, 0.18, bubble.x)) * step(0.8, bubble.z);
	float tone = fbm(uv * 5.0, ivec2(5), 3);
	float alpha = clamp(OPACITY * (0.9 + 0.2 * tone) - spot * 0.15, 0.0, 1.0);
	vec3 albedo = COLOR * (0.95 + 0.08 * crease + spot * 0.1);
	float height = 0.5 + (crease - 0.5) * WRINKLES * 0.5 + spot * 0.2;
	return surface(albedo, alpha, height, ROUGHNESS + (1.0 - crease) * 0.08, 0.0);
}
]],
	}
)
textures.AddKind(
	"flyer",
	{
		width = 256,
		height = 384,
		defaults = {
			color = {0.95, 0.94, 0.9},
			color_ink = {0.1, 0.1, 0.1},
			color_accent = {0.85, 0.12, 0.08},
			roughness = 0.75,
			bump = 0.001,
			wear = 0.4,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	vec3 albedo = COLOR;
	float header = step(uv.y, 0.16);
	albedo = mix(albedo, COLOR_ACCENT, header);
	float row = floor((uv.y - 0.2) / 0.055);
	float in_row = fract((uv.y - 0.2) / 0.055);
	float words = step(0.5, gnoise(vec2(uv.x * 14.0, row * 3.7), ivec2(14, 1 << 20)) + 0.6);
	float line_end = 0.6 + 0.35 * hash1(ivec2(int(row), 3));
	float text = step(0.2, uv.y) * step(uv.y, 0.78) * step(0.3, in_row) * step(in_row, 0.75) * words * step(0.08, uv.x) * step(uv.x, line_end);
	float picture = step(0.82, uv.y) * step(uv.y, 0.95) * step(0.1, uv.x) * step(uv.x, 0.45);
	vec3 photo = mix(vec3(0.35, 0.45, 0.25), vec3(0.6, 0.5, 0.3), fbm(uv * 20.0, ivec2(20), 3) * 0.5 + 0.5);
	float phone = step(0.82, uv.y) * step(uv.y, 0.92) * step(0.5, uv.x) * step(uv.x, 0.92);
	float header_text = header * step(0.05, uv.y) * step(uv.y, 0.11) * step(0.1, uv.x) * step(uv.x, 0.9) * step(0.45, gnoise(vec2(uv.x * 10.0, 7.0), ivec2(10, 1 << 20)) + 0.6);
	albedo = mix(albedo, COLOR_INK, text);
	albedo = mix(albedo, photo, picture);
	albedo = mix(albedo, COLOR_ACCENT, phone);
	albedo = mix(albedo, vec3(1.0), header_text);
	float age = smoothstep(0.3, 0.9, fbm(uv * 4.0 + 3.0, ivec2(4), 4) * 0.5 + 0.5) * WEAR;
	albedo = mix(albedo, albedo * vec3(0.85, 0.8, 0.68), age);
	float crease = 1.0 - smoothstep(0.0, 0.02, abs(uv.y - 0.5));
	return surface(albedo, 1.0, 0.5 - crease * 0.2 + gnoise(uv * 40.0, ivec2(40)) * 0.05, ROUGHNESS, 0.3);
}
]],
	}
)
textures.AddKind(
	"roof_tiles",
	{
		wrap = true,
		defaults = {
			color = {0.62, 0.24, 0.13},
			color_dark = {0.38, 0.14, 0.08},
			columns = 8,
			rows = 6,
			roughness = 0.7,
			bump = 0.008,
			grime = 0.3,
		},
		glsl = [[
Surface surface_at(vec2 uv) {
	vec2 p = uv * vec2(COLUMNS, ROWS);
	float row = floor(p.y);
	float u = fract(p.x + 0.5 * mod(row, 2.0));
	float v = fract(p.y);
	float curve = sin(u * 3.14159);
	float overlap = smoothstep(0.0, 0.12, v) * (0.55 + 0.45 * v);
	float pick = hash1(ivec2(int(floor(p.x + 0.5 * mod(row, 2.0))), int(row)));
	vec3 albedo = mix(COLOR_DARK, COLOR, 0.55 + 0.45 * pick) * (0.75 + 0.25 * curve);
	float dirt = smoothstep(0.3, 0.8, fbm(uv * 3.0, ivec2(3), 4) * 0.5 + 0.5) * GRIME;
	albedo = mix(albedo, albedo * vec3(0.45, 0.42, 0.36), dirt * (1.0 - curve * 0.5));
	return surface(albedo, 1.0, curve * 0.6 * overlap + v * 0.2, ROUGHNESS + dirt * 0.2, 0.0);
}
]],
	}
)
return textures
