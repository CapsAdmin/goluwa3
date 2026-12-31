local textures = import("goluwa/render3d/procedural/textures.lua")
local HAIRS = [[
// loose fibres that stick out: short thin hairs in all directions
float hairs_at(float2 uv, float cells, float seed) {
	float2 p = uv * cells;
	float2 cell = floor(p);
	float best = 0.0;

	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			float2 at = cell + float2(i, j);
			float2 key = frac(at / cells) * cells + seed;
			float3 random = frac(sin(float3(dot(key, float2(127.1, 311.7)), dot(key, float2(269.5, 183.3)), dot(key, float2(419.2, 371.9)))) * 43758.5453);
			float2 d = p - at - random.xy;
			float angle = random.z * TAU;
			float2 along = float2(cos(angle), sin(angle));
			float l = dot(d, along);
			float off = dot(d, float2(-along.y, along.x)) + l * l * (random.x - 0.5);
			best = max(best, smoothstep(0.075, 0.02, abs(off)) * smoothstep(0.75, 0.45, abs(l)));
		}
	}

	return best;
}

]]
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
			roughness = 1,
			bump = 0.004,
			yarns = 72,
			columns = 10,
		},
		glsl = HAIRS .. [[
Surface surface_at(float2 uv) {
	float2 bent = uv + 0.0022 * float2(gnoise(uv * 32.0, int2(32)), gnoise(uv * 32.0 + 7.3, int2(32)));
	float column = bent.x * COLUMNS;
	float side = frac(column * 0.5) < 0.5 ? 1.0 : -1.0;
	float diagonal = bent.y * YARNS + side * bent.x * YARNS;
	float yarn = frac(diagonal);
	int id = int(floor(diagonal)) + int(floor(column)) * 97;
	float ridge = sqrt(saturate(1.0 - pow(abs(yarn - 0.5) * 2.0, 2.0)));
	float twist = 0.5 + 0.5 * sin((bent.x * side - bent.y) * YARNS * TAU * 1.0 + yarn * 3.0);
	float light = step(0.5, frac(diagonal * 0.5));
	float shade = rand(id & 1023, 3);
	float fuzz = fbm(uv * 180.0, int2(180), 3);
	float uneven = gnoise(uv * float2(50.0, 70.0), int2(50, 70));
	float hairs = max(hairs_at(uv, 80.0, 0.0), hairs_at(uv, 120.0, 17.0) * 0.8);
	float tone = lerp(0.12, 0.9, light) + 0.3 * (shade - 0.5) + fuzz * 0.45 + uneven * 0.3;
	float3 albedo = lerp(COLOR_DARK, COLOR, saturate(tone)) * lerp(0.4, 1.1, ridge) * lerp(0.75, 1.1, twist);
	// nubs of other wool that are spun into it
	float nub = gnoise(uv * float2(95.0, 120.0) + 3.7, int2(95, 120));
	float which = gnoise(uv * 21.0 + 1.3, int2(21));
	float3 other = which > 0.1 ? float3(1.45, 1.4, 1.3) : which > -0.12 ? float3(1.35, 0.85, 0.55) : float3(0.45, 0.47, 0.5);
	albedo = lerp(albedo, COLOR * other, smoothstep(0.36, 0.48, nub) * 0.8);
	albedo += COLOR * hairs * 0.3;
	return surface(albedo, 1.0, ridge * 0.55 + twist * 0.25 * ridge + fuzz * 0.18 + hairs * 0.15, ROUGHNESS, 0.0);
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
-- the plain side of a knit: columns of stitches that lie in each other, each a v of two strands
textures.AddKind(
	"stockinette",
	{
		wrap = true,
		width = 1024,
		height = 1024,
		defaults = {
			color = {0.8, 0.76, 0.62},
			roughness = 0.9,
			bump = 0.005,
			columns = 18,
			stitches = 25,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float fuzz = fbm(uv * 160.0, int2(160), 3);
	float across = frac(uv.x * COLUMNS);
	float leg = pow(saturate(sin(frac(across * 2.0) * PI)), 0.5);
	float outward = abs(across - 0.5) * 2.0;
	float along = frac(uv.y * STITCHES - outward * 0.85 + (fuzz - 0.5) * 0.12);
	float strand = pow(saturate(sin(along * PI)), 0.6);
	float height = leg * 0.45 + strand * 0.4 * leg + fuzz * 0.15;
	float3 albedo = COLOR * (0.46 + 0.3 * leg + 0.32 * strand * leg) * (0.92 + fuzz * 0.2);
	return surface(albedo, 1.0, height, ROUGHNESS, 0.0);
}
]],
	}
)
-- a thick knit in ribs along v: each is a column of stitches that stands up, with a deep and dark valley to the next one. The yarn
-- is spun out of a few colors, speck is how much they differ
textures.AddKind(
	"rib_knit",
	{
		wrap = true,
		width = 1024,
		height = 1024,
		defaults = {
			color = {0.2, 0.205, 0.25},
			roughness = 1,
			bump = 0.007,
			ribs = 14,
			stitches = 33,
			speck = 0.8,
		},
		glsl = HAIRS .. [[
Surface surface_at(float2 uv) {
	float fuzz = fbm(uv * 160.0, int2(160), 3);
	float wander = gnoise(uv * float2(RIBS, 11.0), int2(int(RIBS), 11)) * 0.12;
	float across = frac(uv.x * RIBS + wander) * 2.0 - 1.0;
	float outward = abs(across);
	float rib = sqrt(saturate(1.0 - outward * outward * 1.05));
	// two strands that meet in the middle of the rib, none as thick as the next one
	float leg = pow(saturate(sin(saturate(outward / 0.85) * PI)), 0.6);
	float uneven = gnoise(uv * float2(RIBS * 2.0, STITCHES), int2(int(RIBS) * 2, int(STITCHES)));
	float up = uv.y * STITCHES - outward * 0.8 + uneven * 0.22 + fuzz * 0.12;
	float along = frac(up);
	// each strand has its own shade
	float2 id = float2(fmod(floor(up) + STITCHES, STITCHES), fmod(floor(uv.x * RIBS + wander) + RIBS, RIBS) * 2.0 + step(0.0, across));
	float3 own = frac(sin(float3(dot(id, float2(12.99, 78.23)), dot(id, float2(39.35, 11.14)), dot(id, float2(73.16, 52.24)))) * 43758.5453) - 0.5;
	float strand = pow(saturate(sin(along * PI)), 0.8 + uneven * 0.5);
	// the yarn is twisted out of thinner ones
	float ply = 0.5 + 0.5 * sin((along * 2.0 + across * 3.0 + fuzz * 0.5) * TAU);
	float hairs = max(hairs_at(uv, 70.0, 0.0), hairs_at(uv, 110.0, 17.0) * 0.8);
	float stitch = strand * leg;
	float height = rib * 0.45 + rib * stitch * (0.4 + 0.12 * ply) + fuzz * 0.1 + hairs * 0.12;
	float fibre = gnoise(uv * float2(220.0, 300.0), int2(220, 300));
	float hue = gnoise(uv * float2(60.0, 90.0) + 7.3, int2(60, 90));
	float3 yarn = COLOR * (1.0 + SPECK * (fibre * 0.8 + uneven * 0.25 + own.x * abs(own.x) * 2.4 + hue * float3(0.2, 0.0, -0.2) + own.y * float3(0.22, -0.02, -0.2)));
	// deep between the ribs and the stitches no light gets out
	float deep = lerp(0.12, 1.0, rib * rib) * lerp(0.35, 1.0, stitch);
	float3 albedo = yarn * deep * (1.12 + 0.25 * (ply - 0.5) + fuzz * 0.3) + COLOR * hairs * 0.35;
	return surface(max(albedo, float3(0.0)), 1.0, height, ROUGHNESS, 0.0);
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
-- one plain colour with an even grid of lines, to see the shape of a body by
textures.AddKind(
	"grid",
	{
		wrap = true,
		width = 2048,
		height = 2048,
		defaults = {
			color = {0.16, 0.24, 0.32},
			color_dark = {0.035, 0.05, 0.07},
			roughness = 1,
			bump = 0,
			-- for each meter
			lines = 25,
		},
		glsl = [[
Surface surface_at(float2 uv) {
	float2 off = abs(frac(uv * LINES) - 0.5);
	float line = smoothstep(0.455, 0.475, max(off.x, off.y));
	return surface(lerp(COLOR, COLOR_DARK, line), 1.0, 0.5, ROUGHNESS, 0.0);
}
]],
	}
)
