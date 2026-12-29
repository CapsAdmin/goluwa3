-- the eye shader: draws a whole eye on one sphere. The iris lies behind the cornea and is seen refracted through it,
-- the color comes from an iris and a sclera texture, everything finer than their few texels (fibers, veins, the pupil,
-- the limbus) is made here. The wet surface over it all is the material's clearcoat, lit with the normal of the mesh,
-- which bulges at the cornea, while what is below it has its own normal
local ffi = require("ffi")
local eye = {}
-- how far the cornea stands out of the eyeball, in radii of that for an iris of one radian and at most, and where it has gone over into it, in
-- shares of the angle of its edge. Any shorter and the normal goes back on the way, which shows a lamp three times next to each other
local CORNEA_LIFT, CORNEA_MOST = 0.4, 0.07
local CORNEA_END = 1.7
-- the lids of source models lie on a ball, so of the mesh of their eyes only this share stands out
local FLAT_SHARE = 0.2
-- in how many places from corner to corner the edge of each lid is given, and how many float4 there are for each eye
eye.TEAR_SAMPLES = 32
local TEAR_ROWS = 4 + eye.TEAR_SAMPLES / 4 * 2
-- where what SetLook changes begins, and how many float4 that is
local LOOK_ROW, LOOK_ROWS = 1 + TEAR_ROWS * 2, 5
local PROGRAM, MAPS_PROGRAM = nil, nil
local HIDDEN = nil

-- the first float of what the shader knows of the lids of an eye, see animation/tear_line.lua: from where to where it goes and
-- whether it is there, the three axes of the eye in the head, and how high the lower and
-- the upper one are
function eye.GetTearOffset(index)
	return 4 + (index - 1) * TEAR_ROWS * 4
end

-- the shape of an eyeball at an angle from where it looks: how much further out than a sphere it is, as a share of the
-- radius, and the angle of its normal. iris_size is the radius of the iris in radii of the eyeball. The shader has the
-- same in eye_cornea. No imports: model decoders run it on their threads
function eye.GetCornea(theta, iris_size)
	local limbus = math.asin(math.min(iris_size, 0.95))
	local x = math.min(theta / (limbus * CORNEA_END), 1)
	local height = math.min(CORNEA_LIFT * limbus * limbus, CORNEA_MOST)
	local rest = 1 - x * x
	local lift = height * rest ^ 3
	return lift,
	theta + math.atan(6 * height * x * rest * rest / (limbus * CORNEA_END) / (1 + lift))
end

-- how far out the cornea reaches, as the angle from where the eye looks, and how high it is there, as a share of the radius
function eye.GetCorneaSize(iris_size)
	return math.asin(math.min(iris_size, 0.95)) * CORNEA_END,
	(eye.GetCornea(0, iris_size))
end

-- the mesh of an eyeball around info.origin that looks along info.forward, size being its radius: vertices, their count, indices and
-- their count. With an iris_size it is the one the shader draws all of: bulged where the cornea is and with the side axis of the
-- eye as its tangent. The cornea hardly stands out of it unless it is round
function eye.BuildSphere(
	vertex_math,
	info,
	size,
	rings,
	segments,
	max_angle,
	radius_scale,
	uv_scale,
	iris_size,
	round
)
	local ox, oy, oz = info.origin[1], info.origin[2], info.origin[3]
	local fx, fy, fz = info.forward[1], info.forward[2], info.forward[3]
	local ux, uy, uz = info.up[1], info.up[2], info.up[3]
	local rx, ry, rz = uy * fz - uz * fy, uz * fx - ux * fz, ux * fy - uy * fx
	local count = (rings + 1) * (segments + 1)
	local packed = vertex_math.VertexType(count)
	local radius = size * radius_scale

	for i = 0, rings do
		local theta = max_angle * (iris_size and (i / rings) ^ 1.3 or i / rings)
		local st, ct = math.sin(theta), math.cos(theta)
		local radius, normal_s, normal_c = radius, st, ct

		if iris_size then
			local lift, angle = eye.GetCornea(theta, iris_size)
			radius = radius * (1 + lift * (round and 1 or FLAT_SHARE))
			normal_s, normal_c = math.sin(angle), math.cos(angle)
		end

		for j = 0, segments do
			local phi = math.pi * 2 * j / segments
			local cp, sp = math.cos(phi) * st, math.sin(phi) * st
			local nx = ct * fx + cp * rx + sp * ux
			local ny = ct * fy + cp * ry + sp * uy
			local nz = ct * fz + cp * rz + sp * uz
			local v = packed[i * (segments + 1) + j]
			v.position[0], v.position[1], v.position[2] = ox + nx * radius, oy + ny * radius, oz + nz * radius
			v.uv[0], v.uv[1] = 0.5 + cp * uv_scale, 0.5 - sp * uv_scale

			if iris_size then
				local c, s = math.cos(phi) * normal_s, math.sin(phi) * normal_s
				nx = normal_c * fx + c * rx + s * ux
				ny = normal_c * fy + c * ry + s * uy
				nz = normal_c * fz + c * rz + s * uz
			end

			v.normal[0], v.normal[1], v.normal[2] = nx, ny, nz
		end
	end

	local index_count = rings * segments * 6
	local indices = ffi.new("uint16_t[?]", index_count)
	local n = 0

	for i = 0, rings - 1 do
		for j = 0, segments - 1 do
			local a = i * (segments + 1) + j
			local b = a + segments + 1
			indices[n], indices[n + 1], indices[n + 2] = a, a + 1, b
			indices[n + 3], indices[n + 4], indices[n + 5] = a + 1, b + 1, b
			n = n + 6
		end
	end

	vertex_math.BuildTangents(packed, count, indices, index_count)

	if iris_size then
		for i = 0, count - 1 do
			local tangent = packed[i].tangent
			tangent[0], tangent[1], tangent[2], tangent[3] = rx, ry, rz, 1
		end
	end

	return packed, count, indices, index_count
end

local SOURCE = [[
static const int EYE_TEAR_ROWS = ]] .. TEAR_ROWS .. [[;
static const float EYE_CORNEA_LIFT = ]] .. CORNEA_LIFT .. [[;
static const float EYE_CORNEA_MOST = ]] .. CORNEA_MOST .. [[;
static const float EYE_CORNEA_END = ]] .. CORNEA_END .. [[;
// how far the iris lies behind the edge of the cornea, in radii of the eyeball: a bit more than in a real eye
static const float EYE_IRIS_DEPTH = 0.11;
// how far the bottom of the pupil lies behind the iris, and how high the fibers stand out of it, in radii of the iris
static const float EYE_PUPIL_DEPTH = 0.16;
static const float EYE_FIBER_HEIGHT = 0.04;
// the radius of the iris in an iris texture, short of the rim painted around some, and of the pupil within the iris
// what is reflected is mostly the lids, the lashes and the face, which the reflection of the scene does not know of. The
// sun is so bright that its highlight stays white
#ifdef EYE_MAPS
static const float EYE_REFLECTION = 0.9;
#else
static const float EYE_REFLECTION = 0.55;
#endif
// the colors are those that an iris is seen in, with the light that the cornea gathers on it, which the lighting adds
static const float EYE_IRIS_SEEN = 0.78;
// the whites of the textures were made for eyes without shadows
static const float EYE_TEXTURE_WHITE = 0.72;
static const float EYE_TEXTURE_IRIS = 0.375;
static const float EYE_TEXTURE_PUPIL = 0.36;

// how far the cornea stands out there, and the angle of its normal
float2 eye_cornea(float theta, float limbus) {
	float x = min(theta / (limbus * EYE_CORNEA_END), 1.0);
	float height = min(EYE_CORNEA_LIFT * limbus * limbus, EYE_CORNEA_MOST);
	float rest = 1.0 - x * x;
	float lift = height * rest * rest * rest;
	return float2(lift, theta + atan(6.0 * height * x * rest * rest / (limbus * EYE_CORNEA_END) / (1.0 + lift)));
}

float eye_hash(int3 p) {
	uint3 q = uint3(p) * uint3(1597334673u, 3812015801u, 2798796415u);
	uint n = (q.x ^ q.y ^ q.z) * 1597334673u;
	n ^= n >> 15;
	n *= 2246822519u;
	n ^= n >> 13;
	return float(n) / 4294967295.0;
}

float eye_noise(float3 p) {
	int3 i = int3(floor(p));
	float3 f = p - floor(p);
	f = f * f * (3.0 - 2.0 * f);
	return lerp(
		lerp(
			lerp(eye_hash(i), eye_hash(i + int3(1, 0, 0)), f.x),
			lerp(eye_hash(i + int3(0, 1, 0)), eye_hash(i + int3(1, 1, 0)), f.x),
			f.y
		),
		lerp(
			lerp(eye_hash(i + int3(0, 0, 1)), eye_hash(i + int3(1, 0, 1)), f.x),
			lerp(eye_hash(i + int3(0, 1, 1)), eye_hash(i + int3(1, 1, 1)), f.x),
			f.y
		),
		f.z
	);
}

// fibers run from the pupil to the edge, wavering, in two sizes. The coarse ones and both together, 0 to 1
float2 eye_fibers(float2 way, float across, float seed, float pixel) {
	float waver = (eye_noise(float3(way * 5.0, across * 3.0 + seed)) - 0.5) * 0.16;
	float2 bent = float2(way.x - way.y * waver, way.y + way.x * waver);
	float coarse = 1.0 - abs(eye_noise(float3(bent * 11.0, across * 2.2 + seed * 3.0)) * 2.0 - 1.0);
	float fine = 1.0 - abs(eye_noise(float3(bent * 27.0, across * 3.5 + seed * 7.0)) * 2.0 - 1.0);
	coarse = lerp(0.5, coarse, saturate(1.0 - pixel * 14.0));
	fine = lerp(0.5, fine, saturate(1.0 - pixel * 34.0));
	return float2(coarse, coarse * 0.55 + fine * 0.45);
}

// q is the place on the iris, in radii of it, deep the one on the bottom of the pupil and surface how far out it is on
// the cornea. slope is that of the fibers
float3 eye_iris(float2 q, float2 deep, float surface, float pupil, float seed, float pixel, out float2 slope, out float open) {
	float radius = length(q);
	float2 way = q / max(radius, 1e-4);
	float across = saturate((radius - pupil) / (1.0 - pupil));
	float2 texture_way = way * float2(1.0, -1.0) * lerp(EYE_TEXTURE_PUPIL, 1.0, across) * EYE_TEXTURE_IRIS;
	// the shadow of the upper lid is painted on many of them: what is dark there is taken from the other half
	float3 color = sample_texture(TEXTURE(sp_texture(0)), 0.5 + texture_way).rgb;
	float3 mirrored = sample_texture(TEXTURE(sp_texture(0)), 0.5 + texture_way * float2(1.0, -1.0)).rgb;
	float light = luminance(color);
	float mirrored_light = luminance(mirrored);
	color = lerp(color, mirrored, saturate((mirrored_light - light) / (light + mirrored_light + 1e-3) * 1.6));

	float2 fiber = eye_fibers(way, across, seed, pixel);
	float coarse = fiber.x;
	float fibers = fiber.y;
	float detail = saturate(1.0 - pixel * 14.0);
	// they are ridges, so only the way across them has a slope
	float2 turn = float2(-way.y, way.x);
	float step_size = max(0.012, pixel);
	float next = eye_fibers(normalize(way + turn * step_size), across, seed, pixel).y;
	slope = turn * ((next - fibers) / (step_size * max(radius, 0.2)) * EYE_FIBER_HEIGHT * smoothstep(0.0, 0.12, across) * smoothstep(1.0, 0.8, max(radius, surface)));
	// the ruff around the pupil ends in an uneven ring
	float ruff = 0.3 + 0.14 * (eye_noise(float3(way * 4.0, seed * 5.0)) - 0.5) + 0.06 * (coarse - 0.5) * detail;
	float ring = smoothstep(ruff + 0.1, ruff, across) * smoothstep(-0.02, 0.1, across);
	color *= lerp(0.55, 1.65, fibers * fibers * 1.35);
	color *= 1.0 + 0.35 * ring;
	color *= 1.0 - 0.35 * smoothstep(0.03, 0.0, abs(across - ruff - 0.03)) * detail;
	// the dark ring at the edge lies partly on the iris and partly on the surface, so they part when seen from the side
	color *= 1.0 - 0.6 * smoothstep(0.72, 1.0, radius);
	color *= 1.0 - 0.6 * smoothstep(0.74, 1.02, surface);
	// the pupil is a hole: on the far side its wall is seen, in the dark
	float soft = max(0.035, pixel);
	open = smoothstep(pupil + soft, pupil - soft, radius + (coarse - 0.5) * 0.02 * detail);
	float wall = smoothstep(pupil - soft, pupil + soft * 2.0, length(deep));
	color *= lerp(1.0, wall * 0.3, open);
	return color;
}

static const float EYE_VEINS = 2.2;

float eye_vein(float2 p, float seed, float width) {
	float2 bend = float2(eye_noise(float3(p * 2.3, seed)), eye_noise(float3(p * 2.3, seed + 9.0))) - 0.5;
	float n = eye_noise(float3(p * 2.0 + bend * 1.7, seed + 21.0));
	return 1.0 - smoothstep(0.0, width, abs(n - 0.5));
}

float3 eye_sclera(float2 uv, float2 place, float theta, float limbus, float seed, float pixel) {
	float3 color = sample_texture(TEXTURE(sp_texture(1)), uv).rgb;
	float3 middle = sample_texture(TEXTURE(sp_texture(1)), float2(0.5)).rgb;
	// they are painted with the shade of the lids on them, which the scene's own light makes here
	color = lerp(color, middle * (color + 0.05) / (luminance(color) + 0.05) * 0.92, 0.45);
	float far = smoothstep(limbus * 1.15, 1.25, theta);
	float detail = saturate(1.0 - pixel * 10.0);
	// the large ones come from behind the lids toward the iris, winding and thinner on the way, small ones branch between them
	float2 way = place / max(length(place), 1e-4);
	float2 bend = float2(eye_noise(float3(place * 6.0, seed + 60.0)), eye_noise(float3(place * 6.0, seed + 70.0))) - 0.5;
	float reach = smoothstep(limbus * 1.02, 1.15, theta);
	float large = abs(eye_noise(float3(way * 4.5 + bend * 0.9, theta * 1.6 + seed * 3.0)) - 0.5);
	large = 1.0 - smoothstep(0.0, lerp(0.025, 0.085, reach), large);
	float small = max(eye_vein(place * 2.4, seed, 0.03), eye_vein(place * 5.5, seed + 4.0, 0.045) * 0.7);
	float some = smoothstep(0.25, 0.7, eye_noise(float3(place * 3.0, seed + 40.0)));
	float veins = max(large * lerp(0.35, 1.0, some), small * some * 0.75) * lerp(0.2, 1.0, reach);
	// from far away only their color is left
	veins = lerp(0.12 * reach, veins, detail) * EYE_VEINS;
	color = lerp(color, color * float3(1.0, 0.86, 0.8), far * 0.7);
	return lerp(color, color * float3(0.8, 0.24, 0.2), min(veins, 0.9));
}

#ifdef EYE_MAPS
// how red the white is, from 0 to 1
float eye_redness(int which) {
	return sp_param(1 + which * EYE_TEAR_ROWS + 2).w;
}

// the same out of the maps of eyes.ts of goluwa-assets, in the colors of SetLook
static const int EYE_LOOK = ]] .. LOOK_ROW .. [[;
static const float EYE_IRIS_MM = 5.9;
// how much of the height of the fibers there is in their light, and from the bottom of the pits to the top of them, in radii of the iris
static const float EYE_RELIEF = 0.75;
static const float EYE_FIBER_DEPTH = 0.09;

float4 eye_fiber_map(float2 uv, float lod) {
	return TEXTURE(sp_texture(2)).SampleLevel(float2(uv.x, clamp(uv.y, 0.002, 0.998)), lod);
}

float3 eye_iris_map(float2 q, float2 deep, float2 ahead, float surface, float pupil, float seed, int which, float pixel, out float2 slope, out float open) {
	float4 main = sp_param(EYE_LOOK);
	float4 ring = sp_param(EYE_LOOK + 1);
	float4 edge = sp_param(EYE_LOOK + 2);
	float radius = length(q);
	float2 way = q / max(radius, 1e-4);
	float across = saturate((radius - pupil) / (1.0 - pupil));
	// both eyes have the same fibers, but not the same way around
	float mirror = which == 1 ? -1.0 : 1.0;
	float2 uv = float2(mirror * atan2(way.y, way.x) / 6.2831853 + frac(seed * 0.618 + float(which) * 0.37), across);
	float2 texels = float2(2048.0 / (6.2831853 * max(radius, 0.2)), 512.0 / (1.0 - pupil));
	float lod = clamp(log2(max(max(texels.x, texels.y) * pixel, 1e-3)) - 0.5, 0.0, 8.0);
	float4 map = eye_fiber_map(uv, lod);

	// what lies deeper is seen further along the way the view goes, so the fibers move over the pits between them
	for (int i = 0; i < 3; i++) {
		float2 at = q + ahead * ((0.43 - map.g) * EYE_FIBER_DEPTH * smoothstep(0.0, 0.06, across) * smoothstep(1.0, 0.9, radius));
		float at_radius = length(at);
		uv.y = saturate((at_radius - pupil) / (1.0 - pupil));
		uv.x += mirror * (at.x * way.y - at.y * way.x) / max(at_radius, 1e-3) / -6.2831853;
		way = at / max(at_radius, 1e-4);
		map = eye_fiber_map(uv, lod);
	}

	float light = pow(map.r * map.r * 3.96, main.w);
	float uneven = eye_noise(float3(way * 1.6, seed * 5.0)) - 0.5;
	float fine = eye_noise(float3(way * 9.0, seed * 3.0)) - 0.5;

	float3 color = lerp(main.rgb, ring.rgb, ring.w * (1.0 - smoothstep(0.16, 0.56, across + uneven * 0.3 + fine * 0.12)));
	color *= light * (1.0 + 0.4 * uneven) * lerp(1.0, map.b, 0.7);
	color = lerp(color, float3(0.07, 0.03, 0.012) * (0.5 + 0.5 * light), map.a * edge.z);
	color *= 1.0 - edge.w * (1.0 - smoothstep(0.03, 0.26, across));
	// the dark back of the iris comes around the edge of the pupil, a little further here than there
	color = lerp(color, float3(0.022, 0.011, 0.006), 0.85 * (1.0 - smoothstep(0.012, 0.05 + 0.02 * fine + 0.02 * uneven, across)));
	// the dark ring at the edge lies partly on the iris and partly on the surface, so they part when seen from the side
	color *= 1.0 - edge.x * (1.0 - smoothstep(0.0, edge.y, 1.0 - radius + fine * edge.y * 0.5));
	color *= 1.0 - 0.45 * edge.x * smoothstep(0.88, 1.03, surface);
	// fat that settles in the edge of the cornea of the old
	color = lerp(color, float3(0.4, 0.41, 0.4), sp_param(EYE_LOOK + 4).w * smoothstep(0.76, 0.86, surface) * smoothstep(1.02, 0.94, surface));

	// how the fibers stand out of it, in millimeters for one
	float2 e = exp2(lod) * 1.5 / float2(2048.0, 512.0);
	float along = (eye_fiber_map(uv + float2(e.x, 0.0), lod).g - eye_fiber_map(uv - float2(e.x, 0.0), lod).g) / (2.0 * e.x * 6.2831853 * max(radius, 0.2));
	float outward = (eye_fiber_map(uv + float2(0.0, e.y), lod).g - eye_fiber_map(uv - float2(0.0, e.y), lod).g) / (2.0 * e.y * (1.0 - pupil));
	slope = (float2(-way.y, way.x) * along * mirror + way * outward) * (0.35 / EYE_IRIS_MM * EYE_RELIEF) * smoothstep(0.0, 0.04, across) * smoothstep(1.0, 0.92, max(radius, surface));

	// the pupil is a hole: on the far side its wall is seen, in the dark
	float soft = max(0.02, pixel);
	open = smoothstep(pupil + soft, pupil - soft, radius + fine * 0.012);
	float wall = smoothstep(pupil - soft, pupil + soft * 2.0, length(deep));
	return color * lerp(1.0, wall * 0.3, open);
}

// pixel is the size of one in radii of the eyeball
float3 eye_sclera_map(float2 place, float theta, float limbus, float seed, int which, float pixel) {
	float4 white = sp_param(EYE_LOOK + 3);
	float4 side = sp_param(EYE_LOOK + 4);
	float millimeters = EYE_IRIS_MM / sin(limbus);
	// from the edge of the iris on, as it is not as large on all eyes. The left of the map is next to the nose
	float2 at = place / max(length(place), 1e-4) * (6.3 + (theta - limbus) * millimeters) / 36.0;
	at *= float2(which == 1 ? -1.0 : 1.0, frac(seed * 0.5) < 0.25 ? 1.0 : -1.0);
	float4 map = TEXTURE(sp_texture(3)).SampleLevel(0.5 + at, clamp(log2(max(pixel * millimeters * 1024.0 / 36.0, 1e-3)), 0.0, 8.0));
	float3 color = lerp(white.rgb, side.rgb, smoothstep(limbus * 1.2, 1.2, theta));
	color *= lerp(float3(1.0), float3(0.98, 0.88, 0.66), saturate(map.a * 1.6 - 0.45) * 0.6);
	// what is below the edge of the iris shows through
	color *= lerp(float3(0.74, 0.79, 0.84), float3(1.0), smoothstep(limbus * 0.98, limbus * 1.2, theta));
	// when it is red the veins are full, the fine ones as well, and blood shows between them: the most far from the iris and in patches
	float red = eye_redness(which);
	float far = smoothstep(limbus * 1.02, limbus * 2.6, theta);
	float clouds = eye_noise(float3(place * 3.5, seed + float(which) * 9.0)) * 0.6 + eye_noise(float3(place * 9.0, seed + 31.0)) * 0.4;
	float full = white.w + red * (1.0 + 0.6 * clouds);
	color *= exp(-float3(0.05, 0.55, 0.5) * red * lerp(0.3, 1.0, far) * lerp(0.55, 1.35, clouds));
	return color * exp(-(float3(0.3, 1.7, 1.75) * map.r * 1.3 * full + float3(0.2, 0.8, 0.8) * map.g * (full + red * 0.8) + float3(0.3, 0.45, 0.28) * map.b * full));
}
#endif

static const int EYE_TEAR_SAMPLES = ]] .. eye.TEAR_SAMPLES .. [[;
// how wide the tears are along the lids: in the middle of the lower one, at its ends and along the upper one, in radii of the eyeball
static const float EYE_SHADE_UPPER = 0.95;
static const float EYE_SHADE_LOWER = 0.6;
static const float EYE_TEAR_LOWER = 0.036;
static const float EYE_TEAR_END = 0.02;
static const float EYE_TEAR_UPPER = 0.02;
// and how much wider when somebody cries
static const float3 EYE_TEAR_FULL = float3(0.12, 0.075, 0.03);
// how much light it reflects: a bit more than water does, as it is thinner than what is seen of it
static const float3 EYE_FLESH = float3(0.46, 0.25, 0.225);
static const float EYE_TEAR_F0 = 0.07;
// how far out the edges of the lids are, and how far down the upper lashes reach in what is mirrored, in radii of the eyeball
static const float EYE_LID_OUT = 1.13;
static const float EYE_LASHES_DOWN = 0.16;

float eye_lid_sample(int first, int i) {
	int k = clamp(i, 0, EYE_TEAR_SAMPLES - 1);
	float height = sp_param(first + k / 4)[k % 4];

	// past its ends it goes on straight, so that the curve gets all the way to those
	if (k != i) {
		k += i < 0 ? 1 : -1;
		height = 2.0 * height - sp_param(first + k / 4)[k % 4];
	}

	return height;
}

// a smooth curve through the samples of a lid: how high it is, and its slope for a step from one sample to the next
float2 eye_lid(int first, float along) {
	float at = saturate(along) * float(EYE_TEAR_SAMPLES - 1);
	int i = min(int(floor(at)), EYE_TEAR_SAMPLES - 2);
	float t = at - float(i);
	float u = 1.0 - t;
	float4 p = float4(eye_lid_sample(first, i - 1), eye_lid_sample(first, i), eye_lid_sample(first, i + 1), eye_lid_sample(first, i + 2));
	float4 w = float4(u * u * u, 3.0 * t * t * t - 6.0 * t * t + 4.0, 3.0 * u * u * u - 6.0 * u * u + 4.0, t * t * t) / 6.0;
	float4 d = float4(-u * u, 3.0 * t * t - 4.0 * t, -3.0 * u * u + 4.0 * u, t * t) * 0.5;
	return float2(dot(p, w), dot(p, d));
}

// the film of tears that stands where the lids touch the eyeball. p is the place on it. x is how much of it there is, y how far
// across it that is from the lid, 0 to 1. away is the way from the lid, in the axes of the eye, flesh how much of that there is
float2 eye_tears(int which, float3 p, float pixel, out float3 away, out float flesh, out float shade) {
	int first = 1 + which * EYE_TEAR_ROWS;
	float4 range = sp_param(first);
	away = float3(0.0, 1.0, 0.0);
	flesh = 0.0;
	shade = 0.0;

	if (range.z <= 0.0) return float2(0.0, 1.0);

	float3 a = sp_param(first + 1).xyz, b = sp_param(first + 2).xyz, c = sp_param(first + 3).xyz;
	float3 h = a * p.x + b * p.y + c * p.z;

	if (h.z <= 0.0) return float2(0.0, 1.0);

	float along = saturate((h.x - range.x) / (range.y - range.x));
	// the flesh in the inner corner goes on a little over the eyeball
	float from_corner = range.w > 0.0 ? range.y - h.x : h.x - range.x;
	flesh = 1.0 - smoothstep(0.04, 0.42, from_corner);
	float per_step = float(EYE_TEAR_SAMPLES - 1) / (range.y - range.x);
	float2 low = eye_lid(first + 4, along);
	float2 high = eye_lid(first + 4 + EYE_TEAR_SAMPLES / 4, along);
	low.y *= per_step;
	high.y *= per_step;
	float middle = 4.0 * along * (1.0 - along);
	// how far it is to the lids the shortest way, in shares of the width there
	float film = sp_param(first + 1).w;
	float width_low = lerp(EYE_TEAR_END, EYE_TEAR_LOWER, middle * middle);
	// they run down and gather on the lower lid, and in the corners. The edge of so much of it is not even
	float uneven = 0.12 * sin(h.x * 7.0 + 1.3 + float(which) * 2.0) + 0.07 * sin(h.x * 17.0 + 0.4);
	width_low += film * lerp(EYE_TEAR_FULL.y, EYE_TEAR_FULL.x, middle) * (1.0 + uneven);
	float width_high = EYE_TEAR_UPPER + film * EYE_TEAR_FULL.z;
	float from_low = (h.y - low.x) / sqrt(1.0 + low.y * low.y) / width_low;
	float from_high = (high.x - h.y) / sqrt(1.0 + high.y * high.y) / width_high;
	// the lids and the lashes keep light from what is near them, the upper ones much more. Closer than shadows of the scene reach
	// It starts a bit off them, as they are thick and hang before the place where they touch the eyeball
	float below = max(from_high, 0.0) * width_high;
	float above = max(from_low, 0.0) * width_low;
	shade = 1.0 - (1.0 - EYE_SHADE_UPPER * exp(-max(below - 0.09, 0.0) / 0.3)) * (1.0 - EYE_SHADE_LOWER * exp(-max(above - 0.03, 0.0) / 0.16));
	bool lower = from_low < from_high;
	float across = lower ? from_low : from_high;
	float width = lower ? width_low : width_high;
	float3 way = lower ? normalize(float3(-low.y, 1.0, 0.0)) : normalize(float3(high.y, -1.0, 0.0));
	away = float3(dot(way, float3(a.x, a.y, a.z)), dot(way, b), dot(way, c));
	return float2(max(1.0 - flesh, film) * saturate((1.0 - across) * width / max(pixel, 0.003) + 0.5), saturate(across));
}

// how much of what is seen in the mirror at p is lids and lashes. The lids are as far out as they are thick
float eye_hidden(int which, float3 p, float3 way, float pixel, float seed) {
	int first = 1 + which * EYE_TEAR_ROWS;
	float4 range = sp_param(first);
	float b = dot(p, way);
	float3 at = p + way * (-b + sqrt(max(b * b - dot(p, p) + EYE_LID_OUT * EYE_LID_OUT, 0.0)));
	float3 h = float3(
		dot(float3(sp_param(first + 1).x, sp_param(first + 2).x, sp_param(first + 3).x), at),
		dot(float3(sp_param(first + 1).y, sp_param(first + 2).y, sp_param(first + 3).y), at),
		dot(float3(sp_param(first + 1).z, sp_param(first + 2).z, sp_param(first + 3).z), at)
	);
	float along = (h.x - range.x) / (range.y - range.x);
	float low = eye_lid(first + 4, along).x;
	float high = eye_lid(first + 4 + EYE_TEAR_SAMPLES / 4, along).x;
	float soft = 0.02 + pixel;
	float lids = max(smoothstep(-soft, soft, h.y - high), smoothstep(-soft, soft, low - h.y));
	lids = max(lids, max(smoothstep(0.0, 0.06, -along), smoothstep(0.0, 0.06, along - 1.0)));
	// the upper lashes hang in front of the light from above, as stripes that get thinner towards their tips
	float down = (high - h.y) / EYE_LASHES_DOWN;
	float lashes = 0.0;

	if (down < 1.0) {
		// no two are as long, as thick or lean as much
		float at_lash = h.x * 24.0;
		float blur = clamp(pixel * 48.0, 0.15, 1.0);

		for (int i = -1; i <= 1; i++) {
			int3 id = int3(int(floor(at_lash)) + i, int(seed), which);
			float grown = 0.35 + 0.65 * eye_hash(id);
			float share = saturate(down / grown);
			float middle = floor(at_lash) + float(i) + 0.5 + (eye_hash(id + int3(0, 0, 7)) - 0.5) * 0.9 + (eye_hash(id + int3(0, 0, 11)) - 0.5) * 1.4 * share;
			float wide = lerp(0.14, 0.32, eye_hash(id + int3(0, 0, 17))) * (1.0 - share);
			lashes = max(lashes, smoothstep(wide + blur, max(wide - blur, 0.0), abs(at_lash - middle)) * smoothstep(1.0, 0.8, share) * min(wide / 0.15, 1.0));
		}

		lashes *= 0.7;
	}

	return max(lids * 0.92, lashes);
}

void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {
	// the second eye of a mesh has its uv moved
	int which = uv.x > 1.5 ? 1 : 0;
	uv.x -= float(which) * 2.0;
	float iris_size = sp_param(0).x;
	float pupil = sp_param(0).y;
	float seed = sp_param(0).z;
	float2 place = (uv - 0.5) * float2(2.0, -2.0);
	float s = min(length(place), 0.9999);
	float2 way = place / max(s, 1e-5);
	float theta = asin(s);
	float limbus = asin(iris_size);
	float2 cornea = eye_cornea(theta, limbus);
	float angle = cornea.y;
	float3 local_normal = float3(way * sin(angle), cos(angle));

	// the axes of the eye in the world: the tangent is the one to the side, the others follow from the normal
	float3 N = normalize(in_normal);
	float3 side = normalize(in_tangent.xyz);
	float3 rest = N - side * dot(N, side);
	float3 turned = cross(side, rest);
	float share = max(local_normal.y * local_normal.y + local_normal.z * local_normal.z, 1e-4);
	float3 forward = (local_normal.z * rest + local_normal.y * turned) / share;
	float3 up = (local_normal.y * rest - local_normal.z * turned) / share;
	float3 V = normalize(gbuffer_data.camera_position - in_position);
	float3 view = normalize(float3(dot(V, side), dot(V, up), dot(V, forward)));

	// through the cornea down to the iris
	float3 from = float3(place, cos(theta)) * (1.0 + cornea.x);
	float3 ray = refract(-view, local_normal, 1.0 / 1.336);
	float iris_plane = cos(limbus) - EYE_IRIS_DEPTH;
	float2 q = (from.xy + ray.xy * max(from.z - iris_plane, 0.0) / max(-ray.z, 0.25)) / iris_size;
	float pixel = max(length(ddx(q)), length(ddy(q)));
	float2 deep = q + ray.xy / max(-ray.z, 0.25) * EYE_PUPIL_DEPTH;
	q /= max(length(q), 1.0);

	// water between the eyeball and the lids. Its surface bends from that of the one to that of the other, so that somewhere in it
	// what is bright is seen. The coat has the normal of the mesh, so it is the surface below that reflects
	float3 tear_away;
	float flesh, lid_shade;
	float2 tears = eye_tears(which, from, max(length(ddx(place)), length(ddy(place))), tear_away, flesh, lid_shade);
	float film = sp_param(1 + which * EYE_TEAR_ROWS + 1).w;
	float bend = 1.0 - tears.y;
	// a little of it only climbs the lid. More stands on it as a drop does, which bends one way all across it, or a lamp would be seen in it twice
	float tilt = lerp(2.0 * bend * bend, 1.6 * tears.y * tears.y - 0.35 * bend, smoothstep(0.1, 0.6, film));
	// what is below it is seen from another way
	float2 moved = tear_away.xy * (tilt * tears.x * film * smoothstep(0.0, 0.3, bend) * 0.045);
	q -= moved / iris_size;

	float2 slope;
	float open;
#ifdef EYE_MAPS
	float3 iris = eye_iris_map(q, deep, ray.xy / max(-ray.z, 0.25), s / iris_size, pupil, seed, which, pixel, slope, open);
	float3 sclera = eye_sclera_map(place - moved, theta, limbus, seed, which, max(length(ddx(place)), length(ddy(place))));
#else
	float3 iris = eye_iris(q, deep, s / iris_size, pupil, seed, pixel, slope, open);
	float3 sclera = eye_sclera(uv, place, theta, limbus, seed, pixel) * EYE_TEXTURE_WHITE;
#endif
	// the iris goes over into the white slowly, a little further here than there, and in the way of its fibers
	float edge_wide = 0.135 + 0.07 * (eye_noise(float3(way * 2.3, seed + float(which) * 5.0 + 3.0)) - 0.5);
	float edge_at = theta / limbus + 0.05 * (eye_noise(float3(way * 3.1, seed + float(which) * 5.0)) - 0.5);
	edge_at += 0.045 * (eye_noise(float3(way * 12.0, seed + 11.0)) - 0.5);
	edge_at += 0.05 * (eye_noise(float3(way * 38.0, seed + 17.0)) - 0.5) * saturate(1.0 - pixel * 20.0);
	float inside = 1.0 - smoothstep(1.0 - edge_wide, 1.02 + edge_wide + pixel * 0.1, edge_at);
#ifdef EYE_MAPS
	// a dark ring just inside of that, stronger in some places
	float ring_deep = 0.62 + 0.3 * (eye_noise(float3(way * 2.7, seed + float(which) * 5.0 + 23.0)) - 0.5);
	iris *= lerp(float3(1.0), float3(0.85, 0.92, 1.0) * (1.0 - ring_deep), smoothstep(0.7, 0.96, edge_at));
#endif
	r.albedo = lerp(sclera, iris * EYE_IRIS_SEEN, inside);
	// the lids leave an opening about this wide and high, and shade what is near them, most below the upper one
	float2 opening = place / float2(1.02, (place.y > 0.0 ? 0.44 : 0.62) * sp_param(0).w);
	float shade = smoothstep(0.35, 1.1, length(opening));
	r.occlusion = shade * lerp(0.95, 0.75, inside);

	r.eye = 0.02 + 0.98 * inside;
	r.eye_axis = forward;
	r.eye_place = side * q.x + up * q.y;

	// only the fibers stand out of the iris, what the cornea does to the light is in features/eye.lua. The white is soft inside, which its light
	// shows by reaching around it
	float3 iris_normal = normalize(float3(-slope, 1.0));
	float3 sclera_normal = normalize(lerp(float3(way * s, cos(theta)), float3(0.0, 0.0, 1.0), 0.12));
	float3 wanted = normalize(lerp(sclera_normal, iris_normal, inside));
	wanted = normalize(side * wanted.x + up * wanted.y + forward * wanted.z);

	// into the tangent space of the mesh, whose tangent is not square to its normal here
	float3 bitangent = cross(N, side) * sign(in_tangent.w);
	float k = dot(side, N);
	float2 along = float2(dot(wanted, side), dot(wanted, N));
	float scale = max(1.0 - k * k, 1e-3);
	r.normal = float3((along.x - k * along.y) / scale, dot(wanted, bitangent) / scale, (along.y - k * along.x) / scale);
	r.roughness = lerp(0.5, 0.6, inside);
	// a bit of light goes on below the iris as well, which softens the shadows on it
	r.subsurface = 1.0 - 0.6 * inside;
	// nothing comes back out of the pupil and little out of a dark iris, which it would make gray
	r.subsurface *= 1.0 - inside * (1.0 - (1.0 - open) * smoothstep(0.02, 0.1, luminance(iris)));

	// the lids and the lashes hide what is seen in the mirror a bit further along the way of the reflection
	float3 mirror = reflect(-view, local_normal);
	float2 ahead = place + mirror.xy * (mirror.y > 0.0 ? 0.3 : 0.2);
	float hidden = smoothstep(0.7, 1.25, length(ahead / float2(1.02, (ahead.y > 0.0 ? 0.44 : 0.62) * sp_param(0).w)));
	hidden *= 0.7;

	if (sp_param(1 + which * EYE_TEAR_ROWS).z > 0.0) hidden = eye_hidden(which, from, mirror, pixel * iris_size, seed);

	// more than a half is what the renderer has sharp reflections for, features/eye.lua takes that off again
	r.clearcoat = 0.52 + 0.48 * EYE_REFLECTION * (1.0 - hidden);

	r.albedo = lerp(r.albedo, EYE_FLESH * lerp(float3(1.0), float3(0.95, 0.72, 0.72), sp_param(1 + which * EYE_TEAR_ROWS + 2).w), flesh * 0.9 * (1.0 - inside));

	// where the lids are known there is no need to guess
	if (sp_param(1 + which * EYE_TEAR_ROWS).z > 0.0) r.occlusion = lid_shade;

	if (tears.x > 0.0) {
		float3 out_of = normalize(from);
		// it gets thicker toward the lid, so that it has no edge of its own
		float thick = tears.x * smoothstep(0.0, lerp(0.35, 0.1, film), bend);
		// it is not the same all along the lid, which breaks what is seen in it into pieces
		float wave = sin(place.x * 9.0 + seed) + (0.6 * sin(place.x * 23.0 + seed * 2.3) + 0.35 * sin(place.x * 51.0 + seed * 4.1)) * (1.0 - 0.85 * film);
		float3 tear_normal = normalize(out_of + tear_away * tilt * (1.0 + lerp(0.25, 0.1, film) * wave) + float3(lerp(0.2, 0.07, film) * wave * bend, 0.0, 0.0));
		tear_normal = normalize(side * tear_normal.x + up * tear_normal.y + forward * tear_normal.z);
		// it is flat at its edge, without the fibers of the iris, which would sparkle
		float3 flat_normal = normalize(lerp(sclera_normal, float3(0.0, 0.0, 1.0), inside));
		flat_normal = normalize(side * flat_normal.x + up * flat_normal.y + forward * flat_normal.z);
		tear_normal = normalize(lerp(flat_normal, tear_normal, smoothstep(0.05, 0.5, bend + film * 0.45)));
		float2 tear_along = float2(dot(tear_normal, side), dot(tear_normal, N));
		r.normal = lerp(
			r.normal,
			float3((tear_along.x - k * tear_along.y) / scale, dot(tear_normal, bitangent) / scale, (tear_along.y - k * tear_along.x) / scale),
			thick
		);
		// it is clear: the lid shows through where it is thick
		float3 behind = r.albedo * lerp(float3(1.0), float3(0.95, 0.8, 0.77), thick);
		// a share of metal that leaves the color below as it is and reflects as much as water. Not much of it, or a dark iris is lost
		float below = luminance(behind);
		float reflected = min(EYE_TEAR_F0 * thick * lerp(0.15 + 0.6 * film, 1.0, smoothstep(-0.7, 0.6, wave)), max(below, 0.03));
		r.metallic = reflected / max(below + reflected, 1e-4);
		r.albedo = behind + reflected;
		// light goes along in it to where the lids keep it from
		r.occlusion *= 1.0 - 0.35 * film * thick;
		r.roughness = lerp(r.roughness, 0.08, thick);
		// reflections go by the coat where there is one, which does not bend
		r.clearcoat *= 1.0 - smoothstep(0.0, 0.5, thick);
	}
}
]]

-- config: iris and sclera are textures laid out like Source's, iris_size the radius of the iris in radii of the
-- eyeball, pupil its radius in radii of the iris, opening how high that of the lids is compared to most eyes, wet_roughness that of
-- the surface. For the mesh of an eyeball made with GetCornea, with the side axis of the
-- eye as its tangent and its uv the place on it seen from the front, 0.5 around the middle
-- With fibers and veins, the maps of eyes.ts of goluwa-assets, instead of iris and sclera it has the colors of look (SetLook)
function eye.Apply(material, config)
	local surface_programs = import("goluwa/render3d/material/surface_programs.lua")
	local Color = import("goluwa/structs/color.lua")
	local program

	if config.fibers then
		MAPS_PROGRAM = MAPS_PROGRAM or
			surface_programs.Register("eye maps", "#define EYE_MAPS\n" .. SOURCE, "eye_maps", true)
		program = MAPS_PROGRAM
	else
		PROGRAM = PROGRAM or surface_programs.Register("eye", SOURCE, "eye", true)
		program = PROGRAM
	end

	material.eye_config = config
	local params = {{config.iris_size, config.pupil or 0.33, config.seed or 1, config.opening or 1}}

	for i = 1, TEAR_ROWS * 2 + LOOK_ROWS do
		params[i + 1] = {}
	end

	local buffer, low, high = surface_programs.CreateParams(params)
	material.eye_params = buffer
	material:SetSurfaceProgramParamsLow(low)
	material:SetSurfaceProgramParamsHigh(high)
	material:SetSurfaceProgramTexture0(config.iris)
	material:SetSurfaceProgramTexture1(config.sclera)
	material:SetSurfaceProgramTexture2(config.fibers)
	material:SetSurfaceProgramTexture3(config.veins)

	if config.look then eye.WriteLook(material) end

	material:SetSurfaceProgram(program)
	material:SetClearcoat(1)
	-- below the cornea there is hardly a surface to reflect
	material:SetSpecularMultiplier(0.3)
	material:SetClearcoatRoughness(config.wet_roughness or 0.12)
	-- the white lets light through, which softens the shadows on it
	material:SetSubsurface(1)
	material:SetSubsurfaceRadius(config.subsurface_radius or 0.65)
	material:SetSubsurfaceColor(Color(1, 0.6, 0.45, 1))
end

-- how much of a film of tears there is along the lids and how red the white is, from 0 to 1, for the materials that know their lids
function eye.WriteWetness(material, film, red)
	local floats = ffi.cast("float *", material.eye_params:Map())

	for index = 1, 2 do
		local o = eye.GetTearOffset(index)
		floats[o + 7], floats[o + 11] = film, red
	end
end

-- writes the look of the config of a material to what its shader reads
function eye.WriteLook(material)
	local look = material.eye_config.look
	local floats = ffi.cast("float *", material.eye_params:Map())
	floats[0], floats[1], floats[2] = material.eye_config.iris_size, look.pupil, look.seed

	for i, row in ipairs{
		{look.color, look.contrast},
		{look.ring, look.ring_share},
		{{look.edge, look.edge_width, look.spots}, look.inner},
		{look.white, look.veins},
		{look.side, look.arcus},
	} do
		local at = (LOOK_ROW + i - 1) * 4
		floats[at], floats[at + 1], floats[at + 2] = row[1][1], row[1][2], row[1][3]
		floats[at + 3] = row[2]
	end
end

-- the colors of an eye with maps, linear: color and contrast of the fibers, ring and ring_share of what is around the pupil, inner how much
-- darker it is next to it, edge and edge_width of the dark ring, spots, arcus, white, side and veins, and pupil and seed. Those that
-- have the config of this material have it too once they see it (entities/components/eyes.lua)
function eye.SetLook(material, look)
	local config = material.eye_config

	if not config then return end

	config.look = look
	eye.WriteLook(material)
end

-- for what stands in for the iris where the program is not used: with it nothing is drawn
function eye.ApplyHidden(material)
	local surface_programs = import("goluwa/render3d/material/surface_programs.lua")
	HIDDEN = HIDDEN or
		surface_programs.Register(
			"eye hidden",
			[[
void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {
	r.alpha = 0.0;
}
]],
			"eye_hidden",
			true
		)
	material:SetSurfaceProgram(HIDDEN)
end

return eye
