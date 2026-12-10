local textures = import("goluwa/render3d/procedural/textures.lua")
local props = import("lua/props/props.lua")
textures.AddKind(
	"sand_patch",
	{
		width = 2048,
		height = 2048,
		defaults = {
			span = 1.2,
			radius = 0.32,
			color = {0.66, 0.61, 0.49},
			color_dark = {0.5, 0.45, 0.36},
			color_light = {0.84, 0.81, 0.72},
			mound = 0.6,
			falloff = 1.7,
			film = 0.75,
			roughness = 0.91,
			bump = 0.0167,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 p = (uv - 0.5) * SPAN;
	float2 warp = float2(fbm(p * 1.8 + 3.0, 4), fbm(p * 1.8 + 11.0, 4)) * RADIUS * 0.6;
	float smooth_r = length(p + warp) / RADIUS;
	float r = smooth_r + fbm(p * 5.0 + 7.0, 5) * 0.35 - (fbm(p * 2.6 + 21.0, 3) * 0.5 + 0.5) * 0.25;
	float clump = fbm(p * 14.0 + 2.0, 5) * 0.5 + 0.5;
	float density = clamp((1.0 - smoothstep(0.4, 1.15, r)) * (0.7 + 0.6 * clump), 0.0, 1.0);
	float fine = gnoise(p * 750.0) * 0.5 + 0.5;
	float coarse = gnoise(p * 260.0 + 3.0) * 0.5 + 0.5;
	float grain = hash1(int2(uv * SIZE));
	float core = 1.0 - smoothstep(0.45, 0.95, r - clump * 0.15);
	float2 dir = normalize(p + warp + float2(1e-5));
	float streak = (fbm(dir * 3.0 + float2(smooth_r * 0.8, 0.0) + float2(fbm(p * 4.0 + 33.0, 3)) * 0.4, 4) * 0.35 + fbm(p * 7.0 + 91.0, 4) * 0.65) * 0.5 + 0.5;
	float film = (1.0 - smoothstep(0.6, FALLOFF, smooth_r - streak * 0.4)) * smoothstep(0.2, 0.7, streak + fine * 0.1);
	float alpha = max(core, film * lerp(1.0, FILM * (0.85 + 0.3 * coarse), smoothstep(0.6, 1.2, r - clump * 0.15)));

	float broad = fbm(p * 3.0 + 41.0, 4);
	float mid = fbm(p * 9.0 + 57.0, 4);
	float ripple = fbm(p * 24.0 + 63.0, 3);
	float thick = clamp(smoothstep(0.5, 1.0, density) * 0.6 + broad * 0.5 + mid * 0.35 + 0.2, 0.0, 1.0);
	float3 albedo = lerp(lerp(COLOR_LIGHT, COLOR, 0.55), lerp(COLOR, COLOR_DARK, 0.55), thick);
	albedo *= 1.0 + ripple * 0.06 + (clump - 0.5) * 0.1;
	albedo *= (0.88 + 0.24 * fine) * (0.94 + 0.12 * coarse);
	albedo = grain > 0.99 ? albedo * 0.7 : grain < 0.015 ? lerp(albedo, COLOR_LIGHT, 0.35) : albedo;

	float body = (1.0 - smoothstep(0.2, 0.85, r - clump * 0.15)) * smoothstep(0.3, 1.0, density);
	float sand = MOUND * pow(1.0 - smoothstep(0.1, 1.0, smooth_r), 1.5) * body + (fine * 0.6 + coarse * 0.4) * 0.06 * alpha;
	sand += body * (thick * 0.3 + mid * 0.1) + alpha * ripple * 0.04;
	return surface(albedo, alpha, max(sand, 0.0), ROUGHNESS + mid * 0.03, 0.0);
}
]],
	}
)
textures.AddKind(
	"concrete_blob",
	{
		width = 1024,
		height = 1024,
		defaults = {
			span = 0.6,
			radius = 0.21,
			color = {0.52, 0.47, 0.41},
			color_center = {0.6, 0.56, 0.5},
			color_rim = {0.42, 0.37, 0.32},
			color_film = {0.6, 0.58, 0.54},
			smear = 0.15,
			cracks = 1,
			roughness = 0.8,
			bump = 0.06,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 p = (uv - 0.5) * SPAN;
	float2 q = p + float2(fbm(p * 3.0 + 1.0, 3), fbm(p * 3.0 + 8.3, 3)) * RADIUS * 0.4;
	float r = length(q) / RADIUS;
	float inside = 1.0 - r - fbm(p * 30.0 + 4.0, 3) * 0.025;
	float core = smoothstep(-0.006, 0.006, inside);
	float profile = smoothstep(0.0, 0.07, inside) * (0.7 + 0.15 * smoothstep(0.05, 0.2, inside) + 0.15 * smoothstep(0.3, 0.9, inside));

	float turn = fbm(p * 2.5 + 17.0, 3) * 1.5 + 0.7;
	float phase = dot(p, float2(cos(turn), sin(turn))) / 0.045 + fbm(p * 6.0 + 3.0, 4) * 5.0 + fbm(p * 22.0 + 8.0, 3) * 0.8;
	float stroke_id = floor(phase);
	float stroke_f = phase - stroke_id;
	float stroke = pow(stroke_f, 1.3) * (1.0 - smoothstep(0.72, 1.0, stroke_f)) * lerp(0.3, 1.0, rand(int(stroke_id) + 2000, 7));
	stroke *= smoothstep(0.25, 0.65, fbm(p * 5.0 + stroke_id * 1.7, 4) * 0.5 + 0.5);
	float facet = fbm(p * 11.0 + 31.0, 5) * 0.5 + 0.5;
	float2 along = float2(cos(turn), sin(turn));
	float2 sweep_p = float2(dot(p, along), dot(p, float2(-along.y, along.x)));
	float sweep = fbm(sweep_p * float2(16.0, 4.0) + fbm(p * 6.0 + 51.0, 3) * 0.8 + 61.0, 5);
	float stroke_tone = (rand(int(stroke_id) + 1000, 5) - 0.5) * 0.3;

	float grit = gnoise(p * 800.0) * 0.5 + 0.5;
	float pores = gnoise(p * 450.0 + 3.0) * 0.5 + 0.5;
	float speck = hash1(int2(uv * SIZE));

	float2 crack_p = p / 0.06 + float2(fbm(p * 25.0, 4), fbm(p * 25.0 + 5.0, 4)) * 0.45;
	float3 crack_cell = voronoi(crack_p, int2(1 << 20), 0.95);
	float crack_width = 0.006 + 0.012 * (fbm(p * 60.0 + 2.0, 3) * 0.5 + 0.5);
	float crack_mask = (1.0 - smoothstep(0.25, 0.65, r)) * CRACKS * smoothstep(0.4, 0.6, fbm(p * 14.0 + 9.0, 3) * 0.5 + 0.5);
	float crack = (1.0 - smoothstep(crack_width * 0.4, crack_width, crack_cell.y - crack_cell.x)) * crack_mask;

	float rim = (1.0 - smoothstep(0.01, 0.12, inside + fbm(p * 18.0 + 2.0, 4) * 0.08)) * core;
	float3 chunk = voronoi(p / 0.006, int2(1 << 20), 0.95);
	float chunk_height = frac(chunk.z * 7.1);
	float chunk_gap = smoothstep(0.0, 0.1, chunk.y - chunk.x);
	float hole = step(0.92, frac(chunk.z * 3.3)) * rim;

	float film = (1.0 - core) * (1.0 - smoothstep(0.0, 0.45, -inside)) * smoothstep(0.35, 0.75, fbm(p * 14.0 + 3.0, 5) * 0.5 + 0.5) * SMEAR;
	float3 albedo = lerp(COLOR_RIM, COLOR, smoothstep(0.02, 0.25, inside));
	albedo = lerp(albedo, COLOR_CENTER, (1.0 - smoothstep(0.0, 0.55, r)) * 0.85);
	float broad = fbm(p * 4.0 + 71.0, 4);
	float mid = fbm(p * 13.0 + 83.0, 4);
	float blotch = smoothstep(0.1, 0.6, fbm(p * 7.0 + 97.0, 5));
	albedo *= 0.92 + 0.16 * (fbm(p * 10.0 + 21.0, 4) * 0.5 + 0.5);
	float mottle = fbm(p * 18.0 + 13.0, 4) * 0.5 + 0.5;
	float patches = smoothstep(0.45, 0.75, fbm(p * 9.0 + 23.0, 5) * 0.5 + 0.5 + (1.0 - smoothstep(0.0, 0.6, r)) * 0.15);
	albedo *= 1.0 + broad * 0.15 + mid * 0.1 + (mottle - 0.5) * 0.18 + sweep * 0.06;
	albedo = lerp(albedo, COLOR_CENTER * float3(1.12, 1.12, 1.14) * (0.95 + 0.1 * mottle), patches * 0.55);
	albedo = lerp(albedo, albedo * float3(0.86, 0.85, 0.84), blotch * 0.5);
	albedo = lerp(albedo, COLOR_CENTER * 1.08, smoothstep(0.55, 0.8, fbm(p * 20.0 + 41.0, 4) * 0.5 + 0.5) * (1.0 - smoothstep(0.1, 0.45, r)));
	albedo *= 1.0 + stroke_tone * 0.1 + stroke * 0.03;
	albedo *= 0.92 + 0.16 * grit;
	albedo *= 0.95 + 0.1 * pores;
	albedo = speck > 0.995 ? albedo * 0.75 : speck < 0.01 ? albedo * 1.15 : albedo;
	albedo = lerp(albedo, albedo * (0.85 + 0.3 * chunk_height) * (0.75 + 0.25 * chunk_gap), rim);
	albedo *= (1.0 - hole * 0.25) * (1.0 - crack * 0.5);
	albedo = lerp(COLOR_FILM * (0.95 + 0.1 * grit), albedo, core);

	float height = core * (profile * 0.6 + profile * (broad * 0.3 + mid * 0.12 + sweep * 0.25) + stroke * 0.1 + facet * 0.2 + grit * 0.02 + pores * 0.015 + rim * (chunk_height * 0.12 * chunk_gap - hole * 0.08) - crack * 0.04);
	float roughness = ROUGHNESS + broad * 0.04 - patches * 0.04 - blotch * 0.03 + (grit - 0.5) * 0.06 - stroke * 0.03 + rim * 0.06 + crack * 0.1;
	return surface(albedo, max(core, film), max(height, 0.0), roughness, 0.0);
}
]],
	}
)
textures.AddKind(
	"concrete_lump",
	{
		width = 2048,
		height = 2048,
		defaults = {
			span = 0.8,
			radius = 0.17,
			stain = 2.4,
			color = {0.66, 0.66, 0.63},
			color_gap = {0.36, 0.36, 0.35},
			color_stain = {0.5, 0.51, 0.5},
			color_dust = {0.6, 0.6, 0.58},
			color_stone = {0.76, 0.75, 0.72},
			color_stone2 = {0.4, 0.4, 0.39},
			color_stone3 = {0.56, 0.51, 0.46},
			roughness = 0.92,
			bump = 0.06,
		},
		glsl = [[
// crumbly outcrops from thresholded noise: x a plateau with steep sides, y how far inside it
float2 outcrop(float2 p, float scale, float level, float seed) {
	float2 q = p * scale + seed;
	q += float2(fbm(q * 0.5 + 3.0, 3), fbm(q * 0.5 + 9.0, 3)) * 0.8;
	float n = fbm(q, 4) * 0.5 + 0.5 + (fbm(q * 4.0 + 5.0, 3) * 0.5 + 0.5) * 0.12;
	float above = max(n - level, 0.0);
	return float2(sqrt(above / (1.0 - level)), smoothstep(level, level + 0.15, n));
}

Surface surface_at(float2 uv) {
	float2 p = (uv - 0.5) * SPAN;
	float2 warp = float2(fbm(p * 4.0 + 1.0, 4), fbm(p * 4.0 + 8.3, 4)) * RADIUS * 0.4;
	float ragged = fbm(p * 18.0 + 4.0, 5) * 0.22 + fbm(p * 60.0 + 7.0, 3) * 0.08;
	float r = length(p + warp) / RADIUS + ragged;
	float mound = pow(max(1.0 - r, 0.0), 0.55);

	float ridged = 0.0;
	float amp = 0.5;
	float2 rp = p * 22.0 + float2(fbm(p * 8.0 + 31.0, 3), fbm(p * 8.0 + 37.0, 3)) * 0.6;

	for (int i = 0; i < 6; i++) {
		ridged += (1.0 - abs(gnoise(rp + float(i) * 7.1))) * amp;
		rp *= 2.03;
		amp *= 0.52;
	}

	float rough = fbm(p * 140.0 + 3.0, 3) * 0.5 + 0.5;
	float2 big = outcrop(p, 18.0, 0.52, 1.0);
	float2 mid = outcrop(p, 45.0, 0.55, 7.0);
	float2 small = outcrop(p, 110.0, 0.58, 13.0);
	float2 rubble = outcrop(p, 70.0, 0.68, 19.0);
	float2 chunk = outcrop(p, 30.0, 0.7, 23.0);
	float detail = big.x * 0.14 + mid.x * 0.07 + small.x * 0.03 + ridged * 0.06 + rough * 0.015 + rubble.x * 0.12 + chunk.x * 0.2;
	float body = mound * 0.5 + detail * smoothstep(0.0, 0.15, mound);

	// past the outline the mass breaks into loose crumbs: the small and mid outcrops survive on their own
	float apron = 1.0 - smoothstep(0.85, 1.4, r);
	float loose = max(small.x * step(0.5, small.y) * apron * 0.04, rubble.x * apron * 0.06);
	float solid = max(step(0.02, mound) * body, loose);
	float heap = smoothstep(0.0, 0.008, solid);
	float hollow = clamp(1.0 - (big.y * 0.5 + mid.y * 0.3 + ridged * 0.35), 0.0, 1.0);
	float contact = max(smoothstep(0.0, 0.35, rubble.y) * (1.0 - smoothstep(0.35, 0.7, rubble.y)), smoothstep(0.0, 0.35, chunk.y) * (1.0 - smoothstep(0.35, 0.7, chunk.y)));

	float3 agg = voronoi(p / 0.004 + 23.0, int2(1 << 20), 0.9);
	float stone = step(0.97, frac(agg.z * 7.3)) * (1.0 - smoothstep(0.25, 0.4, agg.x));
	float pick = frac(agg.z * 5.1);
	float3 stone_color = pick < 0.5 ? COLOR_STONE : pick < 0.8 ? COLOR_STONE2 : COLOR_STONE3;
	float height = heap * (solid + stone * 0.015);

	float stain_r = length(p + warp * 1.8) / RADIUS + fbm(p * 5.0 + 21.0, 5) * 0.7;
	float stain = (1.0 - smoothstep(1.0, STAIN, stain_r)) * smoothstep(0.35, 0.65, fbm(p * 6.0 + 3.0, 5) * 0.5 + 0.5 + (1.0 - smoothstep(0.8, 1.5, stain_r)) * 0.45);
	float dust = 1.0 - smoothstep(0.85, 1.3, r);
	float grit = hash1(int2(uv * SIZE));
	float alpha = max(heap, max(stain * 0.75, dust * 0.7));

	float3 cement = COLOR * (0.88 + 0.2 * (fbm(p * 12.0 + 77.0, 4) * 0.5 + 0.5) + 0.06 * big.y + 0.1 * rubble.y + 0.08 * chunk.y);
	cement *= (0.92 + 0.16 * rough) * (0.94 + 0.12 * grit);
	cement = lerp(cement, COLOR_GAP, max(smoothstep(0.3, 0.9, hollow) * 0.6, contact * 0.45));
	cement = lerp(cement, vary(stone_color, 0.15, frac(agg.z * 19.0)), stone);
	float3 ground = lerp(COLOR_DUST, COLOR_STAIN, stain * (1.0 - dust * 0.6)) * (0.92 + 0.16 * grit);
	float3 albedo = lerp(ground, cement * lerp(0.8, 1.0, smoothstep(0.0, 0.1, mound)), heap);
	return surface(albedo, alpha, height, ROUGHNESS + (rough - 0.5) * 0.06 - stain * 0.06 * (1.0 - heap) - stone * 0.15, 0.0);
}
]],
	}
)
textures.AddKind(
	"concrete_spill",
	{
		width = 2048,
		height = 2048,
		defaults = {
			span = 1.0,
			radius = 0.38,
			color = {0.5, 0.51, 0.51},
			color_dark = {0.34, 0.35, 0.35},
			color_thin = {0.6, 0.61, 0.6},
			worn = 0.45,
			cracks = 0.5,
			erosion = 1,
			roughness = 0.93,
			bump = 0.012,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 p = (uv - 0.5) * SPAN;
	float2 warp = float2(fbm(p * 2.5 + 1.0, 5), fbm(p * 2.5 + 8.3, 5)) * RADIUS * 0.7;
	float r = length(p + warp) / RADIUS + fbm(p * 7.0 + 4.0, 5) * 0.25;

	// thickness of the cement skin: a broad falloff plus detail at every scale, so its edge and its worn holes break up
	// into flakes and islands down to the millimetre
	float n1 = fbm(p * 9.0 + 17.0, 5);
	float n2 = fbm(p * 38.0 + 23.0, 4);
	float n3 = fbm(p * 150.0 + 29.0, 3);
	float n4 = gnoise(p * 600.0 + 31.0);
	float scrape = smoothstep(0.55, 0.75, fbm(p * 6.0 + 111.0, 4) * 0.5 + 0.5);
	float thick = (1.0 - r) * 1.2 + 0.35 - WORN + n1 * 0.6 + n2 * 0.3 + n3 * 0.05 - scrape * 0.5;
	// small scraped flecks where the tile shows through, more where the skin is thin
	float3 fleck_cell = voronoi(p / 0.004 + 7.0, int2(1 << 20), 0.9);
	float fleck_size = lerp(0.15, 0.4, frac(fleck_cell.z * 9.7));
	float fleck = step(frac(fleck_cell.z * 3.3), 0.55 * (1.0 - smoothstep(0.0, 0.18, thick)) * smoothstep(0.4, 0.65, fbm(p * 25.0 + 131.0, 3) * 0.5 + 0.5)) * (1.0 - smoothstep(fleck_size - 0.05, fleck_size, fleck_cell.x * (1.0 + 0.5 * gnoise(p / 0.004 * 2.0 + fleck_cell.z * 9.0))));
	float film = smoothstep(0.0, 0.008, thick) * (1.0 - fleck);
	float body = smoothstep(0.0, 0.25, thick);

	float m1 = fbm(p * 4.0 + 41.0, 5) * 0.5 + 0.5;
	float m2 = fbm(p * 16.0 + 47.0, 4) * 0.5 + 0.5;
	float m3 = fbm(p * 60.0 + 53.0, 3) * 0.5 + 0.5;
	float grain = hash1(int2(uv * SIZE));
	float sand = gnoise(p * 900.0 + 3.0) * 0.5 + 0.5;
	float dark = smoothstep(0.3, 0.75, m1 * 0.5 + m2 * 0.35 + m3 * 0.15);
	float3 albedo = lerp(COLOR, COLOR_DARK, dark);
	albedo *= 0.78 + 0.3 * m2 + 0.2 * m3;
	albedo *= 0.86 + 0.18 * sand + 0.06 * grain;
	albedo = lerp(albedo, COLOR_THIN * (0.92 + 0.12 * sand), (1.0 - body) * 0.3);

	// the top skin eroded away in patches: worn areas expose a lighter, gritty layer full of sand grains and small pits,
	// the untouched skin between them stays darker and smoother
	float e1 = fbm(p * 11.0 + 151.0, 5) * 0.5 + 0.5;
	float e2 = fbm(p * 45.0 + 157.0, 4) * 0.5 + 0.5;
	float eroded = smoothstep(0.45, 0.62, e1 * 0.75 + e2 * 0.35 + n3 * 0.08) * EROSION;
	float worn_edge = smoothstep(0.4, 0.5, e1 * 0.75 + e2 * 0.35 + n3 * 0.08) * (1.0 - eroded);
	float3 pit_cell = voronoi(p / 0.0025 + 13.0, int2(1 << 20), 0.9);
	float pit = step(0.85, frac(pit_cell.z * 5.3)) * (1.0 - smoothstep(0.15, 0.35, pit_cell.x)) * eroded;
	float grit = hash1(int2(uv * SIZE) + int2(51, 3));
	float grains = (gnoise(p * 1400.0 + 9.0) * 0.5 + 0.5);
	float3 exposed = COLOR_THIN * (0.82 + 0.3 * grains) * (grit > 0.93 ? 1.25 : grit < 0.06 ? 0.65 : 1.0);
	albedo = lerp(albedo, exposed, eroded * 0.8);
	albedo *= 1.0 - worn_edge * 0.18 - pit * 0.45;

	float2 crack_p = p / 0.045 + float2(fbm(p * 30.0, 3), fbm(p * 30.0 + 5.0, 3)) * 0.5;
	float3 crack_cell = voronoi(crack_p, int2(1 << 20), 0.95);
	float crack = (1.0 - smoothstep(0.01, 0.035, crack_cell.y - crack_cell.x)) * smoothstep(0.55, 0.7, fbm(p * 10.0 + 61.0, 3) * 0.5 + 0.5) * body * CRACKS;
	albedo *= 1.0 - crack * 0.4;

	float height = film * (0.4 + m3 * 0.03 + sand * 0.05 + (1.0 - eroded) * 0.18 + eroded * grains * 0.06 - pit * 0.05 - crack * 0.15);
	float alpha = film;
	return surface(albedo, alpha, height, ROUGHNESS + (sand - 0.5) * 0.04 - dark * 0.04 * (1.0 - eroded) + eroded * 0.05 + crack * 0.05, 0.0);
}
]],
	}
)
local SAND = {seed = 61}
props.AddMaterial(
	"sand_patch",
	{
		textures = {
			albedo = {"sand_patch", SAND},
			normal = {"sand_patch", SAND},
			roughness = {"sand_patch", SAND},
			height = {"sand_patch", SAND},
		},
		material = {
			MetallicMultiplier = 0,
			SpecularMultiplier = 0.5,
			GroundDust = 0,
		},
	}
)
local CONCRETE = {seed = 62}
props.AddMaterial(
	"concrete_blob",
	{
		textures = {
			albedo = {"concrete_blob", CONCRETE},
			normal = {"concrete_blob", CONCRETE},
			roughness = {"concrete_blob", CONCRETE},
			height = {"concrete_blob", CONCRETE},
		},
		material = {
			MetallicMultiplier = 0,
			SpecularMultiplier = 0.5,
			GroundDust = 0,
		},
	}
)
local LUMP = {seed = 63}
props.AddMaterial(
	"concrete_lump",
	{
		textures = {
			albedo = {"concrete_lump", LUMP},
			normal = {"concrete_lump", LUMP},
			roughness = {"concrete_lump", LUMP},
			height = {"concrete_lump", LUMP},
		},
		material = {MetallicMultiplier = 0, SpecularMultiplier = 0.5, GroundDust = 0},
	}
)
local SPILL = {seed = 64}
props.AddMaterial(
	"concrete_spill",
	{
		textures = {
			albedo = {"concrete_spill", SPILL},
			normal = {"concrete_spill", SPILL},
			roughness = {"concrete_spill", SPILL},
			height = {"concrete_spill", SPILL},
		},
		material = {MetallicMultiplier = 0, SpecularMultiplier = 0.5, GroundDust = 0},
	}
)
