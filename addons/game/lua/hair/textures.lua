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
-- a single lash from root to tip along v, eight different ones next to each other. Each gets thinner to a point and is far thinner than its
-- cell, so that its edge stays soft where a lash is thinner than a pixel. The last ones have a second, finer one that crosses it
textures.AddKind(
	"eyelashes",
	{
		cutout = true,
		width = 1024,
		height = 512,
		defaults = {
			color = {0.05, 0.034, 0.027},
			-- the end is lighter
			color_tip = {0.12, 0.08, 0.06},
			-- how many of the eight have a second one
			doubles = 3,
			-- how wide the root is, as a share of the cell
			thickness = 0.24,
			roughness = 0.45,
			bump = 0.0,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	int cell = min(int(floor(uv.x * 8.0)), 7);
	float x = frac(uv.x * 8.0) - 0.5;
	float y = uv.y;
	float alpha = 0.0;
	float height = 0.0;

	for (int i = 0; i < (cell >= 8 - int(DOUBLES) ? 2 : 1); i++) {
		int id = cell * 2 + i;
		float reach = i == 0 ? 0.97 : 0.5 + 0.35 * rand(id, 0);
		float t = y / reach;

		if (t >= 1.0) continue;

		// a second one starts beside the first and leans over it
		float side = rand(id, 1) < 0.5 ? -1.0 : 1.0;
		float center = i == 0 ? 0.05 * (rand(id, 2) - 0.5) * sin(3.0 * t + 6.0 * rand(id, 3)) : side * lerp(0.2, -0.24, pow(t, 1.4));
		// a little thinner where it comes out of the skin
		float half_width = 0.5 * THICKNESS * (i == 0 ? 1.0 : 0.65) * (1.0 - 0.94 * pow(t, 1.35)) * (0.75 + 0.25 * smoothstep(0.0, 0.12, t));
		float d = abs(x - center) / half_width;
		float soft = 0.012 / half_width;
		float a = 1.0 - smoothstep(1.0 - soft, 1.0 + soft, d);

		if (a > alpha) height = sqrt(saturate(1.0 - d * d));

		alpha = max(alpha, a);
	}

	return surface(lerp(COLOR, COLOR_TIP, smoothstep(0.3, 1.0, y)), alpha, height, ROUGHNESS, 0.0);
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
