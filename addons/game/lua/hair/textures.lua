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
			depth = 0.48,
			roughness = 0.42,
			bump = 0.0025,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	int cell = min(int(floor(uv.x * 8.0)), 7);
	float x = frac(uv.x * 8.0);
	float y = uv.y;
	bool scalp = cell == 7;
	int count = cell < 4 ? 80 : (cell < 6 ? 26 : (cell == 6 ? 6 : 110));
	float top = -1.0;
	float alpha = 0.0;
	float height = 0.0;
	float tone = 0.0;

	for (int i = 0; i < count; i++) {
		int id = i + cell * 128;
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
		float half_width = lerp(0.008, 0.017, rand(id, 5)) * max(taper, 0.15);
		float d = abs(x - center) / half_width;

		if (d > 1.3) continue;

		float a = (1.0 - smoothstep(0.7, 1.3, d)) * lerp(0.35, 1.0, saturate((to - y) / 0.12));
		float layer = rand(id, 6);
		alpha = max(alpha, a);

		if (a > 0.3 && layer > top) {
			top = layer;
			height = layer * 0.6 + 0.4 * sqrt(saturate(1.0 - d * d));
			tone = rand(id, 7);
		}
	}

	if (scalp && top < 0.0) {
		top = 0.0;
		alpha = smoothstep(0.03, 0.1, y) * (1.0 - smoothstep(0.85, 0.95, y));
	}

	float3 albedo = lerp(COLOR_ROOT, COLOR, smoothstep(0.0, 0.3, y));
	albedo *= 1.0 - DEPTH * (1.0 - max(top, 0.0)) * (0.5 + 0.5 * tone);
	return surface(albedo, alpha, height, ROUGHNESS + 0.12 * (tone - 0.5), 0.0);
}
]],
	}
)
