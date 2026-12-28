local textures = import("goluwa/render3d/procedural/textures.lua")
-- strands from root (v 0) to tip, in eight cells across: four dense locks, two thin ones, a few loose hairs and the
-- closed layer on the scalp
textures.AddKind(
	"hair_strands",
	{
		cutout = true,
		width = 2048,
		height = 1024,
		defaults = {
			atlas = 8,
			color = {0.96, 0.918, 0.862},
			color_root = {0.78, 0.735, 0.67},
			-- how many of the hairs have, more or less, another color
			dark = 0,
			-- and how many of those of the fourth cell
			dark_streak = 0,
			color_dark = {0.05, 0.045, 0.04},
			depth = 0.48,
			roughness = 0.42,
			bump = 0.0025,
			-- more and thinner hairs
			fine = 1,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	int cell = min(int(floor(uv.x * 8.0)), 7);
	float x = frac(uv.x * 8.0);
	float y = uv.y;
	bool scalp = cell == 7;
	int count = int(float(cell < 4 ? 80 : (cell < 6 ? 26 : (cell == 6 ? 6 : 110))) * FINE);
	float share = cell == 3 ? DARK_STREAK : DARK;
	float top = -1.0;
	float alpha = 0.0;
	float height = 0.0;
	float tone = 0.0;
	float dark = 0.0;

	for (int i = 0; i < count; i++) {
		int id = i + cell * int(128.0 * FINE);
		float place = 0.07 + 0.86 * rand(id, 0);
		float from = 0.22 * rand(id, 1) * rand(id, 1);
		float to = 1.0 - 0.6 * rand(id, 2) * rand(id, 2) - 0.6 * abs(place - 0.5);

		if (scalp) {
			from *= 0.6;
			to = 1.0 - 0.15 * rand(id, 2);
		}

		if (y < from || y > to) continue;

		float gather = scalp ? 1.0 : lerp(1.0, 0.45, smoothstep(0.25, 1.0, y));
		float group = floor(place * 5.0);
		float wave = 0.022 * sin(y * TAU * (0.5 + 0.7 * rand(id, 3)) + rand(id, 4) * TAU) + 0.02 * sin(y * 7.0 + group * 2.3);
		float center = 0.5 + (place - 0.5) * gather + wave * saturate(y * 2.0) * (scalp ? 0.5 : 1.0);
		float taper = sqrt(saturate((to - y) / 0.3)) * (0.5 + 0.5 * saturate((y - from) / 0.05));
		float half_width = lerp(0.008, 0.017, rand(id, 5)) / FINE * max(taper, 0.15);
		float d = abs(x - center) / half_width;

		if (d > 1.3) continue;

		float a = (1.0 - smoothstep(0.7, 1.3, d)) * lerp(0.35, 1.0, saturate((to - y) / 0.12));
		float layer = rand(id, 6);
		alpha = max(alpha, a);

		if (a > 0.3 && layer > top) {
			top = layer;
			height = layer * 0.6 + 0.4 * sqrt(saturate(1.0 - d * d));
			tone = rand(id, 7);
			dark = share <= 0.0 ? 0.0 : 1.0 - smoothstep(share - 0.1, share + 0.1, rand(id, 8));
		}
	}

	if (scalp && top < 0.0) {
		top = 0.0;
		alpha = smoothstep(0.03, 0.1, y) * (1.0 - smoothstep(0.85, 0.95, y));
	}

	float3 albedo = lerp(lerp(COLOR_ROOT, COLOR, smoothstep(0.0, 0.3, y)), COLOR_DARK, dark);
	albedo *= 1.0 - DEPTH * (1.0 - max(top, 0.0)) * (0.5 + 0.5 * tone);
	return surface(albedo, alpha, height, ROUGHNESS + 0.12 * (tone - 0.5), 0.0);
}
]],
	}
)
-- lashes from root to tip along v: the upper lid's in the left half and the lower lid's in the right, each with two
-- layers above each other that are drawn on sheets of their own. They grow in uneven clumps whose tips lean together,
-- a lash may belong to the clump next to its own and cross its neighbours, and some belong to none
textures.AddKind(
	"eyelashes",
	{
		cutout = true,
		width = 4096,
		height = 1024,
		defaults = {
			color = {0.13, 0.085, 0.065},
			upper = 74,
			lower = 34,
			upper_clumps = 15,
			lower_clumps = 9,
			gather = 0.85,
			strays = 0.2,
			thickness = 1,
			-- on top of that, as they are shorter and seen from the front
			lower_thickness = 1,
			roughness = 0.5,
			bump = 0.0005,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	bool lower = uv.x >= 0.5;
	int layer = uv.y >= 0.5 ? 1 : 0;
	float x = frac(uv.x * 2.0);
	float y = frac(uv.y * 2.0);
	int count = int(lower ? LOWER : UPPER);
	float clumps = lower ? LOWER_CLUMPS : UPPER_CLUMPS;
	int seed = (lower ? 512 : 0) + layer * 1024;
	float alpha = 0.0;
	float height = 0.0;
	float tone = 0.0;

	for (int i = 0; i < count; i++) {
		int id = seed + i;
		float at = (float(i) + 0.5 + (rand(id, 0) - 0.5) * 1.6) / float(count);
		float root = 0.03 + 0.94 * saturate(at);
		int clump = seed + 4096 + int(floor(at * clumps + (rand(id, 1) - 0.5) * 0.9));
		bool stray = rand(id, 2) < STRAYS;
		float clump_reach = 0.62 + 0.33 * rand(clump, 0);
		float reach = stray ? 0.35 + 0.6 * rand(id, 3) : clump_reach * (0.6 + 0.4 * sqrt(rand(id, 3)));

		if (y > reach) continue;

		float t = y / reach;
		float middle = 0.03 + 0.94 * (float(clump - seed - 4096) + 0.5 + (rand(clump, 1) - 0.5) * 0.9) / clumps;
		float tip = middle + (rand(clump, 2) - 0.5) * 0.05;
		float pull = GATHER * (0.55 + 0.45 * rand(id, 4));
		float lean = stray ? (rand(id, 5) - 0.5) * 0.13 : (tip - root) * pull + (rand(id, 5) - 0.5) * 0.012;
		float power = 1.0 + 0.9 * rand(id, 6);
		float bow = (rand(id, 7) - 0.5) * 0.016;
		float center = root + lean * pow(t, power) + bow * sin(3.14159 * t);
		// how far it goes sideways for how far it goes out, both as shares of the same length
		float slope = (lean * power * pow(max(t, 0.001), power - 1.0) + bow * 3.14159 * cos(3.14159 * t)) / reach * 4.0;
		float half_width = 0.0029 * THICKNESS * (lower ? LOWER_THICKNESS : 1.0) * (0.7 + 0.5 * rand(id, 8)) * pow(1.0 - t, 0.65) + 0.0005;
		float d = abs(x - center) / (half_width * sqrt(1.0 + slope * slope));
		float a = 1.0 - smoothstep(0.75, 1.25, d);

		if (a > 0.5 || a > alpha) {
			height = sqrt(saturate(1.0 - d * d)) * (0.6 + 0.4 * rand(id, 9));
			tone = rand(id, 10);
		}

		alpha = max(alpha, a);
	}

	return surface(COLOR * (0.65 + 0.7 * tone), alpha, height, ROUGHNESS, 0.0);
}
]],
	}
)
-- small tufts of eyebrow hair from root to tip along v, eight different ones next to each other
textures.AddKind(
	"eyebrow_tufts",
	{
		cutout = true,
		width = 2048,
		height = 512,
		defaults = {
			color = {0.16, 0.12, 0.1},
			hairs = 9,
			-- how many of the eight, the last ones, have only two
			singles = 0,
			grey = 0,
			thickness = 1,
			uneven = 0,
			roughness = 0.6,
			bump = 0.0005,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float x = frac(uv.x * 8.0);
	float y = uv.y;
	int cell = int(floor(uv.x * 8.0)) * 64;
	float count = cell >= (8 - int(SINGLES)) * 64 ? min(HAIRS, 2.0) : HAIRS;
	float tip = 0.5 + (rand(cell, 0) - 0.5) * 0.4;
	float alpha = 0.0;
	float height = 0.0;
	float tone = 0.0;

	for (int i = 0; i < int(count); i++) {
		int id = cell + i + 1;
		float reach = 0.45 + 0.53 * rand(id, 1);

		if (y > reach) continue;

		float t = y / reach;
		float root = 0.12 + 0.76 * (float(i) + rand(id, 0)) / count;
		float end = clamp(lerp(root, tip, 0.25 + 0.55 * rand(id, 2)) + (rand(id, 3) - 0.5) * 0.3, 0.06, 0.94);
		float bow = (rand(id, 4) - 0.5) * 0.12;
		float center = lerp(root, end, pow(t, 1.0 + rand(id, 5))) + bow * sin(3.14159 * t);
		float half_width = 0.026 * THICKNESS * (0.7 + 0.6 * rand(id, 6)) * lerp(1.0, 0.35 + 0.8 * rand(id, 9), UNEVEN) * pow(1.0 - t, 0.6) * smoothstep(-0.15, 0.12, t) + 0.004;
		float d = abs(x - center) / half_width;
		float a = 1.0 - smoothstep(0.7, 1.3, d);

		if (a > 0.5 || a > alpha) {
			height = sqrt(saturate(1.0 - d * d)) * (0.6 + 0.4 * rand(id, 7));
			tone = rand(id, 8);
		}

		alpha = max(alpha, a);
	}

	// some of them have lost their color
	float3 color = tone > 1.0 - GREY ? float3(0.4, 0.37, 0.34) : COLOR * (0.55 + 0.9 * tone);
	return surface(color, alpha, height, ROUGHNESS, 0.0);
}
]],
	}
)
textures.AddKind(
	"beard_tufts",
	{
		cutout = true,
		width = 2048,
		height = 512,
		defaults = {
			color = {0.88, 0.85, 0.8},
			hairs = 14,
			grey = 0.1,
			roughness = 0.6,
			bump = 0.0005,
		},
		glsl = [[
// each hair of a cell starts and ends somewhere else, so no edge of a card is seen
Surface surface_at(float2 uv) {
	float x = frac(uv.x * 8.0);
	float y = uv.y;
	int cell = int(floor(uv.x * 8.0)) * 64;
	float alpha = 0.0;
	float height = 0.0;
	float tone = 0.5;
	float lean = (rand(cell, 0) - 0.5) * 0.25;

	for (int i = 0; i < int(HAIRS); i++) {
		int id = cell + i + 1;
		float start = 0.42 * rand(id, 0) * rand(id, 9);
		float reach = start + (0.98 - start) * (0.55 + 0.45 * rand(id, 1));

		if (y < start || y > reach) continue;

		float t = (y - start) / (reach - start);
		float root = 0.14 + 0.72 * (float(i) + rand(id, 2)) / HAIRS;
		float wave = sin(t * (4.0 + 4.0 * rand(id, 3)) + 6.28 * rand(id, 4)) - sin(6.28 * rand(id, 4));
		float center = root + (lean + (rand(id, 5) - 0.5) * 0.34) * t * t + wave * 0.022 * t;
		center = clamp(center, 0.04, 0.96);
		float half_width = 0.0135 * (0.75 + 0.6 * rand(id, 6)) * pow(1.0 - t, 0.5) * smoothstep(0.0, 0.18, t) + 0.0035;
		float d = abs(x - center) / half_width;
		float a = 1.0 - smoothstep(0.7, 1.35, d);

		if (a > 0.5 || a > alpha) {
			height = sqrt(saturate(1.0 - d * d)) * (0.6 + 0.4 * rand(id, 7));
			tone = rand(id, 8);
		}

		alpha = max(alpha, a);
	}

	// some of them have kept a bit of their color
	float3 color = tone > 1.0 - GREY ? COLOR * float3(0.62, 0.56, 0.5) : COLOR * (0.62 + 0.55 * tone);
	return surface(color, alpha, height, ROUGHNESS, 0.0);
}
]],
	}
)
