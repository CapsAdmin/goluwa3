local textures = import("goluwa/render3d/procedural/textures.lua")
local CHIPS = [[
float chip_layer(float2 uv, float cells, float fill, float seed, float scale, out float pick) {
	int2 period = int2(int(cells));
	float2 q = uv * cells + float2(fbm(uv * 6.0 + seed, int2(6), 3), fbm(uv * 6.0 + seed + 9.0, int2(6), 3)) * 0.35;
	float3 cell = voronoi(q, period, 0.95);
	pick = frac(cell.z * 17.31 + seed);
	float size = lerp(0.18, 0.42, frac(cell.z * 5.7 + seed * 0.3)) * scale;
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
Surface surface_at(float2 uv) {
	float peel = gnoise(uv * 120.0, int2(120)) * 0.5 + 0.5;
	float raised = 0.0;

	if (EMBOSS > 0.0) {
		float2 cell = abs(frac(uv * EMBOSS) - 0.5);
		float2 diamond = abs(frac(float2(uv.x + uv.y, uv.x - uv.y) * EMBOSS) - 0.5);
		raised = (1.0 - smoothstep(0.015, 0.035, 0.5 - max(cell.x, cell.y))) + (1.0 - smoothstep(0.01, 0.03, abs(min(diamond.x, diamond.y)))) * step(max(cell.x, cell.y), 0.42) * 0.6;
	}

	float tone = fbm(uv * 3.0, int2(3), 4);
	float3 albedo = COLOR * (1.0 + tone * 0.06);
	float scratch = 0.0;

	for (int i = 0; i < 3; i++) {
		float2 q = uv * float2(18.0 + float(i) * 7.0, 5.0 + float(i) * 3.0) + float(i) * 11.0;
		float line = 1.0 - smoothstep(0.0, 0.025, abs(gnoise(q, int2(18 + i * 7, 5 + i * 3))));
		float patch_mask = smoothstep(0.55, 0.8, fbm(uv * 4.0 + float(i) * 5.0, int2(4), 3) * 0.5 + 0.5);
		scratch = max(scratch, line * patch_mask);
	}

	scratch *= SCUFFS;
	albedo = lerp(albedo, min(albedo * 1.35 + 0.06, float3(1.0)), scratch);
	float grime = smoothstep(0.2, 0.7, fbm(uv * 5.0 + 7.0, int2(5), 5) * 0.5 + 0.5) * DIRT;
	albedo = lerp(albedo, COLOR_DIRT * (albedo + 0.3), grime * 0.5);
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
// a board cut along the trunk: growth rings are circles around a pith that lies `depth` under the face
// and wanders across it, so the face shows straight grain at the edges and arches where it nears the pith
Surface surface_at(float2 uv) {
	float drift = fbm(float2(uv.x, uv.y * 2.0), int2(1, 2), 4);
	float depth = 0.03 + 0.045 * (fbm(uv * 2.0 + 5.0, int2(2, 2), 3) * 0.5 + 0.5);
	float across = sin(PI * (uv.y * 2.0 + drift * 0.35)) / TAU;
	float radius = sqrt(across * across + depth * depth);
	float wobble = fbm(float2(uv.x * 2.0, uv.y * 10.0) + 3.0, int2(2, 10), 3);
	float3 knot_cells = voronoi(uv * float2(2.0, 3.0), int2(2, 3), 0.9);
	float has_knot = step(1.0 - KNOTS, knot_cells.z);
	float knot_d = knot_cells.x / lerp(0.5, 1.1, frac(knot_cells.z * 7.3));
	float swirl = has_knot * (1.0 - smoothstep(0.06, 0.5, knot_d));
	float core = has_knot * (1.0 - smoothstep(0.06, 0.1, knot_d));
	float coord = radius * RINGS * 2.0 + wobble * 0.12 + swirl * swirl * 2.5;
	coord = lerp(coord, knot_d * 70.0, core);
	float index = floor(coord);
	float t = coord - index;
	// each ring darkens slowly into its late wood and ends abruptly; no two rings are equally dark
	float late = pow(smoothstep(0.2, 0.93, t), 2.0) * (1.0 - smoothstep(0.93, 1.0, t)) * (0.55 + 0.45 * hash1(int2(int(index), 5)));
	float fibre = gnoise(float2(uv.x * 5.0, uv.y * 420.0), int2(5, 420)) * 0.5 + 0.5;
	float streak = gnoise(float2(uv.x * 2.0, uv.y * 90.0) + 7.0, int2(2, 90));
	float pore = smoothstep(0.25, 0.5, gnoise(float2(uv.x * 40.0, uv.y * 600.0) + 2.0, int2(40, 600))) * (1.0 - late);
	float tone = fbm(float2(uv.x * 2.0, uv.y * 5.0) + 9.0, int2(2, 5), 4);
	float3 albedo = lerp(COLOR_EARLY, COLOR_LATE, saturate(late * 0.75 + streak * 0.2));
	albedo *= (0.94 + 0.1 * fibre) * (1.0 + 0.12 * tone) * (1.0 - 0.2 * pore);
	albedo = lerp(albedo, COLOR_LATE * 0.7, max(swirl - core, 0.0) * 0.35);
	albedo = lerp(albedo, COLOR_LATE * lerp(0.35, 0.6, t), core * 0.9);
	float weather = GREY * (0.7 + 0.3 * (fbm(uv * float2(3.0, 9.0) + 2.0, int2(3, 9), 4) * 0.5 + 0.5));
	float crack = GREY * smoothstep(0.3, 0.45, gnoise(float2(uv.x * 3.0, uv.y * 60.0) + 4.0, int2(3, 60))) * smoothstep(-0.2, 0.3, gnoise(float2(uv.x * 4.0, uv.y * 9.0) + 8.0, int2(4, 9)));
	albedo = lerp(albedo, COLOR_GREY * (0.75 + 0.3 * fibre) * lerp(1.0, 0.8, late), weather);
	albedo *= 1.0 - 0.6 * crack;
	// weather eats the soft early wood, so the late wood of a grey board stands proud
	float height = 0.5 + (late - 0.4) * 0.05 * GREY - (1.0 - fibre) * 0.02 * (1.0 + GREY * 2.0) - pore * 0.02 - crack * 0.25 - core * 0.03;
	return surface(albedo, 1.0, height, ROUGHNESS + pore * 0.1 + GREY * 0.25 + core * 0.05 - late * 0.05, 0.0);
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
Surface surface_at(float2 uv) {
	float brush = gnoise(float2(uv.x * 3.0, uv.y * 400.0), int2(3, 400)) * 0.5 + 0.5;
	float scratch = 0.0;

	for (int i = 0; i < 4; i++) {
		float2 q = uv * float2(9.0 + float(i) * 5.0, 9.0 + float(i) * 4.0) + float(i) * 13.0;
		float line = 1.0 - smoothstep(0.0, 0.02, abs(gnoise(q, int2(9 + i * 5, 9 + i * 4))));
		scratch = max(scratch, line * smoothstep(0.5, 0.75, fbm(uv * 3.0 + float(i) * 7.0, int2(3), 3) * 0.5 + 0.5));
	}

	scratch *= SCRATCHES;
	float stain = smoothstep(0.3, 0.75, fbm(uv * 4.0 + 5.0, int2(4), 5) * 0.5 + 0.5) * STAINS;
	float3 albedo = COLOR * (1.0 + (brush - 0.5) * 0.12 * BRUSHED);
	albedo = lerp(albedo, albedo * COLOR_STAIN * 1.6, stain);
	albedo = lerp(albedo, min(albedo * 1.15, float3(1.0)), scratch);
	float roughness = ROUGHNESS + (brush - 0.5) * 0.15 * BRUSHED + stain * 0.25 - scratch * 0.1;
	float height = 0.5 + (brush - 0.5) * 0.05 * BRUSHED - scratch * 0.1;

	if (KNURL > 0.0) {
		float2 diamond = float2(uv.x + uv.y, uv.x - uv.y) * KNURL;
		float2 cell = abs(frac(diamond) - 0.5);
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
float2 blend_at(float2 uv) {
	float clumps = fbm(uv * 6.0 + 31.0, int2(6), 4);
	float grit = gnoise(uv * 300.0, int2(300));
	return float2(BLEND_SOFT, clamp(0.5 + clumps * 0.3 + grit * 0.08, 0.0, 1.0));
}

Surface surface_at(float2 uv) {
	float tone = fbm(uv * 4.0, int2(4), 4);
	float3 albedo = COLOR * (0.94 + 0.1 * tone);
	float pick_small, pick_large;
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick_small);
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.35, 11.0, CHIP_SIZE, pick_large);
	float3 chip_small = pick_small < 0.85 ? COLOR_CHIP : (pick_small < 0.97 ? COLOR_CHIP2 : COLOR_CHIP3);
	float3 chip_large = pick_large < 0.75 ? COLOR_CHIP : (pick_large < 0.95 ? COLOR_CHIP2 : COLOR_CHIP3);
	albedo = lerp(albedo, chip_small * (0.92 + 0.12 * tone), small_chip);
	albedo = lerp(albedo, chip_large * (0.9 + 0.14 * tone), large_chip);
	float chip = max(small_chip, large_chip);
	float dirt = smoothstep(0.25, 0.75, fbm(uv * 3.0 + 5.0, int2(3), 5) * 0.5 + 0.5) * GRIME;
	albedo = lerp(albedo, albedo * COLOR_GRIME * 1.8, dirt * 0.6);
	float pits = smoothstep(0.75, 0.95, gnoise(uv * 140.0, int2(140)) * 0.5 + 0.5);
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
Surface surface_at(float2 uv) {
	float2 p = frac(uv);
	float warp = abs(frac(uv.x * 260.0) - 0.5);
	float weft = abs(frac(uv.y * 260.0) - 0.5);
	float weave = lerp(warp, weft, step(0.5, frac(floor(uv.x * 260.0) * 0.5 + floor(uv.y * 260.0) * 0.5)));
	float tone = fbm(uv * float2(3.0, 5.0), int2(3, 5), 4);
	float3 albedo = COLOR * (0.95 + 0.08 * tone) * (0.96 + 0.06 * weave);
	float fade = smoothstep(0.2, 0.9, 1.0 - p.y + tone * 0.3) * FADE;
	albedo = lerp(albedo, float3(dot(albedo, float3(0.33))) * 1.15, fade * 0.6);
	float runs = smoothstep(0.55, 0.85, fbm(float2(uv.x * 14.0, uv.y * 2.0) + 7.0, int2(14, 2), 4) * 0.5 + 0.5);
	float blotch = smoothstep(0.62, 0.8, fbm(uv * 6.0 + 3.0, int2(6), 5) * 0.5 + 0.5);
	float stain = max(runs * smoothstep(0.3, 1.0, p.y), blotch) * STAINS;
	albedo = lerp(albedo, albedo * COLOR_STAIN * 1.4, stain);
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
float2 fan_cell(float2 p) {
	float r = length(p);
	float a = atan2(p.y, p.x);
	float outer = RING_START + RINGS * RING_WIDTH;

	if (r < RING_START) {
		return float2(RING_START - r, 1.0);
	}

	if (r < outer) {
		float ring = floor((r - RING_START) / RING_WIDTH);
		float r0 = RING_START + ring * RING_WIDTH;
		float n = max(2.0, floor(PI * 0.5 * (r0 + RING_WIDTH * 0.5) / CELL + 0.5));
		float seg = a / (PI * 0.5) * n;
		float k = floor(seg);
		float along = min(frac(seg), 1.0 - frac(seg)) * (PI * 0.5 / n) * r;
		float across = min(r - r0, r0 + RING_WIDTH - r);
		return float2(min(along, across), 10.0 + ring * 50.0 + k);
	}

	float2 g = (float2(1.0) - p) / GRID;
	float2 f = frac(g);
	float d = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) * GRID;
	return float2(min(d, r - outer), 500.0 + floor(g.x) * 13.0 + floor(g.y));
}
#endif

#if STYLE == 2
float2 circle_cell(float2 p) {
	float2 center = float2(0.5);
	float2 inner_center = center - normalize(float2(1.0)) * (CIRCLE_RADIUS - INNER_RADIUS);
	float r = length(p - center);
	float ri = length(p - inner_center);
	float big = abs(r - CIRCLE_RADIUS);

	if (r < CIRCLE_RADIUS) return float2(min(big, abs(ri - INNER_RADIUS)), ri < INNER_RADIUS ? 2.0 : 1.0);

	float2 g = p / GRID;
	float2 f = frac(g);
	float d = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) * GRID;
	return float2(min(d, big), 500.0 + floor(g.x) * 13.0 + floor(g.y));
}
#endif

#if STYLE == 3
float2 petal_cell(float2 q) {
	float2 a = abs(q - 0.5) * 2.0;
	float d = min(min(a.x, a.y), min(abs(a.x - PETAL), abs(a.y - PETAL)));
	d = min(d, segment(a, float2(0.0, PETAL_ARM), float2(PETAL, PETAL_ARM)).x);
	d = min(d, segment(a, float2(PETAL_ARM, 0.0), float2(PETAL_ARM, PETAL)).x);
	float2 c = a - PETAL;
	float petal = length(max(c, 0.0));

	if (c.x >= 0.0 && c.y >= 0.0) d = min(d, abs(petal - (PETAL_ARM - PETAL)));

	float id = step(PETAL, a.x) + 2.0 * step(PETAL, a.y) + 4.0 * step(PETAL_ARM, a.x) + 8.0 * step(PETAL_ARM, a.y) + 16.0 * step(PETAL_ARM - PETAL, petal) + 32.0 * step(0.5, q.x) + 64.0 * step(0.5, q.y);
	return float2(d * 0.5, id);
}
#endif

#if STYLE == 4
float2 arc_cell(float2 q) {
	float2 v = q - ARC_CENTER;
	float r = length(v);
	bool open_side = v.x > 0.0 && v.y > 0.0;
	float radial = min(abs(v.x), abs(v.y));

	if (r < ARC_RADII.x) return float2(ARC_RADII.x - r, 1.0);

	if (!open_side && r < ARC_RADII.z) {
		float d = min(min(r - ARC_RADII.x, abs(r - ARC_RADII.y)), min(ARC_RADII.z - r, radial));
		return float2(d, 2.0 + step(ARC_RADII.y, r) + 2.0 * step(0.0, v.x) + 4.0 * step(0.0, v.y));
	}

	float2 g = q / GRID;
	float2 f = frac(g);
	float d = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) * GRID;
	d = min(d, r - ARC_RADII.x);

	if (open_side && r < ARC_RADII.z) d = min(d, radial);

	if (!open_side) d = min(d, r - ARC_RADII.z);

	return float2(d, 500.0 + floor(g.x) * 13.0 + floor(g.y));
}
#endif

#if STYLE == 5
float2 octagon_cell(float2 q) {
	float2 v = abs(q - 0.5);
	float k = (2.0 * OCTAGON - OCTAGON_CUT) * 0.70710678;
	float sd = max(max(v.x, v.y) - OCTAGON, (v.x + v.y) * 0.70710678 - k);

	if (sd < 0.0) return float2(-sd, 1.0);

	float2 g = q * 3.0;
	float2 f = frac(g);
	float d = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) / 3.0;
	return float2(min(d, sd), 10.0 + floor(g.x) + floor(g.y) * 3.0);
}
#endif

#if STYLE == 7
float3 hex_cell(float2 uv) {
	const float2 s = float2(1.0, 1.7320508);
	float2 q = uv * float2(TILES, ROWS * s.y);
	float4 c = floor(float4(q, q - float2(0.5, 0.8660254)) / s.xyxy) + 0.5;
	float4 h = float4(q - c.xy * s, q - (c.zw + 0.5) * s);
	float4 pick = dot(h.xy, h.xy) < dot(h.zw, h.zw) ? float4(h.xy, c.xy) : float4(h.zw, c.zw + 0.5);
	float2 a = abs(pick.xy);
	float edge = 0.5 - max(a.x, dot(a, float2(0.5, 0.8660254)));
	return float3(edge / TILES, floored_mod(pick.z * 2.0, TILES * 2.0), floored_mod(pick.w * 2.0, ROWS * 2.0));
}
#endif

#if STYLE == 6
float3 paver_cell(float2 uv) {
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
	float x = uv.x + floored_mod(row, 2.0) * length_ * 0.5;
	float col = floor(x / length_);
	float fx = x - col * length_;
	float along = min(fx, length_ - fx);
	return float3(min(across, along), col, row);
}
#endif

Surface surface_at(float2 uv) {
#if STYLE == 6
	float3 paver = paver_cell(uv);
	float2 tile = paver.yz;
	float2 p = float2(0.5);
	float2 cell = float2(paver.x, paver.y * 31.0 + paver.z);
#elif STYLE == 7
	float3 hex = hex_cell(uv);
	float2 tile = hex.yz;
	float2 p = float2(0.5);
	float2 cell = float2(hex.x, hex.y * 31.0 + hex.z);
#elif STYLE == 0 || STYLE == 2
	float2 p = MIRROR ? abs(uv - 0.5) * 2.0 : frac(uv);
	float2 tile = MIRROR ? step(float2(0.5), uv) : float2(0.0);
#if STYLE == 0
	float2 cell = fan_cell(p);
#else
	float2 cell = circle_cell(p);
#endif
#else
	float2 grid = float2(TILES, ROWS > 0.0 ? ROWS : TILES);
	float2 g = uv * grid;
	g.x += BOND * floor(g.y);
	float2 tile = floor(g);
	float2 p = frac(g);

	if (MIRROR) p = lerp(p, 1.0 - p, floored_mod(tile, 2.0));

#if STYLE == 1
	float2 cell = float2(1.0, 0.0);
#elif STYLE == 3
	float2 cell = petal_cell(p);
#elif STYLE == 4
	float2 cell = arc_cell(p);
#else
	float2 cell = octagon_cell(p);
#endif
#endif
	float tile_tone = rand(int(tile.x + tile.y * 17.0), 3) - 0.5;
	float joint = min(min(p.x, p.y), min(1.0 - p.x, 1.0 - p.y));
	float top = smoothstep(GROOVE * 0.35, GROOVE * 1.1, cell.x) * smoothstep(JOINT * 0.5, JOINT * 1.6, joint);
	float cell_tone = rand(int(cell.y) + int(tile.x * 7.0 + tile.y * 13.0) * 1000, 5) - 0.5;
	float tone = fbm(uv * 4.0, int2(4), 4);
	float3 albedo = COLOR * (1.0 + 0.05 * tone + (0.06 * cell_tone + 0.05 * tile_tone) * VARIATION);

	if (VEINS > 0.0) {
		float2 q = uv * 3.0 + tile * 1.7;
		float warp = fbm(q * 1.5 + 4.0, int2(1 << 20), 4);
		float vein = 1.0 - smoothstep(0.0, 0.08, abs(fbm(q + warp * 0.8, int2(1 << 20), 4)));
		float cloud = fbm(q * 1.2 + 9.0, int2(1 << 20), 5);
		albedo *= 1.0 + cloud * 0.18 * VEINS;
		albedo = lerp(albedo, albedo * 1.15 + 0.015, vein * VEINS * 0.35);
	}
	float pick_small, pick_large;
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick_small);
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.35, 11.0, CHIP_SIZE, pick_large);
	float3 chip_small = pick_small < 0.85 ? COLOR_CHIP : (pick_small < 0.97 ? COLOR_CHIP2 : COLOR_CHIP3);
	float3 chip_large = pick_large < 0.75 ? COLOR_CHIP : (pick_large < 0.95 ? COLOR_CHIP2 : COLOR_CHIP3);
	albedo = lerp(albedo, chip_small * (0.92 + 0.1 * tone), small_chip * top);
	albedo = lerp(albedo, chip_large * (0.9 + 0.12 * tone), large_chip * top);
	float dirt = smoothstep(0.3, 0.8, fbm(uv * 3.0 + 5.0, int2(3), 5) * 0.5 + 0.5) * GRIME;
	albedo = lerp(lerp(albedo * 0.55, COLOR_GROUT * (0.95 + 0.1 * tone), GROUT), albedo, top);
	albedo = lerp(albedo, albedo * COLOR_GRIME * 1.6, max(dirt * 0.5, (1.0 - top) * min(GRIME * 1.5, 1.0) * 0.7));
	float dome = smoothstep(0.0, 0.03, cell.x) * 0.06;
	float height = 0.2 + (0.7 + tile_tone * 0.12) * top + dome + max(small_chip, large_chip) * 0.01 * top;
	return surface(albedo, 1.0, height, lerp(0.92, ROUGHNESS + dirt * 0.2, top), 0.0);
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
Surface surface_at(float2 uv) {
	float2 g = float2(uv.x * STAKES, uv.y * ROWS);
	float2 cell = floor(g);
	float2 f = frac(g);
	bool over = TWILL > 0.5 ? floored_mod(cell.x + cell.y, 4.0) < 2.0 : floored_mod(cell.x + cell.y, 2.0) < 1.0;

	float strand = smoothstep(0.0, 0.12, f.y) * smoothstep(1.0, 0.88, f.y);
	float stake = smoothstep(0.25, 0.35, f.x) * smoothstep(0.75, 0.65, f.x);
	float round_y = sqrt(max(1.0 - pow(f.y * 2.0 - 1.0, 2.0), 0.0));
	float round_x = sqrt(max(1.0 - pow((f.x - 0.5) * 4.0, 2.0), 0.0));
	float fibre = gnoise(float2(uv.x * 160.0, uv.y * ROWS * 3.0), int2(160, int(ROWS) * 3)) * 0.5 + 0.5;
	float tone = rand(int(cell.y) * 31 + int(cell.x), 7) - 0.5;
	float3 weft = COLOR * (0.88 + 0.16 * fibre + 0.1 * tone) * (0.75 + 0.25 * round_y);
	float3 warp = COLOR_STAKE * (0.85 + 0.3 * round_x);
	float3 gap = COLOR_STAKE * 0.35;
	float3 albedo;
	float height;

	if (over) {
		albedo = lerp(gap, weft, strand);
		height = 0.55 + 0.35 * round_y * strand;
	} else {
		albedo = lerp(lerp(gap, weft * 0.8, strand), warp, stake);
		height = lerp(0.35 + 0.25 * round_y * strand, 0.6 + 0.2 * round_x, stake);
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
float asphalt_stones(float2 uv) {
	float pick;
	return max(chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick), chip_layer(uv, LARGE, CHIPS * 0.3, 11.0, CHIP_SIZE, pick));
}

float2 blend_at(float2 uv) {
	float drift = fbm(uv * 5.0 + 21.0, int2(5), 4);
	float grit = gnoise(uv * 1400.0, int2(1400)) * 0.5 + 0.5;
	return float2(DUST_SOFT, clamp(0.5 + asphalt_stones(uv) * 0.2 + drift * 0.1 + (grit - 0.5) * 0.12, 0.0, 1.0));
}

Surface surface_at(float2 uv) {
	float broad = fbm(uv * 2.0 + 3.0, int2(2), 5);
	float blotch = fbm(uv * 6.0 + 11.0, int2(6), 4);
	float wear = clamp(WEAR + broad * 0.35 * MOTTLE, 0.0, 1.0);
	float3 binder = lerp(COLOR, COLOR_OXIDIZED, wear) * (1.0 + blotch * 0.12 * MOTTLE);
	float pick_small, pick_large;
	float exposed = lerp(0.35, 1.0, wear);
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick_small) * exposed;
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.3, 11.0, CHIP_SIZE, pick_large) * exposed;
	float3 chip_small = pick_small < 0.4 ? COLOR_CHIP : (pick_small < 0.8 ? COLOR_CHIP2 : COLOR_CHIP3);
	float3 chip_large = pick_large < 0.5 ? COLOR_CHIP : (pick_large < 0.85 ? COLOR_CHIP2 : COLOR_CHIP3);
	float coat = lerp(0.6, 0.0, wear);
	float grit = gnoise(uv * 1400.0, int2(1400)) * 0.5 + 0.5;
	float3 albedo = binder * (0.9 + 0.2 * grit);
	albedo = lerp(albedo, lerp(chip_small, binder, coat), small_chip);
	albedo = lerp(albedo, lerp(chip_large, binder, coat), large_chip);
	float chip = max(small_chip, large_chip);
	float pores = smoothstep(0.62, 0.9, gnoise(uv * 700.0, int2(700)) * 0.5 + 0.5) * (1.0 - chip) * wear;
	float low = 1.0 - chip;
	float dust_field = smoothstep(0.2, 0.8, fbm(uv * 4.0 + 7.0, int2(4), 5) * 0.5 + 0.5 + DUST - 0.5);
	float dust = clamp(dust_field * DUST * 1.2, 0.0, 1.0) * lerp(0.35, 1.0, low);
	albedo = lerp(albedo * (1.0 - pores * 0.5), COLOR_DUST * (0.92 + 0.12 * blotch) * (0.9 + 0.2 * grit), dust * 0.6);
	float height = 0.45 + chip * lerp(0.15, 0.5, wear) + grit * 0.12 - pores * 0.3 + dust * 0.05;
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
float concrete_stones(float2 uv) {
	float pick;
	return max(chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick), chip_layer(uv, LARGE, CHIPS * 0.3, 11.0, CHIP_SIZE, pick));
}

float2 blend_at(float2 uv) {
	float drift = fbm(uv * 5.0 + 21.0, int2(5), 4);
	float grit = gnoise(uv * 1400.0, int2(1400)) * 0.5 + 0.5;
	return float2(DUST_SOFT, clamp(0.5 + concrete_stones(uv) * 0.15 + drift * 0.1 + (grit - 0.5) * 0.12, 0.0, 1.0));
}

float crack_line(float2 p, int id, int n) {
	float side = rand(id, n);
	float t0 = rand(id, n + 1);
	float t1 = rand(id, n + 2);
	float2 a = side < 0.5 ? float2(t0, 0.0) : float2(0.0, t0);
	float2 b = side < 0.5 ? float2(t1, 1.0) : float2(1.0, t1);

	if (rand(id, n + 3) < 0.35) b = side < 0.5 ? float2(1.0, t1) : float2(t1, 1.0);

	float2 warp = float2(fbm(p * 7.0 + float(n), 4), fbm(p * 7.0 + float(n) + 13.0, 4)) * 0.05;
	warp += float2(gnoise(p * 60.0 + float(n)), gnoise(p * 60.0 + float(n) + 7.0)) * 0.004;
	return segment(p + warp, a, b).x;
}

Surface surface_at(float2 uv) {
	float2 g = uv * SLABS;
	float2 slab = floor(g);
	float2 f = g - slab;
	int id = int(floored_mod(slab.x, SLABS) + floored_mod(slab.y, SLABS) * 17.0);
	float2 edge2 = min(f, 1.0 - f) / SLABS;
	float edge = min(edge2.x, edge2.y);
	float spall = smoothstep(0.55, 0.85, fbm(uv * 90.0, int2(90), 3) * 0.5 + 0.5) * SPALL;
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
		float2 lo = float2(rand(id, 51), rand(id, 52)) * 0.6 + 0.05;
		float2 size = float2(rand(id, 53), rand(id, 54)) * 0.3 + 0.1;
		float2 q = f + float2(fbm(f * 9.0, 3), fbm(f * 9.0 + 5.0, 3)) * 0.015;
		float2 d = min(q - lo, lo + size - q);
		patched = smoothstep(0.0, 0.004, min(d.x, d.y));
	}

	float broad = fbm(uv * 3.0 + 3.0, int2(3), 5);
	float blotch = fbm(uv * 8.0 + 11.0, int2(8), 4);
	float grit = gnoise(uv * 1400.0, int2(1400)) * 0.5 + 0.5;
	float broom = gnoise(float2(uv.x * 24.0, uv.y * 1600.0), int2(24, 1600)) * BROOM;
	float wear = clamp(WEAR + broad * 0.4, 0.0, 1.0);
	float pick_small, pick_large;
	float small_chip = chip_layer(uv, SMALL, CHIPS, 3.0, CHIP_SIZE, pick_small) * lerp(0.3, 1.0, wear);
	float large_chip = chip_layer(uv, LARGE, CHIPS * 0.3, 11.0, CHIP_SIZE, pick_large) * wear;
	float3 chip_small = pick_small < 0.5 ? COLOR_CHIP : (pick_small < 0.85 ? COLOR_CHIP2 : COLOR_CHIP3);
	float3 chip_large = pick_large < 0.5 ? COLOR_CHIP : (pick_large < 0.85 ? COLOR_CHIP2 : COLOR_CHIP3);
	float3 base = lerp(COLOR * (1.0 + (rand(id, 3) - 0.5) * 0.1), COLOR_PATCH, patched);
	float3 albedo = base * (1.0 + broad * 0.08 + blotch * 0.05) * (0.94 + 0.12 * grit) * (1.0 + broom * 0.04);
	albedo = lerp(albedo, chip_small, small_chip * 0.8);
	albedo = lerp(albedo, chip_large, large_chip * 0.8);
	float stain = smoothstep(0.62, 0.85, fbm(uv * 10.0 + 31.0, int2(10), 5) * 0.5 + 0.5) * STAINS;
	albedo = lerp(albedo, albedo * COLOR_STAIN * 2.2, stain * 0.7);
	float grime = 1.0 - smoothstep(width, width * 14.0, edge);
	albedo *= 1.0 - grime * 0.18 - joint * 0.55 - crack * 0.5 - chipped * 0.12;
	float dust_field = smoothstep(0.2, 0.8, fbm(uv * 4.0 + 7.0, int2(4), 5) * 0.5 + 0.5 + DUST - 0.5);
	float dust = clamp(dust_field * DUST * 1.2 + joint * 0.6 + crack * 0.4, 0.0, 1.0);
	albedo = lerp(albedo, COLOR_DUST * (0.9 + 0.15 * blotch) * (0.9 + 0.2 * grit), dust * 0.5 * (1.0 - joint * 0.6));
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
float2 lump(float2 uv, float cells, float amount, float seed, out float id) {
	int2 period = int2(int(cells));
	float2 q = uv * cells + float2(fbm(uv * 8.0 + seed, int2(8), 3), fbm(uv * 8.0 + seed + 7.0, int2(8), 3)) * 0.5;
	float3 v = voronoi(q, period, 0.9);
	id = v.z;
	float on = step(1.0 - amount, frac(v.z * 7.13 + seed));
	float r = lerp(0.3, 0.62, frac(v.z * 3.7 + seed));
	float squash = 1.0 + 0.25 * gnoise(q * 3.0, period * 3);
	float d = v.x * squash / r;
	return float2(sqrt(max(1.0 - d * d, 0.0)) * on * lerp(0.5, 1.0, frac(v.z * 5.3)), on * (1.0 - smoothstep(0.9, 1.15, d)));
}

float straw_at(float2 uv) {
	float cells = 14.0;
	float2 g = uv * cells;
	float2 c = floor(g);
	float best = 0.0;

	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			int2 cell = wrap(int2(c) + int2(x, y), int2(14));

			if (hash1(cell + int2(31, 17)) > STRAW) continue;

			float2 center = c + float2(x, y) + hash2(cell);
			float angle = hash1(cell + int2(5, 9)) * TAU;
			float2 dir = float2(cos(angle), sin(angle)) * lerp(0.1, 0.3, hash1(cell + int2(3, 3)));
			float d = segment(g, center - dir, center + dir).x / cells;
			best = max(best, 1.0 - smoothstep(0.0003, 0.0007, d));
		}
	}

	return best;
}

float2 blend_at(float2 uv) {
	float id;
	float clod = lump(uv, CLODS, 0.8, 3.0, id).x;
	float drift = fbm(uv * 5.0 + 21.0, int2(5), 4);
	float grit = gnoise(uv * 700.0, int2(700)) * 0.5 + 0.5;
	return float2(BLEND_SOFT, clamp(0.5 + clod * 0.2 + drift * 0.15 + (grit - 0.5) * 0.15, 0.0, 1.0));
}

Surface surface_at(float2 uv) {
	float broad = fbm(uv * 3.0, int2(3), 5);
	float wet = clamp(MOISTURE * (0.75 + 0.6 * fbm(uv * 4.0 + 13.0, int2(4), 4)), 0.0, 1.0);
	float clod_id, crumb_id, grain_id, stone_id;
	float2 clod = lump(uv, CLODS, CLOD_AMOUNT, 3.0, clod_id);
	float2 crumb = lump(uv, CRUMBS, CRUMB_AMOUNT, 11.0, crumb_id);
	float2 grain = lump(uv, GRAINS, GRAIN_AMOUNT, 17.0, grain_id);
	float2 stone = lump(uv, STONES, STONE_AMOUNT, 23.0, stone_id);
	float fine = gnoise(uv * 700.0, int2(700)) * 0.5 + 0.5;
	float rough = 0.75 + 0.5 * (gnoise(uv * 260.0, int2(260)) * 0.5 + 0.5);
	float matrix = 0.2 + broad * 0.1 + fine * 0.03 + grain.x * 0.12 * rough;
	float lumps = max(clod.x * 0.22, crumb.x * 0.14) * rough;
	float height = max(matrix, 0.2 + broad * 0.1 + lumps);
	float top = max(clod.y, crumb.y);
	float3 albedo = lerp(COLOR, COLOR_DARK, clamp(0.3 + broad * 0.7, 0.0, 1.0)) * (0.88 + 0.24 * fine);
	albedo *= 0.9 + 0.2 * frac((clod.y > 0.5 ? clod_id : crumb_id) * 13.1) * top;
	albedo = lerp(albedo, COLOR_DRY, lumps * (1.0 - wet) * 0.7);
	float roughness = ROUGHNESS;

	if (stone.x > 0.0) {
		float3 rock = lerp(COLOR_STONE, COLOR_STONE2, frac(stone_id * 17.7)) * (0.85 + 0.25 * gnoise(uv * 500.0 + stone_id * 9.0, int2(500)));
		float cover = smoothstep(0.0, 0.2, stone.x);
		albedo = lerp(albedo, rock, cover);
		height = max(height, 0.3 + stone.x * 0.4);
		roughness = lerp(roughness, 0.72, cover);
	}

	float straw = straw_at(uv);
	albedo = lerp(albedo, COLOR_STRAW * (0.85 + 0.3 * fine), straw * 0.8);
	height += straw * 0.05;
	float damp = wet * (0.55 + 0.45 * (1.0 - top));
	albedo *= lerp(1.0, 0.62, damp);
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
Surface surface_at(float2 uv);

float2 blend_at(float2 uv) {
	float drift = fbm(uv * 4.0 + 61.0, int2(4), 3);
	return float2(BLEND_SOFT, clamp(0.75 - surface_at(uv).height * 0.45 + drift * 0.1, 0.0, 1.0));
}

Surface surface_at(float2 uv) {
	float lay_angle = fbm(uv * 2.0 + 3.0, int2(2), 3) * 3.0;
	float2 base = float2(cos(lay_angle), sin(lay_angle));
	float soil_gap = smoothstep(0.55, 0.75, fbm(uv * 5.0 + 17.0, int2(5), 4) * 0.5 + 0.5) * GAPS * 2.0;
	float3 albedo = COLOR_SOIL * (0.85 + 0.3 * (gnoise(uv * 300.0, int2(300)) * 0.5 + 0.5));
	float height = 0.0;
	float roughness = 0.95;
	float mottle = fbm(uv * 3.0 + 29.0, int2(3), 4);
	float weathered = smoothstep(-0.2, 0.5, fbm(uv * 6.0 + 41.0, int2(6), 4));

	for (int layer = 0; layer < int(LAYERS); layer++) {
		float cells = CELLS * (1.0 + float(layer) * 0.37);
		int2 period = int2(int(cells));
		float2 g = uv * cells;
		float2 c = floor(g);
		float depth = float(layer) / max(LAYERS - 1.0, 1.0);

		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				int2 cell = wrap(int2(c) + int2(x, y), period);

				for (int k = 0; k < int(BLADES); k++) {
					int2 key = cell * 7 + int2(k * 13 + layer * 101, k * 5);
					float2 center = c + float2(x, y) + hash2(key);
					float a = (hash1(key + int2(3, 1)) - 0.5) * 6.2831 * (1.0 - LAY);
					float2 dir = float2(base.x * cos(a) - base.y * sin(a), base.x * sin(a) + base.y * cos(a));
					float len = BLADE_LENGTH * lerp(0.5, 1.2, hash1(key + int2(9, 4)));
					float2 q = g - center;
					float along = dot(q, dir);

					if (abs(along) > len) continue;

					float2 side = float2(-dir.y, dir.x);
					float t = along / len * 0.5 + 0.5;
					float bend = sin(t * 3.14159) * (hash1(key + int2(2, 8)) - 0.5) * 0.4;
					float across = dot(q, side) - bend;
					float w = BLADE_WIDTH * (1.0 - t * 0.7);
					float d = abs(across);

					if (d > w) continue;

					float h = 0.25 + depth * 0.6 + (1.0 - d / w) * 0.12;

					if (h > height) {
						float pick = hash1(key + int2(11, 6));
						float tone = hash1(key + int2(1, 13));
						float3 c0 = tone < STRAW ? COLOR_STRAW : (tone < STRAW + (1.0 - STRAW) * 0.5 ? COLOR_PALE : COLOR_OLD);
						c0 = pick < GREEN ? COLOR_GREEN : c0;
						c0 *= 0.85 + 0.3 * hash1(key + int2(17, 2));
						c0 = lerp(c0, COLOR, 0.12);
						c0 = lerp(c0, COLOR_OLD, weathered * 0.3) * (1.0 + mottle * 0.2);
						c0 *= lerp(0.45, 1.0, depth) * (0.85 + 0.3 * t) * (1.0 - (d / w) * 0.25);
						albedo = c0;
						height = h;
						roughness = lerp(0.8, 0.65, depth);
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
Surface surface_at(float2 uv) {
	float tone = fbm(uv * 3.0, int2(3), 4);
	float3 albedo = COLOR * (0.95 + 0.08 * tone);
	float patches = smoothstep(0.56, 0.62, fbm(uv * 2.0 + 4.0, int2(2), 4) * 0.5 + 0.5) * PATCHES;
	albedo = lerp(albedo, min(albedo * 1.05 + 0.015, float3(1.0)), patches);
	float grime = smoothstep(0.3, 0.85, fbm(uv * 5.0 + 9.0, int2(5), 5) * 0.5 + 0.5) * GRIME;
	albedo = lerp(albedo, albedo * COLOR_GRIME * 1.7, grime * 0.7);
	float mould = smoothstep(0.62, 0.85, fbm(uv * 7.0 + 2.0, int2(7), 5) * 0.5 + 0.5) * MOULD;
	albedo = lerp(albedo, COLOR_MOULD, mould * 0.7);
	float crack = (1.0 - smoothstep(0.0, 0.012, abs(fbm(uv * 4.0 + 13.0, int2(4), 4)))) * smoothstep(0.5, 0.7, fbm(uv * 3.0 + 31.0, int2(3), 3) * 0.5 + 0.5) * CRACKS;
	albedo *= 1.0 - crack * 0.35;
	float grain = gnoise(uv * 380.0, int2(380)) * 0.5 + 0.5;
	float edge = patches * (1.0 - smoothstep(0.0, 0.06, abs(fbm(uv * 2.0 + 4.0, int2(2), 4) * 0.5 + 0.5 - 0.59)));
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
Surface surface_at(float2 uv) {
	float tone = fbm(uv * 3.0, int2(3), 4);
	float3 albedo = COLOR * (0.97 + 0.05 * tone);
	float band = frac(uv.y * BANDS);
	float rings = 1.0 - smoothstep(0.012, 0.025, min(abs(band - 0.08), abs(band - 0.14)));
	float field = smoothstep(0.2, 0.24, band) * (1.0 - smoothstep(0.9, 0.94, band));
	float2 warp = float2(fbm(uv * 4.0 + 3.0, int2(4), 3), fbm(uv * 4.0 + 8.0, int2(4), 3)) * 0.12;
	float petals = smoothstep(0.08, 0.22, fbm(uv * 10.0 + warp * 10.0, int2(10), 4));
	float strokes = 1.0 - smoothstep(0.02, 0.06, abs(fbm(uv * 6.0 + warp * 6.0 + 17.0, int2(6), 4)));
	float motif = max(petals, strokes * 0.8) * field;
	float paint = clamp(max(rings, motif), 0.0, 1.0) * PAINT;
	albedo = lerp(albedo, COLOR_PAINT * (0.75 + 0.4 * tone), paint);
	float dirt = smoothstep(0.35, 0.9, fbm(uv * 5.0 + 21.0, int2(5), 5) * 0.5 + 0.5) * DIRT;
	albedo = lerp(albedo, albedo * COLOR_DIRT * 1.8, dirt * 0.6);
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

Surface surface_at(float2 uv) {
	float2 p = (uv - 0.5) * 2.0;
	float r = length(p);
	float theta = atan2(p.y, p.x);
	float span = 1.0 - HOLE;
	float ring_d;
#if STYLE == 0
	ring_d = abs(frac((r - HOLE) / span * RINGS + 0.5) - 0.5) * span / RINGS;
#else
	ring_d = 1e9;
	float g = TWIST / 6.2831853;

	for (int k = -1; k <= 1; k += 2) {
		float f = (r - HOLE) / span * RINGS + float(k) * theta * g;
		float grad = sqrt(pow(RINGS / span, 2.0) + pow(g / max(r, 1e-3), 2.0));
		ring_d = min(ring_d, abs(frac(f + 0.5) - 0.5) / grad);
	}
#endif
	float inner_d = abs(r - HOLE);
	float spoke_d = abs(frac((theta + SPOKE_CURVE * r) * SPOKES / 6.2831853 + 0.5) - 0.5) * 6.2831853 / SPOKES * r;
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
float star5(float2 p, float r, float rf) {
	const float2 k1 = float2(0.809016994375, -0.587785252292);
	const float2 k2 = float2(-k1.x, k1.y);
	p.x = abs(p.x);
	p -= 2.0 * max(dot(k1, p), 0.0) * k1;
	p -= 2.0 * max(dot(k2, p), 0.0) * k2;
	p.x = abs(p.x);
	p.y -= r;
	float2 ba = rf * float2(-k1.y, k1.x) - float2(0.0, 1.0);
	float h = clamp(dot(p, ba) / dot(ba, ba), 0.0, r);
	return length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
}

#if STYLE == 1
static const float2 HAMMER_SICKLE[123] = float2[](float2(-0.25120, -0.06371), float2(-0.23468, -0.08104), float2(-0.21692, -0.09709), float2(-0.19801, -0.11179), float2(-0.17808, -0.12507), float2(-0.15724, -0.13686), float2(-0.13559, -0.14709), float2(-0.11325, -0.15570), float2(-0.09033, -0.16261), float2(-0.07519, -0.16616), float2(-0.05988, -0.16894), float2(-0.04445, -0.17090), float2(-0.02894, -0.17202), float2(-0.01341, -0.17224), float2(0.00208, -0.17152), float2(0.01750, -0.16984), float2(0.03279, -0.16715), float2(0.04788, -0.16339), float2(0.06267, -0.15857), float2(0.07708, -0.15268), float2(0.09100, -0.14576), float2(0.10432, -0.13779), float2(0.11696, -0.12881), float2(0.12880, -0.11882), float2(0.13976, -0.10784), float2(0.15049, -0.09490), float2(0.15995, -0.08104), float2(0.16815, -0.06639), float2(0.17510, -0.05107), float2(0.18079, -0.03520), float2(0.18523, -0.01892), float2(0.18841, -0.00234), float2(0.19035, 0.01441), float2(0.19107, 0.03122), float2(0.19066, 0.04801), float2(0.18916, 0.06476), float2(0.18666, 0.08140), float2(0.18319, 0.09790), float2(0.17883, 0.11419), float2(0.17363, 0.13025), float2(0.16765, 0.14601), float2(0.15518, 0.17333), float2(0.14051, 0.19953), float2(0.12376, 0.22445), float2(0.10505, 0.24795), float2(0.08453, 0.26988), float2(0.06232, 0.29009), float2(0.03854, 0.30843), float2(0.01334, 0.32475), float2(0.03439, 0.32223), float2(0.05520, 0.31822), float2(0.07569, 0.31276), float2(0.09574, 0.30587), float2(0.11527, 0.29761), float2(0.13417, 0.28801), float2(0.15234, 0.27710), float2(0.16970, 0.26492), float2(0.18613, 0.25153), float2(0.20157, 0.23701), float2(0.21595, 0.22143), float2(0.22921, 0.20488), float2(0.24129, 0.18746), float2(0.25212, 0.16923), float2(0.26164, 0.15029), float2(0.26979, 0.13072), float2(0.27651, 0.11061), float2(0.28178, 0.09008), float2(0.28559, 0.06922), float2(0.28794, 0.04815), float2(0.28882, 0.02697), float2(0.28822, 0.00578), float2(0.28613, -0.01532), float2(0.28254, -0.03621), float2(0.27746, -0.05680), float2(0.27092, -0.07696), float2(0.26299, -0.09662), float2(0.25370, -0.11568), float2(0.24311, -0.13405), float2(0.23126, -0.15163), float2(0.21820, -0.16833), float2(0.20399, -0.18406), float2(0.18130, -0.20506), float2(0.15654, -0.22355), float2(0.13001, -0.23942), float2(0.10201, -0.25255), float2(0.07284, -0.26281), float2(0.04279, -0.27008), float2(0.01217, -0.27424), float2(-0.01873, -0.27517), float2(-0.04955, -0.27278), float2(-0.07995, -0.26718), float2(-0.10962, -0.25850), float2(-0.13827, -0.24687), float2(-0.16562, -0.23243), float2(-0.19137, -0.21533), float2(-0.21523, -0.19568), float2(-0.23690, -0.17364), float2(-0.33327, -0.27001), float2(-0.39538, -0.20790), float2(0.03859, 0.20391), float2(-0.03397, 0.13135), float2(0.29217, -0.19479), float2(0.21848, -0.26921), float2(-0.10802, 0.05730), float2(-0.16532, -0.00000), float2(-0.25000, 0.08468), float2(-0.10718, 0.22750), float2(-0.10051, 0.22694), float2(-0.09383, 0.22663), float2(-0.08714, 0.22657), float2(-0.08045, 0.22675), float2(-0.07377, 0.22718), float2(-0.06712, 0.22786), float2(-0.06049, 0.22878), float2(-0.05390, 0.22996), float2(-0.04752, 0.23133), float2(-0.04119, 0.23295), float2(-0.03492, 0.23478), float2(-0.02873, 0.23685), float2(-0.02261, 0.23913), float2(-0.01657, 0.24164), float2(-0.01064, 0.24436), float2(-0.00480, 0.24730));

float polygon(float2 p, int first, int count) {
	float d = dot(p - HAMMER_SICKLE[first], p - HAMMER_SICKLE[first]);
	float inside = 1.0;

	for (int i = 0, j = count - 1; i < count; j = i, i++) {
		float2 a = HAMMER_SICKLE[first + i], b = HAMMER_SICKLE[first + j];
		float2 e = b - a, w = p - a;
		float2 c = w - e * clamp(dot(w, e) / dot(e, e), 0.0, 1.0);
		d = min(d, dot(c, c));
		bool3 cross = bool3(p.y >= a.y, p.y < b.y, e.x * w.y > e.y * w.x);

		if (all(cross) || all((!(cross)))) inside = -inside;
	}

	return inside * sqrt(d);
}
#endif

float emblem(float2 p) {
	float size = min(ASPECT, 1.0);
	float2 center = float2(ASPECT * 0.5, 0.5);
#if STYLE == 0
	return star5(p - center, 0.3 * size, 0.382);
#else
	float2 q = (p - center) / size;
	return min(polygon(q, 0, 99), polygon(q, 99, 24)) * size;
#endif
}

Surface surface_at(float2 uv) {
	float2 p = float2(uv.x * ASPECT, 1.0 - uv.y);
	float d = emblem(p);
	float ink = 1.0 - smoothstep(-0.002, 0.002, d);
	float2 threads = sin(uv * float2(WEAVE * ASPECT, WEAVE) * 3.14159);
	float weave = threads.x * threads.y;
	float tone = fbm(uv * float2(3.0, 2.0), int2(3, 2), 4);
	float3 albedo = lerp(COLOR, COLOR_EMBLEM, ink) * (0.95 + 0.05 * weave + 0.06 * tone);
	albedo = lerp(albedo, float3(dot(albedo, float3(0.33))) * 1.2, FADE * (0.6 + 0.4 * tone));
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
Surface surface_at(float2 uv) {
	float3 cell = voronoi(uv * BEADS, int2(BEADS), 0.85);
	float edge = cell.y - cell.x;
	float bead = sqrt(clamp(edge * 3.0, 0.0, 1.0));
	float groove = 1.0 - smoothstep(0.0, 0.12, edge);
	float tone = fbm(uv * 4.0, int2(4), 4);
	float grime = smoothstep(0.25, 0.8, fbm(uv * 3.0 + 9.0, int2(3), 5) * 0.5 + 0.5 + tone * 0.2) * DIRT;
	float3 albedo = lerp(COLOR, COLOR_YELLOW, YELLOW * (0.7 + 0.3 * tone)) * (0.96 + 0.05 * cell.z);
	albedo = lerp(albedo, COLOR_DIRT, clamp(grime * (0.5 + groove * 0.8), 0.0, 1.0));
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
Surface surface_at(float2 uv) {
	float crease = gnoise(float2(uv.x * 6.0, uv.y * 60.0), int2(6, 60)) * 0.5 + 0.5;
	float3 bubble = voronoi(uv * 30.0, int2(30), 1.0);
	float spot = (1.0 - smoothstep(0.0, 0.18, bubble.x)) * step(0.8, bubble.z);
	float tone = fbm(uv * 5.0, int2(5), 3);
	float alpha = clamp(OPACITY * (0.9 + 0.2 * tone) - spot * 0.15, 0.0, 1.0);
	float3 albedo = COLOR * (0.95 + 0.08 * crease + spot * 0.1);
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
Surface surface_at(float2 uv) {
	float3 albedo = COLOR;
	float header = step(uv.y, 0.16);
	albedo = lerp(albedo, COLOR_ACCENT, header);
	float row = floor((uv.y - 0.2) / 0.055);
	float in_row = frac((uv.y - 0.2) / 0.055);
	float words = step(0.5, gnoise(float2(uv.x * 14.0, row * 3.7), int2(14, 1 << 20)) + 0.6);
	float line_end = 0.6 + 0.35 * hash1(int2(int(row), 3));
	float text = step(0.2, uv.y) * step(uv.y, 0.78) * step(0.3, in_row) * step(in_row, 0.75) * words * step(0.08, uv.x) * step(uv.x, line_end);
	float picture = step(0.82, uv.y) * step(uv.y, 0.95) * step(0.1, uv.x) * step(uv.x, 0.45);
	float3 photo = lerp(float3(0.35, 0.45, 0.25), float3(0.6, 0.5, 0.3), fbm(uv * 20.0, int2(20), 3) * 0.5 + 0.5);
	float phone = step(0.82, uv.y) * step(uv.y, 0.92) * step(0.5, uv.x) * step(uv.x, 0.92);
	float header_text = header * step(0.05, uv.y) * step(uv.y, 0.11) * step(0.1, uv.x) * step(uv.x, 0.9) * step(0.45, gnoise(float2(uv.x * 10.0, 7.0), int2(10, 1 << 20)) + 0.6);
	albedo = lerp(albedo, COLOR_INK, text);
	albedo = lerp(albedo, photo, picture);
	albedo = lerp(albedo, COLOR_ACCENT, phone);
	albedo = lerp(albedo, float3(1.0), header_text);
	float age = smoothstep(0.3, 0.9, fbm(uv * 4.0 + 3.0, int2(4), 4) * 0.5 + 0.5) * WEAR;
	albedo = lerp(albedo, albedo * float3(0.85, 0.8, 0.68), age);
	float crease = 1.0 - smoothstep(0.0, 0.02, abs(uv.y - 0.5));
	return surface(albedo, 1.0, 0.5 - crease * 0.2 + gnoise(uv * 40.0, int2(40)) * 0.05, ROUGHNESS, 0.3);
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
Surface surface_at(float2 uv) {
	float2 p = uv * float2(COLUMNS, ROWS);
	float row = floor(p.y);
	float u = frac(p.x + 0.5 * floored_mod(row, 2.0));
	float v = frac(p.y);
	float curve = sin(u * 3.14159);
	float overlap = smoothstep(0.0, 0.12, v) * (0.55 + 0.45 * v);
	float pick = hash1(int2(int(floor(p.x + 0.5 * floored_mod(row, 2.0))), int(row)));
	float3 albedo = lerp(COLOR_DARK, COLOR, 0.55 + 0.45 * pick) * (0.75 + 0.25 * curve);
	float dirt = smoothstep(0.3, 0.8, fbm(uv * 3.0, int2(3), 4) * 0.5 + 0.5) * GRIME;
	albedo = lerp(albedo, albedo * float3(0.45, 0.42, 0.36), dirt * (1.0 - curve * 0.5));
	return surface(albedo, 1.0, curve * 0.6 * overlap + v * 0.2, ROUGHNESS + dirt * 0.2, 0.0);
}
]],
	}
)
return textures
