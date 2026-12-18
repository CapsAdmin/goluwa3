local bit = require("bit")
local wind_field = {}
-- how much the gust fronts change the mean wind, and the turbulence: rms speed of its swirls over the mean speed
wind_field.GUST = 0.35
wind_field.TURBULENCE = 0.3
wind_field.VERTICAL = 0.3
wind_field.OCTAVES = {{scale = 30, weight = 1}, {scale = 9, weight = 0.5}}
-- eddies turn over in about their size over the mean speed; this is how far the noise moves in its time axis per turn
wind_field.EVOLUTION = 0.2
-- The mean wind is the wind 10 m above the ground, as weather stations, forecasts and the Beaufort scale give it.
-- Nearer the ground the air is slowed by it: the neutral log profile over open grass (roughness length 0.03 m) gives
-- 0.40 of it at 0.3 m, 0.60 at 1 m, 0.72 at 2 m and 0.88 at 5 m. Consumers close to the ground (cloth, plants, the
-- listener) scale the wind by this at their height; water waves and the clouds take the 10 m wind as it is
wind_field.REFERENCE_HEIGHT = 10
wind_field.ROUGHNESS_LENGTH = 0.03
-- below this the profile is taken as at this height, so a point on the ground still feels a little wind
wind_field.MIN_HEIGHT = 0.1

-- the share of the 10 m wind blowing this high above the ground
function wind_field.GetHeightFactor(height)
	local z0 = wind_field.ROUGHNESS_LENGTH
	return math.log(math.max(height, wind_field.MIN_HEIGHT) / z0) / math.log(wind_field.REFERENCE_HEIGHT / z0)
end

-- the rms of the value noise's gradient over a unit cell, measured, so TURBULENCE is the rms swirl speed
wind_field.GRADIENT_RMS = 0.54
wind_field.VALUE_RMS = 0.2

do
	local tobit, bxor, rshift, band = bit.tobit, bit.bxor, bit.rshift, bit.band

	-- a 32 bit multiply exact in doubles, the same as glsl's uint multiply
	local function mul32(a, c)
		return tobit(band(a, 0xffff) * c + tobit(rshift(a, 16) * c) * 65536)
	end

	local function hash(x, y, z)
		local h = bxor(tobit(x * 0x8da6b343), tobit(y * 0xd8163841), tobit(z * 0xcb1ab31f), 0x9e3779b9)
		h = bxor(h, rshift(h, 16))
		h = mul32(h, 0x7feb352d)
		h = bxor(h, rshift(h, 15))
		h = mul32(h, 0x846ca68b)
		h = bxor(h, rshift(h, 16))
		return band(h, 0xffffff) / 16777215
	end

	-- value noise over (x, y, z) and its derivatives in x and y
	function wind_field.Noise(x, y, z)
		local ix, iy, iz = math.floor(x), math.floor(y), math.floor(z)
		local fx, fy, fz = x - ix, y - iy, z - iz
		local ux = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
		local uy = fy * fy * fy * (fy * (fy * 6 - 15) + 10)
		local uz = fz * fz * fz * (fz * (fz * 6 - 15) + 10)
		local dux = 30 * fx * fx * (fx - 1) * (fx - 1)
		local duy = 30 * fy * fy * (fy - 1) * (fy - 1)
		local a = hash(ix, iy, iz)
		local b = hash(ix + 1, iy, iz)
		local c = hash(ix, iy + 1, iz)
		local d = hash(ix + 1, iy + 1, iz)
		local e = hash(ix, iy, iz + 1)
		local f = hash(ix + 1, iy, iz + 1)
		local g = hash(ix, iy + 1, iz + 1)
		local h = hash(ix + 1, iy + 1, iz + 1)
		local k1, k2, k3 = b - a, c - a, e - a
		local k4, k5, k6 = a - b - c + d, a - c - e + g, a - b - e + f
		local k7 = -a + b + c - d + e - f - g + h
		return a + k1 * ux + k2 * uy + k3 * uz + k4 * ux * uy + k5 * uy * uz + k6 * uz * ux + k7 * ux * uy * uz,
		dux * (k1 + k4 * uy + k6 * uz + k7 * uy * uz),
		duy * (k2 + k5 * uz + k4 * ux + k7 * uz * ux)
	end
end

function wind_field.GetGust(x, z, time, mean)
	local speed = math.sqrt(mean.x * mean.x + mean.z * mean.z)

	if speed <= 0 then return 0 end

	local t = time - (x * mean.x + z * mean.z) / (speed * math.max(speed, 2))
	return 0.5 * math.sin(t * 0.71) + 0.3 * math.sin(t * 1.63 + 1.7) + 0.2 * math.sin(t * 2.87 + 4.1)
end

-- the wind velocity at a world position: the mean wind, its gust fronts and the swirls it carries
function wind_field.Sample(x, y, z, time, mean)
	local speed = math.sqrt(mean.x * mean.x + mean.z * mean.z)

	if speed <= 0 then return mean.x, mean.y, mean.z end

	local gust = 1 + wind_field.GUST * wind_field.GetGust(x, z, time, mean)
	local qx, qz = x - mean.x * time, z - mean.z * time
	local tx, tz, ty = 0, 0, 0

	for i, octave in ipairs(wind_field.OCTAVES) do
		local n, dx, dz = wind_field.Noise(
			qx / octave.scale + i * 17.3,
			qz / octave.scale,
			time * speed / octave.scale * wind_field.EVOLUTION + i * 31.7
		)
		tx = tx + dz * octave.weight
		tz = tz - dx * octave.weight
		ty = ty + (n - 0.5) * octave.weight
	end

	local swirl = wind_field.TURBULENCE * speed / wind_field.GRADIENT_RMS / wind_field.GetOctaveNorm()
	return mean.x * gust + tx * swirl,
	mean.y + ty * swirl * wind_field.VERTICAL * wind_field.GRADIENT_RMS / wind_field.VALUE_RMS,
	mean.z * gust + tz * swirl
end

function wind_field.GetOctaveNorm()
	local sum = 0

	for _, octave in ipairs(wind_field.OCTAVES) do
		sum = sum + octave.weight * octave.weight
	end

	return math.sqrt(sum)
end

local function glsl_number(n)
	return string.format("%.9g", n):find("[%.e]") and
		string.format("%.9g", n) or
		string.format("%.1f", n)
end

local function build_wind_at(name, octaves, count, comment)
	return [[
		// ]] .. comment .. [[

		float3 ]] .. name .. [[(float3 p, float3 mean, float time) {
			float speed = length(mean.xz);

			if (speed <= 0.0) return mean;

			float2 q = p.xz - mean.xz * time;
			float3 swirl = float3(0.0);
			]] .. table.concat(octaves, "\n", 1, count) .. [[

			swirl *= ]] .. glsl_number(wind_field.TURBULENCE / wind_field.GRADIENT_RMS / wind_field.GetOctaveNorm()) .. [[ * speed;
			float gust = 1.0 + ]] .. glsl_number(wind_field.GUST) .. [[ * wind_gust(p.xz, mean, time);
			return float3(mean.x * gust + swirl.x, mean.y + swirl.z * ]] .. glsl_number(wind_field.VERTICAL * wind_field.GRADIENT_RMS / wind_field.VALUE_RMS) .. [[, mean.z * gust + swirl.y);
		}
	]]
end

function wind_field.GetGLSL()
	local octaves = {}

	for i, octave in ipairs(wind_field.OCTAVES) do
		octaves[i] = string.format(
			[[
			{
				float3 n = wind_field_noise(float3(q.x / %s + %s, q.y / %s, time * speed / %s * %s + %s));
				swirl += float3(n.z, -n.y, n.x - 0.5) * %s;
			}]],
			glsl_number(octave.scale),
			glsl_number(i * 17.3),
			glsl_number(octave.scale),
			glsl_number(octave.scale),
			glsl_number(wind_field.EVOLUTION),
			glsl_number(i * 31.7),
			glsl_number(octave.weight)
		)
	end

	return "\n" .. [[
		#ifndef WIND_FIELD_GLSL
		#define WIND_FIELD_GLSL
		float wind_field_hash(int3 c) {
			// the constant keeps cell (0, 0, 0) from hashing to 0, which every step after would keep
			uint h = (uint(c.x) * 0x8da6b343u) ^ (uint(c.y) * 0xd8163841u) ^ (uint(c.z) * 0xcb1ab31fu) ^ 0x9e3779b9u;
			h ^= h >> 16u;
			h *= 0x7feb352du;
			h ^= h >> 15u;
			h *= 0x846ca68bu;
			h ^= h >> 16u;
			return float(h & 0xffffffu) / 16777215.0;
		}

		// value noise over p and its derivatives in x and y
		float3 wind_field_noise(float3 p) {
			float3 i = floor(p);
			float3 f = p - i;
			float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
			float3 du = 30.0 * f * f * (f - 1.0) * (f - 1.0);
			int3 c = int3(i);
			float a = wind_field_hash(c);
			float b = wind_field_hash(c + int3(1, 0, 0));
			float cc = wind_field_hash(c + int3(0, 1, 0));
			float d = wind_field_hash(c + int3(1, 1, 0));
			float e = wind_field_hash(c + int3(0, 0, 1));
			float ff = wind_field_hash(c + int3(1, 0, 1));
			float g = wind_field_hash(c + int3(0, 1, 1));
			float h = wind_field_hash(c + int3(1, 1, 1));
			float k1 = b - a;
			float k2 = cc - a;
			float k3 = e - a;
			float k4 = a - b - cc + d;
			float k5 = a - cc - e + g;
			float k6 = a - b - e + ff;
			float k7 = -a + b + cc - d + e - ff - g + h;
			return float3(
				a + k1 * u.x + k2 * u.y + k3 * u.z + k4 * u.x * u.y + k5 * u.y * u.z + k6 * u.z * u.x + k7 * u.x * u.y * u.z,
				du.x * (k1 + k4 * u.y + k6 * u.z + k7 * u.y * u.z),
				du.y * (k2 + k5 * u.z + k4 * u.x + k7 * u.z * u.x)
			);
		}

		// the share of the 10 m wind blowing this high above the ground (wind_field.GetHeightFactor)
		float wind_height_factor(float height) {
			return log(max(height, ]] .. glsl_number(wind_field.MIN_HEIGHT) .. [[) / ]] .. glsl_number(wind_field.ROUGHNESS_LENGTH) .. [[) / ]] .. glsl_number(math.log(wind_field.REFERENCE_HEIGHT / wind_field.ROUGHNESS_LENGTH)) .. [[;
		}

		// the gust fronts, about -1..1, travelling with the mean wind
		float wind_gust(float2 xz, float3 mean, float time) {
			float speed = length(mean.xz);

			if (speed <= 0.0) return 0.0;

			float t = time - dot(xz, mean.xz) / (speed * max(speed, 2.0));
			return 0.5 * sin(t * 0.71) + 0.3 * sin(t * 1.63 + 1.7) + 0.2 * sin(t * 2.87 + 4.1);
		}

		]] .. build_wind_at(
			"wind_at",
			octaves,
			#octaves,
			"the wind velocity at a world position: the mean wind, its gust fronts and the swirls it carries (wind_field.lua)"
		) .. build_wind_at(
			"wind_at_coarse",
			octaves,
			1,
			"wind_at with only the largest swirls, for vertex animation"
		) .. [[
		#endif
	]]
end

return wind_field
