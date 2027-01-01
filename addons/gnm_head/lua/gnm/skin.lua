local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Texture = import("goluwa/render/texture.lua")
local texture_compress = import("goluwa/render/texture_compress.lua")
local families = import("goluwa/render3d/material/families.lua")
local skin_layers = import("goluwa/render3d/material/skin_layers.lua")
local codec = import("goluwa/codec.lua")
local source_version = import("goluwa/source_version.lua")
local vfs = import("goluwa/vfs.lua")
local assets = import("goluwa/assets.lua")
local part_cache = import("lua/body/part_cache.lua")
local looks = import("lua/gnm/looks.lua")
local face_detail = import("lua/gnm/face_detail.lua")
local hair_colors = import("lua/hair/colors.lua")
local fuzz = import("lua/gnm/hair/fuzz.lua")
local eyebrows = import("lua/gnm/hair/eyebrows.lua")
-- the skin of a head by the settings of a build (looks.lua): one color, and
-- layers for the head, which all heads share and the gpu mixes with a few numbers of each (render3d/material/skin_layers.lua). They are
-- made out of those of models/body/source/head_skins.lua of goluwa-assets: what is uneven in skin, the lips, freckles, moles and
-- the wrinkles of age. On top of those come what is redder or darker, and where hair grows, whose color is below it so that
-- brows, lashes and beards do not stand on clean skin. Creases of an expression are not in it (components/face_skin.lua)
local skin = {}
skin.Layers = {
	male = "textures/body/head_male.dds",
	female = "textures/body/head_female.dds",
	marks = "textures/body/head_layers.dds",
	wrinkles = "textures/body/head_wrinkles.dds",
}
-- the creases that an expression folds and age leaves, by models/body/source/head_folds.ts
skin.Folds = {
	slope = "textures/body/head_folds.dds",
	depth = "textures/body/head_folds_depth.dds",
}
-- the sides of the texture of a head (SIZE of models/gnm/source/gnm_skin.py), of which the layers have the left WIDTH pixels
local SIZE, WIDTH = 1372, 724
-- the colors are made this many times as large as the layers, which have a pixel for every 0.45 millimeters: the edge of the lips, their
-- creases, pores and what grows on a cheek are finer than that
local SCALE = 2
-- the colors along skin_tone, linear, from the lightest to the darkest
local TONES = {
	{-1, 0.66, 0.45, 0.35},
	{0, 0.55, 0.325, 0.23},
	{0.5, 0.34, 0.172, 0.1},
	{1, 0.1, 0.046, 0.027},
}

local function get_float4(values)
	return ("float4(%f, %f, %f, %f)"):format(unpack(values))
end

-- u goes down the face and v across it, the face is on its side on the texture
local EDIT = [[
	#define FEMALE (edit_params[0] > 0.5)
	#define WIDTH ]] .. WIDTH .. [[

	#define MIDDLE 688.0
	#define WING ]] .. get_float4{20, 478, 15.5, 16} .. [[

	// how high the skin is, 1 is about 2 millimeters
	float get_height(int2 position) {
		if (position.x < 0 || position.x >= WIDTH) return 0.0;

		float4 heights = fetch(1, position);
		return ((FEMALE ? heights.g : heights.r) - 0.5);
	}
]]
local PLACES = {}

-- an outline as a constant of the shader, in pixels: x is off the middle of the face and y down it
local function add_outline(name, points, scale)
	local out = {}

	for i, point in ipairs(points) do
		out[i] = string.format("float2(%.1f, %.1f)", point[1] * scale, point[2] * scale)
	end

	table.insert(
		PLACES,
		string.format("static const float2 %s[%d] = {%s};\n", name, #out, table.concat(out, ", "))
	)
end

-- measured on the mesh, where they are at the same place for every face. The edge of the lids that is seen
add_outline("LIDS", skin_layers.Lids, 1)
-- the lower and the upper edge of the brows, from the inner to the outer end (Styles of eyebrows.lua)
add_outline(
	"BROW_LOW_MAN",
	{
		{23.9, 394},
		{35.6, 397},
		{50.5, 390},
		{64.0, 384},
		{75.9, 377},
		{89.0, 375},
		{103.5, 380},
		{121.9, 387},
	},
	1
)
add_outline(
	"BROW_HIGH_MAN",
	{
		{21.4, 381},
		{30.7, 378},
		{45.2, 372},
		{59.0, 369},
		{72.6, 367},
		{88.7, 368},
		{102.9, 374},
		{120.1, 384},
	},
	1
)
add_outline(
	"BROW_LOW_WOMAN",
	{
		{29.1, 393},
		{42.2, 390},
		{54.3, 382},
		{65.1, 377},
		{76.9, 374},
		{90.4, 375},
		{108.8, 381},
		{127.1, 386},
	},
	1
)
add_outline(
	"BROW_HIGH_WOMAN",
	{
		{27.4, 386},
		{39.5, 379},
		{51.9, 374},
		{63.1, 370},
		{76.6, 368},
		{92.1, 368},
		{110.8, 375},
		{128.3, 383},
	},
	1
)

do
	-- the edge of the lips and where they meet, off the middle and down as above. The upper one has two peaks with a dip between them and
	-- both stay full until shortly before the corner, or they end in a thin line
	local UPPER = {
		{0, 521.6},
		{4, 520.4},
		{8, 518.6},
		{12, 518.6},
		{16, 519.6},
		{20, 522},
		{25, 525.6},
		{30, 530.4},
		{35, 537},
		{39, 543.6},
		{42.5, 550.5},
	}
	local LOWER = {
		{0, 583},
		{6, 583},
		{12, 581.6},
		{18, 579.6},
		{24, 576},
		{30, 571.4},
		{35, 565.6},
		{39, 559.4},
		{42.5, 551.6},
	}

	-- a round line through points, which goes on the same way on the other side of the face
	local function get_line(points)
		local out = {}

		for i = 1, #points - 1 do
			local a, b = points[i], points[i + 1]
			local before = points[i - 1] or {-points[2][1], points[2][2]}
			local after = points[i + 2] or b

			for step = 0, 3 do
				local t = step / 4
				local point = {}

				for k = 1, 2 do
					point[k] = b[k] * t + a[k] * (
							1 - t
						) + t * (
							1 - t
						) * (
							(
								1 - t
							) * (
								(
									b[k] - before[k]
								) / 2 - (
									b[k] - a[k]
								)
							) - t * (
								(
									after[k] - a[k]
								) / 2 - (
									b[k] - a[k]
								)
							)
						)
				end

				table.insert(out, point)
			end
		end

		return out
	end

	local upper, lower, outline = get_line(UPPER), get_line(LOWER), {}

	-- a part of the other side, so that the middle is not an edge
	for i = 13, 2, -1 do
		table.insert(outline, {-upper[i][1], upper[i][2]})
	end

	for _, point in ipairs(upper) do
		table.insert(outline, point)
	end

	table.insert(outline, UPPER[#UPPER])

	for i = #lower, 1, -1 do
		table.insert(outline, lower[i])
	end

	for i = 2, 13 do
		table.insert(outline, {-lower[i][1], lower[i][2]})
	end

	add_outline("LIPS", outline, 1)
	-- what is between these is behind the edge of the other lip while the mouth is closed
	add_outline(
		"SEAM",
		{
			{0, 532.4},
			{12, 533},
			{18, 535.5},
			{24, 539.5},
			{31, 545},
			{37, 549.4},
			{39.5, 551},
			{37, 553.5},
			{31, 559.5},
			{24, 563.8},
			{18, 565.4},
			{12, 566},
			{0, 567},
			{-12, 566},
			{-12, 533},
		},
		1
	)
end

-- where hair grows. They go on over the middle, or that would be an edge
add_outline(
	"MOUSTACHE_AREA",
	{
		{-0.03, 0.367},
		{0.014, 0.365},
		{0.028, 0.372},
		{0.041, 0.388},
		{0.047, 0.406},
		{0.038, 0.408},
		{0.034, 0.396},
		{0.024, 0.383},
		{0.012, 0.377},
		{-0.03, 0.379},
	},
	SIZE
)
add_outline(
	"BELOW_LIP_AREA",
	{
		{-0.03, 0.427},
		{0.016, 0.426},
		{0.027, 0.420},
		{0.036, 0.409},
		{0.048, 0.405},
		{0.052, 0.425},
		{0.050, 0.450},
		{0.043, 0.472},
		{0.026, 0.486},
		{-0.03, 0.490},
	},
	SIZE
)
add_outline(
	"WHOLE_AREA",
	{
		{-0.03, 0.427},
		{0.016, 0.426},
		{0.027, 0.420},
		{0.036, 0.408},
		{0.046, 0.400},
		{0.066, 0.408},
		{0.095, 0.403},
		{0.122, 0.388},
		{0.145, 0.362},
		{0.158, 0.330},
		{0.164, 0.285},
		{0.190, 0.285},
		{0.190, 0.340},
		{0.193, 0.380},
		{0.205, 0.402},
		{0.200, 0.425},
		{0.170, 0.448},
		{0.130, 0.468},
		{0.090, 0.488},
		{0.050, 0.505},
		{-0.03, 0.512},
	},
	SIZE
)
local EDIT_LAYER = "\t#define LAYER LAYER_NUMBER\n" .. EDIT .. table.concat(PLACES) .. "\t#define SCALE " .. SCALE .. ".0\n" .. [[
	// a layer between its pixels, sharp (Catmull-Rom). at is in pixels of the layers
	float4 fetch_between(int index, float2 at) {
		at -= 0.5;
		int2 first = int2(floor(at));
		float2 t = at - float2(first);
		float2 weights[4] = {
			t * (-0.5 + t * (1.0 - 0.5 * t)),
			1.0 + t * t * (-2.5 + 1.5 * t),
			t * (0.5 + t * (2.0 - 1.5 * t)),
			t * t * (-0.5 + 0.5 * t)
		};
		float4 sum = float4(0.0);

		for (int y = 0; y < 4; y++) {
			for (int x = 0; x < 4; x++) sum += fetch(index, clamp(first + int2(x, y) - 1, int2(0), int2(WIDTH - 1, 1371))) * weights[x].x * weights[y].y;
		}

		return saturate(sum);
	}

	float get_random(int2 cell, uint seed) {
		uint n = uint(cell.x + 4096) * 1597334673u ^ uint(cell.y + 4096) * 3812015801u ^ seed * 2654435769u;
		n = (n ^ (n >> 15)) * 2246822519u;
		n = (n ^ (n >> 13)) * 3266489917u;
		return float((n ^ (n >> 16)) & 65535u) / 65535.0;
	}

	// smooth, from -1 to 1
	float get_waves(float2 p, uint seed) {
		int2 cell = int2(floor(p));
		float2 t = p - float2(cell);
		t = t * t * (3.0 - 2.0 * t);
		return lerp(
			lerp(get_random(cell, seed), get_random(cell + int2(1, 0), seed), t.x),
			lerp(get_random(cell + int2(0, 1), seed), get_random(cell + int2(1, 1), seed), t.x),
			t.y
		) * 2.0 - 1.0;
	}

	// a dot somewhere in every cell, not all as dark: 1 in its middle
	float get_dots(float2 p, float radius, uint seed) {
		int2 cell = int2(floor(p));
		float most = 0.0;

		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				int2 c = cell + int2(x, y);
				float2 d = (p - float2(c) - 0.15 - 0.7 * float2(get_random(c, seed), get_random(c, seed + 1u))) / radius;
				most = max(most, exp(-dot(d, d)) * lerp(0.25, 1.0, get_random(c, seed + 2u)));
			}
		}

		return most;
	}

	#define BROW_POINTS 8
	// the skin around the mouth on the photos, 1 is the color of the body
	#define PLAIN float3(1.05)

	float get_noise(int2 position) {
		uint n = uint(position.x) * 1597334673u ^ uint(position.y) * 3812015801u;
		n = (n ^ (n >> 15)) * 2246822519u;
		return float((n ^ (n >> 13)) & 65535u) / 65535.0;
	}

	// how far it is into an outline, below 0 outside of it
	#define GET_DEPTH(name, points) float name(float2 p) { \
		int count = points.getCount(); \
		float nearest = 1e6; \
		bool inside = false; \
		for (int i = 0; i < count; i++) { \
			float2 a = points[i], b = points[(i + 1) % count]; \
			if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) inside = !inside; \
			float2 e = b - a; \
			nearest = min(nearest, length(p - a - e * saturate(dot(p - a, e) / max(dot(e, e), 1e-6)))); \
		} \
		return inside ? nearest : -nearest; \
	}

	GET_DEPTH(get_lid_depth, LIDS)
	GET_DEPTH(get_lips_line, LIPS)
	GET_DEPTH(get_seam_line, SEAM)
	GET_DEPTH(get_moustache_depth, MOUSTACHE_AREA)
	GET_DEPTH(get_below_lip_depth, BELOW_LIP_AREA)
	GET_DEPTH(get_whole_depth, WHOLE_AREA)

	#define GET_BROW(name, points) float name(float x) { \
		int k = 0; \
		while (k < BROW_POINTS - 2 && points[k + 1].x < x) k++; \
		return lerp(points[k].y, points[k + 1].y, saturate((x - points[k].x) / (points[k + 1].x - points[k].x))); \
	}

	GET_BROW(get_low_man, BROW_LOW_MAN)
	GET_BROW(get_high_man, BROW_HIGH_MAN)
	GET_BROW(get_low_woman, BROW_LOW_WOMAN)
	GET_BROW(get_high_woman, BROW_HIGH_WOMAN)

	// how much of a brow there is, thinner at its ends and edges
	float get_brow(float2 p) {
		float low = FEMALE ? get_low_woman(p.x) : get_low_man(p.x);
		float high = FEMALE ? get_high_woman(p.x) : get_high_man(p.x);
		float across = abs(p.y - (low + high) * 0.5) - (low - high) * 0.5;
		return (1.0 - smoothstep(-9.0, 8.0, across)) * smoothstep(20.0, 62.0, p.x) * (1.0 - smoothstep(100.0, 130.0, p.x));
	}

	// round and soft, 1 in its middle
	float get_spot(float2 p, float2 at, float2 size) {
		float2 d = (p - at) / size;
		return exp(-dot(d, d));
	}

	// what twice as much of either does to the color of skin, by two layers of it that absorb and scatter (Kubelka-Munk, as in
	// https://github.com/EddizEge/nobody)
	#define TAN_COLOR float3(0.926, 0.884, 0.819)
	#define BLOOD_COLOR float3(0.935, 0.815, 0.847)

	// hair is not as dense everywhere. 1 / 1.3 is as much as there can be
	float get_hair(float amount, float noise) {
		return saturate(amount * lerp(0.7, 1.3, noise) / 1.3);
	}

	// how far in from the edge of the lips a place is, in pixels, and how far in between them. Neither is the same on both sides
	float2 get_lips_depth(float2 at) {
		float2 p = float2(abs(at.y - 685.5), at.x);
		if (p.x > 60.0 || p.y < 500.0 || p.y > 605.0) return float2(-20.0);
		p += float2(get_waves(at / 15.0, 35u), get_waves(at / 13.0, 36u)) * 0.7 * smoothstep(0.0, 6.0, p.x);
		return float2(get_lips_line(p), get_seam_line(p));
	}

	// creases go up and down the lips, further apart at their edge
	float get_crease(float2 at) {
		float2 p = float2(at.x, (at.y - 685.5) * (1.0 - abs(at.x - 548.5) * 0.004));
		float crease = 1.0 - abs(get_waves(float2(p.x / 7.0, p.y / 1.25 + get_waves(at / 7.0, 3u) * 0.5), 4u));
		float fine = 1.0 - abs(get_waves(float2(p.x / 4.0, p.y / 0.75 + get_waves(at / 5.0, 33u) * 0.6), 34u));
		return crease * crease * crease * (0.6 + 0.4 * get_waves(at / 4.0, 5u)) * 0.8 + fine * fine * fine * 0.35;
	}

	// how high the skin is where the mesh is too coarse for it, in millimeters. Every face has this, old or not, and pores and what
	// an expression folds are not in it (skin_detail.lua)
	float get_relief(float2 at) {
		float2 place = float2(abs(at.y - 685.5), at.x);
		float2 depth = get_lips_depth(at);
		float lips = smoothstep(-2.5, 2.5, depth.x);
		// their edge is a clean line, creases start further in
		float inner = smoothstep(1.0, 6.0, depth.x);
		// skin is finely crossed by lines
		float height = (get_waves(at / 1.5, 21u) * 0.6 + get_waves(at / 3.3, 22u)) * 0.016 * (1.0 - lips);
		// the lips stand up at their edge, and are full between their creases
		height += (lips * (1.0 - lips) * 0.2 + lips * 0.05) * (1.0 - smoothstep(24.0, 38.0, place.x));
		height -= inner * get_crease(at) * 0.11;
		// they are fuller than on the mesh: the lower one to both sides of its middle, the upper one in the middle
		height += lips * (get_spot(place, float2(13.0, 570.0), float2(12.0, 7.0)) * 0.6 + get_spot(place, float2(0.0, 531.0), float2(8.0, 6.0)) * 0.5);
		height += lips * get_spot(place, float2(21.0, 529.0), float2(12.0, 6.0)) * 0.3;
		height -= inner * abs(get_waves(float2(at.x / 11.0, (at.y - 685.5) / 3.4), 23u)) * 0.12;
		// thin skin folds along the lids: below the eye, above it and next to it
		float across = place.x - 70.0;
		float below = place.y - 418.0 + across * across * 0.006;
		float thin = smoothstep(1.0, 6.0, below) * (1.0 - smoothstep(12.0, 26.0, below)) * (1.0 - smoothstep(24.0, 44.0, abs(across)));
		height -= thin * abs(get_waves(float2(at.y / 13.0, below / 2.6 + get_waves(at / 12.0, 24u) * 0.5), 25u)) * 0.1;
		float above = place.y - 390.0 - across * across * 0.006;
		thin = exp(-above * above / 40.0) * (1.0 - smoothstep(18.0, 34.0, abs(across)));
		height -= thin * abs(get_waves(float2(at.y / 11.0, above / 2.0), 26u)) * 0.06;
		thin = get_spot(place, float2(110.0, 408.0), float2(13.0, 13.0));
		height -= thin * abs(get_waves(float2(place.x / 16.0, (place.y + (place.x - 100.0) * (place.y - 406.0) * -0.02) / 3.2), at.y > 685.5 ? 27u : 28u)) * 0.08;
		// muscle that is grown to the skin pulls at the chin, and there are folds at the corners of the mouth
		height += get_spot(place, float2(0.0, 612.0), float2(30.0, 19.0)) * (get_waves(at / 4.5, 29u) + get_waves(at / 8.0, 30u)) * 0.09;
		height -= get_spot(place, float2(44.0, 551.0), float2(6.0, 9.0)) * (1.0 - lips) * abs(get_waves(float2(place.y / 9.0, at.y / 2.4), 31u)) * 0.06;
		return height;
	}

	// around the eyes the photos have shadows and redness of their own, which are taken out of the skin and are a part of what skin_sockets
	// makes. x is how much of a place that is about, y how light the photo is there without what is small, 1 is the color of the body
	float2 get_eye_shadow(float2 at, float2 place) {
		float share = 1.0 - smoothstep(0.75, 1.25, length((place - float2(68.0, 402.0)) / float2(58.0, 38.0)));
		if (share <= 0.0) return float2(0.0, 1.0);
		float light = 0.0;

		for (int y = -3; y <= 3; y++) {
			for (int x = -3; x <= 3; x++) light += dot(to_linear(fetch(0, clamp(int2(at) + int2(x, y) * 3, int2(0), int2(WIDTH - 1, 1371))).rgb), float3(0.3, 0.6, 0.1)) * 2.0 / 49.0;
		}

		return float2(share, max(light, 0.05));
	}

	float4 edit(int2 position, int2 size, float4 texel) {
		float2 at = (float2(position) + 0.5) / SCALE;

		#if LAYER == 4
		float2 slope = float2(
			get_relief(at + float2(0.5, 0.0)) - get_relief(at - float2(0.5, 0.0)),
			get_relief(at + float2(0.0, 0.5)) - get_relief(at - float2(0.0, 0.5))
		) / 0.45;
		// it ends where the head does, and what is next to it on the texture takes the last column
		slope *= smoothstep(0.0, 12.0, float(WIDTH) - at.x);
		return float4(normalize(float3(-slope, 1.0)) * 0.5 + 0.5, 1.0);
		#endif

		int2 whole = int2(at);
		// off the middle of the face and down it
		float2 place = float2(abs(at.y - 685.5), at.x);
		float noise = get_noise(position);
		// the lips turn into skin within one to two millimeters, a little wider below the lower one and at the corners
		float2 depth = get_lips_depth(at);
		float lower = smoothstep(546.0, 556.0, place.y);
		float soft = 2.1 + 0.8 * lower * smoothstep(8.0, 30.0, place.x) + 0.6 * smoothstep(28.0, 40.0, place.x);
		float lips = smoothstep(-soft, soft, depth.x + get_waves(at / 2.2, 32u) * 0.2 + get_waves(at / 5.0, 2u) * 0.35);
		float inner = smoothstep(1.0, 7.0, depth.x);
		// 0 at the edge and 1 where they meet
		float within = smoothstep(-9.0, 0.0, depth.y) * lips;
		// the edge of the lids. The inner corner of the eye is skin (CORNER)
		float inside = place.x < 130.0 && place.y > 340.0 && place.y < 440.0 ? get_lid_depth(place) : -100.0;
		float edge = smoothstep(-0.5, 3.0, inside) * 0.9 * smoothstep(50.0, 57.0, place.x);

		#if LAYER == 0
		float3 color = to_linear(fetch_between(0, at).rgb) * 2.0;
		float3 around = float3(0.0);

		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) around += to_linear(fetch(0, clamp(whole + int2(x, y) * 3, int2(0), int2(WIDTH - 1, 1371))).rgb) * 2.0 / 9.0;
		}

		// what is small on the photos is faint
		color = around * pow(clamp(color / max(around, float3(1e-3)), 0.85, 1.15), float3(1.1));
		float light = max(dot(color, float3(0.3, 0.6, 0.1)), 1e-3);
		float3 hue = color / light;
		// what is not red is a little closer to the color of the body than on the photos
		color = light * pow(hue, float3(lerp(0.85, 1.1, smoothstep(0.99, 1.06, hue.r))));
		// the photos are grey over wide areas, around the mouth most of all: those get most of the way to the color of the body, what is
		// small stays
		float3 wide = float3(0.0);

		for (int y = -4; y <= 4; y++) {
			for (int x = -4; x <= 4; x++) wide += to_linear(fetch(0, clamp(whole + int2(x, y) * 7, int2(0), int2(WIDTH - 1, 1371))).rgb) * 2.0 / 81.0;
		}

		wide /= max(dot(wide, float3(0.3, 0.6, 0.1)), 1e-3);
		color *= pow(max(wide, float3(1e-3)), float3(-0.8 * (1.0 - smoothstep(0.99, 1.06, wide.r))));
		float2 shadow = get_eye_shadow(at, place);
		color = lerp(color, PLAIN * clamp(light / shadow.y, 0.8, 1.2), shadow.x * 0.9);
		// the lips of the photos are ragged and grey with something pale around them, so there is plain skin instead
		float2 mouth = float2(place.x / 54.0, (place.y - 551.0) / 37.0);
		color = lerp(color, PLAIN * (1.0 + 0.02 * get_waves(at / 6.0, 37u)), 1.0 - smoothstep(0.9, 1.3, length(mouth)));
		// the skin next to them is thin and a little red, but for a pale line along the upper one
		float next = smoothstep(-7.0, 0.0, depth.x) * (1.0 - lips);
		color *= 1.0 + 0.05 * exp(-(depth.x + 3.0) * (depth.x + 3.0) / 3.0) * (1.0 - lower) * (1.0 - smoothstep(14.0, 26.0, place.x));
		float corner = get_spot(place, float2(44.0, 549.0), float2(10.0, 9.0)) * (1.0 - lips);
		color *= pow(BLOOD_COLOR, float3(next * 0.5 + corner * 0.8)) * (1.0 - 0.03 * next - 0.1 * corner);
		// the upper one is darker and the lower one more pink. Both are redder where they meet and wet, and the lower one is
		// lightest where it is full. How dark it is between them is only in how open the skin is
		color *= lerp(float3(1.0), lerp(float3(0.92, 0.79, 0.82), float3(1.05, 0.96, 1.07), lower), lips);
		// not as red everywhere
		color *= 1.0 - float3(0.04, 0.11, 0.09) * lips * (get_waves(at / 5.5, 38u) * 0.6 + get_waves(at / 2.1, 39u) * 0.4);
		color *= lerp(float3(1.0), float3(1.0, 0.9, 0.92), within * within);
		color *= 1.0 + float3(0.16, 0.14, 0.14) * lips * get_spot(place, float2(10.0, 574.0), float2(18.0, 6.0));
		float crease = get_crease(at) * inner;
		color *= 1.0 - float3(0.11, 0.16, 0.15) * crease;
		// blood and what tans lie unevenly, in patches of one to a few millimeters
		float skin = 1.0 - lips;
		float blood = get_waves(at / 1.7, 6u) * 0.4 + get_waves(at / 3.7, 7u) * 0.5 + get_waves(at / 9.0, 8u) * 0.4;
		float tan = get_waves(at / 1.3, 9u) * 0.5 + get_waves(at / 2.6, 10u) * 0.5;
		color *= 1.0 - float3(0.012, 0.045, 0.042) * blood * lerp(0.6, 1.0, skin);
		color *= 1.0 - float3(0.02, 0.03, 0.038) * tan * skin;
		// the sun gets to the forehead, the temples and the bridge of the nose, which are more golden. There is less blood in the forehead and
		// the jaw than in what is between them, and little of either in the lids
		float up = get_spot(place, float2(0.0, 285.0), float2(120.0, 62.0));
		float jaw = get_spot(place, float2(66.0, 600.0), float2(62.0, 50.0)) + get_spot(place, float2(0.0, 585.0), float2(34.0, 14.0)) * 0.5;
		float lid = get_spot(place, float2(70.0, 402.0), float2(34.0, 22.0));
		color *= pow(TAN_COLOR, float3((up * 0.45 + get_spot(place, float2(120.0, 372.0), float2(34.0, 40.0)) * 0.3 - lid * 0.25) * skin));
		color *= pow(BLOOD_COLOR, float3((up * -0.12 - jaw * 0.12) * skin));
		// pores are largest on the nose and next to it
		float porous = get_spot(place, float2(0.0, 480.0), float2(34.0, 42.0)) + get_spot(place, float2(58.0, 470.0), float2(38.0, 42.0)) * 0.8;
		float pore = get_dots(at / 2.1, 0.23, 11u) * skin;
		color *= 1.0 - float3(0.13, 0.19, 0.2) * pore * lerp(0.3, 1.0, saturate(porous));
		// hardly any light gets to where the wings of the nose meet the cheek. The nostrils are darkened by skin_layers.lua
		float2 wing = (place - WING.xy) / WING.zw;
		float wing_off = (length(wing) - 1.0) * WING.w * 0.45;
		float in_wing = exp(-wing_off * wing_off / (wing_off < 0.0 ? 0.5 : 1.2)) * smoothstep(0.2, 0.75, wing.x / max(length(wing), 0.01)) * (1.0 - 0.85 * smoothstep(0.25, 0.8, wing.y / max(length(wing), 0.01)));
		// lashes are close to each other where they come out
		float roots = smoothstep(-5.0, -0.5, inside) * smoothstep(46.0, 58.0, place.x);
		color *= lerp(float3(1.0), float3(0.3, 0.22, 0.2), roots * lerp(0.18, 0.55, 1.0 - smoothstep(400.0, 412.0, place.y)));
		// how open the skin is. What brows do to it comes later, as they are not at the same place on all faces
		float open = (1.0 - 0.3 * crease) * (1.0 - 0.45 * smoothstep(-2.5, 1.5, depth.y));
		open *= 1.0 - 0.4 * in_wing;
		return float4(from_linear(saturate(color * 0.5)), open);
		#elif LAYER == 1
		float4 marks = fetch_between(2, at);
		float2 from = at - float2(465.0, MIDDLE);
		// the sun gets to the nose and the cheeks
		float sunny = lerp(0.25, 1.0, exp(-dot(from * float2(1.0 / 75.0, 1.0 / 150.0), from * float2(1.0 / 75.0, 1.0 / 150.0))));
		float red = lips * lerp(0.76 - 0.14 * lower, 1.0, within) * lerp(1.0, 0.7, smoothstep(28.0, 42.0, place.x));
		return float4(saturate(marks.g * 1.5) * sunny, saturate(marks.b * 1.5), red, edge);
		#elif LAYER == 2
		// blood is close to the surface at the nose, the cheeks and the ears
		float flush = get_spot(place, float2(0.0, 484.0), float2(26.0, 24.0));
		flush += get_spot(place, float2(108.0, 462.0), float2(46.0, 40.0)) * 0.75;
		flush += get_spot(place, float2(288.0, 425.0), float2(42.0, 48.0)) * 0.5;
		flush += get_spot(place, float2(0.0, 612.0), float2(30.0, 22.0)) * 0.4;
		flush += get_spot(place, float2(22.0, 484.0), float2(13.0, 16.0)) * 0.45;
		// in clouds with patches in them, never an even spot
		float clouds = get_waves(at / 21.0, 40u) * 0.45 + get_waves(at / 9.5, 41u) * 0.4 + get_waves(at / 4.2, 42u) * 0.3 + get_waves(at / 2.1, 43u) * 0.2;
		flush *= max(1.0 + clouds * 0.75, 0.15);
		// the finest vessels show next to the nose and on the cheeks
		float2 bent = at + float2(get_waves(at / 5.0, 44u), get_waves(at / 5.0, 45u)) * 3.0;
		float vessel = pow(1.0 - abs(get_waves(bent / 6.5, 46u)), 14.0) * smoothstep(-0.1, 0.6, get_waves(at / 8.0, 47u));
		flush += vessel * 0.4 * (get_spot(place, float2(26.0, 478.0), float2(16.0, 20.0)) + get_spot(place, float2(92.0, 470.0), float2(36.0, 26.0)) * 0.6);
		// thin skin around the eyes: the inner corners, below them and on the lids
		float socket = get_spot(place, float2(41.0, 404.0), float2(11.0, 15.0));
		socket += get_spot(place, float2(62.0, 425.0), float2(26.0, 10.0)) * 0.75;
		socket += get_spot(place, float2(72.0, 388.0), float2(28.0, 9.0)) * 0.4;
		// as dark as it is on the photos where skin_sockets is 0
		float2 shadow = get_eye_shadow(at, place);
		socket += clamp(-log(shadow.y / PLAIN.x) * 6.0, 0.0, 1.6) * shadow.x * smoothstep(-2.0, 2.0, -get_lid_depth(place));
		float height = lerp(get_height(whole), get_height(int2(at + 0.5)), 0.5);
		return float4(saturate(get_brow(place) * 0.5 * lerp(0.7, 1.3, noise)), saturate(socket / 3.5), flush / 1.5, height + 0.5);
		#else
		float moustache = get_moustache_depth(place);
		float whole_depth = get_whole_depth(place);
		float mouth = max(smoothstep(-4.0, 5.0, moustache), smoothstep(-4.0, 5.0, get_below_lip_depth(place)));
		// what is shaved has no edge, and goes up the cheeks a little. The hairs are dots
		float shaved = max(smoothstep(-8.0, 8.0, moustache), smoothstep(-34.0, 30.0, whole_depth));
		shaved *= lerp(0.35, 1.0, get_dots(at / 1.7, 0.3, 14u) * 2.2);
		float beard = place.y > 360.0 ? 1.0 - lips : 0.0;
		float scalp = 0.0;

		for (int y = -2; y <= 2; y++) {
			for (int x = -2; x <= 2; x++) scalp += fetch(2, whole + int2(x, y) * 4).a / 25.0;
		}

		return float4(
			get_hair(mouth * beard, noise),
			get_hair(smoothstep(-9.0, 16.0, whole_depth) * beard, noise),
			get_hair(scalp, noise),
			get_hair(shaved * beard, noise)
		);
		#endif
	}
]]
-- the head as most have it, for what does not mix it (see skin_layers.lua): a pixel is the middle of SMALLER of the layers
local EDIT_PLAIN = "\t#define WIDTH " .. WIDTH * SCALE .. "\n\t#define SMALLER " .. 4 * SCALE .. "\n" .. skin_layers.GetMixGLSL() .. [[
	float4 edit(int2 position, int2 size, float4 texel) {
		int2 first = position * SMALLER;

		if (first.x >= WIDTH) return float4(from_linear(position.y > size.y * 0.81 ? float3(0.3, 0.12, 0.12) : float3(0.5, 0.4, 0.4)), 1.0);

		float4 base = float4(0.0), marks = float4(0.0), places = float4(0.0), hairs = float4(0.0);

		for (int y = 0; y < SMALLER; y += 2) {
			for (int x = 0; x < SMALLER; x += 2) {
				base += fetch(0, first + int2(x, y));
				marks += fetch(1, first + int2(x, y));
				places += fetch(2, first + int2(x, y));
				hairs += fetch(3, first + int2(x, y));
			}
		}

		float share = 4.0 / float(SMALLER * SMALLER);
		SkinLooks looks;
		looks.tint = float4(0.0);
		looks.wear = float4(0.0, 0.0, 0.55, edit_params[0]);
		looks.grown = float4(0.0, 0.0, 0.0, 0.6);
		looks.hair = float3(0.2, 0.15, 0.1);
		looks.lid = 1.0;
		looks.finish = float4(0.0, 0.0, 1.0, 1.0);
		looks.lids = float3(0.0, 0.0, 1.0);
		float2 place = (float2(position) + 0.5) * 4.0;
		return float4(from_linear(mix_skin(base.rgb * share, marks * share, places * share, hairs * share, place.x, abs(place.y - 685.5), looks)), 1.0);
	}
]]
local EDIT_NORMAL = EDIT .. [[
	float4 edit(int2 position, int2 size, float4 texel) {
		float2 slope = float2(
			get_height(position + int2(1, 0)) - get_height(position - int2(1, 0)),
			get_height(position + int2(0, 1)) - get_height(position - int2(0, 1))
		) * 0.5 * DEPTH;
		return float4(normalize(float3(-slope, 1.0)) * 0.5 + 0.5, 1.0);
	}
]]
-- how many pixels high a height of 1 is
EDIT_NORMAL = EDIT_NORMAL:gsub("DEPTH", "7.0")
local SAMPLER = {
	min_filter = "linear",
	mag_filter = "linear",
	mipmap_mode = "linear",
	wrap_s = "clamp_to_edge",
	wrap_t = "clamp_to_edge",
	anisotropy = 8,
}
-- the wet skin in the inner corners of the eyes, in shares of the texture (skin_corner of components/face_skin.lua): the middle of the face
-- across it, how far off that the corner is and where the eyeball begins, how far down the corner is, and the upper and the lower
-- lid at the eyeball. The texture has too few pixels there to have it painted on
local CORNER = {685.5 / SIZE, 46.6 / SIZE, 53 / SIZE, 408.9 / SIZE, 406.3 / SIZE, 411.4 / SIZE}
-- where the lips meet, in shares of the texture: how far down it and across it
local LIPS_MEET = {548.5 / SIZE, 685.5 / SIZE}

local function get_tone(tone, warmth)
	local from, to = TONES[1], TONES[2]

	for i = 2, #TONES do
		from, to = TONES[i - 1], TONES[i]

		if tone <= to[1] then break end
	end

	local share = (tone - from[1]) / (to[1] - from[1])

	local function get(i)
		return from[i] * (to[i] / from[i]) ^ share
	end

	return get(2) * (1 + warmth * 0.02),
	get(3) * (1 + warmth * 0.05),
	get(4) * (1 - warmth * 0.22)
end

-- as they are called in a library of procedural models
skin.HeadKind, skin.BodyKind = "head_skin", "body_skin"
local layers = {}

local function get_layer(name)
	if not layers[name] then
		local info = assert(codec.DecodeData("layer.dds", (assert(vfs.Read(skin.Layers[name])))))
		-- as it is in the file, see texture_compress.Recompress
		info.vulkan_format = info.vulkan_format:gsub("_srgb", "_unorm")
		layers[name] = Texture.New{decoded = info}
	end

	return layers[name]
end

local BAKED = {keep = 22, sources = {"goluwa/render/texture_compress.lua"}}

-- from disk if it was made before with the same code. get_sources returns the textures it is made of: the layers or what EDIT_LAYER made of them
local function bake(get_sources, width, height, edit, format, kind, params)
	local version = source_version.GetOfAssets{skin.Layers.male, skin.Layers.female, skin.Layers.marks, skin.Layers.wrinkles}
	local key = table.concat({edit, EDIT_LAYER, width, height, format, kind, params[1], version}, "\n")
	local kept = part_cache.Get(
		"head_skins",
		key,
		BAKED,
		function()
			return {
				dds = texture_compress.Recompress{
					sources = get_sources(),
					width = width,
					height = height,
					edit = edit,
					params = params,
					format = format,
					kind = kind,
				},
			}
		end
	)
	return Texture.New{
		decoded = assert(codec.DecodeData("skin.dds", kept.dds)),
		srgb = kind == "srgb",
		sampler = SAMPLER,
	}
end

-- what all faces of a sex share, made once: the layers of skin_layers.lua, how the skin of everybody and old skin are bent and what stands in for the mix
local shared = {}

local function get_shared(body)
	if shared[body] then return shared[body] end

	local function get_sources()
		return {
			{texture = get_layer(body)},
			{texture = get_layer("wrinkles")},
			{texture = get_layer("marks")},
		}
	end

	local params = {body == "female" and 1 or 0}
	local made = {}

	for i, name in ipairs{"base", "marks", "places", "hairs"} do
		-- those that are the same for both
		local other = (name == "marks" or name == "hairs") and next(shared)
		made[name] = other and
			shared[other][name] or
			bake(
				get_sources,
				WIDTH * SCALE,
				SIZE * SCALE,
				EDIT_LAYER:gsub("LAYER_NUMBER", i - 1),
				"bc7",
				i == 1 and "srgb" or "linear",
				params
			)
	end

	made.relief = next(shared) and
		shared[next(shared)].relief or
		bake(
			get_sources,
			WIDTH * SCALE,
			SIZE * SCALE,
			EDIT_LAYER:gsub("LAYER_NUMBER", 4),
			"bc5",
			"normal",
			params
		)
	made.normal = bake(get_sources, SIZE, SIZE, EDIT_NORMAL, "bc5", "normal", params)
	made.plain = bake(
		function()
			return {
				{texture = made.base},
				{texture = made.marks},
				{texture = made.places},
				{texture = made.hairs},
			}
		end,
		SIZE / 4,
		SIZE / 4,
		EDIT_PLAIN,
		"bc7",
		"srgb",
		{body == "female" and 0 or 0.12}
	)
	shared[body] = made
	return made
end

local function new_material()
	return Material.New{
		RoughnessMultiplier = 0.5,
		MetallicMultiplier = 0,
		-- the film of oil, on a head skin_detail.lua says where it is, and the dull skin below it
		SpecularMultiplier = 0.6,
		SecondarySpecular = 0.4,
		SecondarySpecularRoughness = 0.65,
		Subsurface = families.SKIN.Subsurface,
		SubsurfaceRadius = families.SKIN.SubsurfaceRadius,
		SubsurfaceColor = families.SKIN.SubsurfaceColor,
	}
end

local function set_tone(material, data)
	local r, g, b = get_tone(data.tone, data.warmth)
	-- what is as the skin is on the textures is 0.5
	material:SetColorMultiplier(Color(r * 2, g * 2, b * 2, 1))
end

-- data is from GetData, material from New
function skin.Update(material, data)
	local made = get_shared(data.body)
	set_tone(material, data)
	material:SetAlbedoTexture(made.plain)
	material:SetSkinBaseTexture(made.base)
	material:SetSkinMarksTexture(made.marks)
	material:SetSkinPlacesTexture(made.places)
	material:SetSkinHairsTexture(made.hairs)
	material:SetSkinReliefTexture(made.relief)
	material:SetSkinTint(Color(data.redness, data.lips, data.freckles, data.moles))
	material:SetSkinWear(Color(data.wrinkles, data.dark, data.sockets, data.stubble))
	material:SetSkinGrown(Color(data.moustache, data.below_lip, data.whole, data.scalp))
	material:SetSkinHair(Color(data.hair[1], data.hair[2], data.hair[3], data.lid))
	material:SetSkinFinish(Color(data.blush, data.smooth, 1 + data.nostrils, 1 + data.nostrils_size * 0.6))
	material:SetSkinLids(Color(data.lid_line, data.lid_shade, 2 ^ data.lid_width, 0))
	material:SetSkinFold(Color(data.fold * 0.5, 2 ^ data.fold_height, 1.5 * 3 ^ data.fold_soft, 0))
	material:SetSkinPouch(Color(data.pouch, 2 ^ (data.pouch_size * 0.7), 0, 0))
	material:SetSkinBrowMove(Color(unpack(data.brow_move)))
	material:SetSkinBrowForm(Color(unpack(data.brow_form)))
	material:SetNormalTexture(data.wrinkles > 0 and made.normal or nil)
	material:SetNormalMapMultiplier(data.wrinkles > 0 and data.wrinkles or 1)
	-- the skin of the old folds deeper, see components/face_skin.lua
	-- those of an expression are faint on young skin, and even more so where it is even
	material.skin_wrinkles = (
			0.55 + math.min(data.wrinkles, 1) * 0.6
		) * (
			1 - 0.55 * math.clamp(data.smooth, 0, 1)
		)
	-- fine hairs, paler than those of the head and hardly there on even skin
	local dark = 1 - math.clamp(data.tone, 0, 1) * 0.75
	material.skin_fuzz = {
		Get = fuzz.Get,
		Color = {0.8 * dark, 0.62 * dark, 0.44 * dark},
		Thickness = 1 - math.clamp(data.smooth, 0, 1) * 0.85,
	}
	-- on some more is seen in the inner corners of the eyes
	material.skin_corner_flesh = data.corner

	if material.face_detail then material.face_detail:Write(material) end
end

-- of the head
function skin.New(data)
	local material = new_material()
	material:SetName("body/head_skin")
	material:SetSkinShare(WIDTH / SIZE)
	material:SetSkinSize(SIZE)
	material:SetSkinMiddle(685.5)
	material:SetSkinFoldsTexture(assets.GetTexture(skin.Folds.slope, {config = {srgb = false}}))
	material:SetSkinFoldsDepthTexture(assets.GetTexture(skin.Folds.depth, {config = {srgb = false}}))
	material:SetSkinFoldsPlace(Color(258 / SIZE, (685.5 - 192) / SIZE, 384 / SIZE, 384 / SIZE))
	material.skin_corner = CORNER
	-- the mesh has no pocket above the upper lids and none between the lips, so nothing is darkened there (skin_lid_fold and
	-- skin_lips of render3d/animation/face_map.lua)
	material.face_detail = face_detail.New(data.body, material, LIPS_MEET)
	skin.Update(material, data)
	return material
end

-- the skin below the head, with the same data. There is only something on the hands, the forearms, the neck, the shins and the feet, which
-- models/body/source/skins.py of goluwa-assets cuts out of a skin for MakeHuman
function skin.UpdateBody(material, data)
	set_tone(material, data)
	material:SetAlbedoTexture(
		assets.GetTexture("textures/body/skin_young_" .. data.body .. ".dds", {config = {srgb = true}})
	)
end

function skin.NewBody(data)
	local material = new_material()
	material:SetName("body/body_skin")
	material:SetNormalTexture(assets.GetTexture("textures/body/skin_young_normal.dds", {config = {srgb = false}}))
	skin.UpdateBody(material, data)
	return material
end

-- how many pixels of the layers a unit of eyebrows.lua is, along and up
local BROW_ACROSS, BROW_UP = 2.8, 2.25
-- how much hair each beard has on the upper lip, below the lower lip and on the whole jaw
local BEARDS = {
	none = {0, 0, 0},
	moustache = {0.6, 0, 0},
	goatee = {0.6, 0.6, 0},
	short = {0.65, 0.65, 0.65},
	full = {0.7, 0.7, 0.65},
}
-- the haircuts that do not cover all of the scalp, and how much of the color of the hair is on it with them
skin.Scalps = {none = 0.07, balding = 0.07, receding = 0.3}

-- for those of hair/styles.lua the vertices say where it is, see scalp_hair.lua
for _, style in ipairs(import("lua/gnm/hair/styles.lua")) do
	skin.Scalps[style.name] = -1
end

function skin.GetData(build)
	local data = {
		body = build.body,
		tone = looks.Get(build, "skin_tone"),
		warmth = looks.Get(build, "skin_warmth"),
	}

	for _, name in ipairs{
		"redness",
		"lips",
		"freckles",
		"moles",
		"sockets",
		"stubble",
		"blush",
		"smooth",
		"nostrils",
		"nostrils_size",
	} do
		data[name] = looks.Get(build, "skin_" .. name)
	end

	data.wrinkles = math.max(looks.Get(build, "age") + looks.Get(build, "skin_wrinkles"), 0)
	data.dark = math.max(data.tone, 0)
	data.corner = math.round(math.clamp(0.4 + looks.GetVariation(build, "corner of the eye") * 0.6, 0, 1) * 10) / 10
	-- how red the edge of the lids is, 1 for most
	data.lid = 1 + looks.Get(build, "eyes_lid_redness") * 0.9

	for _, name in ipairs{
		"lid_line",
		"lid_shade",
		"lid_width",
		"fold",
		"fold_height",
		"fold_soft",
		"pouch",
		"pouch_size",
	} do
		data[name] = looks.Get(build, "eyes_" .. name)
	end

	-- they get deeper with the years
	data.sockets = math.max(0.55 + data.sockets + looks.Get(build, "age") * 0.4, 0)

	if build.body == "male" then
		data.stubble = 0.12 + data.stubble * 0.5
	else
		-- not by chance
		data.stubble = (build.skin_stubble or 0) * 0.5
	end

	local grown = BEARDS[build.beard] or BEARDS.none
	data.moustache, data.below_lip, data.whole = grown[1], grown[2], grown[3]
	data.scalp = skin.Scalps[build.hair or "none"] or 0.6
	-- by how much it is another color than the skin
	local tone = {get_tone(data.tone, data.warmth)}
	data.hair = {}

	for i, value in ipairs(hair_colors.Get(build)) do
		data.hair[i] = math.min(value / tone[i], 1.6)
	end

	-- in pixels of the layers, as skin_get_brow_place of skin_layers.lua has them
	local form, reach = eyebrows.GetForm(build), eyebrows.Reach
	-- where it is trimmed it is narrower, and its middle goes away from that edge
	local trimmed = 1 - (form.trim_lower + form.trim_upper) * reach.edge
	local trimmed_up = (form.trim_lower - form.trim_upper) * reach.edge * reach.width / 2
	data.brow_move = {
		-form.inner_end * reach.inner * BROW_ACROSS,
		form.outer_end * (
			form.outer_end > 0 and
			reach.outer or
			reach.shorter
		) * BROW_ACROSS,
		(
			form.hair_height * reach.height + trimmed_up
		) * BROW_UP,
		form.arch * (
			form.arch > 0 and
			reach.arch or
			reach.flatter
		) * BROW_UP,
	}
	local has_brows = build.eyebrows ~= "none"
	data.brow_form = {
		(
			1 + form.thickness * (
				form.thickness > 0 and
				reach.thicker or
				reach.thinner
			)
		) * trimmed - 1,
		form.taper * reach.taper,
		form.tail * reach.tail * BROW_UP,
		has_brows and
		1 + form.density * (
			form.density > 0 and
			0.3 or
			0.7
		)
		or
		0,
	}
	return data
end

return skin
