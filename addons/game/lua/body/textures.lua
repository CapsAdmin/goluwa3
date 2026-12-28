local textures = import("goluwa/render3d/procedural/textures.lua")
-- woven wool: a herringbone of thick yarns that are light one way and dark the other, flecked and a little fuzzy
textures.AddKind(
	"tweed",
	{
		wrap = true,
		width = 1024,
		height = 1024,
		defaults = {
			color = {0.34, 0.33, 0.31},
			color_dark = {0.13, 0.127, 0.12},
			roughness = 0.88,
			bump = 0.002,
			yarns = 96,
			columns = 14,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 bent = uv + 0.0016 * float2(gnoise(uv * 32.0, int2(32)), gnoise(uv * 32.0 + 7.3, int2(32)));
	float column = bent.x * COLUMNS;
	float side = frac(column * 0.5) < 0.5 ? 1.0 : -1.0;
	float diagonal = bent.y * YARNS + side * bent.x * YARNS;
	float yarn = frac(diagonal);
	int id = int(floor(diagonal)) + int(floor(column)) * 97;
	float ridge = sqrt(saturate(1.0 - pow(abs(yarn - 0.5) * 2.0, 2.0)));
	float twist = 0.5 + 0.5 * sin((bent.x * side - bent.y) * YARNS * TAU * 1.0 + yarn * 3.0);
	float light = step(0.5, frac(diagonal * 0.5));
	float fleck = rand(id & 1023, 3);
	float fuzz = fbm(uv * 180.0, int2(180), 3);
	float tone = lerp(0.18, 0.85, light) + 0.3 * (fleck - 0.5) + fuzz * 0.35 + 0.22 * fbm(uv * 6.0, int2(6), 3);
	float3 albedo = lerp(COLOR_DARK, COLOR, saturate(tone)) * lerp(0.62, 1.05, ridge);
	return surface(albedo, 1.0, ridge * 0.6 + twist * 0.25 * ridge + fuzz * 0.12, ROUGHNESS + fuzz * 0.05, 0.0);
}
]],
	}
)
-- cotton in a fine diagonal weave, worn lighter in places
textures.AddKind(
	"denim",
	{
		wrap = true,
		width = 1024,
		height = 1024,
		defaults = {
			color = {0.16, 0.17, 0.18},
			color_dark = {0.035, 0.038, 0.043},
			roughness = 0.85,
			bump = 0.0012,
			yarns = 110,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 bent = uv + 0.0012 * float2(gnoise(uv * 40.0, int2(40)), gnoise(uv * 40.0 + 5.1, int2(40)));
	float diagonal = frac((bent.y * 1.0 + bent.x * 2.0) * YARNS);
	float ridge = sqrt(saturate(1.0 - pow(abs(diagonal - 0.5) * 2.0, 2.0)));
	float slub = gnoise(float2(uv.x * 220.0, uv.y * 7.0), int2(220, 7));
	float fuzz = fbm(uv * 180.0, int2(180), 3);
	float worn = fbm(uv * 9.0, int2(9), 3);
	float tone = 0.3 + 0.3 * ridge + 0.25 * slub + 0.12 * worn + 0.25 * fuzz;
	return surface(lerp(COLOR_DARK, COLOR, saturate(tone)), 1.0, ridge * 0.7 + fuzz * 0.2, ROUGHNESS, 0.0);
}
]],
	}
)
-- leather with a grain: round pebbles with creases between them, darker in there
textures.AddKind(
	"leather",
	{
		wrap = true,
		width = 1024,
		height = 1024,
		defaults = {
			color = {0.4, 0.185, 0.07},
			roughness = 0.42,
			bump = 0.0005,
			grain = 100,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 bent = uv + 0.004 * float2(gnoise(uv * 23.0, int2(23)), gnoise(uv * 23.0 + 4.7, int2(23)));
	float coarse = abs(gnoise(bent * GRAIN, int2(int(GRAIN))));
	float fine = abs(gnoise(bent * GRAIN * 2.0 + 3.1, int2(int(GRAIN) * 2)));
	float pebble = smoothstep(0.0, 0.22, coarse) * 0.65 + smoothstep(0.0, 0.25, fine) * 0.35;
	float worn = fbm(uv * 5.0, int2(5), 3);
	float3 albedo = COLOR * lerp(0.72, 1.04, pebble) * (1.0 + 0.22 * worn);
	return surface(albedo, 1.0, pebble, ROUGHNESS + 0.12 * (1.0 - pebble), 0.0);
}
]],
	}
)
-- knitted ribs along v
textures.AddKind(
	"knit",
	{
		wrap = true,
		width = 1024,
		height = 1024,
		defaults = {
			color = {0.05, 0.05, 0.052},
			roughness = 0.9,
			bump = 0.006,
			ribs = 22,
			stitches = 44,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float across = frac(uv.x * RIBS);
	float rib = pow(saturate(sin(across * PI)), 0.6);
	float half_way = abs(across - 0.5) * 2.0;
	float stitch = 0.5 + 0.5 * sin((uv.y * STITCHES - half_way * 0.9) * TAU);
	float middle = smoothstep(0.0, 0.12, abs(across - 0.5));
	float fuzz = fbm(uv * 160.0, int2(160), 3);
	float height = rib * 0.7 + stitch * 0.18 * rib + 0.1 * middle + fuzz * 0.06;
	float3 albedo = COLOR * (0.45 + 0.65 * rib) * (0.85 + 0.2 * stitch) * (1.0 + fuzz * 0.3);
	return surface(albedo, 1.0, height, ROUGHNESS, 0.0);
}
]],
	}
)
-- a silk tie: twill with thin stripes that go up to the right, and small sprigs in two columns between them
textures.AddKind(
	"tie",
	{
		wrap = true,
		width = 1024,
		height = 1024,
		defaults = {
			color = {0.23, 0.36, 0.465},
			color_stripe = {0.45, 0.44, 0.38},
			color_sprig = {0.66, 0.67, 0.67},
			roughness = 0.5,
			bump = 0.0006,
			yarns = 150,
			across = 5,
			up = 4,
			thin = 0.07,
		},
		glsl = [[
float leaf_at(float2 p, float2 from, float2 to, float wide) {
	float2 along = to - from;
	float t = saturate(dot(p - from, along) / dot(along, along));
	return length(p - from - along * t) - wide * sin(PI * lerp(0.18, 0.86, t));
}

// three leaves on a stem that leans over with the stripes. p is in shares of the texture
float sprig_at(float2 p) {
	float d = leaf_at(p, float2(-0.002, -0.02), float2(0.028, 0.074), 0.026);
	d = min(d, leaf_at(p, float2(-0.006, -0.018), float2(-0.068, 0.03), 0.022));
	d = min(d, leaf_at(p, float2(0.004, -0.022), float2(0.074, 0.0), 0.022));
	return min(d, leaf_at(p, float2(0.0, -0.01), float2(-0.034, -0.082), 0.009));
}

float2 around(float2 p) {
	return p - round(p);
}

Surface surface_at(float2 uv) {
	// v goes up the tie
	float bands = uv.x * ACROSS - uv.y * UP;
	float yarn = frac((uv.x + uv.y) * YARNS);
	float ridge = sqrt(saturate(1.0 - pow(abs(yarn - 0.5) * 2.0, 2.0)));
	float fuzz = fbm(uv * 90.0, int2(90), 3);
	float wobble = gnoise(uv * 60.0, int2(60)) * 0.012;
	float stripe = 1.0 - smoothstep(THIN * 0.7, THIN * 1.3, abs(around(float2(bands + wobble, 0.0)).x));
	// short ones next to them here and there
	float2 part = around(uv - float2(0.5, 0.0));
	float beside = 1.0 - smoothstep(THIN * 0.7, THIN * 1.3, abs(around(float2(bands - 0.3, 0.0)).x));
	beside *= step(abs(part.x), 0.055) * step(abs(part.y), 0.07);
	float sprig = min(sprig_at(around(uv - float2(0.25, 0.3))), sprig_at(around(uv - float2(0.75, 0.8))));
	sprig = 1.0 - smoothstep(-0.0015, 0.0025, sprig + fuzz * 0.002);
	float3 albedo = COLOR * lerp(0.8, 1.12, ridge) * (1.0 + 0.12 * fuzz);
	albedo = lerp(albedo, COLOR_STRIPE, max(stripe, beside) * 0.85);
	albedo = lerp(albedo, COLOR_SPRIG * lerp(0.85, 1.05, ridge), sprig);
	return surface(albedo, 1.0, ridge * 0.5 + max(max(stripe, beside), sprig) * 0.5, ROUGHNESS + fuzz * 0.05, 0.0);
}
]],
	}
)
-- folds of cloth, see material/wrinkles.lua. long is how many times longer than wide they are, sharp how narrow their
-- crests are, few how much flat cloth there is between them, fine how much there is of smaller ones, bent how far they
-- wander, and sag how much they lean over to one side
textures.AddKind(
	"wrinkles",
	{
		wrap = true,
		width = 1024,
		height = 1024,
		defaults = {
			roughness = 1.0,
			bump = 0.0,
			folds = 8.0,
			long = 4.0,
			sharp = 0.5,
			few = 0.3,
			fine = 0.25,
			bent = 0.5,
			sag = 0.3,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	return surface(float3(1.0), 1.0, 0.5, ROUGHNESS, 0.0);
}

// from 0 to 1. along is across the folds and down them, in turns of the texture
float folds_of(float2 along, float2 uv, float count, float few, int salt) {
	int across = max(int(round(count * 2.0)), 1);
	int down = max(int(round(count * 2.0 / LONG)), 1);
	float wander = gnoise(uv * 3.0 + float(salt) * 3.71, int2(3)) * 1.1 + gnoise(uv * 7.0 + float(salt) * 5.13, int2(7)) * 0.5;
	float2 p = float2(along.x * float(across) + wander * BENT * 2.0, along.y * float(down) + float(salt) * 0.37);
	float n = gnoise(p, int2(across, down)) * 1.45;
	n = gnoise(float2(p.x + n * SAG, p.y), int2(across, down)) * 1.45;
	float up = saturate(n * 0.5 + 0.5);
	// what is low is flat, and the crest comes to an edge the more it is sharp
	float ridge = smoothstep(few * 0.75, 1.0, up);
	return lerp(ridge, 1.0 - sqrt((1.0 - ridge) * (1.0 - ridge) + 0.01), SHARP);
}

float fold_at(float2 uv, int way) {
	float2 along = float2(uv.x, uv.y);
	float share = (way & 1) != 0 ? 0.70710678 : 1.0;

	if (way == 1) along = float2(uv.x + uv.y, uv.y - uv.x);
	if (way == 2) along = float2(uv.y, -uv.x);
	if (way == 3) along = float2(uv.y - uv.x, -uv.x - uv.y);

	float large = folds_of(along, uv, FOLDS * share, FEW, way);
	float small = folds_of(along, uv, FOLDS * share * 2.3, 0.3, way + 11);
	// the small ones are between the large ones
	return large * (1.0 - FINE * 0.4) + small * FINE * 0.4 * (1.0 - large);
}
]],
	}
)
-- the white of an eye from the front, over all of the ball. The eye shader (render3d/material/eye.lua) adds the veins
textures.AddKind(
	"eye_white",
	{
		wrap = false,
		width = 128,
		height = 128,
		defaults = {
			color = {0.7, 0.64, 0.59},
			color_side = {0.62, 0.4, 0.34},
			roughness = 0.12,
			bump = 0.0,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float r = length(uv * 2.0 - 1.0);
	return surface(lerp(COLOR, COLOR_SIDE, smoothstep(0.6, 1.0, r) * 0.6), 1.0, 0.5, ROUGHNESS, 0.0);
}
]],
	}
)
-- for eye_edge.lua: from the flesh of the head to the white along u, from the lower lid to the upper one along v
textures.AddKind(
	"eye_edge",
	{
		wrap = false,
		width = 64,
		height = 64,
		defaults = {
			color = {0.67, 0.39, 0.37},
			color_pale = {0.7, 0.53, 0.5},
			roughness = 0.35,
			bump = 0.0,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float grain = fbm(uv * float2(3.0, 7.0), int2(64), 3);
	float3 color = lerp(COLOR, COLOR_PALE, smoothstep(0.35, 1.0, uv.x + grain * 0.15));
	// a soft seam at its end
	color *= lerp(float3(1.0), float3(0.8, 0.68, 0.67), smoothstep(0.8, 1.0, uv.x));
	return surface(color * (1.0 + 0.15 * grain), 1.0, 0.5, ROUGHNESS, 0.0);
}
]],
	}
)
-- an iris laid out as those of Source are, with a radius of 0.375 and a pupil of 0.36 of that. The shader makes the fibers, the
-- pupil and the ring at the edge
textures.AddKind(
	"eye_iris",
	{
		wrap = false,
		width = 256,
		height = 256,
		defaults = {
			color = {0.2, 0.12, 0.065},
			color_inner = {0.32, 0.2, 0.105},
			roughness = 0.12,
			bump = 0.0,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 p = (uv - 0.5) / 0.375;
	float r = length(p);
	float angle = atan2(p.y, p.x) / TAU + 0.5;
	float patches = gnoise(float2(angle * 12.0, r * 3.0), int2(12));
	float3 color = lerp(COLOR_INNER, COLOR, smoothstep(0.4, 0.75, r + patches * 0.15));
	return surface(color * (1.0 + 0.35 * patches), 1.0, 0.5, ROUGHNESS, 0.0);
}
]],
	}
)
