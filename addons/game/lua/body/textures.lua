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
-- an eye from the front, over all of the ball
textures.AddKind(
	"eye",
	{
		wrap = false,
		width = 512,
		height = 512,
		defaults = {
			color = {0.68, 0.63, 0.58},
			color_iris = {0.13, 0.075, 0.035},
			roughness = 0.12,
			bump = 0.0,
			iris = 0.47,
			pupil = 0.19,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 p = uv * 2.0 - 1.0;
	float r = length(p);
	float angle = atan2(p.y, p.x) / TAU + 0.5;
	float fibers = gnoise(float2(angle * 64.0, r * 9.0), int2(64));
	float3 iris = COLOR_IRIS * (0.9 + 0.9 * fibers) * lerp(1.5, 0.35, smoothstep(PUPIL, IRIS, r));
	iris *= smoothstep(PUPIL - 0.02, PUPIL + 0.02, r);
	float3 white = COLOR * lerp(1.0, 0.7, smoothstep(IRIS, 1.0, r));
	return surface(lerp(iris, white, smoothstep(IRIS - 0.03, IRIS + 0.03, r)), 1.0, 0.5, ROUGHNESS, 0.0);
}
]],
	}
)
