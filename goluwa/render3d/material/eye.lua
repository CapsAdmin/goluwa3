-- the eye shader: draws a whole eye on one sphere. The iris lies behind the cornea and is seen refracted through it,
-- the color comes from an iris and a sclera texture, everything finer than their few texels (fibers, veins, the pupil,
-- the limbus) is made here. The wet surface over it all is the material's clearcoat, lit with the normal of the mesh,
-- which bulges at the cornea, while what is below it has its own normal
local ffi = require("ffi")
local eye = {}
-- how strongly the cornea is curved compared to the eyeball, and how far it stands out, in shares of the radius
local CORNEA_CURVATURE = 0.55
local CORNEA_LIFT = 0.012
local PROGRAM = nil
local HIDDEN = nil

local function smoothstep(low, high, x)
	x = math.min(math.max((x - low) / (high - low), 0), 1)
	return x * x * (3 - 2 * x)
end

-- the shape of an eyeball at an angle from where it looks: how much further out than a sphere it is, as a share of the
-- radius, and the angle of its normal. iris_size is the radius of the iris in radii of the eyeball. The shader has the
-- same in eye_normal_angle. No imports: model decoders run it on their threads
function eye.GetCornea(theta, iris_size)
	local limbus = math.asin(math.min(iris_size, 0.95))
	local x = theta / (limbus * 1.1)
	return CORNEA_LIFT * math.max(1 - x * x, 0),
	theta * (1 + CORNEA_CURVATURE * (1 - smoothstep(0.85, 1.3, theta / limbus)))
end

-- the mesh of an eyeball around info.origin that looks along info.forward, size being its radius: vertices, their count, indices and
-- their count. With an iris_size it is the one the shader draws all of: bulged where the cornea is and with the side axis of the
-- eye as its tangent
function eye.BuildSphere(
	vertex_math,
	info,
	size,
	rings,
	segments,
	max_angle,
	radius_scale,
	uv_scale,
	iris_size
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
			radius = radius * (1 + lift)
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
static const float EYE_CORNEA_CURVATURE = ]] .. CORNEA_CURVATURE .. [[;
static const float EYE_CORNEA_LIFT = ]] .. CORNEA_LIFT .. [[;
// how far the iris lies behind the edge of the cornea, in radii of the eyeball: a bit more than in a real eye
static const float EYE_IRIS_DEPTH = 0.15;
// how far the bottom of the pupil lies behind the iris, and how high the fibers stand out of it, in radii of the iris
static const float EYE_PUPIL_DEPTH = 0.16;
static const float EYE_FIBER_HEIGHT = 0.04;
// the radius of the iris in an iris texture, short of the rim painted around some, and of the pupil within the iris
// what is reflected is mostly the lids, the lashes and the face, which the reflection of the scene does not know of. The
// sun is so bright that its highlight stays white
static const float EYE_REFLECTION = 0.55;
static const float EYE_TEXTURE_IRIS = 0.375;
static const float EYE_TEXTURE_PUPIL = 0.36;

float eye_normal_angle(float theta, float limbus) {
	return theta * (1.0 + EYE_CORNEA_CURVATURE * (1.0 - smoothstep(0.85, 1.3, theta / limbus)));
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
float3 eye_iris(float2 q, float2 deep, float surface, float pupil, float seed, float pixel, out float2 slope) {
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
	float open = smoothstep(pupil + soft, pupil - soft, radius + (coarse - 0.5) * 0.02 * detail);
	float wall = smoothstep(pupil - soft, pupil + soft * 2.0, length(deep));
	color *= lerp(1.0, wall * 0.3, open);
	return color;
}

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
	float veins = eye_vein(place * 2.4, seed, 0.035) * 0.6 + eye_vein(place * 5.5, seed + 4.0, 0.05) * 0.4;
	veins *= detail * far * eye_noise(float3(place * 3.0, seed + 40.0)) * 1.5;
	color = lerp(color, color * float3(1.0, 0.86, 0.8), far * 0.7);
	return lerp(color, color * float3(0.95, 0.35, 0.28), saturate(veins));
}

void SP_MAIN(float2 uv, inout SurfaceProgramResult r) {
	float iris_size = sp_param(0).x;
	float pupil = sp_param(0).y;
	float seed = sp_param(0).z;
	float2 place = (uv - 0.5) * float2(2.0, -2.0);
	float s = min(length(place), 0.9999);
	float2 way = place / max(s, 1e-5);
	float theta = asin(s);
	float limbus = asin(iris_size);
	float angle = eye_normal_angle(theta, limbus);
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
	float lift = 1.0 + EYE_CORNEA_LIFT * max(1.0 - pow(theta / (limbus * 1.1), 2.0), 0.0);
	float3 from = float3(place, cos(theta)) * lift;
	float3 ray = refract(-view, local_normal, 1.0 / 1.336);
	float iris_plane = cos(limbus) - EYE_IRIS_DEPTH;
	float2 q = (from.xy + ray.xy * max(from.z - iris_plane, 0.0) / max(-ray.z, 0.25)) / iris_size;
	float pixel = max(length(ddx(q)), length(ddy(q)));
	float2 deep = q + ray.xy / max(-ray.z, 0.25) * EYE_PUPIL_DEPTH;
	q /= max(length(q), 1.0);

	float2 slope;
	float3 iris = eye_iris(q, deep, s / iris_size, pupil, seed, pixel, slope);
	float3 sclera = eye_sclera(uv, place, theta, limbus, seed, pixel);
	float inside = 1.0 - smoothstep(limbus * 0.94, limbus * 1.08 + pixel * 0.1, theta);
	r.albedo = lerp(sclera, iris, inside);
	// the lids leave an opening about this wide and high, and shade what is near them, most below the upper one
	float2 opening = place / float2(1.02, place.y > 0.0 ? 0.44 : 0.62);
	float shade = smoothstep(0.45, 1.1, length(opening));
	r.albedo *= lerp(float3(1.0), float3(0.3, 0.2, 0.18), shade * lerp(1.0, 0.75, inside));

	// the iris is a shallow bowl, so light from one side falls on the other. The white is soft inside, which its light
	// shows by reaching around it
	float3 iris_normal = normalize(float3(-q * 0.45 - slope, 1.0));
	float3 sclera_normal = normalize(lerp(float3(way * s, cos(theta)), float3(0.0, 0.0, 1.0), 0.3));
	float3 wanted = normalize(lerp(sclera_normal, iris_normal, inside));
	wanted = normalize(side * wanted.x + up * wanted.y + forward * wanted.z);

	// into the tangent space of the mesh, whose tangent is not square to its normal here
	float3 bitangent = cross(N, side) * sign(in_tangent.w);
	float k = dot(side, N);
	float2 along = float2(dot(wanted, side), dot(wanted, N));
	float scale = max(1.0 - k * k, 1e-3);
	r.normal = float3((along.x - k * along.y) / scale, dot(wanted, bitangent) / scale, (along.y - k * along.x) / scale);
	r.roughness = lerp(0.5, 0.6, inside);
	r.subsurface = 1.0 - inside;

	// the lids and the lashes hide what is seen in the mirror a bit further along the way of the reflection
	float3 mirror = reflect(-view, local_normal);
	float2 ahead = place + mirror.xy * (mirror.y > 0.0 ? 0.3 : 0.2);
	float hidden = smoothstep(0.7, 1.25, length(ahead / float2(1.02, ahead.y > 0.0 ? 0.44 : 0.62)));
	r.clearcoat = EYE_REFLECTION * (1.0 - 0.7 * hidden);
}
]]

-- config: iris and sclera are textures laid out like Source's, iris_size the radius of the iris in radii of the
-- eyeball, pupil its radius in radii of the iris. For the mesh of an eyeball made with GetCornea, with the side axis of the
-- eye as its tangent and its uv the place on it seen from the front, 0.5 around the middle
function eye.Apply(material, config)
	local surface_programs = import("goluwa/render3d/material/surface_programs.lua")
	local Color = import("goluwa/structs/color.lua")
	PROGRAM = PROGRAM or surface_programs.Register("eye", SOURCE, "eye", true)
	local buffer, low, high = surface_programs.CreateParams{{config.iris_size, config.pupil or 0.33, config.seed or 1, 0}}
	material.eye_params = buffer
	material:SetSurfaceProgramParamsLow(low)
	material:SetSurfaceProgramParamsHigh(high)
	material:SetSurfaceProgramTexture0(config.iris)
	material:SetSurfaceProgramTexture1(config.sclera)
	material:SetSurfaceProgram(PROGRAM)
	material:SetClearcoat(1)
	-- below the cornea there is hardly a surface to reflect
	material:SetSpecularMultiplier(0.3)
	material:SetClearcoatRoughness(0.12)
	-- the white lets light through, which softens the shadows on it
	material:SetSubsurface(1)
	material:SetSubsurfaceRadius(config.subsurface_radius or 0.5)
	material:SetSubsurfaceColor(Color(1, 0.6, 0.45, 1))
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
