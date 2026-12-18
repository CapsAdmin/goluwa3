local pvars = import("goluwa/cli/pvars.lua")
local water = import("goluwa/render3d/water/water.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local wind_field = import("goluwa/render3d/sky/wind_field.lua")
local medium_surface = {}
pvars.StartGroup("Water", "Surface ripples", {store = false})
local ripple_pairs = pvars.Setup2{
	key = "r_water_ripple_pairs",
	default = 6,
	min = 1,
	max = 6,
	integer = true,
	help = "pairs of ripple waves per octave in the small ripples on top of the wave textures, fewer is a more regular ripple pattern",
}
pvars.EndGroup()
medium_surface.OCTAVES = water.DETAIL_OCTAVES
-- the ripples hand their octaves around in a float4
assert(medium_surface.OCTAVES == 4)
medium_surface.block = {
	{"ripple_pairs", "int"},
	{"ripple_wind", "vec4"},
}

function medium_surface.WriteBlock(self, block)
	local wind = atmosphere.GetWind()
	block.ripple_pairs = ripple_pairs:Get()
	block.ripple_wind[0], block.ripple_wind[1], block.ripple_wind[2] = wind.x, wind.y, wind.z
	block.ripple_wind[3] = atmosphere.GetWindTime()
	return block
end

medium_surface.block.Write = medium_surface.WriteBlock

local function number(n)
	return string.format("%.9g", n):find("[%.e]") and
		string.format("%.9g", n) or
		string.format("%.1f", n)
end

function medium_surface.GetGLSL(block_name)
	return wind_field.GetGLSL() .. (
			(
				"static const float MEDIUM_SURFACE_GRAVITY = " .. water.GRAVITY .. ";\nstatic const int MEDIUM_SURFACE_OCTAVES = " .. medium_surface.OCTAVES .. [=[;
static const float MEDIUM_SURFACE_LIFETIME = 10.0;
static const float MEDIUM_SURFACE_UPWIND_SHARE = 0.5;
// of the ripples the wind raises, the share running against it
static const float MEDIUM_SURFACE_WIND_UPWIND_SHARE = 0.1;

float medium_hash(float2 p) {
	float3 p3 = frac(float3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return frac((p3.x + p3.y) * p3.z);
}

float medium_surface_resolve(float wavelength, float footprint) {
	float x = clamp(wavelength / max(footprint, 1e-6) * 0.5 - 1.0, 0.0, 1.0);
	return x * x * (3.0 - 2.0 * x);
}

float medium_surface_ripples(float2 p, float footprint, float2 wind, float2 flow, float4 octave_variance, float wavelength, float upwind_share, float lifetime, inout float2 grad, inout float3 hess) {
	float lost_variance = 0.0;
	float time = $B.time;
	float wind_angle = atan2(wind.y, wind.x);
	int PAIRS = $B.ripple_pairs;
	p -= flow * time;

	for (int o = 0; o < MEDIUM_SURFACE_OCTAVES; o++) {
		float slope_variance = octave_variance[o];

		for (int i = 0; i < PAIRS; i++) {
			float pair_seed = float(o * PAIRS + i);
			float length = wavelength * exp2(-(float(i) + medium_hash(float2(pair_seed, 1.7))) / float(PAIRS));
			float k = 6.28318530718 / length;
			float resolve = medium_surface_resolve(length, footprint);
			lost_variance += slope_variance / float(PAIRS) * (1.0 - resolve);

			if (resolve <= 0.0) continue;

			float amplitude = sqrt(2.0 * slope_variance / float(PAIRS)) / k * resolve;
			float omega = sqrt(MEDIUM_SURFACE_GRAVITY * k + 0.074e-3 * k * k * k);
			float life = lifetime * 6.28318530718 / omega;
			float age = time / life + medium_hash(float2(pair_seed, 3.1));

			for (int half_life = 0; half_life < 2; half_life++) {
				float u = age + float(half_life) * 0.5;
				float generation = floor(u);
				float seed = pair_seed * 2.0 + float(half_life) + generation * 97.0;
				float angle = wind_angle + (medium_hash(float2(seed, 5.3)) + medium_hash(float2(seed, 9.1)) - 1.0) * 2.0;
				if (medium_hash(float2(seed, 7.7)) < upwind_share) angle += 3.14159265359;
				float2 kv = float2(cos(angle), sin(angle)) * k;
				float phase = dot(kv, p) - omega * time + medium_hash(float2(seed, 13.9)) * 6.28318530718;
				float a = amplitude * sin(3.14159265359 * (u - generation));
				grad += kv * (a * cos(phase));
				hess -= float3(kv.x * kv.x, kv.y * kv.y, kv.x * kv.y) * (a * sin(phase));
			}
		}

		wavelength *= 0.5;
	}

	return lost_variance;
}

float medium_surface_gradient(float4 waves, float2 flow, float2 world_xz, float footprint, out float2 grad, inout float3 hess) {
	grad = float2(0.0);
	if (waves.x <= 0.0) return 0.0;
	float slope = waves.x * 0.25 / waves.y;

	return medium_surface_ripples(world_xz, footprint, float2(cos(waves.z), sin(waves.z)), flow, float4(2.72 * slope * slope), waves.y, MEDIUM_SURFACE_UPWIND_SHARE, MEDIUM_SURFACE_LIFETIME, grad, hess);
}

// water.GetRippleOctaveVariance
float medium_surface_octave_variance(float speed) {
	float onset = smoothstep(]=] .. number(water.RIPPLE_ONSET[1]) .. ", " .. number(water.RIPPLE_ONSET[2]) .. [=[, speed);
	float octaves = log2(max(0.876 * speed * speed, ]=] .. number(4 * water.RIPPLE_SHORTEST) .. [=[) / ]=] .. number(water.RIPPLE_SHORTEST) .. [=[);
	return onset * (0.003 + 0.00512 * speed) / octaves;
}

// water.GetRipplePeakVariance
float medium_surface_peak_variance(float speed, float wavelength, float saturated) {
	if (saturated <= 0.0) return 0.0;

	float g = MEDIUM_SURFACE_GRAVITY;
	float onset = smoothstep(]=] .. number(water.RIPPLE_ONSET[1]) .. ", " .. number(water.RIPPLE_ONSET[2]) .. [=[, speed);
	float peak = sqrt(g / (6.28318530718 * wavelength)) * speed / g;
	float fetch = pow(peak / ]=] .. number(water.FETCH_PEAK[1]) .. [=[, ]=] .. number(1 / water.FETCH_PEAK[2]) .. [=[);
	float energy = min(]=] .. number(water.FETCH_ENERGY) .. [=[ * fetch, ]=] .. number(water.FULLY_DEVELOPED_ENERGY) .. [=[) * pow(speed, 4.0) / (g * g) * onset;
	float k = 6.28318530718 / wavelength;
	return max(energy * k * k / ]=] .. number(water.OCTAVE_SQUARE_SHARE) .. [=[ - saturated * ]=] .. number(0.25 + 0.0625 + 0.015625) .. [=[, saturated);
}

// the ripples the world's wind raises on a water volume, wavelength the longest of them (from the volume's fetch) and
// scale how much of them it takes. They follow the wind here, its gusts and swirls: the short ones build up and die
// down within moments of it, the long ones take the wind over a longer while, so they follow its mean more. In light
// wind the gusts alone lift the water past the onset of ripples, in patches that drift downwind over still water
float medium_surface_wind_ripples(float scale, float wavelength, float2 flow, float2 world_xz, float footprint, out float2 grad, inout float3 hess) {
	grad = float2(0.0);
	float3 mean = $B.ripple_wind.xyz;
	float speed = length(mean.xz);

	if (scale <= 0.0 || speed <= 0.0) return 0.0;

	float local_speed = length(wind_at(float3(world_xz.x, 0.0, world_xz.y), mean, $B.ripple_wind.w).xz);
	const float4 RESPONSE = float4(0.35, 0.6, 0.85, 1.0);
	float4 variance;

	for (int o = 0; o < MEDIUM_SURFACE_OCTAVES; o++) {
		variance[o] = medium_surface_octave_variance(lerp(speed, local_speed, RESPONSE[o])) * scale;
	}

	// the longest are the fetch limited peak, steeper than the saturated slope
	float peak_speed = lerp(speed, local_speed, RESPONSE[0]);
	variance[0] = medium_surface_peak_variance(peak_speed, wavelength, medium_surface_octave_variance(peak_speed)) * scale;

	float lost = medium_surface_ripples(world_xz, footprint, mean.xz / speed, flow, variance, wavelength, MEDIUM_SURFACE_WIND_UPWIND_SHARE, MEDIUM_SURFACE_LIFETIME, grad, hess);
	// the octaves finer than the drawn ones, down to the capillary ripples, are roughness
	float finer = max(log2(wavelength * exp2(-float(MEDIUM_SURFACE_OCTAVES)) / ]=] .. number(water.RIPPLE_SHORTEST) .. [=[), 0.0);
	return lost + variance[MEDIUM_SURFACE_OCTAVES - 1] * finer;
}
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

		if (i == 0 && !refiltered && focus > 1.0) {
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
	):gsub("%$B", block_name):gsub("NAME", options.name):gsub("PARAMS", options.params):gsub("GRADIENT", options.gradient)
end

return medium_surface
