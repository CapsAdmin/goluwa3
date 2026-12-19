local textures = import("goluwa/render3d/procedural/textures.lua")
textures.AddKind(
	"bark",
	{
		wrap = true,
		defaults = {
			style = 0,
			plates_u = 9,
			plates_v = 2,
			warp = 0.6,
			crack_width = 0.22,
			rings = 14,
			color_crack = {0.1, 0.08, 0.06},
			color_bark = {0.34, 0.29, 0.24},
			color_ridge = {0.5, 0.46, 0.41},
			color_lichen = {0.55, 0.6, 0.4},
			lichen = 0.25,
			roughness = 0.85,
			bump = 0.02,
			dots = 48,
			spots = 0.3,
			color_spot = {0.62, 0.66, 0.6},
			whitewash = false,
			color_whitewash = {0.92, 0.92, 0.88},
			whitewash_keep = 0.5,
			whitewash_relief = 1,
			whitewash_soft = 0.04,
		},
		glsl = [[
Surface bark_at(float2 uv) {
	float detail = fbm(uv * 16.0, int2(16), 4);
	float3 albedo;
	float height;
	float roughness = ROUGHNESS;

#if STYLE == 0 || STYLE == 1
	int2 period = int2(int(PLATES_U), int(PLATES_V));
	float2 q = uv * float2(period);
	q.x += fbm(uv * float2(3.0, 2.0), int2(3, 2), 4) * WARP;
	q.y += fbm(uv * float2(2.0, 3.0) + 5.0, int2(2, 3), 3) * WARP * 0.3;
#if STYLE == 1
	q += float2(fbm(uv * float2(14.0, 10.0), int2(14, 10), 3), fbm(uv * float2(10.0, 14.0) + 3.0, int2(10, 14), 3)) * 0.22;
#else
	// ragged furrow edges: straight cell borders read as drawn lines
	q += float2(fbm(uv * float2(28.0, 10.0) + 2.0, int2(28, 10), 3), fbm(uv * float2(12.0, 20.0) + 6.0, int2(12, 20), 3)) * 0.18;
#endif
	float3 cells = voronoi(q, period, 0.95);
	float edge = cells.y - cells.x;
	float plate = smoothstep(0.0, CRACK_WIDTH, edge);
	float ridge = sqrt(smoothstep(0.0, CRACK_WIDTH * 3.5, edge));
#if STYLE == 1
	float fissure_width = CRACK_WIDTH * (0.35 + 0.9 * (fbm(uv * float2(9.0, 5.0), int2(9, 5), 3) * 0.5 + 0.5));
	plate = smoothstep(0.0, fissure_width, edge);
	float flaked = smoothstep(0.05, 0.25, fbm(uv * float2(12.0, 16.0) + cells.z * 13.0, int2(12, 16), 4) + (cells.z - 0.5) * 0.5);
	float layers = gnoise(float2(uv.x * 40.0, uv.y * 30.0), int2(40, 30)) * 0.5 + 0.5;
	height = plate * (0.4 + 0.35 * ridge - 0.12 * flaked + 0.08 * layers) + detail * 0.05;
	albedo = lerp(COLOR_RIDGE * (0.75 + 0.2 * layers + 0.3 * cells.z) * (0.9 + 0.2 * detail), COLOR_BARK * (0.8 + 0.4 * cells.z), flaked);
	albedo = lerp(COLOR_CRACK, albedo, plate);
#else
	// furrowed bark: ridges of varying width between furrows, their tops crusty, fibrous and checked.
	// colour follows relief broken up by the crust, so a furrow is a dark depth and not an outline
	float furrow_width = CRACK_WIDTH * (0.5 + (fbm(uv * float2(7.0, 3.0) + 4.0, int2(7, 3), 3) * 0.5 + 0.5));
	float tear = fbm(uv * float2(60.0, 30.0) + 13.0, int2(60, 30), 4);
	float torn = edge + tear * 0.06;
	plate = smoothstep(0.0, furrow_width, torn);
	ridge = sqrt(smoothstep(0.0, furrow_width * 3.5, torn));
	float3 check_cells = voronoi(q * float2(3.0, 2.0) + 3.5, period * int2(3, 2), 0.95);
	float check = (1.0 - smoothstep(0.0, 0.08, check_cells.y - check_cells.x + tear * 0.05)) * plate * (0.3 + 0.7 * check_cells.z);
	float cross_crack = smoothstep(0.75, 0.95, abs(gnoise(float2(uv.x * 30.0, uv.y * 9.0), int2(30, 9)))) * plate;
	float fibers = 1.0 - abs(gnoise(float2(uv.x * 90.0, uv.y * 12.0), int2(90, 12)));
	fibers *= fibers;
	float crust = fbm(uv * float2(64.0, 48.0), int2(64, 48), 5) * 0.5 + 0.5;
	float grain = gnoise(uv * float2(220.0, 120.0), int2(220, 120)) * 0.5 + 0.5;
	float mottle = fbm(uv * float2(3.0, 4.0) + 17.0, int2(3, 4), 4);
	height = plate * (0.3 + 0.45 * ridge) * (0.8 + 0.2 * cells.z) + fibers * 0.12 + crust * 0.15 + grain * 0.04 - check * 0.18 - cross_crack * 0.15 + detail * 0.04;
	height = clamp(height, 0.0, 1.0);
	float relief = clamp(plate * (0.25 + 0.5 * ridge) + (crust - 0.5) * 0.45 + (fibers - 0.5) * 0.2 + tear * 0.15 - (check + cross_crack) * 0.15, 0.0, 1.0);
	// only the bottom of a furrow is as dark as the crack colour; its walls are shaded bark
	float deep = 1.0 - smoothstep(0.0, furrow_width * 0.4, torn);
	albedo = lerp(lerp(COLOR_BARK * 0.65, COLOR_CRACK, deep), COLOR_BARK, smoothstep(0.05, 0.4, relief));
	albedo = lerp(albedo, COLOR_RIDGE, smoothstep(0.45, 0.9, relief) * (0.6 + 0.4 * cells.z));
	albedo *= (0.85 + 0.3 * grain) * (1.0 + 0.2 * mottle);
#endif
	roughness = lerp(1.0, ROUGHNESS, plate);
#elif STYLE == 2
	int2 grid = int2(4, 26);
	float2 q = uv * float2(grid);
	q.y += gnoise(uv * float2(3.0, 2.0), int2(3, 2)) * 0.6;
	int2 cell = int2(floor(q));
	float2 local = frac(q) - 0.5;
	int2 wrapped = wrap(cell, grid);
	float r1 = hash1(wrapped);
	float r2 = hash1(wrapped + int2(31, 7));
	float r3 = hash1(wrapped + int2(5, 17));
	local.x -= (r3 - 0.5) * 0.5;
	local.y -= (r2 - 0.5) * 0.4;
	float dash_length = lerp(0.06, 0.4, r1 * r1);
	float dash = (1.0 - smoothstep(dash_length - 0.04, dash_length, abs(local.x))) * (1.0 - smoothstep(0.03, 0.09, abs(local.y) + local.x * local.x * 0.15));
	dash *= step(0.3, r2);
	float patch_noise = fbm(uv * float2(3.0, 6.0) + 2.0, int2(3, 6), 5) + 0.3 * gnoise(uv * float2(24.0, 10.0), int2(24, 10));
	float fissure = smoothstep(0.22, 0.32, patch_noise);
	float peel = fbm(float2(uv.x * 2.0, uv.y * 24.0), int2(2, 24), 3) * 0.5 + 0.5;
	albedo = lerp(COLOR_BARK, COLOR_RIDGE, smoothstep(0.55, 0.8, peel) * 0.7) * (0.93 + 0.07 * detail);
	albedo = lerp(albedo, COLOR_CRACK, max(dash * 0.9, fissure * (0.85 + 0.15 * detail)));
	height = 0.5 - dash * 0.15 - fissure * (0.25 + 0.25 * (detail * 0.5 + 0.5)) + detail * 0.03;
	roughness = lerp(ROUGHNESS, 0.95, max(dash, fissure));
#elif STYLE == 3
	float base = uv.y * RINGS + fbm(uv * float2(4.0, 1.0), int2(4, 1), 3) * 0.15;
	int ring_index = int(floor(base));
	int2 ring_cell = wrap(int2(ring_index, 0), int2(int(RINGS), 1));
	float r1 = hash1(ring_cell);
	float r2 = hash1(ring_cell + int2(0, 7));
	float scallop = pow(abs(sin((uv.x * 5.0 + r1) * PI)), 0.7) * 0.25 * r2;
	float tilt = sin((uv.x + r2) * TAU) * 0.08 * (r1 - 0.5);
	float ring = frac(base + scallop + tilt);
	float width = lerp(0.1, 0.25, r1);
	float groove = 1.0 - smoothstep(0.0, width, ring) * smoothstep(1.0, 1.0 - width * 0.6, ring);
	float scar = smoothstep(0.5, 0.95, ring) * (0.5 + 0.5 * r2);
	float fibres = gnoise(float2(uv.x * 64.0, uv.y * 6.0), int2(64, 6)) * 0.5 + 0.5;
	height = (1.0 - groove) * (0.6 + 0.25 * fibres) - scar * 0.15 + detail * 0.05;
	albedo = lerp(COLOR_CRACK, lerp(COLOR_BARK, COLOR_RIDGE, fibres * 0.6 + scar * 0.3), 1.0 - groove * 0.85);
	roughness = lerp(ROUGHNESS, 1.0, groove);
#elif STYLE == 6
	int2 grid = int2(int(PLATES_U), int(PLATES_V));
	float2 warp = float2(fbm(uv * float2(4.0, 3.0), int2(4, 3), 4), fbm(uv * float2(3.0, 4.0) + 5.0, int2(3, 4), 3) * 0.3) * WARP;
	float2 q = uv * float2(grid) + warp + float2(fbm(uv * float2(24.0, 12.0) + 2.0, int2(24, 12), 3), 0.0) * 0.25;
	float3 flakes = voronoi(q, grid, 0.95);
	float tear = fbm(uv * float2(70.0, 40.0) + 13.0, int2(70, 40), 4);
	float flake_edge = flakes.y - flakes.x + tear * 0.18 + max(fbm(uv * float2(20.0, 8.0) + 6.0, int2(20, 8), 3), 0.0) * 0.35;
	float flake = smoothstep(0.0, CRACK_WIDTH, flake_edge);
	float fibers = 1.0 - abs(gnoise(float2(uv.x * 110.0 + warp.x * 6.0, uv.y * 18.0), int2(110, 18)));
	fibers = fibers * fibers * (0.6 + 0.4 * (1.0 - abs(gnoise(float2(uv.x * 45.0, uv.y * 9.0) + 3.0, int2(45, 9)))));
	float mottle = fbm(uv * float2(3.0, 4.0) + 17.0, int2(3, 4), 4);
	float lift = hash1(wrap(int2(floor(q + 0.5)), grid));
	int2 deep_grid = int2(grid.x / 3, 1);
	float deep_x = uv.x * float(deep_grid.x) + warp.x * 0.6 + fbm(uv * float2(8.0, 6.0) + 9.0, int2(8, 6), 3) * 0.2;
	float deep = 1.0 - smoothstep(0.0, 0.09, min(frac(deep_x), 1.0 - frac(deep_x)));
	float crust = fbm(uv * float2(64.0, 48.0), int2(64, 48), 5) * 0.5 + 0.5;
	float grain = gnoise(uv * float2(220.0, 120.0), int2(220, 120)) * 0.5 + 0.5;
	height = flake * (0.35 + 0.25 * flakes.z + 0.1 * lift) + fibers * 0.25 + crust * 0.2 + grain * 0.05 - deep * 0.3 + detail * 0.03;
	height = clamp(height, 0.0, 1.0);
	float top = smoothstep(0.35, 0.85, height);
	float relief = clamp(flake * (0.4 + 0.3 * flakes.z) - deep * 0.4 + crust * 0.35 + fibers * 0.15 + tear * 0.15, 0.0, 1.0);
	albedo = lerp(COLOR_CRACK, COLOR_BARK, smoothstep(0.08, 0.45, relief));
	albedo = lerp(albedo, COLOR_RIDGE, smoothstep(0.5, 0.95, relief + (crust - 0.5) * 0.7 + (fibers - 0.5) * 0.4) * 0.85);
	albedo *= (0.85 + 0.3 * grain) * (1.0 + 0.18 * mottle);
	float moss = smoothstep(0.1, 0.5, fbm(uv * float2(5.0, 9.0) + 21.0, int2(5, 9), 4)) * (1.0 - top);
	albedo = lerp(albedo, COLOR_LICHEN * 0.55, moss * 0.45);
	float pale = smoothstep(0.72, 0.9, fbm(uv * float2(30.0, 20.0) + 4.0, int2(30, 20), 3) * 0.5 + 0.5) * top;
	albedo = lerp(albedo, COLOR_SPOT, pale * 0.7);
	roughness = lerp(ROUGHNESS, 1.0, (1.0 - height) * 0.3);
#elif STYLE == 5
	float mottle = fbm(uv * float2(3.0, 5.0), int2(3, 5), 5) * 0.5 + 0.5;
	int2 dot_period = int2(int(DOTS), int(DOTS * 1.5));
	float3 lenticel = voronoi(uv * float2(dot_period), dot_period, 0.9);
	float dot_radius = lerp(0.06, 0.2, lenticel.z * lenticel.z);
	float lenticels = 1.0 - smoothstep(dot_radius * 0.5, dot_radius, lenticel.x);
	int2 spot_period = int2(int(DOTS * 0.25), int(DOTS * 0.4));
	float2 spot_p = uv * float2(spot_period) + float2(fbm(uv * float2(10.0, 16.0), int2(10, 16), 3), fbm(uv * float2(10.0, 16.0) + 4.0, int2(10, 16), 3)) * 0.12;
	float3 spot_cells = voronoi(spot_p, spot_period, 0.9);
	float spot_radius = lerp(0.1, 0.4, frac(spot_cells.z * 7.13)) * step(1.0 - SPOTS, spot_cells.z);
	float spot = 1.0 - smoothstep(spot_radius * 0.75, spot_radius, spot_cells.x);
	float ring_coord = uv.y * RINGS + fbm(uv * float2(3.0, 2.0), int2(3, 2), 3) * 0.3;
	float ring = (1.0 - smoothstep(0.0, 0.025, abs(frac(ring_coord + 0.5) - 0.5))) * smoothstep(0.0, 0.4, gnoise(float2(uv.x * 4.0, floor(ring_coord) * 1.7), int2(4, 1 << 20)));
	albedo = lerp(COLOR_BARK, COLOR_RIDGE, mottle) * (0.95 + 0.05 * detail);
	albedo = lerp(albedo, COLOR_CRACK, lenticels * 0.6 + ring * 0.5);
	albedo = lerp(albedo, COLOR_SPOT * (0.9 + 0.2 * mottle), spot * 0.85);
	height = 0.5 + detail * 0.04 + lenticels * 0.08 - ring * 0.12 + spot * 0.03;
	roughness = ROUGHNESS + (mottle - 0.5) * 0.1 + spot * 0.1;
#else
	float mottle = fbm(uv * float2(4.0, 6.0), int2(4, 6), 5) * 0.5 + 0.5;
	float line = smoothstep(0.92, 1.0, abs(gnoise(float2(uv.x * 3.0, uv.y * 30.0), int2(3, 30))));
	albedo = lerp(COLOR_BARK, COLOR_RIDGE, mottle) * (0.95 + 0.05 * detail);
	albedo = lerp(albedo, COLOR_CRACK, line * 0.5);
	height = 0.5 + detail * 0.05 - line * 0.1;
	roughness = ROUGHNESS + (mottle - 0.5) * 0.15 + line * 0.1;
#endif

	float lichen = smoothstep(1.0 - LICHEN, 1.0 - LICHEN + 0.2, fbm(uv * float2(4.0, 3.0) + 9.0, int2(4, 3), 5) * 0.5 + 0.5);
	lichen *= smoothstep(0.2, 0.5, height);
	albedo = lerp(albedo, COLOR_LICHEN * (0.8 + 0.4 * (detail * 0.5 + 0.5)), lichen);
	height += lichen * 0.08;
	return surface(albedo, 1.0, height, lerp(roughness, 0.95, lichen), 0.0);
}

float whitewash_strokes(float2 uv) {
	float column = floor(uv.x * 90.0 + fbm(uv * float2(6.0, 3.0), int2(6, 3), 3) * 4.0);
	float stroke = hash1(wrap(int2(int(column), 0), int2(90, 1)));
	return stroke * 0.7 + (fbm(float2(uv.x * 60.0, uv.y * 4.0) + 31.0, int2(60, 4), 4) * 0.5 + 0.5) * 0.3;
}

Surface surface_at(float2 uv) {
	Surface s = bark_at(uv);

	if (!WHITEWASH) return s;

	float strokes = fbm(float2(uv.x * 40.0, uv.y * 5.0) + 7.0, int2(40, 5), 4) * 0.5 + 0.5;
	float grain = gnoise(uv * 160.0, int2(160)) * 0.5 + 0.5;
	float sunk = 1.0 - smoothstep(0.2, 0.55, s.height);
	float tone = fbm(uv * float2(3.0, 2.0) + 13.0, int2(3, 2), 4);
	float3 paint = COLOR_WHITEWASH * (0.9 + 0.12 * strokes + 0.12 * tone) * (0.95 + 0.08 * grain);
	paint = lerp(paint, paint * float3(0.93, 0.9, 0.82), smoothstep(0.0, 0.5, tone));
	paint *= 1.0 - sunk * 0.35;
	float rain = smoothstep(0.55, 0.85, fbm(float2(uv.x * 30.0, uv.y * 2.0) + 3.0, int2(30, 2), 3) * 0.5 + 0.5);
	paint *= 1.0 - rain * 0.18;
	float worn = smoothstep(0.62, 0.78, fbm(uv * float2(14.0, 10.0) + 41.0, int2(14, 10), 5) * 0.5 + 0.5 + (s.height - 0.5) * WHITEWASH_RELIEF * 0.3);
	float thin = smoothstep(0.5, 0.8, strokes) * 0.3 + worn * 0.85;
	paint = lerp(paint, s.albedo, thin);
	float height = lerp(lerp(0.5, s.height, WHITEWASH_KEEP), s.height, worn) + strokes * 0.03 + grain * 0.01;
	return surface(paint, 1.0, height, lerp(0.95, s.roughness, worn), 0.0);
}

float2 blend_at(float2 uv) {
	float speck = step(0.985, hash1(int2(floor(uv * float2(256.0, 512.0))))) * 0.6;
	float threshold = whitewash_strokes(uv) - (bark_at(uv).height - 0.5) * WHITEWASH_RELIEF * 0.3 - speck;
	return float2(WHITEWASH_SOFT, clamp(threshold, 0.0, 1.0));
}
]],
	}
)
textures.AddKind(
	"leaves",
	{
		cutout = true,
		width = 1024,
		height = 256,
		defaults = {
			atlas = 4,
			leaf_count = 7,
			leaf_length = 0.42,
			leaf_width = 0.42,
			leaf_angle = 0.8,
			leaf_angle_variation = 0.2,
			shape_base = 0.6,
			shape_tip = 0.9,
			lobes = 0,
			lobe_depth = 0,
			lobe_sharpness = 6,
			widest = 0,
			lobe_stagger = 0,
			auricle = 0,
			vein_depth = 1,
			dome = 0.3,
			cluster = 0,
			teeth = 0,
			serration = 0,
			curl = 0.1,
			petiole = 0.04,
			twig_length = 0.8,
			twig_width = 0.012,
			twig_bend = 0.15,
			single = 0,
			veins = 7,
			vein_slope = 1.2,
			vein_width = 0.03,
			color_dark = {0.12, 0.24, 0.05},
			color_light = {0.3, 0.46, 0.1},
			color_vein = {0.4, 0.5, 0.2},
			color_twig = {0.28, 0.2, 0.13},
			color_variation = {0.48, 0.48, 0.14},
			variation = 0.1,
			brightness_variation = 0.15,
			berries = 0,
			berry_size = 0.035,
			catkins = 0,
			catkin_length = 0.3,
			catkin_width = 0.018,
			color_catkin = {0.55, 0.6, 0.3},
			color_berry = {0.7, 0.05, 0.08},
			roughness = 0.55,
			bump = 0.006,
			underside = 0,
			color_underside = {0.3, 0.4, 0.2},
			color_underside_vein = {0.55, 0.6, 0.35},
			underside_roughness = 0.75,
			underside_net = 45,
		},
		glsl = [[
float leaf_profile(float x, float lobe_phase) {
	float norm = pow(SHAPE_BASE / (SHAPE_BASE + SHAPE_TIP), SHAPE_BASE) * pow(SHAPE_TIP / (SHAPE_BASE + SHAPE_TIP), SHAPE_TIP);
	float w = LEAF_WIDTH * 0.5 * pow(clamp(x, 0.0, 1.0), SHAPE_BASE) * pow(clamp(1.0 - x, 0.0, 1.0), SHAPE_TIP) / norm;

	if (WIDEST > 0.0) {
		float k = clamp(x, 0.0, 1.0);
		w = LEAF_WIDTH * 0.5 * (k < WIDEST ? pow(k / WIDEST, SHAPE_BASE) : pow((1.0 - k) / (1.0 - WIDEST), SHAPE_TIP));
	}

	if (LOBES > 0.0) {
		float sinus = pow(0.5 + 0.5 * cos((x - 0.1 + lobe_phase) * LOBES * TAU), LOBE_SHARPNESS);
		w *= 1.0 - LOBE_DEPTH * sinus * smoothstep(0.1, 0.3, x) * smoothstep(1.0, 0.75, x);
	}

	if (AURICLE > 0.0) w += AURICLE * LEAF_WIDTH * exp(-pow((x - 0.06) / 0.045, 2.0));

	if (TEETH > 0.0) w *= 1.0 - SERRATION * frac(x * TEETH) - SERRATION * 0.4 * frac(x * TEETH * 3.0);

	return w;
}

void draw_leaf(inout Canvas canvas, float2 p, float2 base, float2 dir, float len, float side, int id, float pixel) {
	float2 d = p - base;
	float2 across = float2(-dir.y, dir.x);
	float x = dot(d, dir) / len;
	float y = dot(d, across) / len;
	y -= CURL * side * x * x;

	if (x < -0.05 || x > 1.05) return;

	float w = leaf_profile(x, (y > 0.0 ? 0.5 : -0.5) * LOBE_STAGGER / max(LOBES, 1.0) + (rand(id, 9) - 0.5) * 0.15 / max(LOBES, 1.0));
	float inside = coverage((w - abs(y)) * len / pixel) * step(0.0, x) * step(x, 1.0);

	if (inside <= 0.0) return;

	float r = rand(id, 3);
	float r2 = rand(id, 4);
	float mottle = fbm(float2(x, y) * 7.0 + float2(float(id) * 3.7), 4) * 0.5 + 0.5;
	float3 c = lerp(COLOR_DARK, COLOR_LIGHT, mottle * 0.6 + x * 0.2);
	c = lerp(c, COLOR_VARIATION, step(r2, VARIATION) * (0.5 + 0.5 * rand(id, 5)) * (0.6 + 0.4 * mottle));
	c = vary(c, BRIGHTNESS_VARIATION, r);
	float rel = abs(y) / max(w, 1e-4);
	float vein_w = VEIN_WIDTH * (1.0 - x * 0.75);
	float midrib = 1.0 - smoothstep(vein_w * 0.4, vein_w, abs(y));
	float vein_coord = (x - abs(y) * VEIN_SLOPE) * VEINS;
	float vein_dist = min(frac(vein_coord), 1.0 - frac(vein_coord));
	float vein = (1.0 - smoothstep(0.0, 0.07, vein_dist)) * step(0.0, vein_coord);
	vein *= smoothstep(1.0, 0.7, rel) * smoothstep(1.0, 0.85, x);
	if (UNDERSIDE > 0.5) {
		float3 net_cell = voronoi(float2(x, y) * UNDERSIDE_NET + float2(float(id) * 7.3), int2(1 << 16), 0.9);
		float net = (1.0 - smoothstep(0.02, 0.07, net_cell.y - net_cell.x)) * smoothstep(1.0, 0.8, rel);
		c = vary(COLOR_UNDERSIDE * (0.9 + 0.2 * mottle), BRIGHTNESS_VARIATION * 0.5, r);
		c = lerp(c, COLOR_UNDERSIDE_VEIN, max(midrib, max(vein * 0.8, net * 0.35)));
		c *= lerp(1.0, 0.85, smoothstep(0.85, 1.0, rel));
		float h = 0.5 - rel * rel * 0.2 + midrib * 0.4 + vein * 0.15 + net * 0.04 + mottle * 0.02;
		paint(canvas, c, inside, h, UNDERSIDE_ROUGHNESS - max(midrib, vein) * 0.1 + (1.0 - mottle) * 0.05, 1.0 - midrib * 0.5 - vein * 0.2);
		return;
	}

	c = lerp(c, COLOR_VEIN, max(midrib * 0.75, vein * 0.3));
	c *= lerp(1.0, 0.8, smoothstep(0.85, 1.0, rel));
	float h = 0.6 - rel * rel * DOME - (midrib * 0.25 + vein * 0.08) * VEIN_DEPTH + mottle * 0.03;
	paint(canvas, c, inside, h, ROUGHNESS + max(midrib, vein) * 0.2 + (1.0 - mottle) * 0.05, 1.0 - midrib * 0.5 - vein * 0.2);
}

void draw_line(inout Canvas canvas, float2 p, float2 a, float2 b, float width_a, float width_b, float3 color, float pixel) {
	float2 st = segment(p, a, b);
	float width = lerp(width_a, width_b, st.y);
	float cover = coverage((width - st.x) / pixel);

	if (cover > 0.0) paint(canvas, color, cover, 0.7 - st.x / max(width, 1e-4) * 0.3, 0.8, 0.0);
}

Surface surface_at(float2 uv) {
	float tiles = ATLAS;
	int tile = int(floor(uv.x * tiles));
	float2 p = float2(frac(uv.x * tiles), uv.y);
	float pixel = 1.0 / SIZE.y;
	int stream = tile * 101;
	Canvas canvas = canvas();

	if (SINGLE > 0.5) {
		float angle = (rand(stream, 1) - 0.5) * 0.5;
		float2 dir = float2(sin(angle), cos(angle));
		float2 base = float2(0.5, 0.5) - dir * 0.42;
		draw_line(canvas, p, base - dir * 0.06, base + dir * 0.1, TWIG_WIDTH, TWIG_WIDTH * 0.7, COLOR_TWIG, pixel);
		draw_leaf(canvas, p, base, dir, 0.86, 1.0, stream, pixel);
		return finish(canvas);
	}

	float leaf_reach = LEAF_LENGTH * 1.1 + PETIOLE;
	float spray_height = TWIG_LENGTH + leaf_reach + LEAF_WIDTH * LEAF_LENGTH * 0.5;
	float spray_half_width = TWIG_BEND + leaf_reach * sin(min(LEAF_ANGLE + LEAF_ANGLE_VARIATION, 1.5708)) + LEAF_LENGTH * (LEAF_WIDTH * 0.5 + CURL);
	float fit = max(1.0, max(spray_height / 0.98, spray_half_width / 0.49));
	p = float2(0.5, 0.0) + (p - float2(0.5, 0.0)) * fit;
	pixel *= fit;
	float2 a = float2(0.5, 0.0);
	float2 c = float2(0.5 + (rand(stream, 2) - 0.5) * TWIG_BEND * 2.0, TWIG_LENGTH);
	float2 b = lerp(a, c, 0.5) + float2((rand(stream, 1) - 0.5) * TWIG_BEND, 0.0);
	float3 twig_color = COLOR_TWIG * (0.85 + 0.15 * gnoise(p * 60.0));

	for (int i = 0; i < 8; i++) {
		float t0 = float(i) / 8.0;
		float t1 = float(i + 1) / 8.0;
		draw_line(canvas, p, bezier(a, b, c, t0), bezier(a, b, c, t1), TWIG_WIDTH * (1.0 - t0 * 0.6), TWIG_WIDTH * (1.0 - t1 * 0.6), twig_color, pixel);
	}

	int count = int(LEAF_COUNT);

	for (int i = 0; i < count; i++) {
		int id = stream + i * 7 + 1;
		bool terminal = i == count - 1;
		float t = terminal ? 1.0 : lerp(0.22, 0.95, float(i) / max(float(count - 1), 1.0));
		float side = (i % 2 == 0) ? 1.0 : -1.0;
		float angle = terminal ? (rand(id, 0) - 0.5) * 0.3 : side * (LEAF_ANGLE + (rand(id, 0) - 0.5) * 2.0 * LEAF_ANGLE_VARIATION);

		if (CLUSTER > 0.0) {
			t = terminal ? 1.0 : 1.0 - CLUSTER * rand(id, 6);
			angle = terminal ? (rand(id, 0) - 0.5) * 0.3 : (float(i) / max(float(count - 2), 1.0) * 2.0 - 1.0) * LEAF_ANGLE + (rand(id, 0) - 0.5) * 2.0 * LEAF_ANGLE_VARIATION;
			side = angle >= 0.0 ? 1.0 : -1.0;
		}

		float2 attach = bezier(a, b, c, t);
		float2 tangent = normalize(bezier(a, b, c, min(t + 0.01, 1.0)) - bezier(a, b, c, max(t - 0.01, 0.0)));
		float2 dir = float2(tangent.x * cos(angle) - tangent.y * sin(angle), tangent.x * sin(angle) + tangent.y * cos(angle));
		float len = LEAF_LENGTH * lerp(0.75, 1.0, t) * lerp(0.85, 1.1, rand(id, 1));
		float2 base = attach + dir * PETIOLE;
		draw_line(canvas, p, attach, base, TWIG_WIDTH * 0.5, TWIG_WIDTH * 0.35, lerp(COLOR_TWIG, COLOR_VEIN, 0.5), pixel);
		draw_leaf(canvas, p, base, dir, len, side, id, pixel);
	}

	for (int i = 0; i < int(CATKINS); i++) {
		int id = stream + 300 + i * 5;
		float t = lerp(0.25, 0.9, rand(id, 0));
		float2 attach = bezier(a, b, c, t);
		float2 tangent = normalize(bezier(a, b, c, min(t + 0.01, 1.0)) - bezier(a, b, c, max(t - 0.01, 0.0)));
		float angle = (rand(id, 1) < 0.5 ? -1.0 : 1.0) * lerp(0.25, 0.9, rand(id, 2));
		float2 dir = float2(tangent.x * cos(angle) - tangent.y * sin(angle), tangent.x * sin(angle) + tangent.y * cos(angle));
		float len = CATKIN_LENGTH * lerp(0.7, 1.1, rand(id, 3));
		float2 st = segment(p, attach, attach + dir * len);
		float body = pow(max(sin(3.14159 * clamp(st.y * 1.1, 0.0, 1.0)), 0.0), 0.35);
		float width = CATKIN_WIDTH * body;
		float cover = coverage((width - st.x) / pixel);

		if (cover > 0.0) {
			float scale = abs(frac(st.y * len / (CATKIN_WIDTH * 0.9)) - 0.5) * 2.0;
			float round_ = 1.0 - st.x * st.x / max(width * width, 1e-8);
			float3 color = COLOR_CATKIN * (0.75 + 0.25 * scale) * (0.85 + 0.3 * rand(id, 4)) * lerp(1.15, 0.8, st.y);
			paint(canvas, color, cover, 0.4 + 0.4 * round_ * (0.7 + 0.3 * scale), ROUGHNESS + 0.15, 0.3);
		}
	}

	for (int i = 0; i < int(BERRIES); i++) {
		int id = stream + 500 + i * 3;
		float t = lerp(0.15, 0.85, rand(id, 0));
		float2 center = bezier(a, b, c, t) + (float2(rand(id, 1), rand(id, 2)) - 0.5) * float2(0.16, 0.08);
		float radius = BERRY_SIZE * lerp(0.8, 1.2, rand(id, 3));
		float dist = length(p - center) / radius;
		float cover = coverage((1.0 - dist) * radius / pixel);

		if (cover > 0.0) {
			float3 berry = COLOR_BERRY * lerp(1.0, 0.7, dist * dist);
			paint(canvas, berry, cover, 1.0 - dist * dist * 0.6, 0.25, 0.1);
		}
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"raceme",
	{
		cutout = true,
		width = 512,
		height = 1024,
		defaults = {
			atlas = 4,
			spacing = 0.007,
			stem_width = 0.0018,
			pedicel = 0.005,
			bud_min = 0.0018,
			bud_max = 0.004,
			bud_top = 0.65,
			flowers = 0,
			stamens = 26,
			stamen_length = 0.016,
			fruits = 0.12,
			fruit_length = 0.028,
			fruit_width = 0.011,
			color_stem = {0.42, 0.45, 0.22},
			color_bud = {0.62, 0.68, 0.32},
			color_bud_tip = {0.72, 0.5, 0.36},
			color_stamen = {0.78, 0.05, 0.1},
			color_stamen_base = {0.95, 0.82, 0.8},
			color_anther = {0.95, 0.8, 0.35},
			color_fruit = {0.36, 0.48, 0.16},
			color_calyx = {0.45, 0.16, 0.1},
			roughness = 0.5,
			bump = 0.004,
		},
		glsl = [[
float stem_x(float y, int tile) {
	return 0.5 * SIZE.x / ATLAS / SIZE.y + sin(y * 7.0 + float(tile) * 1.7) * 0.005 + sin(y * 19.0 + float(tile)) * 0.0015;
}

Surface surface_at(float2 uv) {
	float aspect = SIZE.x / ATLAS / SIZE.y;
	int tile = int(floor(uv.x * ATLAS));
	float2 q = float2(frac(uv.x * ATLAS) * aspect, uv.y);
	float pixel = 1.0 / SIZE.y;
	Canvas canvas = canvas();
	float3 stem_color = COLOR_STEM * (0.85 + 0.15 * gnoise(q * 300.0));
	float stem_width = STEM_WIDTH * lerp(0.6, 1.0, q.y);
	float stem = coverage((stem_width - abs(q.x - stem_x(q.y, tile))) / pixel) * step(0.002, q.y);

	if (stem > 0.0) paint(canvas, stem_color, stem, 0.6 - abs(q.x - stem_x(q.y, tile)) / stem_width * 0.3, ROUGHNESS + 0.1, 0.3);

	int node = int(floor(q.y / SPACING));

	for (int j = -4; j <= 4; j++) {
		int n = node + j;

		if (n < 0) continue;

		int id = tile * 4099 + n * 7;
		float y = (float(n) + 0.5 + (rand(id, 0) - 0.5) * 0.5) * SPACING;
		float side = (n % 2 == 0 ? 1.0 : -1.0);
		float droop = lerp(0.6, 1.3, rand(id, 1));
		float2 dir = normalize(float2(side, -droop));
		float2 attach = float2(stem_x(y, tile), y);
		float2 tip = attach + dir * PEDICEL * lerp(0.7, 1.2, rand(id, 2));
		float stage = y + (rand(id, 3) - 0.5) * 0.12;
		float2 st = segment(q, attach, tip);
		float pedicel = coverage((stem_width * 0.45 - st.x) / pixel);

		if (pedicel > 0.0) paint(canvas, stem_color, pedicel, 0.5, ROUGHNESS + 0.1, 0.3);

		if (stage > BUD_TOP && rand(id, 4) < FLOWERS && stage < BUD_TOP + 0.2) {
			float2 center = tip + dir * 0.002;

			for (int k = 0; k < int(STAMENS); k++) {
				float angle = rand(id, 10 + k) * TAU;
				float2 out_dir = normalize(float2(cos(angle), sin(angle)) + dir * 0.6);
				float len = STAMEN_LENGTH * lerp(0.6, 1.05, rand(id, 40 + k));
				float2 end = center + out_dir * len;
				float2 fs = segment(q, center, end);
				float filament = coverage((pixel * 0.9 - fs.x) / pixel);

				if (filament > 0.0) {
					float3 c = lerp(COLOR_STAMEN_BASE, COLOR_STAMEN, smoothstep(0.1, 0.5, fs.y)) * (0.85 + 0.3 * rand(id, 70 + k));
					paint(canvas, c, filament, 0.55 + fs.y * 0.2, ROUGHNESS, 0.6);
				}

				float anther = coverage((pixel * 1.3 - length(q - end)) / pixel);

				if (anther > 0.0) paint(canvas, COLOR_ANTHER, anther, 0.8, ROUGHNESS, 0.3);
			}

			float calyx = coverage((STAMEN_LENGTH * 0.15 - length(q - center)) / pixel);

			if (calyx > 0.0) paint(canvas, COLOR_STEM, calyx, 0.7, ROUGHNESS, 0.2);
		} else if (stage > BUD_TOP) {
			if (rand(id, 5) < FRUITS) {
				float2 down = normalize(float2(side * 0.25, -1.0));
				float2 across = float2(-down.y, down.x);
				float len = FRUIT_LENGTH * lerp(0.7, 1.1, rand(id, 6));
				float2 d = q - tip;
				float x = dot(d, down) / len;
				float w = FRUIT_WIDTH * 0.5 * lerp(0.8, 1.1, rand(id, 7)) * pow(clamp(x, 0.0, 1.0), 0.45) * pow(clamp(1.0 - x, 0.0, 1.0), 0.7) * 2.2;
				float a = dot(d, across);
				float inside = coverage((w - abs(a)) / pixel) * step(0.0, x) * step(x, 1.0);

				if (inside > 0.0) {
					float rel = abs(a) / max(w, 1e-5);
					float ridge = 1.0 - smoothstep(0.0, 0.25, abs(rel - 0.45));
					float3 c = COLOR_FRUIT * (0.75 + 0.3 * (1.0 - rel) + 0.15 * ridge) * (0.9 + 0.2 * rand(id, 8));
					c = lerp(c, COLOR_CALYX, smoothstep(0.85, 0.97, x));
					paint(canvas, c, inside, 0.8 - rel * rel * 0.5 + ridge * 0.1, ROUGHNESS - 0.15, 0.15);
				}
			}
		} else {
			float size = lerp(BUD_MIN, BUD_MAX, smoothstep(0.0, BUD_TOP, y)) * lerp(0.8, 1.15, rand(id, 9));
			float2 center = tip + dir * size;
			float2 d = q - center;
			float x = dot(d, dir) / (size * 1.35);
			float a = dot(d, float2(-dir.y, dir.x)) / size;
			float r = length(float2(x, a));
			float inside = coverage((1.0 - r) * size / pixel);

			if (inside > 0.0) {
				float3 c = lerp(COLOR_BUD, COLOR_BUD_TIP, smoothstep(0.2, 1.0, x) * rand(id, 11)) * (0.8 + 0.25 * (1.0 - r));
				paint(canvas, c, inside, 1.0 - r * r * 0.5, ROUGHNESS, 0.4);
			}
		}
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"pod",
	{
		cutout = true,
		width = 512,
		height = 1024,
		defaults = {
			atlas = 4,
			pod_width = 0.05,
			pod_top = 0.9,
			stalk_width = 0.005,
			curve = 0.03,
			seeds = 18,
			color_pod = {0.2, 0.12, 0.07},
			color_edge = {0.12, 0.07, 0.04},
			color_stalk = {0.28, 0.2, 0.12},
			roughness = 0.6,
			bump = 0.006,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float aspect = SIZE.x / ATLAS / SIZE.y;
	int tile = int(floor(uv.x * ATLAS));
	float2 q = float2(frac(uv.x * ATLAS) * aspect, uv.y);
	float pixel = 1.0 / SIZE.y;
	Canvas canvas = canvas();
	float bend = (rand(tile, 1) - 0.5) * 2.0 * CURVE;
	float center = aspect * 0.5 + bend * sin(3.14159 * q.y) + sin(q.y * 11.0 + float(tile)) * 0.003;
	float x = q.x - center;

	if (q.y > POD_TOP) {
		float stalk = coverage((STALK_WIDTH - abs(x)) / pixel);

		if (stalk > 0.0) paint(canvas, COLOR_STALK, stalk, 0.6, ROUGHNESS, 0.0);

		return finish(canvas);
	}

	float t = q.y / POD_TOP;
	float half_width = POD_WIDTH * 0.5 * lerp(0.85, 1.05, rand(tile, 2)) * pow(clamp(t * 12.0, 0.0, 1.0), 0.5) * pow(clamp((1.0 - t) * 10.0, 0.0, 1.0), 0.6);
	float inside = coverage((half_width - abs(x)) / pixel);

	if (inside > 0.0) {
		float rel = abs(x) / max(half_width, 1e-5);
		float seed = pow(abs(sin(t * SEEDS * 3.14159)), 2.0);
		float grain = gnoise(float2(x * 400.0, q.y * 60.0)) * 0.5 + 0.5;
		float3 c = lerp(COLOR_POD, COLOR_EDGE, smoothstep(0.65, 1.0, rel)) * (0.8 + 0.25 * grain + 0.15 * seed * (1.0 - rel));
		paint(canvas, c, inside, 0.5 + 0.25 * seed * (1.0 - rel) - rel * rel * 0.2, ROUGHNESS, 0.0);
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"flower_litter",
	{
		cutout = true,
		width = 1024,
		height = 512,
		defaults = {
			atlas = 2,
			cell = 0.035,
			density = 0.55,
			clumping = 0.5,
			flower_radius = 0.018,
			stamens = 16,
			petals = 0,
			color_fresh = {0.72, 0.04, 0.08},
			color_faded = {0.86, 0.42, 0.48},
			color_old = {0.36, 0.1, 0.07},
			roughness = 0.6,
			bump = 0.003,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	int tile = int(floor(uv.x * ATLAS));
	float2 p = float2(frac(uv.x * ATLAS), uv.y);
	float pixel = 1.0 / SIZE.y;
	Canvas canvas = canvas();
	int2 cell = int2(floor(p / CELL));

	for (int cy = -1; cy <= 1; cy++) {
		for (int cx = -1; cx <= 1; cx++) {
			int2 c = cell + int2(cx, cy);
			int id = tile * 7919 + c.x * 131 + c.y * 977;
			float2 center = (float2(c) + float2(rand(id, 0), rand(id, 1))) * CELL;
			float edge = smoothstep(0.5, 0.3, length(center - 0.5) + gnoise(center * 6.0 + float(tile) * 9.0) * 0.08);
			float clump = lerp(1.0, smoothstep(-0.3, 0.4, fbm(center * 5.0 + float(tile) * 4.0, 3)), CLUMPING);

			if (rand(id, 2) > DENSITY * clump * edge * 1.6) continue;

			float radius = FLOWER_RADIUS * lerp(0.6, 1.1, rand(id, 3));
			float age = rand(id, 4);
			float3 color = age < 0.55 ? COLOR_FRESH : age < 0.85 ? COLOR_FADED : COLOR_OLD;
			color = vary(color, 0.12, rand(id, 5));

			if (length(p - center) > radius * 1.1) continue;

			for (int k = 0; k < int(PETALS); k++) {
				float angle = (float(k) + rand(id, 90 + k) * 0.4) / PETALS * TAU + rand(id, 6) * TAU;
				float2 out_dir = float2(cos(angle), sin(angle));
				float2 d = p - center - out_dir * radius * 0.5;
				float r = length(float2(dot(d, out_dir) / 0.5, dot(d, float2(-out_dir.y, out_dir.x)) / 0.4)) / radius;
				float cover = coverage((1.0 - r) * radius * 0.4 / pixel);

				if (cover > 0.0) paint(canvas, color * (0.8 + 0.3 * (1.0 - r)), cover, 0.5 + 0.3 * (1.0 - r), ROUGHNESS, 0.2);
			}

			for (int k = 0; k < int(STAMENS); k++) {
				float angle = rand(id, 10 + k) * TAU;
				float2 end = center + float2(cos(angle), sin(angle)) * radius * lerp(0.5, 1.0, rand(id, 40 + k));
				float2 st = segment(p, center, end);
				float cover = coverage((pixel * 0.8 - st.x) / pixel);

				if (cover > 0.0) paint(canvas, color * lerp(1.2, 0.85, st.y), cover, 0.5 + 0.2 * rand(id, 70 + k), ROUGHNESS, 0.2);
			}

			float core = coverage((radius * 0.2 - length(p - center)) / pixel);

			if (core > 0.0) paint(canvas, lerp(color, float3(0.95, 0.85, 0.8), 0.4), core, 0.7, ROUGHNESS, 0.2);
		}
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"bipinnate",
	{
		cutout = true,
		width = 2048,
		height = 512,
		defaults = {
			atlas = 4,
			leaves = 3,
			leaf_length = 0.8,
			leaf_spread = 0.7,
			twig_length = 0.1,
			pinnae = 8,
			pinna_length = 0.17,
			pinna_angle = 1.1,
			pinnule_spacing = 0.012,
			pinnule_length = 0.024,
			pinnule_width = 0.009,
			pinnule_slope = 0.35,
			rachis_width = 0.004,
			color_dark = {0.08, 0.2, 0.05},
			color_light = {0.2, 0.36, 0.1},
			color_rachis = {0.3, 0.32, 0.14},
			color_twig = {0.3, 0.24, 0.17},
			roughness = 0.5,
			bump = 0.004,
		},
		glsl = [[
float2 rotate(float2 v, float a) {
	return float2(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a));
}

void draw_pinna(inout Canvas canvas, float2 p, float2 base, float2 dir, float len, int id, float pixel) {
	float2 d = p - base;
	float2 across = float2(-dir.y, dir.x);
	float s = dot(d, dir);
	float a = dot(d, across);

	if (s < -PINNULE_LENGTH || s > len + PINNULE_LENGTH || abs(a) > PINNULE_LENGTH * 1.2) return;

	float axis = coverage((RACHIS_WIDTH * 0.5 - abs(a)) / pixel) * step(0.0, s) * step(s, len);

	if (axis > 0.0) paint(canvas, COLOR_RACHIS, axis, 0.6, ROUGHNESS + 0.1, 0.3);

	float side = a < 0.0 ? -1.0 : 1.0;
	float2 pdir = normalize(across * side + dir * PINNULE_SLOPE);
	float l = abs(a) / dot(pdir, across * side);
	float k0 = floor((s - l * dot(pdir, dir)) / PINNULE_SPACING - 0.5);
	float count = floor(len / PINNULE_SPACING);

	for (int j = -1; j <= 1; j++) {
		float k = k0 + float(j);

		if (k < 0.0 || k >= count) continue;

		float sk = (k + 0.5) * PINNULE_SPACING;
		int pid = id * 97 + int(k) * 2 + (side > 0.0 ? 1 : 0);
		float plen = PINNULE_LENGTH * lerp(0.85, 1.05, rand(pid, 1)) * (1.0 - 0.5 * smoothstep(0.55, 1.0, sk / len));
		float2 q = d - dir * sk;
		float x = dot(q, pdir) / plen;
		float y = dot(q, float2(-pdir.y, pdir.x));
		float w = PINNULE_WIDTH * 0.5 * pow(clamp(x * (1.0 - x) * 4.0, 0.0, 1.0), 0.3) * (x < 0.5 ? 1.0 : 1.0 - 0.3 * (x - 0.5));
		float inside = coverage((w - abs(y)) / pixel) * step(0.0, x) * step(x, 1.0);

		if (inside > 0.0) {
			float rel = abs(y) / max(w, 1e-5);
			float3 c = lerp(COLOR_DARK, COLOR_LIGHT, 0.3 + 0.5 * rand(pid, 2) + 0.2 * x);
			c = lerp(c, COLOR_RACHIS, (1.0 - smoothstep(0.0, 0.2, rel)) * 0.3);
			paint(canvas, c * lerp(1.0, 0.85, rel * rel), inside, 0.6 - rel * rel * 0.3, ROUGHNESS, 1.0);
		}
	}
}

Surface surface_at(float2 uv) {
	int tile = int(floor(uv.x * ATLAS));
	float2 p = float2(frac(uv.x * ATLAS), uv.y);
	float pixel = 1.0 / SIZE.y;
	int stream = tile * 211;
	Canvas canvas = canvas();
	float2 base = float2(0.5, 0.0);
	float2 top = float2(0.5 + (rand(stream, 0) - 0.5) * 0.04, TWIG_LENGTH);
	float2 twig = segment(p, base, top);
	float twig_cover = coverage((RACHIS_WIDTH * 1.4 - twig.x) / pixel);

	if (twig_cover > 0.0) paint(canvas, COLOR_TWIG, twig_cover, 0.7, ROUGHNESS + 0.2, 0.0);

	for (int i = 0; i < int(LEAVES); i++) {
		int id = stream + i * 17 + 1;
		float spread = LEAVES > 1.0 ? float(i) / (LEAVES - 1.0) * 2.0 - 1.0 : 0.0;
		float2 dir = rotate(float2(0.0, 1.0), spread * LEAF_SPREAD + (rand(id, 0) - 0.5) * 0.2);
		float2 start = lerp(base, top, lerp(0.4, 1.0, rand(id, 1)));
		float len = LEAF_LENGTH * lerp(0.8, 1.0, rand(id, 2)) * (1.0 - 0.25 * abs(spread));
		float2 rachis = segment(p, start, start + dir * len);

		if (rachis.x > PINNA_LENGTH * len + PINNULE_LENGTH + 0.01) continue;

		float rachis_cover = coverage((RACHIS_WIDTH * (1.0 - 0.5 * rachis.y) - rachis.x) / pixel);

		if (rachis_cover > 0.0) paint(canvas, COLOR_RACHIS, rachis_cover, 0.7, ROUGHNESS + 0.1, 0.3);

		for (int k = 0; k < int(PINNAE); k++) {
			float t = lerp(0.14, 0.96, (float(k) + 0.5) / PINNAE);
			float plen = PINNA_LENGTH * len * (0.55 + 0.45 * sin(3.14159 * lerp(0.2, 0.9, t)));

			for (int side = 0; side < 2; side++) {
				float sign_ = side == 0 ? -1.0 : 1.0;
				int pin = id * 31 + k * 2 + side;
				float2 pdir = rotate(dir, sign_ * (PINNA_ANGLE + (rand(pin, 0) - 0.5) * 0.2));
				draw_pinna(canvas, p, start + dir * len * (t + (side == 0 ? 0.0 : 0.02)), pdir, plen, pin, pixel);
			}
		}
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"pinnate",
	{
		cutout = true,
		width = 2048,
		height = 512,
		defaults = {
			atlas = 4,
			leaves = 3,
			leaf_length = 0.72,
			leaf_spread = 0.55,
			twig_length = 0.12,
			leaflets = 11,
			leaflet_length = 0.15,
			leaflet_width = 0.075,
			leaflet_angle = 0.95,
			alternate = 0.5,
			curl = 0.12,
			tip = 1.1,
			rachis_width = 0.005,
			veins = 7,
			color_dark = {0.1, 0.24, 0.05},
			color_light = {0.28, 0.44, 0.1},
			color_vein = {0.36, 0.48, 0.18},
			color_rachis = {0.3, 0.34, 0.14},
			color_twig = {0.32, 0.26, 0.18},
			color_old = {0.62, 0.55, 0.14},
			old = 0.06,
			roughness = 0.45,
			bump = 0.004,
		},
		glsl = [[
float2 rotate(float2 v, float a) {
	return float2(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a));
}

void draw_leaflet(inout Canvas canvas, float2 p, float2 base, float2 dir, float len, float width, float side, int id, float pixel) {
	float2 d = p - base;
	float2 across = float2(-dir.y, dir.x);
	float s = dot(d, dir);

	if (s < -0.005 || s > len * 1.02) return;

	float x = clamp(s / len, 0.0, 1.0);
	float a = dot(d, across) + side * CURL * len * x * x;

	if (abs(a) > width) return;

	float stalk = 0.06;
	float b = 0.5;
	float c = TIP;
	float peak = pow(b / (b + c), b) * pow(c / (b + c), c);
	float xs = clamp((x - stalk) / (1.0 - stalk), 0.0, 1.0);
	float half_width = width * 0.5 * pow(xs, b) * pow(1.0 - xs, c) / peak;
	float blade = coverage((half_width - abs(a)) / pixel) * step(stalk, x);
	float petiolule = coverage((RACHIS_WIDTH * 0.35 - abs(a)) / pixel) * step(0.0, s) * step(x, stalk + 0.02);

	if (petiolule > 0.0) paint(canvas, COLOR_RACHIS, petiolule, 0.6, ROUGHNESS + 0.1, 0.3);

	if (blade <= 0.0) return;

	float rel = abs(a) / max(half_width, 1e-5);
	float tone = rand(id, 2);
	float3 color = lerp(COLOR_DARK, COLOR_LIGHT, 0.25 + 0.45 * tone + 0.2 * x);

	if (rand(id, 5) < OLD) color = lerp(color, COLOR_OLD, 0.5 + 0.4 * rand(id, 6));

	float midrib = 1.0 - smoothstep(0.0, RACHIS_WIDTH * 0.35, abs(a));
	float vein = smoothstep(0.82, 0.96, abs(frac(x * VEINS - rel * 0.9) - 0.5) * 2.0);
	vein *= step(0.12, rel) * (1.0 - rel) * 0.5;
	color = lerp(color, COLOR_VEIN, max(midrib * 0.6, vein * 0.35));
	color *= lerp(1.0, 0.82, rel * rel);
	paint(canvas, color, blade, 0.62 - rel * rel * 0.3 - midrib * 0.08 - vein * 0.04, ROUGHNESS + rel * 0.05, 1.0);
}

Surface surface_at(float2 uv) {
	int tile = int(floor(uv.x * ATLAS));
	float2 p = float2(frac(uv.x * ATLAS), uv.y);
	float pixel = 1.0 / SIZE.y;
	int stream = tile * 211;
	Canvas canvas = canvas();
	float2 base = float2(0.5, 0.0);
	float2 top = float2(0.5 + (rand(stream, 0) - 0.5) * 0.04, TWIG_LENGTH);
	float2 twig = segment(p, base, top);
	float twig_cover = coverage((RACHIS_WIDTH * 1.5 - twig.x) / pixel);

	if (twig_cover > 0.0) paint(canvas, COLOR_TWIG, twig_cover, 0.7, ROUGHNESS + 0.2, 0.0);

	int pairs = int(LEAFLETS - 1.0) / 2;

	for (int i = 0; i < int(LEAVES); i++) {
		int id = stream + i * 17 + 1;
		float spread = LEAVES > 1.0 ? float(i) / (LEAVES - 1.0) * 2.0 - 1.0 : 0.0;
		float2 dir = rotate(float2(0.0, 1.0), spread * LEAF_SPREAD + (rand(id, 0) - 0.5) * 0.2);
		float2 start = lerp(base, top, lerp(0.5, 1.0, rand(id, 1)));
		float len = LEAF_LENGTH * lerp(0.85, 1.0, rand(id, 2)) * (1.0 - 0.3 * abs(spread));
		float scale = len / LEAF_LENGTH;
		float2 rachis = segment(p, start, start + dir * len);

		if (rachis.x > (LEAFLET_LENGTH + LEAFLET_WIDTH) * scale + 0.01) continue;

		float rachis_cover = coverage((RACHIS_WIDTH * (1.0 - 0.5 * rachis.y) - rachis.x) / pixel);

		if (rachis_cover > 0.0) paint(canvas, COLOR_RACHIS, rachis_cover, 0.7, ROUGHNESS + 0.1, 0.3);

		for (int k = 0; k < pairs; k++) {
			for (int side = 0; side < 2; side++) {
				float sign_ = side == 0 ? -1.0 : 1.0;
				int leaflet = id * 31 + k * 2 + side;
				float t = lerp(0.1, 0.86, (float(k) + 0.25 + float(side) * ALTERNATE * 0.5) / float(pairs));
				float size = scale * lerp(0.7, 1.0, sin(3.14159 * lerp(0.15, 0.75, t))) * lerp(0.9, 1.08, rand(leaflet, 1));
				float2 ldir = rotate(dir, sign_ * (LEAFLET_ANGLE + (rand(leaflet, 0) - 0.5) * 0.2));
				draw_leaflet(canvas, p, start + dir * len * t, ldir, LEAFLET_LENGTH * size, LEAFLET_WIDTH * size, sign_, leaflet, pixel);
			}
		}

		draw_leaflet(canvas, p, start + dir * len * 0.97, dir, LEAFLET_LENGTH * scale * 0.95, LEAFLET_WIDTH * scale, 1.0, id * 31 + 99, pixel);
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"panicle",
	{
		cutout = true,
		width = 1024,
		height = 1024,
		defaults = {
			atlas = 2,
			branches = 9,
			branch_length = 0.42,
			axis_width = 0.005,
			node_spacing = 0.032,
			flower_radius = 0.036,
			bud_radius = 0.013,
			bloom = 0.4,
			color_stem = {0.36, 0.22, 0.12},
			color_bud = {0.42, 0.22, 0.09},
			color_petal = {0.98, 0.84, 0.12},
			color_petal_edge = {0.98, 0.9, 0.35},
			color_center = {0.7, 0.35, 0.05},
			standard = 0,
			color_standard = {0.98, 0.92, 0.7},
			color_streak = {0.75, 0.08, 0.05},
			stamens = 0,
			color_stamen = {0.8, 0.1, 0.06},
			roughness = 0.55,
			bump = 0.004,
		},
		glsl = [[
void draw_raceme(inout Canvas canvas, float2 q, float2 start, float2 dir, float len, int id, float bloom, float pixel) {
	float2 st = segment(q, start, start + dir * len);

	if (st.x > FLOWER_RADIUS * 1.6) return;

	float stem = coverage((AXIS_WIDTH * 0.6 * (1.0 - 0.6 * st.y) - st.x) / pixel);

	if (stem > 0.0) paint(canvas, COLOR_STEM, stem, 0.6, ROUGHNESS + 0.1, 0.1);

	float s = st.y * len;
	float k0 = floor(s / NODE_SPACING);
	float count = floor(len / NODE_SPACING);
	float2 across = float2(-dir.y, dir.x);

	for (int j = -3; j <= 3; j++) {
		float k = k0 + float(j);

		if (k < 0.0 || k >= count) continue;

		int nid = id * 53 + int(k);
		float t = (k + 0.5) / count;
		float side = floored_mod(k, 2.0) < 1.0 ? -1.0 : 1.0;

		if (t < bloom) {
			float radius = FLOWER_RADIUS * lerp(0.75, 1.1, rand(nid, 0));
			float2 c = start + dir * (k + 0.5) * NODE_SPACING + across * side * radius * lerp(0.2, 0.7, rand(nid, 1));
			float2 d = (q - c) / radius;
			float r = length(d);

			if (r > 1.2) continue;

			float theta = atan2(d.y, d.x) + rand(nid, 2) * TAU;
			float edge = (0.62 + 0.38 * pow(abs(cos(theta * 2.5)), 0.6)) * (1.0 + 0.07 * sin(theta * 23.0 + float(nid)));
			float inside = coverage((edge - r) * radius / pixel);

			if (inside > 0.0) {
				float crinkle = gnoise(d * 7.0 + float(nid)) * 0.5 + 0.5;
				float3 c = lerp(COLOR_PETAL, COLOR_PETAL_EDGE, smoothstep(0.5, 1.0, r / edge) * 0.5) * (0.8 + 0.3 * crinkle);
				float lobe = floored_mod(theta + 0.6283, TAU);

				if (STANDARD > 0.0 && lobe < 1.2566) {
					float streak = pow(abs(sin(lobe * 11.0 + crinkle * 2.0)), 3.0) * smoothstep(0.85, 0.15, r);
					c = lerp(c, lerp(COLOR_STANDARD, COLOR_STREAK, streak), STANDARD);
				}

				c = lerp(c, COLOR_CENTER, (1.0 - smoothstep(0.1, 0.3, r)) * 0.7);
				paint(canvas, c, inside, 0.4 + 0.3 * crinkle + 0.3 * (1.0 - r), ROUGHNESS, 0.7);
			}

			for (int m = 0; m < int(STAMENS); m++) {
				float angle = rand(nid, 20 + m) * TAU;
				float2 end = c + float2(cos(angle), sin(angle)) * radius * lerp(0.7, 1.15, rand(nid, 40 + m));
				float2 fs = segment(q, c, end);
				float filament = coverage((pixel * 0.9 - fs.x) / pixel);

				if (filament > 0.0) paint(canvas, COLOR_STAMEN * (0.8 + 0.3 * fs.y), filament, 0.8, ROUGHNESS, 0.5);
			}
		} else {
			float fade = (t - bloom) / max(1.0 - bloom, 0.01);
			float radius = BUD_RADIUS * (1.0 - 0.55 * fade) * lerp(0.85, 1.15, rand(nid, 3));
			float2 c = start + dir * (k + 0.5) * NODE_SPACING + across * side * radius * 0.8;
			float r = length(q - c) / radius;
			float inside = coverage((1.0 - r) * radius / pixel);

			if (inside > 0.0) paint(canvas, COLOR_BUD * (0.7 + 0.45 * (1.0 - r)), inside, 1.0 - r * r * 0.5, ROUGHNESS + 0.2, 0.1);
		}
	}
}

Surface surface_at(float2 uv) {
	float aspect = SIZE.x / ATLAS / SIZE.y;
	int tile = int(floor(uv.x * ATLAS));
	float2 q = float2(frac(uv.x * ATLAS) * aspect, uv.y);
	float pixel = 1.0 / SIZE.y;
	int stream = tile * 997;
	Canvas canvas = canvas();
	float2 a0 = float2(aspect * 0.5, 0.0);
	float2 a1 = float2(aspect * 0.5 + (rand(stream, 1) - 0.5) * 0.06, 0.97);
	float2 axis_dir = normalize(a1 - a0);
	float2 axis = segment(q, a0, lerp(a0, a1, 0.72));
	float axis_cover = coverage((AXIS_WIDTH * (1.0 - 0.4 * axis.y) - axis.x) / pixel);

	if (axis_cover > 0.0) paint(canvas, COLOR_STEM, axis_cover, 0.6, ROUGHNESS + 0.1, 0.1);

	for (int b = 0; b < int(BRANCHES); b++) {
		int id = stream + b * 13 + 1;
		float t = lerp(0.06, 0.66, (float(b) + rand(id, 0) * 0.6) / BRANCHES);
		float side = b % 2 == 0 ? 1.0 : -1.0;
		float angle = side * lerp(0.6, 1.0, rand(id, 1));
		float2 dir = float2(axis_dir.x * cos(angle) - axis_dir.y * sin(angle), axis_dir.x * sin(angle) + axis_dir.y * cos(angle));
		float len = BRANCH_LENGTH * (1.0 - t * 0.7) * lerp(0.75, 1.1, rand(id, 2));
		len = min(len, (side > 0.0 ? aspect - a0.x : a0.x) / max(abs(dir.x), 0.2) - FLOWER_RADIUS);
		draw_raceme(canvas, q, lerp(a0, a1, t), dir, len, id, BLOOM * lerp(0.6, 1.3, rand(id, 3)), pixel);
	}

	draw_raceme(canvas, q, lerp(a0, a1, 0.66), axis_dir, 0.97 * 0.34, stream + 500, BLOOM * 0.6, pixel);
	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"root_fuzz",
	{
		cutout = true,
		width = 512,
		height = 1024,
		defaults = {
			atlas = 2,
			strands = 48,
			length_min = 0.4,
			kink = 0.35,
			strand_width = 0.0025,
			twigs = 0.1,
			color_dark = {0.18, 0.1, 0.06},
			color_light = {0.42, 0.25, 0.15},
			color_tip = {0.55, 0.38, 0.24},
			roughness = 0.8,
			bump = 0.004,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float aspect = SIZE.x / ATLAS / SIZE.y;
	int tile = int(floor(uv.x * ATLAS));
	float2 q = float2(frac(uv.x * ATLAS) * aspect, uv.y);
	float pixel = 1.0 / SIZE.y;
	Canvas canvas = canvas();

	for (int i = 0; i < int(STRANDS); i++) {
		int id = tile * 977 + i * 13;
		float len = lerp(LENGTH_MIN, 1.0, rand(id, 1));
		float top = rand(id, 6) < 0.35 ? 1.0 : 1.0 - rand(id, 2) * 0.6;
		float step_length = len / 16.0;
		float x = lerp(0.15, 0.85, rand(id, 0)) * aspect;
		float slope = (rand(id, 5) - 0.5) * KINK;

		if (abs(q.x - x) > KINK * len * 0.5 + 0.1 || q.y > top + 0.01 || q.y < top - len - 0.06) continue;

		float width = STRAND_WIDTH * lerp(0.5, 1.4, rand(id, 3));
		float3 color = lerp(COLOR_DARK, COLOR_LIGHT, rand(id, 4));
		float2 a = float2(x, top);

		for (int j = 0; j < 16; j++) {
			slope = slope * 0.5 + (rand(id, 10 + j) - 0.5) * KINK + (aspect * 0.5 - a.x) * 0.5;

			float2 b = a + float2(slope * step_length, -step_length);
			float2 st = segment(q, a, b);
			float t = (float(j) + st.y) / 16.0;
			float w = width * (1.0 - 0.6 * t);
			float cover = coverage((w - st.x) / pixel);

			if (cover > 0.0) {
				float3 c = lerp(color, COLOR_TIP, smoothstep(0.7, 1.0, t)) * (0.85 + 0.3 * rand(id, 30 + j));
				paint(canvas, c, cover, 0.6 - st.x * st.x / (w * w) * 0.4, ROUGHNESS, 0.0);
			}

			if (rand(id, 50 + j) < TWIGS) {
				float side = rand(id, 70 + j) < 0.5 ? -1.0 : 1.0;
				float2 twig = b + float2(side * lerp(0.02, 0.07, rand(id, 90 + j)), -lerp(0.02, 0.08, rand(id, 110 + j)));
				float2 twig_st = segment(q, b, twig);
				float twig_cover = coverage((w * 0.5 * (1.0 - twig_st.y * 0.5) - twig_st.x) / pixel);

				if (twig_cover > 0.0) paint(canvas, lerp(color, COLOR_TIP, 0.5), twig_cover, 0.5, ROUGHNESS, 0.0);
			}

			a = b;
		}

		for (int k = 0; k < 4; k++) {
			float2 hair = a + float2((rand(id, 130 + k) - 0.5) * 0.04, -lerp(0.01, 0.04, rand(id, 140 + k)));
			float2 hair_st = segment(q, a, hair);
			float hair_cover = coverage((width * 0.3 - hair_st.x) / pixel);

			if (hair_cover > 0.0) paint(canvas, COLOR_TIP, hair_cover, 0.5, ROUGHNESS, 0.0);
		}
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"needles",
	{
		cutout = true,
		width = 512,
		height = 256,
		defaults = {
			atlas = 2,
			needle_count = 36,
			needle_length = 0.16,
			needle_width = 0.005,
			needle_angle = 0.8,
			twig_width = 0.009,
			color_dark = {0.06, 0.15, 0.07},
			color_light = {0.18, 0.3, 0.13},
			color_twig = {0.32, 0.22, 0.14},
			roughness = 0.6,
			bump = 0.004,
		},
		glsl = [[
void draw_branch(inout Canvas canvas, float2 p, float2 a, float2 b, float2 c, float scale, int stream, float pixel) {
	for (int i = 0; i < 6; i++) {
		float2 st = segment(p, bezier(a, b, c, float(i) / 6.0), bezier(a, b, c, float(i + 1) / 6.0));
		float twig = coverage((TWIG_WIDTH * scale - st.x) / pixel);

		if (twig > 0.0) paint(canvas, COLOR_TWIG, twig, 0.5, 0.85, 0.0);
	}

	int count = int(NEEDLE_COUNT * scale);

	for (int i = 0; i < count; i++) {
		float t = (float(i) + rand(stream, i * 3)) / float(count);
		float2 attach = bezier(a, b, c, t);
		float2 tangent = normalize(bezier(a, b, c, min(t + 0.02, 1.0)) - bezier(a, b, c, max(t - 0.02, 0.0)));

		for (int s = 0; s < 2; s++) {
			float side = s == 0 ? 1.0 : -1.0;
			float angle = side * NEEDLE_ANGLE * lerp(0.8, 1.2, rand(stream, i * 3 + s + 1));
			float2 dir = float2(tangent.x * cos(angle) - tangent.y * sin(angle), tangent.x * sin(angle) + tangent.y * cos(angle));
			float len = NEEDLE_LENGTH * lerp(0.85, 1.1, rand(stream, i * 5 + s)) * lerp(1.0, 0.55, t * t);
			float2 st = segment(p, attach, attach + dir * len);
			float width = NEEDLE_WIDTH * (1.0 - st.y * 0.6);
			float needle = coverage((width - st.x) / pixel);

			if (needle > 0.0) {
				float3 color = lerp(COLOR_DARK, COLOR_LIGHT, st.y * 0.6 + rand(stream, i * 7 + s) * 0.4);
				paint(canvas, color, needle, 0.7 - st.x / width * 0.3, ROUGHNESS + st.y * 0.1, 0.7);
			}
		}
	}
}

Surface surface_at(float2 uv) {
	float tiles = ATLAS;
	int tile = int(floor(uv.x * tiles));
	float2 p = float2(frac(uv.x * tiles), uv.y);
	float pixel = 1.0 / SIZE.y;
	int stream = tile * 211;
	Canvas canvas = canvas();
	float2 a = float2(0.5, 0.0);
	float2 c = float2(0.5 + (rand(stream, 1) - 0.5) * 0.2, 0.95);
	float2 b = float2(0.5 + (rand(stream, 2) - 0.5) * 0.15, 0.5);

	for (int k = 0; k < 2; k++) {
		float t = lerp(0.2, 0.55, rand(stream, 10 + k));
		float2 start = bezier(a, b, c, t);
		float side = k == 0 ? 1.0 : -1.0;
		float2 end = start + float2(side * lerp(0.22, 0.32, rand(stream, 12 + k)), lerp(0.25, 0.4, rand(stream, 14 + k)));
		draw_branch(canvas, p, start, lerp(start, end, 0.5) + float2(0.0, 0.03), end, 0.7, stream + 50 + k * 50, pixel);
	}

	draw_branch(canvas, p, a, b, c, 1.0, stream + 7, pixel);
	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"frond",
	{
		cutout = true,
		width = 512,
		height = 1024,
		defaults = {
			frond_width = 0.5,
			leaflets = 55,
			leaflet_length = 0.24,
			leaflet_width = 0.011,
			leaflet_slope = 0.9,
			droop = 0.6,
			lobes = 0,
			lobe_depth = 0,
			base_gap = 0.06,
			rachis_width = 0.008,
			color_dark = {0.1, 0.22, 0.06},
			color_light = {0.3, 0.43, 0.12},
			color_rachis = {0.45, 0.45, 0.22},
			color_tip = {0.55, 0.45, 0.2},
			tip_dry = 0.25,
			roughness = 0.5,
			bump = 0.004,
		},
		glsl = [[
float leaflet_length(float v) {
	return LEAFLET_LENGTH * smoothstep(BASE_GAP, BASE_GAP + 0.2, v) * pow(clamp(1.0 - v, 0.0, 1.0), 0.5) * 1.15;
}

Surface surface_at(float2 uv) {
	float2 p = float2((uv.x - 0.5) * FROND_WIDTH, uv.y);
	float pixel = 1.0 / SIZE.y;
	float side = p.x < 0.0 ? 0.0 : 1.0;
	float x = abs(p.x);
	Canvas canvas = canvas();
	float rachis = coverage((RACHIS_WIDTH * (1.0 - p.y * 0.7) - x) / pixel) * step(p.y, 0.995);

	if (rachis > 0.0) paint(canvas, COLOR_RACHIS, rachis, 0.8, ROUGHNESS + 0.2, 0.0);

	float spacing = 1.0 / LEAFLETS;
	float v_start = p.y - x * LEAFLET_SLOPE - DROOP * x * x;
	float nearest = floor(v_start / spacing + 0.5);

	for (int k = -2; k <= 2; k++) {
		float index = nearest + float(k);
		int id = int(index) * 2 + int(side);
		float v0 = index * spacing + (rand(id, 1) - 0.5) * spacing * 0.5;

		if (v0 < 0.0 || v0 > 1.0) continue;

		float len = leaflet_length(v0) * lerp(0.85, 1.1, rand(id, 2));

		if (len <= 0.0) continue;

		float t = x / len;
		float line = v0 + x * LEAFLET_SLOPE + DROOP * x * x;
		float across = abs(p.y - line) / sqrt(1.0 + pow(LEAFLET_SLOPE + 2.0 * DROOP * x, 2.0));
		float width = LEAFLET_WIDTH * lerp(0.5, 1.0, smoothstep(0.0, 0.15, t)) * pow(max(1.0 - t, 0.0), 0.6);

		if (LOBES > 0.0) width *= 1.0 - LOBE_DEPTH * pow(0.5 + 0.5 * cos(t * LOBES * TAU), 3.0) * smoothstep(0.05, 0.2, t);

		float inside = coverage((width - across) / pixel) * step(t, 1.0);

		if (inside > 0.0) {
			float mottle = fbm(float2(t * 6.0, float(id) * 0.37), 3) * 0.5 + 0.5;
			float3 c = lerp(COLOR_DARK, COLOR_LIGHT, mottle * 0.6 + rand(id, 5) * 0.4);
			c = lerp(c, COLOR_TIP, smoothstep(1.0 - TIP_DRY, 1.0, t) * rand(id, 6));
			float midrib = 1.0 - smoothstep(0.0, width * 0.25 + pixel, across);
			c = lerp(c, COLOR_RACHIS, midrib * 0.4);
			paint(canvas, c, inside, 0.6 - across / max(width, 1e-4) * 0.3 - midrib * 0.15, ROUGHNESS + midrib * 0.1 + smoothstep(1.0 - TIP_DRY, 1.0, t) * 0.25, 1.0 - midrib * 0.4);
		}
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"blade",
	{
		width = 256,
		height = 256,
		defaults = {
			atlas = 4,
			color_root = {0.32, 0.36, 0.18},
			color_mid = {0.22, 0.4, 0.09},
			color_tip = {0.36, 0.5, 0.14},
			color_dry = {0.66, 0.58, 0.32},
			dry = 0.2,
			dry_tips = 0.3,
			variation = 0.2,
			roughness = 0.5,
			bump = 0.01,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float tiles = ATLAS;
	int tile = int(floor(uv.x * tiles));
	float u = frac(uv.x * tiles);
	float v = uv.y;
	float r = rand(tile, 1);
	float3 color = lerp(COLOR_ROOT, COLOR_MID, smoothstep(0.0, 0.35, v));
	color = lerp(color, COLOR_TIP, smoothstep(0.4, 1.0, v));
	color = vary(color, VARIATION, r);
	color = lerp(color, COLOR_DRY, step(rand(tile, 2), DRY) * 0.8);
	color = lerp(color, COLOR_DRY, smoothstep(1.0 - DRY_TIPS, 1.0, v) * rand(tile, 3));
	float streaks = gnoise(float2(u * 12.0, v * 2.0) + float(tile) * 9.0);
	color *= 0.92 + 0.08 * streaks;
	float midrib = 1.0 - smoothstep(0.0, 0.12, abs(u - 0.5));
	color = lerp(color, color * 1.25 + float3(0.02), midrib * 0.4);
	float height = 1.0 - abs(u - 0.5) * 2.0;
	return surface(color, 1.0, height * 0.5 + streaks * 0.02, ROUGHNESS + streaks * 0.06 - midrib * 0.08 + smoothstep(1.0 - DRY_TIPS, 1.0, v) * 0.2, 0.85 - midrib * 0.2);
}
]],
	}
)
textures.AddKind(
	"seed_head",
	{
		cutout = true,
		width = 512,
		height = 256,
		defaults = {
			style = 0,
			atlas = 2,
			spikelets = 20,
			spikelet_length = 0.1,
			spikelet_width = 0.022,
			head_start = 0.45,
			stem_width = 0.006,
			color_stem = {0.45, 0.5, 0.25},
			color_seed = {0.7, 0.62, 0.38},
			color_seed_tip = {0.85, 0.78, 0.55},
			roughness = 0.6,
			bump = 0.004,
		},
		glsl = [[
void draw_seed(inout Canvas canvas, float2 p, float2 base, float2 dir, float len, float width, int id, float pixel) {
	float2 st = segment(p, base, base + dir * len);
	float w = width * sin(PI * clamp(st.y, 0.0, 1.0)) * 0.5 + width * 0.15;
	float inside = coverage((w - st.x) / pixel);

	if (inside > 0.0) {
		float3 c = lerp(COLOR_SEED, COLOR_SEED_TIP, st.y * 0.7 + rand(id, 1) * 0.3);
		c *= 0.85 + 0.3 * (1.0 - st.x / max(w, 1e-4));
		paint(canvas, c, inside, 0.7 - st.x / max(w, 1e-4) * 0.3, ROUGHNESS, 0.5);
	}
}

void draw_stalk(inout Canvas canvas, float2 p, float2 a, float2 b, float width, float pixel) {
	float2 st = segment(p, a, b);
	float cover = coverage((width - st.x) / pixel);

	if (cover > 0.0) paint(canvas, COLOR_STEM, cover, 0.5, ROUGHNESS - 0.1, 0.3);
}

Surface surface_at(float2 uv) {
	float tiles = ATLAS;
	int tile = int(floor(uv.x * tiles));
	float2 p = float2(frac(uv.x * tiles), uv.y);
	float pixel = 1.0 / SIZE.y;
	int stream = tile * 307;
	Canvas canvas = canvas();
	float2 a = float2(0.5, 0.0);
	float2 c = float2(0.5 + (rand(stream, 1) - 0.5) * 0.25, 0.97);
	float2 b = float2(0.5 + (rand(stream, 2) - 0.5) * 0.1, 0.5);

	for (int i = 0; i < 8; i++) {
		draw_stalk(canvas, p, bezier(a, b, c, float(i) / 8.0), bezier(a, b, c, float(i + 1) / 8.0), STEM_WIDTH, pixel);
	}

	int count = int(SPIKELETS);

	for (int i = 0; i < count; i++) {
		int id = stream + i * 5 + 3;
		float t = lerp(HEAD_START, 1.0, (float(i) + rand(id, 2) * 0.5) / float(count));
		float2 attach = bezier(a, b, c, t);
		float2 tangent = normalize(bezier(a, b, c, min(t + 0.01, 1.0)) - bezier(a, b, c, max(t - 0.01, 0.0)));
		float side = (i % 2 == 0) ? 1.0 : -1.0;
		float head = (t - HEAD_START) / (1.0 - HEAD_START);
#if STYLE == 0
		float angle = side * lerp(1.2, 0.5, head);
		float2 out_dir = float2(tangent.x * cos(angle) - tangent.y * sin(angle), tangent.x * sin(angle) + tangent.y * cos(angle));
		float2 tip = attach + out_dir * lerp(0.12, 0.03, head) * lerp(0.7, 1.2, rand(id, 3));
		draw_stalk(canvas, p, attach, tip, STEM_WIDTH * 0.5, pixel);
		draw_seed(canvas, p, tip, normalize(out_dir * 0.4 + float2(0.0, -1.0)), SPIKELET_LENGTH, SPIKELET_WIDTH, id, pixel);
#elif STYLE == 1
		float angle = side * 0.35;
		float2 dir = float2(tangent.x * cos(angle) - tangent.y * sin(angle), tangent.x * sin(angle) + tangent.y * cos(angle));
		draw_seed(canvas, p, attach - tangent * 0.01, dir, SPIKELET_LENGTH * lerp(1.0, 0.6, head * head), SPIKELET_WIDTH, id, pixel);
		draw_seed(canvas, p, attach - tangent * 0.015, float2(-dir.x, dir.y), SPIKELET_LENGTH * lerp(0.9, 0.5, head * head), SPIKELET_WIDTH, id + 1, pixel);
#else
		for (int h = 0; h < 3; h++) {
			float angle = side * (0.3 + 0.35 * float(h)) * lerp(0.7, 1.3, rand(id, 10 + h));
			float2 dir = float2(tangent.x * cos(angle) - tangent.y * sin(angle), tangent.x * sin(angle) + tangent.y * cos(angle));
			float2 st = segment(p, attach, attach + dir * SPIKELET_LENGTH * lerp(1.0, 0.5, head));
			float hair = coverage((SPIKELET_WIDTH * 0.25 * (1.0 - st.y) - st.x) / pixel) * 0.85;

			if (hair > 0.0) paint(canvas, lerp(COLOR_SEED, COLOR_SEED_TIP, st.y), hair, 0.5, 0.9, 0.6);
		}
#endif
	}

	return finish(canvas);
}
]],
	}
)
textures.AddKind(
	"flower",
	{
		cutout = true,
		width = 512,
		height = 256,
		defaults = {
			style = 0,
			atlas = 2,
			petals = 16,
			petal_layers = 1,
			petal_length = 0.46,
			petal_width = 0.13,
			petal_tip = 0.5,
			petal_notch = 0,
			petal_cup = 0.3,
			center = 0.13,
			color_petal = {0.97, 0.97, 0.95},
			color_petal_base = {0.95, 0.93, 0.8},
			color_center = {0.95, 0.68, 0.08},
			color_blotch = {0.08, 0.04, 0.04},
			blotch = 0,
			veins = 0.08,
			roughness = 0.5,
			bump = 0.004,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float tiles = ATLAS;
	int tile = int(floor(uv.x * tiles));
	float2 p = float2(frac(uv.x * tiles), uv.y);
	float pixel = 1.0 / SIZE.y;
	int stream = tile * 401;
	Canvas canvas = canvas();
#if STYLE == 1
	float2 a = float2(0.5, 0.0);
	float2 c = float2(0.5 + (rand(stream, 1) - 0.5) * 0.1, 1.0);
	float2 st = segment(p, a, c);
	float stem = coverage((0.008 - st.x) / pixel);

	if (stem > 0.0) paint(canvas, COLOR_CENTER, stem, 0.5, 0.6, 0.2);

	int count = int(PETALS);

	for (int i = 0; i < count; i++) {
		float t = (float(i) + 0.5) / float(count);
		float side = float(i % 3) - 1.0;
		float size = PETAL_LENGTH * lerp(1.0, 0.35, t) * lerp(0.85, 1.1, rand(stream, i));
		float2 center = lerp(a, c, lerp(0.25, 0.97, t)) + float2(side * size * 0.6, 0.0);
		float2 q = (p - center) / float2(size * 0.7, size * 0.5);
		float d = length(q);
		float inside = coverage((1.0 - d) * size * 0.5 / pixel);

		if (inside > 0.0) {
			float3 col = lerp(COLOR_PETAL_BASE, COLOR_PETAL, smoothstep(-0.6, 0.6, q.y));
			col = lerp(col, COLOR_CENTER, smoothstep(0.6, 1.0, t) * 0.6);
			col *= 0.8 + 0.25 * (1.0 - d);
			paint(canvas, col, inside, 1.0 - d * 0.6, ROUGHNESS, 0.5);
		}
	}

	return finish(canvas);
#else
	float2 d = (p - 0.5) * 2.0;
	float r = length(d);
	float theta = atan2(d.y, d.x);

	for (int layer = 0; layer < int(PETAL_LAYERS); layer++) {
		float count = PETALS;
		float offset = rand(stream, layer) * TAU + float(layer) * PI / count;
		float layer_scale = 1.0 - float(layer) * 0.18;

		for (int k = -1; k <= 1; k++) {
			float index = floor((theta - offset) / TAU * count + 0.5) + float(k);
			int id = stream + layer * 97 + int(floored_mod(index, count));
			float petal_angle = offset + index / count * TAU + (rand(id, 1) - 0.5) * 0.15;
			float delta = floored_mod(theta - petal_angle + PI, TAU) - PI;
			float len = PETAL_LENGTH * 2.0 * layer_scale * lerp(0.88, 1.06, rand(id, 2));
			float x = r * cos(delta);
			float y = r * sin(delta);
			float t = (x - CENTER * 0.5) / max(len - CENTER * 0.5, 1e-4);
			float norm = pow(0.5 / (0.5 + PETAL_TIP), 0.5) * pow(PETAL_TIP / (0.5 + PETAL_TIP), PETAL_TIP);
			float width = PETAL_WIDTH * len * pow(clamp(t, 0.0, 1.0), 0.5) * pow(clamp(1.0 - t, 0.0, 1.0), PETAL_TIP) / norm + 0.008;

			if (PETAL_NOTCH > 0.0) width *= 1.0 - PETAL_NOTCH * smoothstep(0.8, 1.0, t) * (1.0 - smoothstep(0.0, 0.35, abs(y) / max(width, 1e-4)));

			float inside = coverage((width - abs(y)) * 0.5 / pixel) * step(0.0, t) * step(t, 1.0);

			if (inside > 0.0) {
				float3 col = lerp(COLOR_PETAL_BASE, COLOR_PETAL, smoothstep(0.0, 0.5, t));
				col = lerp(col, COLOR_BLOTCH, BLOTCH * (1.0 - smoothstep(0.28, 0.42, r + gnoise(d * 6.0) * 0.04)));
				float vein = abs(frac(y / max(width, 1e-4) * 3.0) - 0.5) * 2.0;
				col *= 1.0 - VEINS * smoothstep(0.8, 1.0, vein);
				col = vary(col, 0.06, rand(id, 3));
				col *= lerp(1.0, 0.82, smoothstep(0.6, 1.0, abs(y) / max(width, 1e-4)));
				paint(canvas, col * (1.0 - float(layer) * 0.08), inside, 0.4 + t * PETAL_CUP - abs(y) / max(width, 1e-4) * 0.1, ROUGHNESS + vein * 0.05, 0.8);
			}
		}
	}

	float disc = coverage((CENTER - r) * 0.5 / pixel);

	if (disc > 0.0) {
		float n = r / CENTER;
		float spiral = sin(theta * 13.0 + n * 40.0) * sin(theta * 8.0 - n * 34.0);
		float3 col = COLOR_CENTER * (0.75 + 0.25 * spiral) * lerp(1.0, 0.7, n * n);
		paint(canvas, col, disc, 0.9 - n * n * 0.3 + spiral * 0.05, 0.85, 0.1);
	}

	return finish(canvas);
#endif
}
]],
	}
)
textures.AddKind(
	"rock",
	{
		width = 1536,
		height = 1024,
		defaults = {
			style = 0,
			pad = 0.02,
			frequency = 2,
			color_base = {0.45, 0.44, 0.42},
			color_dark = {0.2, 0.2, 0.2},
			color_light = {0.7, 0.68, 0.64},
			color_warm = {0.5, 0.42, 0.34},
			color_lichen = {0.66, 0.64, 0.42},
			color_moss = {0.2, 0.3, 0.08},
			speckle = 0.3,
			grain = 14,
			strata = 9,
			cracks = 0.6,
			lichen = 0.3,
			moss = 0,
			moss_level = 0.35,
			roughness = 0.85,
			bump = 0.006,
		},
		glsl = [[
#define CUSTOM_NORMAL

static const float3 FACE_N[6] = float3[](float3(1, 0, 0), float3(-1, 0, 0), float3(0, 1, 0), float3(0, -1, 0), float3(0, 0, 1), float3(0, 0, -1));
static const float3 FACE_U[6] = float3[](float3(0, 0, -1), float3(0, 0, 1), float3(1, 0, 0), float3(1, 0, 0), float3(1, 0, 0), float3(-1, 0, 0));
static const float3 FACE_V[6] = float3[](float3(0, 1, 0), float3(0, 1, 0), float3(0, 0, -1), float3(0, 0, 1), float3(0, 1, 0), float3(0, 1, 0));

int face_of(float2 uv, out float2 st) {
	float2 cell = uv * float2(3.0, 2.0);
	float2 tile = clamp(floor(cell), float2(0.0), float2(2.0, 1.0));
	float2 local = cell - tile;
	st = ((local - PAD) / (1.0 - 2.0 * PAD)) * 2.0 - 1.0;
	return int(tile.y) * 3 + int(tile.x);
}

float3 face_direction(int face, float2 st) {
	float2 w = tan(clamp(st, -1.4, 1.4) * PI * 0.25);
	return normalize(FACE_N[face] + FACE_U[face] * w.x + FACE_V[face] * w.y);
}

Surface rock_surface(float3 d) {
	float3 p = d * FREQUENCY;
	float large = fbm3(p, 5);
	float detail = fbm3(p * 5.0, 4);
	float zones = fbm3(p * 0.5 + 11.0, 3);
	float3 albedo;
	float height;
	float roughness = ROUGHNESS;
#if STYLE == 1
	float layer = d.y * STRATA + large * 1.2 + gnoise3(p * 0.7) * 0.6;
	float band = frac(layer);
	float band_id = floor(layer);
	float groove = smoothstep(0.0, 0.12, band) * smoothstep(1.0, 0.85, band);
	albedo = lerp(COLOR_BASE, COLOR_LIGHT, hash1(int2(int(band_id), 3)) * 0.7);
	albedo = lerp(albedo, COLOR_WARM, hash1(int2(int(band_id), 9)) * 0.6);
	albedo = lerp(albedo, COLOR_DARK, (1.0 - groove) * 0.6);
	height = groove * 0.7 + detail * 0.15;
	roughness = ROUGHNESS + (1.0 - groove) * 0.1;
#elif STYLE == 3
	float mottle = large * 0.5 + 0.5;
	albedo = lerp(COLOR_DARK, COLOR_BASE, smoothstep(0.25, 0.65, mottle));
	albedo = lerp(albedo, COLOR_LIGHT, smoothstep(0.6, 0.85, mottle) * 0.5);
	height = 0.5 + detail * 0.03;
	roughness = ROUGHNESS - 0.1 * mottle;
#else
	albedo = lerp(COLOR_DARK, COLOR_BASE, smoothstep(-0.7, 0.3, large));
	albedo = lerp(albedo, COLOR_LIGHT, smoothstep(0.3, 0.8, large) * 0.4);
	height = 0.5 + detail * 0.15;
	roughness = ROUGHNESS + detail * 0.05;
#endif
	albedo = lerp(albedo, albedo * COLOR_WARM / max(COLOR_BASE, float3(0.01)), smoothstep(0.0, 0.5, zones) * 0.5);
	float3 grain = voronoi3(p * GRAIN);
	albedo = lerp(albedo, COLOR_DARK * 0.7, step(0.85, grain.z) * SPECKLE * smoothstep(0.5, 0.2, grain.x));
	albedo = lerp(albedo, COLOR_LIGHT, step(grain.z, 0.1) * SPECKLE * 0.7 * smoothstep(0.5, 0.2, grain.x));
	albedo *= 0.88 + 0.12 * detail;
	float3 cells = voronoi3(p * 1.2 + large * 0.4);
	float crack = (1.0 - smoothstep(0.0, 0.04, cells.y - cells.x)) * CRACKS;
	albedo = lerp(albedo, COLOR_DARK * 0.5, crack * 0.85);
	height -= crack * 0.35;
	float lichen = smoothstep(0.62, 0.68, fbm3(p * 1.5 + 7.0, 5) * 0.5 + 0.5 + (LICHEN - 0.5) * 0.3) * step(0.01, LICHEN);
	albedo = lerp(albedo, COLOR_LICHEN * (0.85 + 0.3 * detail), lichen * 0.8);
	height += lichen * 0.04;
	float moss = MOSS * smoothstep(MOSS_LEVEL, MOSS_LEVEL + 0.25, d.y + fbm3(d * 2.5 + 3.0, 4) * 0.4);
	float tufts = fbm3(p * 20.0, 3) * 0.5 + 0.5;
	albedo = lerp(albedo, COLOR_MOSS * (0.6 + 0.8 * tufts), moss);
	height = lerp(height, 0.7 + tufts * 0.15, moss);
	roughness = lerp(lerp(roughness, 0.95, crack), 1.0, moss);
	return surface(albedo, 1.0, height, roughness, 0.0);
}

Surface surface_at(float2 uv) {
	float2 st;
	int face = face_of(uv, st);
	return rock_surface(face_direction(face, st));
}

float3 surface_normal(float2 uv) {
	float2 st;
	int face = face_of(uv, st);
	float e = 2.0 / ((1.0 - 2.0 * PAD) * SIZE.y * 0.5);
	float h = rock_surface(face_direction(face, st)).height;
	float hx = rock_surface(face_direction(face, st + float2(e, 0.0))).height;
	float hy = rock_surface(face_direction(face, st + float2(0.0, e))).height;
	return normalize(float3((h - hx) / e * BUMP * 40.0, (h - hy) / e * BUMP * 40.0, 1.0));
}
]],
	}
)
textures.AddKind(
	"mushroom",
	{
		wrap = true,
		width = 512,
		height = 256,
		defaults = {
			style = 0,
			warts = 9,
			gills = 90,
			color_cap = {0.75, 0.08, 0.04},
			color_rim = {0.9, 0.45, 0.15},
			color_spot = {0.95, 0.93, 0.85},
			roughness = 0.45,
			bump = 0.01,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float mottle = fbm(uv * float2(8.0, 4.0), int2(8, 4), 4) * 0.5 + 0.5;
#if STYLE == 2
	float gill = abs(frac(uv.x * GILLS) - 0.5) * 2.0;
	float fibre = gnoise(float2(uv.x * 40.0, uv.y * 3.0), int2(40, 3)) * 0.5 + 0.5;
	float3 albedo = lerp(COLOR_CAP, COLOR_RIM, smoothstep(0.6, 1.0, gill) * 0.6 + fibre * 0.2);
	return surface(albedo, 1.0, 1.0 - smoothstep(0.7, 1.0, gill) * 0.5, ROUGHNESS + 0.3, 0.0);
#else
	float3 albedo = lerp(COLOR_CAP, COLOR_RIM, smoothstep(0.55, 1.0, uv.y)) * (0.85 + 0.25 * mottle);
	float height = 0.5 + mottle * 0.1;
#if STYLE == 0
	int2 period = int2(int(WARTS), int(WARTS * 0.5));
	float3 cells = voronoi(uv * float2(period), period, 0.8);
	float size = lerp(0.38, 0.18, uv.y) * lerp(0.6, 1.2, cells.z);
	float spot = 1.0 - smoothstep(size - 0.05, size, cells.x);
	spot *= step(0.25, cells.z) * smoothstep(0.98, 0.85, uv.y);
	albedo = lerp(albedo, COLOR_SPOT * (0.9 + 0.1 * mottle), spot);
	height += spot * 0.4;
	return surface(albedo, 1.0, height, lerp(ROUGHNESS, 0.85, spot), 0.0);
#else
	return surface(albedo, 1.0, height, ROUGHNESS + (1.0 - mottle) * 0.1, 0.0);
#endif
#endif
}
]],
	}
)
textures.AddKind(
	"banana_leaf",
	{
		width = 512,
		height = 2048,
		defaults = {
			color_leaf = {0.4, 0.45, 0.15},
			color_light = {0.5, 0.53, 0.22},
			color_streak = {0.6, 0.56, 0.36},
			color_midrib = {0.62, 0.62, 0.32},
			color_yellow = {0.62, 0.56, 0.2},
			color_necrotic = {0.4, 0.3, 0.17},
			color_dry = {0.52, 0.44, 0.3},
			color_dry_dark = {0.3, 0.23, 0.15},
			color_bleached = {0.66, 0.62, 0.52},
			pleats = 110,
			vein_slant = 0.05,
			yellowing = 0,
			margin = 0,
			dry = 0,
			roughness = 0.5,
			transmission = 1,
			bump = 0.0012,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float across = min(abs(uv.x - 0.5) * 2.0, 1.0);
	int side = uv.x < 0.5 ? 0 : 1;
	float vein_v = uv.y - VEIN_SLANT * across - 0.03 * across * across * across;
	vein_v += fbm(float2(across * 3.0 + float(side) * 11.0, uv.y * 9.0), 3) * 0.003;
	float q = vein_v * PLEATS;
	float pleat = frac(q);
	float pleat_id = hash1(int2(int(floor(q)), side));
	float ridge = sin(pleat * PI);
	float vein_line = 1.0 - smoothstep(0.0, 0.07, min(pleat, 1.0 - pleat));
	float fine = 0.5 + 0.5 * cos(q * TAU * 3.0);
	float2 along_vein = float2(across * 5.0 + float(side) * 17.0, vein_v * PLEATS * 0.35);
	float mottle = fbm(float2(across * 2.5 + float(side) * 7.0, vein_v * 7.0), 5) * 0.5 + 0.5;
	float streak = smoothstep(0.62, 0.82, fbm(along_vein, 4) * 0.5 + 0.5) * smoothstep(0.1, 0.4, across);

	float3 green = lerp(COLOR_LEAF, COLOR_LIGHT, smoothstep(0.25, 0.85, mottle) * 0.8);
	green *= 0.93 + 0.07 * ridge + (pleat_id - 0.5) * 0.04;
	green = lerp(green, COLOR_LIGHT, vein_line * 0.25 + fine * 0.04);
	green = lerp(green, COLOR_STREAK, streak * 0.55);

	float yellow_noise = fbm(float2(across * 3.0 + float(side) * 5.0, vein_v * 5.0) + 3.0, 4) * 0.5 + 0.5;
	float yellow = smoothstep(1.0 - YELLOWING, 1.0 - YELLOWING + 0.3, yellow_noise * 0.6 + across * 0.4 + uv.y * 0.2);
	green = lerp(green, COLOR_YELLOW * (0.9 + 0.1 * ridge), yellow * YELLOWING);

	float lobes = fbm(float2(vein_v * 4.0, float(side) * 9.0), 4) * 0.5 + 0.5;
	float edge_noise = fbm(float2(vein_v * 16.0, across * 3.0 + float(side) * 9.0), 4) * 0.5 + 0.5;
	float edge = 1.0 - across;
	float margin_width = MARGIN * (0.1 + 4.0 * pow(lobes, 3.0)) * (0.8 + 0.4 * edge_noise);
	float necrotic = MARGIN > 0.0 ? 1.0 - smoothstep(margin_width * 0.9, margin_width, edge) : 0.0;
	float halo = MARGIN > 0.0 ? (1.0 - smoothstep(margin_width, margin_width * 2.2 + 0.05, edge)) * (1.0 - necrotic) : 0.0;
	float necrotic_tone = fbm(float2(vein_v * 30.0, across * 8.0), 3) * 0.5 + 0.5;
	green = lerp(green, COLOR_YELLOW * (0.9 + 0.1 * ridge), halo * halo * 0.7);
	green = lerp(green, lerp(COLOR_NECROTIC, COLOR_DRY_DARK, necrotic_tone * 0.6) * (0.9 + 0.1 * ridge), necrotic);

	float dry_streak = fbm(along_vein * float2(0.6, 1.0) + 4.0, 4) * 0.5 + 0.5;
	float dry_patch = fbm(float2(across * 2.0 + float(side) * 3.0, vein_v * 4.0) + 8.0, 5) * 0.5 + 0.5;
	float3 dry = lerp(COLOR_DRY, COLOR_DRY_DARK, smoothstep(0.4, 0.85, dry_streak) * 0.5 + smoothstep(0.55, 0.8, dry_patch) * 0.45);
	dry = lerp(dry, COLOR_BLEACHED, smoothstep(0.6, 0.85, 1.0 - dry_patch) * 0.35);
	dry *= 0.95 + 0.05 * ridge - vein_line * 0.06;

	float midrib_width = 0.035 * (1.0 - uv.y * 0.75);
	float midrib = 1.0 - smoothstep(midrib_width, midrib_width * 1.7, across);
	float3 albedo = lerp(green, dry, DRY);
	albedo = lerp(albedo, lerp(COLOR_MIDRIB, COLOR_DRY * 1.1, DRY), midrib * (0.85 + 0.15 * fine));

	float crumple = fbm(float2(across * 6.0 + float(side) * 13.0, vein_v * 18.0) + 6.0, 4);
	float height = (ridge * 0.6 + fine * 0.08 - vein_line * 0.25) * (1.0 - 0.6 * DRY) + midrib * 0.8 + mottle * 0.05 + crumple * DRY * 1.5;
	float dead = max(DRY, necrotic);
	float roughness = lerp(ROUGHNESS + (mottle - 0.5) * 0.06 + streak * 0.1, 0.76, dead);
	float tissue = (1.0 - (1.0 - smoothstep(0.0, 0.12, min(pleat, 1.0 - pleat))) * 0.4) * (0.9 + 0.1 * ridge) * (0.92 + 0.16 * (mottle - 0.5)) * (1.0 - fine * 0.06);
	float green_transmission = tissue * (1.0 - streak * 0.3) * (1.0 + halo * 0.15);
	green_transmission = lerp(green_transmission, 0.12 + 0.1 * necrotic_tone, necrotic);
	float dry_transmission = (0.35 + 0.3 * (1.0 - smoothstep(0.4, 0.85, dry_streak))) * (1.0 - smoothstep(0.55, 0.8, dry_patch) * 0.5) * (1.0 - vein_line * 0.3);
	float transmission = TRANSMISSION * lerp(green_transmission, dry_transmission, DRY) * (1.0 - midrib * 0.7);
	return surface(albedo, 1.0, height, roughness, transmission);
}
]],
	}
)
textures.AddKind(
	"banana_sheath",
	{
		wrap = true,
		width = 512,
		height = 512,
		defaults = {
			color_base = {0.47, 0.5, 0.24},
			color_pale = {0.6, 0.57, 0.36},
			color_blotch = {0.2, 0.19, 0.11},
			color_rust = {0.47, 0.26, 0.12},
			color_dry = {0.56, 0.48, 0.37},
			color_dry_dark = {0.3, 0.23, 0.15},
			blotch = 0.35,
			rust = 0.3,
			pale = 0.3,
			dry = 0,
			roughness = 0.45,
			bump = 0.002,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float fibres = gnoise(uv * float2(160.0, 5.0), int2(160, 5)) * 0.5 + 0.5;
	float fine = gnoise(uv * float2(420.0, 12.0), int2(420, 12)) * 0.5 + 0.5;
	float detail = fbm(uv * 24.0, int2(24), 4) * 0.5 + 0.5;
	float2 warp = float2(fbm(uv * float2(4.0, 2.0), int2(4, 2), 3), 0.0) * 0.05;
	float blotch_noise = fbm((uv + warp) * float2(6.0, 2.0), int2(6, 2), 6) * 0.5 + 0.5;
	blotch_noise += (gnoise(uv * float2(40.0, 3.0), int2(40, 3)) * 0.5 + 0.5 - 0.5) * 0.25;
	float blotch = smoothstep(0.62 - BLOTCH * 0.35, 0.72 - BLOTCH * 0.35, blotch_noise);
	float pale_noise = fbm(uv * float2(3.0, 1.0) + 5.0, int2(3, 1), 4) * 0.5 + 0.5;
	float3 spots = voronoi(uv * float2(64.0, 40.0), int2(64, 40), 1.0);
	float cluster = smoothstep(0.55, 0.75, fbm(uv * float2(5.0, 3.0) + 2.0, int2(5, 3), 4) * 0.5 + 0.5);
	float spot_size = lerp(0.06, 0.22, hash1(int2(int(spots.z * 9973.0), 3)));
	float rust = (1.0 - smoothstep(spot_size * 0.6, spot_size, spots.x)) * step(1.0 - RUST, spots.z) * cluster;

	float3 live = lerp(COLOR_BASE, COLOR_PALE, smoothstep(0.4, 0.8, pale_noise) * PALE);
	live *= 0.9 + 0.12 * fibres + 0.05 * fine;
	live = lerp(live, COLOR_BLOTCH * (0.8 + 0.4 * detail), blotch * (0.75 + 0.25 * fibres));
	live = lerp(live, COLOR_RUST * (0.8 + 0.4 * detail), rust * 0.85);

	float dry_streak = gnoise(uv * float2(60.0, 3.0) + 9.0, int2(60, 3)) * 0.5 + 0.5;
	float3 dry = lerp(COLOR_DRY, COLOR_DRY_DARK, smoothstep(0.45, 0.85, dry_streak) * 0.8 + blotch * 0.3);
	dry *= 0.82 + 0.25 * fibres + 0.08 * fine;
	dry = lerp(dry, COLOR_PALE * 1.15, smoothstep(0.65, 0.9, pale_noise) * 0.35);

	float3 albedo = lerp(live, dry, DRY);
	float height = fibres * 0.5 + fine * 0.25 + detail * 0.15 - blotch * 0.1;
	float roughness = lerp(ROUGHNESS + blotch * 0.15 + rust * 0.1, 0.78, DRY);
	float live_transmission = (0.75 + 0.25 * fibres) * (1.0 - blotch * 0.7) * (1.0 - rust * 0.8);
	float dry_transmission = (0.45 + 0.55 * fibres * fine) * (1.0 - smoothstep(0.45, 0.85, dry_streak) * 0.6);
	return surface(albedo, 1.0, height, roughness, lerp(live_transmission, dry_transmission, DRY));
}
]],
	}
)
textures.AddKind(
	"end_grain",
	{
		width = 512,
		height = 512,
		defaults = {
			rings = 22,
			color_early = {0.72, 0.58, 0.4},
			color_late = {0.5, 0.36, 0.22},
			color_bark = {0.2, 0.15, 0.1},
			bark = 0.07,
			roughness = 0.8,
			bump = 0.01,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 d = (uv - 0.5) * 2.0;
	float r = length(d);
	float theta = atan2(d.y, d.x);
	float warp = fbm(d * 2.0, 4) * 0.08;
	float ring = frac((r + warp) * RINGS);
	float late = smoothstep(0.6, 0.95, ring);
	float3 albedo = lerp(COLOR_EARLY, COLOR_LATE, late) * (0.9 + 0.1 * fbm(d * 30.0, 3));
	albedo *= lerp(0.8, 1.0, smoothstep(0.1, 0.6, r));
	float around = theta / TAU + 0.5;
	float crack_noise = abs(gnoise(float2(around * 7.0, r * 0.8), int2(7, 1 << 20)));
	float crack = (1.0 - smoothstep(0.0, 0.015 + r * 0.01, crack_noise)) * smoothstep(0.2, 0.6, r + gnoise(float2(around * 5.0, 3.0), int2(5, 1 << 20)) * 0.3) * smoothstep(1.0 - BARK, 0.75, r);
	albedo = lerp(albedo, COLOR_BARK * 0.5, crack);
	float bark = smoothstep(1.0 - BARK - 0.01, 1.0 - BARK, r);
	albedo = lerp(albedo, COLOR_BARK * (0.7 + 0.6 * (gnoise(float2(theta * 20.0, r * 10.0)) * 0.5 + 0.5)), bark);
	return surface(albedo, 1.0, 0.5 - late * 0.05 - crack * 0.4 + bark * 0.2, ROUGHNESS + late * 0.08 + max(crack, bark) * 0.15, 0.0);
}
]],
	}
)
return textures
