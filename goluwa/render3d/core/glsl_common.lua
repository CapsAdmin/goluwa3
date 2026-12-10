local bit = require("bit")
local glsl_common = {}
glsl_common.LUMINANCE_WEIGHTS = "float3(0.2126, 0.7152, 0.0722)"

function glsl_common.GetLuminanceGLSL()
	return [[
		#ifndef GLSL_COMMON_LUMINANCE
		#define GLSL_COMMON_LUMINANCE
		float luminance(float3 color) {
			return dot(color, ]] .. glsl_common.LUMINANCE_WEIGHTS .. [[);
		}
		#endif
	]]
end

function glsl_common.GetEdgeWeightsGLSL()
	return [[
		#ifndef GLSL_COMMON_EDGE_WEIGHTS
		#define GLSL_COMMON_EDGE_WEIGHTS
		float edge_plane_tolerance(float view_depth) {
			return 0.01 + 0.01 * view_depth;
		}

		float edge_plane_weight(float3 N, float3 P, float3 Q, float tolerance) {
			return exp(-abs(dot(N, Q - P)) / tolerance);
		}

		float edge_two_sided_plane_weight(float3 N, float3 P, float3 q_N, float3 Q, float tolerance) {
			return exp(-max(abs(dot(N, Q - P)), abs(dot(q_N, P - Q))) / tolerance);
		}

		float edge_normal_weight(float3 N, float3 q_N, float power) {
			return pow(max(dot(N, q_N), 0.0), power);
		}
		#endif
	]]
end

function glsl_common.GetPQGLSL()
	return [[
		#ifndef GLSL_COMMON_PQ
		#define GLSL_COMMON_PQ
		float3 pq_encode(float3 nits) {
			float3 y = pow(clamp(nits / 10000.0, 0.0, 1.0), float3(0.1593017578125));
			return pow((0.8359375 + 18.8515625 * y) / (1.0 + 18.6875 * y), float3(78.84375));
		}

		float3 pq_decode(float3 n) {
			float3 np = pow(clamp(n, 0.0, 1.0), float3(1.0 / 78.84375));
			float3 l = max(np - 0.8359375, float3(0.0)) / (18.8515625 - 18.6875 * np);
			return pow(l, float3(1.0 / 0.1593017578125)) * 10000.0;
		}
		#endif
	]]
end

function glsl_common.GetSRGBGLSL()
	return [[
		#ifndef GLSL_COMMON_SRGB
		#define GLSL_COMMON_SRGB
		float3 linear_to_srgb(float3 c) {
			c = clamp(c, 0.0, 1.0);
			return lerp(c * 12.92, 1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, step(float3(0.0031308), c));
		}

		float3 srgb_to_linear(float3 c) {
			return lerp(c / 12.92, pow((c + 0.055) / 1.055, float3(2.4)), step(float3(0.04045), c));
		}
		#endif
	]]
end

function glsl_common.GetOctahedralGLSL()
	return [[
		#ifndef GLSL_COMMON_OCTAHEDRAL
		#define GLSL_COMMON_OCTAHEDRAL
		float2 oct_encode(float3 n) {
			n /= abs(n.x) + abs(n.y) + abs(n.z);
			float2 p = n.xy;

			if (n.z < 0.0) p = (1.0 - abs(p.yx)) * float2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);

			return p;
		}

		float3 oct_decode(float2 p) {
			float3 n = float3(p, 1.0 - abs(p.x) - abs(p.y));

			if (n.z < 0.0) n.xy = (1.0 - abs(n.yx)) * float2(n.x >= 0.0 ? 1.0 : -1.0, n.y >= 0.0 ? 1.0 : -1.0);

			return normalize(n);
		}
		#endif
	]]
end

function glsl_common.GetRaySphereGLSL()
	return [[
		#ifndef GLSL_COMMON_RAY_SPHERE
		#define GLSL_COMMON_RAY_SPHERE
		float2 ray_sphere_intersect(float3 ray_origin, float3 ray_dir, float sphere_radius) {
			float b = dot(ray_origin, ray_dir);
			float c = dot(ray_origin, ray_origin) - sphere_radius * sphere_radius;
			float discriminant = b * b - c;

			if (discriminant < 0.0) {
				return float2(-1.0, -1.0);
			}

			float sqrt_d = sqrt(discriminant);
			return float2(-b - sqrt_d, -b + sqrt_d);
		}
		#endif
	]]
end

function glsl_common.GetConstantsGLSL()
	return [[
		#ifndef GLSL_COMMON_CONSTANTS
		#define GLSL_COMMON_CONSTANTS
		#define PI 3.14159265359
		#ifndef saturate
		#define saturate(x) clamp(x, 0.0, 1.0)
		#endif
		#endif
	]]
end

function glsl_common.GetPhaseGLSL()
	return glsl_common.GetConstantsGLSL() .. [[
		#ifndef GLSL_COMMON_PHASE
		#define GLSL_COMMON_PHASE
		float phase_rayleigh(float mu) {
			return 3.0 / (16.0 * PI) * (1.0 + mu * mu);
		}

		float phase_henyey_greenstein(float mu, float g) {
			float gg = g * g;
			return (1.0 - gg) / (4.0 * PI * pow(max(1.0 + gg - 2.0 * g * mu, 1e-4), 1.5));
		}
		#endif
	]]
end

function glsl_common.GetBlueNoiseGLSL()
	return [[
		#ifndef GLSL_COMMON_BLUE_NOISE
		#define GLSL_COMMON_BLUE_NOISE
		float4 blue_noise_texel(Sampler2D tex, int2 pixel) {
			return fetch_texel(tex, pixel % texture_size(tex, 0), 0);
		}

		float2 blue_noise_r2(float2 xi, float steps) {
			return frac(xi + steps * float2(0.7548776662, 0.5698402910));
		}
		#endif
	]]
end

function glsl_common.GetRemapGLSL()
	return glsl_common.GetConstantsGLSL() .. [[
		#ifndef GLSL_COMMON_REMAP
		#define GLSL_COMMON_REMAP
		float remap(float v, float l0, float h0, float l1, float h1) {
			return l1 + (v - l0) * (h1 - l1) / (h0 - l0);
		}
		#endif
	]]
end

function glsl_common.GetEquirectGLSL()
	return [[
		#ifndef GLSL_COMMON_EQUIRECT
		#define GLSL_COMMON_EQUIRECT
		float3 equirect_uv_to_dir(float2 uv) {
			float phi = (uv.x - 0.5) * 6.28318530718;
			float theta = (uv.y - 0.5) * 3.14159265359;
			float ct = cos(theta);
			return normalize(float3(ct * cos(phi), sin(theta), ct * sin(phi)));
		}

		float2 dir_to_equirect_uv(float3 dir) {
			float phi = atan2(dir.z, dir.x);
			float theta = asin(clamp(dir.y, -1.0, 1.0));
			return float2(phi * 0.15915494309 + 0.5, theta * 0.31830988618 + 0.5);
		}
		#endif
	]]
end

function glsl_common.GetSunHorizonVisibilityGLSL()
	return [[
		#ifndef GLSL_COMMON_SUN_HORIZON_VISIBILITY
		#define GLSL_COMMON_SUN_HORIZON_VISIBILITY
		float get_fog_sun_horizon_visibility(float3 sun_dir) {
			return smoothstep(-0.08, 0.02, sun_dir.y);
		}
		#endif
	]]
end

function glsl_common.GetFresnelGLSL()
	return [[
		#ifndef GLSL_COMMON_FRESNEL
		#define GLSL_COMMON_FRESNEL
		float fresnel_dielectric(float cos_i, float eta) {
			cos_i = clamp(cos_i, 0.0, 1.0);
			float sin_t2 = eta * eta * (1.0 - cos_i * cos_i);
			if (sin_t2 >= 1.0) return 1.0;
			float cos_t = sqrt(1.0 - sin_t2);
			float rs = (eta * cos_i - cos_t) / (eta * cos_i + cos_t);
			float rp = (cos_i - eta * cos_t) / (cos_i + eta * cos_t);
			return 0.5 * (rs * rs + rp * rp);
		}
		#endif
	]]
end

function glsl_common.GetHashGLSL()
	return [[
		#ifndef GLSL_COMMON_HASH
		#define GLSL_COMMON_HASH
		uint3 pcg3d(uint3 v) {
			v = v * 1664525u + 1013904223u;
			v.x += v.y * v.z;
			v.y += v.z * v.x;
			v.z += v.x * v.y;
			v ^= v >> 16u;
			v.x += v.y * v.z;
			v.y += v.z * v.x;
			v.z += v.x * v.y;
			return v;
		}

		uint4 pcg4d(uint4 v) {
			v = v * 1664525u + 1013904223u;
			v.x += v.y * v.w;
			v.y += v.z * v.x;
			v.z += v.x * v.y;
			v.w += v.y * v.z;
			v ^= v >> 16u;
			v.x += v.y * v.w;
			v.y += v.z * v.x;
			v.z += v.x * v.y;
			v.w += v.y * v.z;
			return v;
		}

		float pcg_unorm(uint h) {
			return float(h >> 8u) * (1.0 / 16777216.0);
		}

		float3 pcg3d_unorm(uint3 v) {
			return float3(pcg3d(v) >> 8u) * (1.0 / 16777216.0);
		}
		#endif
	]]
end

do
	local TWO32 = 4294967296

	local function mul32(a, b)
		local a_low = a % 65536
		local b_low = b % 65536
		return (
				(
					a_low * math.floor(b / 65536) + math.floor(a / 65536) * b_low
				) % 65536 * 65536 + a_low * b_low
			) % TWO32
	end

	local function pcg3d_x(x, y, z)
		x = (mul32(x, 1664525) + 1013904223) % TWO32
		y = (mul32(y, 1664525) + 1013904223) % TWO32
		z = (mul32(z, 1664525) + 1013904223) % TWO32
		x = (x + mul32(y, z)) % TWO32
		y = (y + mul32(z, x)) % TWO32
		z = (z + mul32(x, y)) % TWO32
		x = bit.bxor(x, bit.rshift(x, 16)) % TWO32
		y = bit.bxor(y, bit.rshift(y, 16)) % TWO32
		z = bit.bxor(z, bit.rshift(z, 16)) % TWO32
		x = (x + mul32(y, z)) % TWO32
		return x
	end

	local function corner(x, y)
		return math.floor(pcg3d_x(x, y, 0) / 256) / 16777216
	end

	function glsl_common.ValueNoise2(px, py)
		local ix, iy = math.floor(px), math.floor(py)
		local fx, fy = px - ix, py - iy
		fx = fx * fx * (3 - 2 * fx)
		fy = fy * fy * (3 - 2 * fy)
		local cx, cy = (ix + 32768) % TWO32, (iy + 32768) % TWO32
		local a = corner(cx, cy)
		local b = corner((cx + 1) % TWO32, cy)
		local c = corner(cx, (cy + 1) % TWO32)
		local d = corner((cx + 1) % TWO32, (cy + 1) % TWO32)
		local top = a + (b - a) * fx
		return top + (c + (d - c) * fx - top) * fy
	end
end

function glsl_common.GetNoiseGLSL()
	return glsl_common.GetHashGLSL() .. [[
		#ifndef GLSL_COMMON_NOISE
		#define GLSL_COMMON_NOISE
		float value_noise3(float3 p) {
			float3 i = floor(p);
			float3 f = frac(p);
			f = f * f * (3.0 - 2.0 * f);
			uint3 c = uint3(int3(i) + 32768);
			return lerp(
				lerp(
					lerp(pcg_unorm(pcg3d(c).x), pcg_unorm(pcg3d(c + uint3(1, 0, 0)).x), f.x),
					lerp(pcg_unorm(pcg3d(c + uint3(0, 1, 0)).x), pcg_unorm(pcg3d(c + uint3(1, 1, 0)).x), f.x),
					f.y
				),
				lerp(
					lerp(pcg_unorm(pcg3d(c + uint3(0, 0, 1)).x), pcg_unorm(pcg3d(c + uint3(1, 0, 1)).x), f.x),
					lerp(pcg_unorm(pcg3d(c + uint3(0, 1, 1)).x), pcg_unorm(pcg3d(c + uint3(1, 1, 1)).x), f.x),
					f.y
				),
				f.z
			);
		}

		float value_noise2(float2 p) {
			float2 i = floor(p);
			float2 f = frac(p);
			f = f * f * (3.0 - 2.0 * f);
			uint3 c = uint3(uint2(int2(i) + 32768), 0u);
			return lerp(
				lerp(pcg_unorm(pcg3d(c).x), pcg_unorm(pcg3d(c + uint3(1, 0, 0)).x), f.x),
				lerp(pcg_unorm(pcg3d(c + uint3(0, 1, 0)).x), pcg_unorm(pcg3d(c + uint3(1, 1, 0)).x), f.x),
				f.y
			);
		}
		#endif
	]]
end

function glsl_common.GetBlackbodyGLSL()
	return [[
		#ifndef GLSL_COMMON_BLACKBODY
		#define GLSL_COMMON_BLACKBODY
		float3 effect_blackbody(float kelvin) {
			float t = kelvin / 100.0;
			float3 c;
			c.r = t <= 66.0 ? 1.0 : clamp(1.29293618606 * pow(t - 60.0, -0.1332047592), 0.0, 1.0);
			c.g = t <= 66.0 ? clamp(0.39008157876 * log(t) - 0.63184144378, 0.0, 1.0) : clamp(1.12989086089 * pow(t - 60.0, -0.0755148492), 0.0, 1.0);
			c.b = t >= 66.0 ? 1.0 : (t <= 19.0 ? 0.0 : clamp(0.54320678911 * log(t - 10.0) - 1.19625408914, 0.0, 1.0));
			c = pow(c, float3(2.2));
			return c / max(dot(c, float3(0.2126, 0.7152, 0.0722)), 1e-4);
		}

		// planck radiance weighted by the photopic curve, fit within 5% from 800 to 3000 kelvin
		float blackbody_luminance(float kelvin) {
			return kelvin < 600.0 ? 0.0 : 1.44e7 * pow(kelvin, 1.037) * exp(-22707.0 / kelvin);
		}
		#endif
	]]
end

return glsl_common
