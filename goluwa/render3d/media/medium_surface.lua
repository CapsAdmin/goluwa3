local water = import("goluwa/render3d/water/water.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local ocean_fft = import("goluwa/render3d/water/ocean_fft.lua")
local system = import("goluwa/system.lua")
local medium_surface = {}
local RIPPLE_TEXTURES = #water.RIPPLE_CASCADES * 3
-- MediumRipples holds the octaves in two float4s
assert(water.RIPPLE_OCTAVES <= 8)
-- how fast a surface film drifts with the wind, the share of the wind's speed (the surface drift current)
local FILM_DRIFT = 0.03
medium_surface.block = {
	{"ripple_tex", "int", RIPPLE_TEXTURES},
	-- the world's mean wind, and its time
	{"ripple_wind", "vec4"},
	-- how far the surface films have drifted, and how much of them there is
	{"ripple_film", "vec4"},
}
local film_drift = {x = 0, z = 0, frame = -1}

function medium_surface.WriteBlock(self, block)
	local wind = atmosphere.GetWind()
	block.ripple_wind[0], block.ripple_wind[1], block.ripple_wind[2] = wind.x, wind.y, wind.z
	block.ripple_wind[3] = atmosphere.GetWindTime()
	local frame = system.GetFrameNumber()

	if frame ~= film_drift.frame then
		local step = water.GetStepTime() * FILM_DRIFT
		film_drift.x = film_drift.x + wind.x * step
		film_drift.z = film_drift.z + wind.z * step
		film_drift.frame = frame
	end

	block.ripple_film[0], block.ripple_film[1] = film_drift.x, film_drift.z
	block.ripple_film[2] = water.GetOcean().SlickAmount
	local textures = ocean_fft.HaveRipples() and ocean_fft.UpdateRipples()

	for i = 1, #water.RIPPLE_CASCADES do
		for j = 1, 3 do
			block.ripple_tex[(i - 1) * 3 + j - 1] = textures and self:GetTextureIndex(textures[i].out[j]) or -1
		end
	end

	return block
end

medium_surface.block.Write = medium_surface.WriteBlock

local function number(n)
	return string.format("%.9g", n):find("[%.e]") and
		string.format("%.9g", n) or
		string.format("%.1f", n)
end

local function array(values)
	local out = {}

	for i, value in ipairs(values) do
		out[i] = number(value)
	end

	return "float[" .. #values .. "](" .. table.concat(out, ", ") .. ")"
end

function medium_surface.GetGLSL(block_name)
	local tiles = {}

	for i, cascade in ipairs(water.RIPPLE_CASCADES) do
		tiles[i] = cascade.size
	end

	return wind_field.GetGLSL() .. (
			(
				[=[
#ifndef MEDIUM_SURFACE_GLSL
#define MEDIUM_SURFACE_GLSL
static const float MEDIUM_SURFACE_GRAVITY = ]=] .. number(water.GRAVITY) .. [=[;
static const int MEDIUM_RIPPLE_OCTAVES = ]=] .. water.RIPPLE_OCTAVES .. [=[;
static const int MEDIUM_RIPPLE_CASCADES = ]=] .. #water.RIPPLE_CASCADES .. [=[;
static const float MEDIUM_RIPPLE_LONGEST = ]=] .. number(water.RIPPLE_LONGEST) .. [=[;
static const float MEDIUM_RIPPLE_TILE[]=] .. #tiles .. "] = " .. array(tiles) .. [=[;
static const float MEDIUM_RIPPLE_RESPONSE[]=] .. water.RIPPLE_OCTAVES .. "] = " .. array(water.RIPPLE_RESPONSE) .. [=[;
static const float MEDIUM_RIPPLE_FILM_WEIGHT[]=] .. water.RIPPLE_OCTAVES .. "] = " .. array(water.RIPPLE_FILM_WEIGHT) .. [=[;
static const float MEDIUM_RIPPLE_HALF_TEXEL = ]=] .. number(0.5 / water.FFT_SIZE) .. [=[;

float medium_hash(float2 p) {
	float3 p3 = frac(float3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return frac((p3.x + p3.y) * p3.z);
}

float medium_noise(float2 p) {
	float2 i = floor(p);
	float2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return lerp(lerp(medium_hash(i), medium_hash(i + float2(1.0, 0.0)), f.x), lerp(medium_hash(i + float2(0.0, 1.0)), medium_hash(i + float2(1.0, 1.0)), f.x), f.y);
}

float medium_surface_resolve(float wavelength, float footprint) {
	float x = clamp(wavelength / max(footprint, 1e-6) * 0.5 - 1.0, 0.0, 1.0);
	return x * x * (3.0 - 2.0 * x);
}

// water.lua's ripple_onset
float medium_ripple_onset(float speed, float film) {
	float shift = film * ]=] .. number(water.RIPPLE_FILM_ONSET_SHIFT) .. [=[;
	return smoothstep(]=] .. number(water.RIPPLE_ONSET[1]) .. [=[ + shift, ]=] .. number(water.RIPPLE_ONSET[2]) .. [=[ + shift, speed) * (1.0 - ]=] .. number(water.RIPPLE_FILM_DAMPING) .. [=[ * film);
}

// water.GetRippleOctaveVariance
float medium_surface_octave_variance(float speed, float film) {
	float onset = medium_ripple_onset(speed, film);
	if (onset <= 0.0) return 0.0;
	float octaves = log2(max(0.876 * speed * speed, ]=] .. number(4 * water.RIPPLE_SHORTEST) .. [=[) / ]=] .. number(water.RIPPLE_SHORTEST) .. [=[);
	return onset * (0.003 + 0.00512 * speed) / octaves;
}

// water.GetRipplePeakVariance
float medium_surface_peak_variance(float speed, float wavelength, float film) {
	float saturated = medium_surface_octave_variance(speed, film);
	if (saturated <= 0.0) return 0.0;

	float g = MEDIUM_SURFACE_GRAVITY;
	float peak = sqrt(g / (6.28318530718 * wavelength)) * speed / g;
	float fetch = pow(peak / ]=] .. number(water.FETCH_PEAK[1]) .. [=[, ]=] .. number(1 / water.FETCH_PEAK[2]) .. [=[);
	float energy = min(]=] .. number(water.FETCH_ENERGY) .. [=[ * fetch, ]=] .. number(water.FULLY_DEVELOPED_ENERGY) .. [=[) * pow(speed, 4.0) / (g * g) * medium_ripple_onset(speed, film);
	float k = 6.28318530718 / wavelength;
	return max(energy * k * k / ]=] .. number(water.OCTAVE_SQUARE_SHARE) .. [=[ - saturated * ]=] .. number(water.RIPPLE_PEAK_SHORTER) .. [=[, saturated);
}

float medium_overlap(float a0, float a1, float b0, float b1) {
	return max(min(a1, b1) - max(a0, b0), 0.0);
}

// what of the ripple octaves a surface draws: the slope variance of each (low the four longest, high the four shortest),
// that of those finer than all of them, the way the wind blows and how fast the water flows
struct MediumRipples {
	float4 low;
	float4 high;
	float finer;
	float2 wind;
	float2 flow;
};

MediumRipples medium_ripples_none(float2 wind, float2 flow) {
	MediumRipples r;
	r.low = float4(0.0);
	r.high = float4(0.0);
	r.finer = 0.0;
	r.wind = wind;
	r.flow = flow;
	return r;
}

float medium_ripple_octave(MediumRipples r, int o) {
	return o < 4 ? r.low[o] : r.high[o - 4];
}

void medium_ripple_set_octave(inout MediumRipples r, int o, float variance) {
	if (o < 4) r.low[o] = variance; else r.high[o - 4] = variance;
}

float2 medium_mean_wind_dir() {
	float speed = length($B.ripple_wind.xz);
	return speed > 1e-4 ? $B.ripple_wind.xz / speed : float2(1.0, 0.0);
}

// the wind where it is, at 10 m as the mean is
float medium_local_wind_speed(float2 xz) {
	return length(wind_at(float3(xz.x, 0.0, xz.y), $B.ripple_wind.xyz, $B.ripple_wind.w).xz);
}

// how thick the surface film is here (0 to 1): slicks drifting with the wind, drawn out along it, size times as large
// as on a pond. Wind of more than a few metres a second tears them up
float medium_ripple_film(float2 xz, float size, float speed) {
	float amount = $B.ripple_film.z * smoothstep(9.0, 4.0, speed);
	if (amount <= 0.0) return 0.0;
	float2 wind = medium_mean_wind_dir();
	float2 p = (xz - $B.ripple_film.xy) / size;
	float along = dot(p, wind);
	float across = dot(p, float2(-wind.y, wind.x));
	float n = medium_noise(float2(along / 45.0, across / 14.0 + 0.37)) * 0.65 + medium_noise(float2(along / 13.0, across / 5.0) + 7.1) * 0.35;
	return smoothstep(0.56, 0.72, n) * amount;
}

// water.GetRippleOctaveVariances, each octave in the wind where it is as much as it follows it: the octaves a water
// volume draws, whose longest waves the fetch makes wavelength long, scale how much of the wind's waves it takes
MediumRipples medium_surface_volume_ripples(float scale, float wavelength, float2 flow, float2 xz) {
	float speed = length($B.ripple_wind.xz);
	MediumRipples r = medium_ripples_none(medium_mean_wind_dir(), flow);
	if (scale <= 0.0 || speed <= 0.0) return r;

	float local_speed = medium_local_wind_speed(xz);
	float film = medium_ripple_film(xz, 1.0, speed);
	wavelength = min(wavelength, MEDIUM_RIPPLE_LONGEST);
	float top = log2(wavelength);

	for (int o = 0; o < MEDIUM_RIPPLE_OCTAVES; o++) {
		float s = lerp(speed, local_speed, MEDIUM_RIPPLE_RESPONSE[o]);
		float f = film * MEDIUM_RIPPLE_FILM_WEIGHT[o];
		float high = log2(MEDIUM_RIPPLE_LONGEST) - float(o);
		float at_peak = medium_overlap(high - 1.0, high, top - 1.0, top);
		float below_peak = medium_overlap(high - 1.0, high, -1e9, top - 1.0);
		if (at_peak + below_peak <= 0.0) continue;
		float saturated = medium_surface_octave_variance(s, f);
		float peak = at_peak > 0.0 ? medium_surface_peak_variance(s, wavelength, f) : 0.0;
		medium_ripple_set_octave(r, o, (peak * at_peak + saturated * below_peak) * scale);

		if (o == MEDIUM_RIPPLE_OCTAVES - 1) {
			r.finer = saturated * scale * medium_overlap(log2(]=] .. number(water.RIPPLE_SHORTEST) .. [=[), high - 1.0, -1e9, top - 1.0);
		}
	}

	return r;
}

// octaves of a spectrum given for the mean wind (the sea's), each scaled by how the wind and the film here change its
// saturated slope
MediumRipples medium_surface_scaled_ripples(float4 low, float4 high, float speed, float local_speed, float film, float2 wind) {
	MediumRipples r = medium_ripples_none(wind, float2(0.0));
	float mean = medium_surface_octave_variance(speed, 0.0);
	if (mean <= 0.0) return r;

	for (int o = 0; o < MEDIUM_RIPPLE_OCTAVES; o++) {
		float base = o < 4 ? low[o] : high[o - 4];
		if (base <= 0.0) continue;
		float s = lerp(speed, local_speed, MEDIUM_RIPPLE_RESPONSE[o]);
		medium_ripple_set_octave(r, o, base * medium_surface_octave_variance(s, film * MEDIUM_RIPPLE_FILM_WEIGHT[o]) / mean);
	}

	return r;
}

// the ripples of r that light a floor s below the surface (s the depth times 1 - 1 / ior) in a pattern: an octave of
// wavenumber k and slope sigma folds its light about 1 / (k sigma) under the surface (s k sigma is 1), and past that
// crosses into a web of folds much finer than it is, with several points of the surface lighting each point of the
// floor: solving for one of them lands on a different one from pixel to pixel, which is grain, or holds on to one
// across a cusp, which draws glassy loops. That light is spread about evenly, so the octave is left out, faded from
// half way to its fold to one and a half times as far, the same everywhere: deciding it pixel by pixel from the
// curvature there left flat blobs beside detail. What is left is the soft network of the longer ripples
static const float2 CAUSTIC_FOCUS_FADE = float2(0.5, 1.5);
MediumRipples medium_ripples_for_caustic(MediumRipples r, float s) {
	for (int o = 0; o < MEDIUM_RIPPLE_OCTAVES; o++) {
		float variance = medium_ripple_octave(r, o);
		if (variance <= 0.0) continue;
		float k = 6.2831853 / (MEDIUM_RIPPLE_LONGEST * exp2(-float(o)) * 0.70711);
		float focus = s * k * sqrt(variance);
		float keep = smoothstep(CAUSTIC_FOCUS_FADE.y, CAUSTIC_FOCUS_FADE.x, focus);
		medium_ripple_set_octave(r, o, variance * keep * keep);
	}

	r.finer = 0.0;
	return r;
}

// draws the ripples r holds at p: their height, slope and, with want_hess, second derivatives. Each texture is read
// turned to the wind twice, the second turned a little further and shifted, and the two are blended by a slow noise
// keeping their variance, so that no tile repeats. Returns the slope variance of the octaves finer than the footprint
// resolves and of those finer than all of them
float medium_ripple_field(MediumRipples r, float2 p, float footprint, bool want_hess, out float height, out float2 grad, inout float3 hess) {
	height = 0.0;
	grad = float2(0.0);
	float lost = r.finer;

	if ($B.ripple_tex[0] < 0) {
		return lost + dot(r.low, float4(1.0)) + dot(r.high, float4(1.0));
	}

	p -= r.flow * $B.time;
	float2 axes[2];
	axes[0] = r.wind;
	axes[1] = float2(r.wind.x * 0.9 - r.wind.y * 0.43589, r.wind.y * 0.9 + r.wind.x * 0.43589);

	for (int c = 0; c < MEDIUM_RIPPLE_CASCADES; c++) {
		float longest = MEDIUM_RIPPLE_LONGEST * exp2(-2.0 * float(c));
		float va = medium_ripple_octave(r, c * 2);
		float vb = medium_ripple_octave(r, c * 2 + 1);
		float ra = medium_surface_resolve(longest * 0.70711, footprint);
		float rb = medium_surface_resolve(longest * 0.35355, footprint);
		lost += va * (1.0 - ra * ra) + vb * (1.0 - rb * rb);
		float wa = sqrt(va) * ra;
		float wb = sqrt(vb) * rb;
		if (wa + wb <= 0.0) continue;
		float tile = MEDIUM_RIPPLE_TILE[c];
		float blend = medium_noise(p / (tile * 1.9) + float2(float(c) * 5.3, float(c) * 1.7)) * 1.5707963;

		for (int s = 0; s < 2; s++) {
			float weight = s == 0 ? cos(blend) : sin(blend);
			if (weight < 1e-3) continue;
			float2 axis = axes[s];
			float2 local = float2(dot(p, axis), dot(p, float2(-axis.y, axis.x)));
			float2 uv = local / tile + (s == 0 ? float2(0.0) : float2(0.37, 0.71)) + MEDIUM_RIPPLE_HALF_TEXEL;
			float4 t0 = TEXTURE($B.ripple_tex[c * 3]).SampleLevel(uv, 0.0);
			float4 t1 = TEXTURE($B.ripple_tex[c * 3 + 1]).SampleLevel(uv, 0.0);
			height += weight * (wa * t0.x + wb * t0.y);
			float2 slope = (wa * t0.zw + wb * t1.xy) * weight;
			grad += float2(axis.x * slope.x - axis.y * slope.y, axis.y * slope.x + axis.x * slope.y);

			if (want_hess) {
				float4 t2 = TEXTURE($B.ripple_tex[c * 3 + 2]).SampleLevel(uv, 0.0);
				float xx = (wa * t1.z + wb * t2.y) * weight;
				float zz = (wa * t1.w + wb * t2.z) * weight;
				float xz = (wa * t2.x + wb * t2.w) * weight;
				float cs = axis.x;
				float sn = axis.y;
				hess += float3(cs * cs * xx - 2.0 * cs * sn * xz + sn * sn * zz, sn * sn * xx + 2.0 * cs * sn * xz + cs * cs * zz, cs * sn * (xx - zz) + (cs * cs - sn * sn) * xz);
			}
		}
	}

	return lost;
}

// the height of the ripples alone, as medium_ripple_field draws it, for finding the surface: only the heights' texture
float medium_ripple_height(MediumRipples r, float2 p, float footprint) {
	if ($B.ripple_tex[0] < 0) return 0.0;

	float height = 0.0;
	p -= r.flow * $B.time;
	float2 axes[2];
	axes[0] = r.wind;
	axes[1] = float2(r.wind.x * 0.9 - r.wind.y * 0.43589, r.wind.y * 0.9 + r.wind.x * 0.43589);

	for (int c = 0; c < MEDIUM_RIPPLE_CASCADES; c++) {
		float longest = MEDIUM_RIPPLE_LONGEST * exp2(-2.0 * float(c));
		float wa = sqrt(medium_ripple_octave(r, c * 2)) * medium_surface_resolve(longest * 0.70711, footprint);
		float wb = sqrt(medium_ripple_octave(r, c * 2 + 1)) * medium_surface_resolve(longest * 0.35355, footprint);
		if (wa + wb <= 0.0) continue;
		float tile = MEDIUM_RIPPLE_TILE[c];
		float blend = medium_noise(p / (tile * 1.9) + float2(float(c) * 5.3, float(c) * 1.7)) * 1.5707963;

		for (int s = 0; s < 2; s++) {
			float weight = s == 0 ? cos(blend) : sin(blend);
			if (weight < 1e-3) continue;
			float2 axis = axes[s];
			float2 local = float2(dot(p, axis), dot(p, float2(-axis.y, axis.x)));
			float2 uv = local / tile + (s == 0 ? float2(0.0) : float2(0.37, 0.71)) + MEDIUM_RIPPLE_HALF_TEXEL;
			float4 t0 = TEXTURE($B.ripple_tex[c * 3]).SampleLevel(uv, 0.0);
			height += weight * (wa * t0.x + wb * t0.y);
		}
	}

	return height;
}

// the waves of a medium body's surface (a material's): waves.x high and waves.y long, four octaves of them down from
// there at the same steepness, along the wind
float medium_surface_gradient(float4 waves, float2 flow, float2 world_xz, float footprint, out float2 grad, inout float3 hess) {
	grad = float2(0.0);
	if (waves.x <= 0.0) return 0.0;
	float slope = waves.x * 0.25 / waves.y;
	float variance = 2.72 * slope * slope;
	float top = log2(min(waves.y, MEDIUM_RIPPLE_LONGEST));
	MediumRipples r = medium_ripples_none(medium_mean_wind_dir(), flow);

	for (int o = 0; o < MEDIUM_RIPPLE_OCTAVES; o++) {
		float high = log2(MEDIUM_RIPPLE_LONGEST) - float(o);
		medium_ripple_set_octave(r, o, variance * medium_overlap(high - 1.0, high, top - 4.0, top));
	}

	float height;
	return medium_ripple_field(r, world_xz, footprint, true, height, grad, hess);
}

// the ripples the world's wind raises on a water volume (see medium_surface_volume_ripples)
float medium_surface_wind_ripples(float scale, float wavelength, float2 flow, float2 world_xz, float footprint, out float2 grad, inout float3 hess) {
	float height;
	return medium_ripple_field(medium_surface_volume_ripples(scale, wavelength, flow, world_xz), world_xz, footprint, true, height, grad, hess);
}
#endif
]=]
			):gsub("%$B", block_name)
		)
end

function medium_surface.GetCausticGLSL(block_name, options)
	return (
		[=[float3 NAME(PARAMS, float3 world_pos, float footprint, int newton_steps, float fade, bool detail, float depth, float3 sun_dir, float ior, float abbe, float caustics) {
	float blur = clamp(smoothstep(4.0 * fade * $B.view_scale, 30.0 * fade * $B.view_scale, depth) + smoothstep(0.3 * $B.view_scale, 2.0 * $B.view_scale, footprint), 0.0, 1.0);

	if (blur >= 1.0) return float3(1.0);

	if (blur >= 0.5) {
		newton_steps = 0;
		detail = false;
	}

	float3 s = depth * (1.0 - 1.0 / screen_refraction_dispersed_ior(ior, abbe));
	float2 target = world_pos.xz - sun_dir.xz * (depth / max(-sun_dir.y, 0.05));
	float2 xz = target;
	float filter_size = max(footprint, depth * 0.012);
	float2 grad;
	float3 hess;
	bool refiltered = false;

	for (int i = 0; i < newton_steps + 1; i++) {
		grad = float2(0.0);
		hess = float3(0.0);
		GRADIENT

		float focus = max(abs(s.g * hess.x), abs(s.g * hess.y));

		// past a focus the pattern is too fine for the footprint: refiltered by how far past, decided per pixel, unless the
		// gradient left the octaves that focus too far up out already (REFILTER false), which the same everywhere has no
		// seams between pixels that refilter and those that do not
		if (REFILTER && i == 0 && !refiltered && focus > 1.0) {
			refiltered = true;
			filter_size *= min(focus, 8.0);
			i--;
			continue;
		}

		if (i == newton_steps) break;

		float2 residual = xz + s.g * grad - target;
		float a = 1.0 + s.g * hess.x;
		float d = 1.0 + s.g * hess.y;
		float b = s.g * hess.z;
		float det = a * d - b * b;
		det = abs(det) < 0.15 ? (det < 0.0 ? -0.15 : 0.15) : det;
		float2 step = float2(d * residual.x - b * residual.y, a * residual.y - b * residual.x) / det;
		float max_step = depth * 0.15 + filter_size;
		xz -= step * min(1.0, max_step / max(length(step), 1e-5));
	}

	float3 jacobian = (1.0 + s * hess.x) * (1.0 + s * hess.y) - s * s * hess.z * hess.z;
	float3 intensity = 1.0 / sqrt(jacobian * jacobian + 0.0144);
	return lerp(float3(1.0), lerp(intensity, float3(1.0), blur), clamp(caustics, 0.0, 1.0));
}]=]
	):gsub("%$B", block_name):gsub("NAME", options.name):gsub("PARAMS", options.params):gsub("GRADIENT", options.gradient):gsub("REFILTER", options.refilter or "true")
end

return medium_surface
