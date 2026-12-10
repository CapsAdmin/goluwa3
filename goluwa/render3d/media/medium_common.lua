local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local medium_common = {}
medium_common.assumed_thickness = 0
medium_common.base_height = -1e9
medium_common.thickness_per_height = 0
medium_common.cover_slope = 0
medium_common.porosity_low = 0.1
medium_common.porosity_high = 1.0
medium_common.local_thickness = true

function medium_common.GetGLSL()
	return glsl_common.GetPhaseGLSL() .. [[
	#ifndef MEDIUM_COMMON
	#define MEDIUM_COMMON
	#define MEDIUM_MAX_PATH 60.0
	#define MEDIUM_VIEW_DEPTH_CAP 20.0
	#define MEDIUM_EXPOSURE_RANGE 4.0
	#define MEDIUM_PANE_PATH 0.05
	#define MEDIUM_SOLID_PATH 0.5
	#define MEDIUM_WALL_REACH 0.05
	#define MEDIUM_BOUNCE_SHARE 0.6
	#define MEDIUM_TRANSMIT_SHARE 1.0
	#define MEDIUM_SCATTER_ORDERS 5
	#define MEDIUM_ORDER_EXTINCTION 0.3
	#define MEDIUM_ORDER_SCATTERING 0.55

	float3 optical_transmittance(float3 extinction, float path) {
		return exp(-extinction * path);
	}

	float medium_molecular_phase(float mu) {
		return (1.0 + 0.835 * mu * mu) / (4.0 * PI * (1.0 + 0.835 / 3.0));
	}

	float3 medium_scatter_phase(float3 molecular, float3 particles, float g, float mu) {
		return molecular * medium_molecular_phase(mu) + particles * phase_henyey_greenstein(mu, g);
	}

	float3 medium_multiple_scattering(float3 optical_depth, float mu, float forward_g, float back_g, float back_share, float multiple) {
		float3 sum = float3(0.0);
		float a = 1.0;
		float b = 1.0;
		float c = 1.0;

		for (int order = 0; order < MEDIUM_SCATTER_ORDERS; order++) {
			float phase = lerp(phase_henyey_greenstein(mu, forward_g * c), phase_henyey_greenstein(mu, back_g * c), back_share);
			sum += (order == 0 ? 1.0 : b * multiple) * phase * exp(-optical_depth * a);
			a *= MEDIUM_ORDER_EXTINCTION;
			b *= MEDIUM_ORDER_SCATTERING;
			c *= 0.5;
		}

		return sum;
	}

	float medium_refracted_cosine(float cos_incident, float ior) {
		return sqrt(max(1.0 - (1.0 - cos_incident * cos_incident) / (ior * ior), 1e-4));
	}

	float3 medium_scattering_at(float3 base, float3 porous, float porosity) {
		return base + porous * porosity * porosity;
	}

	float medium_scatter_probability(float3 scattering, float thickness) {
		return 1.0 - exp(-dot(scattering, float3(1.0 / 3.0)) * thickness);
	}

	float medium_reduced_scattering(float3 scattering, float g) {
		return dot(scattering, float3(1.0 / 3.0)) * (1.0 - g);
	}

	float3 medium_transmittance(float3 absorption, float3 scattering, float g, float path) {
		return optical_transmittance(absorption + scattering * (1.0 - g), path);
	}

	float3 medium_body_reflectance(float3 absorption, float3 scattering, float g) {
		float3 reduced = scattering * (1.0 - g);
		float3 albedo = reduced / max(reduced + absorption, float3(1e-6));
		float3 s = sqrt(max(1.0 - albedo, float3(0.0)));
		return (1.0 - s) * (1.0 - 0.139 * s) / (1.0 + 1.17 * s);
	}

	float3 medium_scatter_color(float3 absorption, float3 scattering, float g, float thickness) {
		float depth = min(thickness, MEDIUM_VIEW_DEPTH_CAP);
		return lerp(optical_transmittance(absorption, depth), medium_body_reflectance(absorption, scattering, g), medium_scatter_probability(scattering, depth));
	}

	float3 exponential_layer_transmittance(float altitude, float sun_up, float extinction, float precipitation_extinction, float scale_height, float start, float top, float3 tint) {
		if (altitude >= top) return float3(1.0);

		altitude = max(altitude, 0.0);
		float below_start = max(start - altitude, 0.0);
		float above_start = max(altitude - start, 0.0);
		float fog_depth = extinction * (below_start + scale_height * (exp(-above_start / scale_height) - exp(-(top - start) / scale_height)));
		float precipitation_depth = precipitation_extinction * (top - altitude);
		return exp(-(fog_depth * tint + precipitation_depth) / max(sun_up, 0.05));
	}

	bool medium_box_intersect(float4x4 to_local, float3 box_min, float3 box_max, float3 ray_origin, float3 ray_dir, out float t_entry, out float t_exit) {
		float3 origin = (mul(float4(ray_origin, 1.0), to_local)).xyz;
		float3 dir = (mul(float4(ray_dir, 0.0), to_local)).xyz;
		dir = select((abs(dir) < float3(1e-7)), float3(1e-7), dir);
		float3 inv = 1.0 / dir;
		float3 ta = (box_min - origin) * inv;
		float3 tb = (box_max - origin) * inv;
		t_entry = max(max(min(ta, tb).x, min(ta, tb).y), min(ta, tb).z);
		t_exit = min(min(max(ta, tb).x, max(ta, tb).y), max(ta, tb).z);
		return t_exit > max(t_entry, 0.0);
	}

	bool medium_volume_intersect(float4x4 to_local, float3 shape, float top_offset, float3 ray_origin, float3 ray_dir, out float t_entry, out float t_exit, out bool top) {
		float3 local_dir = (mul(float4(ray_dir, 0.0), to_local)).xyz;
		bool hit = medium_box_intersect(to_local, float3(-shape.x, -shape.y, -shape.z), float3(shape.x, top_offset, shape.z), ray_origin, ray_dir, t_entry, t_exit);
		float3 local_origin = (mul(float4(ray_origin, 1.0), to_local)).xyz;
		top = local_dir.y < 0.0 && abs(t_entry - (top_offset - local_origin.y) / local_dir.y) < 1e-4;
		return hit;
	}
	#endif
]]
end

function medium_common.GetShaftGLSL(options)
	return "float3 " .. options.name .. "(" .. options.params .. [[, float3 shaft_origin, float3 shaft_dir, float shaft_length, int shaft_samples, float shaft_jitter, float3 shaft_attenuation) {
		float3 shaft_sum = float3(0.0);

		for (int i = 0; i < shaft_samples; i++) {
			float f0 = float(i) / float(shaft_samples);
			float f1 = float(i + 1) / float(shaft_samples);
			float f = (float(i) + shaft_jitter) / float(shaft_samples);
			float s = shaft_length * f * f;
			float3 p = shaft_origin + shaft_dir * s;
			shaft_sum += (]] .. options.sample .. [[) * exp(-shaft_attenuation * s) * (shaft_length * (f1 * f1 - f0 * f0));
		}

		return shaft_sum;
	}
	]]
end

return medium_common
