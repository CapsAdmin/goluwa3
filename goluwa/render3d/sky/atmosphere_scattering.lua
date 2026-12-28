local ffi = require("ffi")
local Texture = import("goluwa/render/texture.lua")
local scattering = {}
scattering.RADIUS_COUNT = 32
scattering.ELEVATION_COUNT = 32
scattering.SUN_COUNT = 32
scattering.AZIMUTH_COUNT = 16
scattering.RADIUS_POWER = 3
scattering.ORDERS = 16
scattering.WIDTH = scattering.SUN_COUNT * scattering.AZIMUTH_COUNT
scattering.HEIGHT = scattering.RADIUS_COUNT * scattering.ELEVATION_COUNT * 2
local IRRADIANCE_SIZE = 64
local Constants = ffi.typeof([[struct {
	float shape[4];
	float extinction;
	float species;
	int order;
	int tables[5];
}]])
local DECLARATIONS = [[
	struct ScatteringConstants {
		float4 shape;
		float extinction;
		float species;
		int order;
		int tables[5];
	};
[vk::push_constant] ConstantBuffer<ScatteringConstants, Std430DataLayout> sc_pc;
]]
scattering.LOOKUP_GLSL = [[
	static const int SC_R = ]] .. scattering.RADIUS_COUNT .. [[;
	static const int SC_V = ]] .. scattering.ELEVATION_COUNT .. [[;
	static const int SC_S = ]] .. scattering.SUN_COUNT .. [[;
	static const int SC_A = ]] .. scattering.AZIMUTH_COUNT .. [[;
	static const float SC_W = float(SC_S * SC_A);
	static const float SC_H = float(SC_R * SC_V * 2);
	static const float SC_MU_S_MIN = -0.2;
	static const float SC_RADIUS_POWER = ]] .. scattering.RADIUS_POWER .. [[;

	float sc_horizon(float r) {
		return -acos(clamp(PLANET_RADIUS / max(r, PLANET_RADIUS), 0.0, 1.0));
	}

	float3 sc_fetch(int table, float sun_index, float radius_index, float x, float y) {
		float2 uv = float2((sun_index * float(SC_A) + x) / SC_W, (radius_index * 2.0 * float(SC_V) + y) / SC_H);
		return TEXTURE(table).SampleLevel(uv, 0.0).rgb;
	}

	void sc_ambient(int table, float r, float mu_s, out float3 mean_radiance, out float3 irradiance) {
		float fr = pow(clamp((r - PLANET_RADIUS) / (ATMOSPHERE_RADIUS - PLANET_RADIUS), 0.0, 1.0), 1.0 / SC_RADIUS_POWER) * float(SC_R - 1);
		float v = (fr + 0.5) / float(SC_R);
		float fs = clamp((mu_s - SC_MU_S_MIN) / (1.0 - SC_MU_S_MIN), 0.0, 1.0) * float(SC_S - 1);
		float fade = smoothstep(SC_MU_S_MIN - 0.05, SC_MU_S_MIN, mu_s);
		float is0 = min(floor(fs), float(SC_S - 2));
		float ws = fs - is0;
		const float3 FLOOR = float3(1e-9);
		float3 mean_0 = max(TEXTURE(table).SampleLevel(float2((is0 + 0.5) / float(2 * SC_S), v), 0.0).rgb, FLOOR);
		float3 mean_1 = max(TEXTURE(table).SampleLevel(float2((is0 + 1.5) / float(2 * SC_S), v), 0.0).rgb, FLOOR);
		float3 irradiance_0 = max(TEXTURE(table).SampleLevel(float2((is0 + float(SC_S) + 0.5) / float(2 * SC_S), v), 0.0).rgb, FLOOR);
		float3 irradiance_1 = max(TEXTURE(table).SampleLevel(float2((is0 + float(SC_S) + 1.5) / float(2 * SC_S), v), 0.0).rgb, FLOOR);
		mean_radiance = exp(lerp(log(mean_0), log(mean_1), ws)) * fade;
		irradiance = exp(lerp(log(irradiance_0), log(irradiance_1), ws)) * fade;
	}

	// elevation_jitter in table rows (within -0.5..0.5) box filters the elevation interpolation over frames, which hides the creases between rows on large smooth areas
	float3 sc_lookup_jittered(int table, float r, float mu, float mu_s, float nu, float elevation_jitter) {
		float fr = pow(clamp((r - PLANET_RADIUS) / (ATMOSPHERE_RADIUS - PLANET_RADIUS), 0.0, 1.0), 1.0 / SC_RADIUS_POWER) * float(SC_R - 1);
		float ir0 = min(floor(fr), float(SC_R - 2));
		float wr = fr - ir0;
		float e0 = sc_horizon(r);
		float e = asin(clamp(mu, -1.0, 1.0));
		bool upper = e >= e0;
		float t = upper ?
			sqrt(clamp((e - e0) / (0.5 * PI - e0), 0.0, 1.0)) :
			sqrt(clamp((e0 - e) / (0.5 * PI + e0), 0.0, 1.0));
		float y = clamp(t * float(SC_V) + elevation_jitter, 0.5, float(SC_V) - 0.5) + (upper ? float(SC_V) : 0.0);
		float fs = clamp((mu_s - SC_MU_S_MIN) / (1.0 - SC_MU_S_MIN), 0.0, 1.0) * float(SC_S - 1);
		float is0 = min(floor(fs), float(SC_S - 2));
		float ws = fs - is0;
		float cs = sqrt(max(1.0 - mu_s * mu_s, 0.0));
		float cv = sqrt(max(1.0 - mu * mu, 0.0));
		float cos_phi = cs * cv > 1e-5 ? clamp((nu - mu * mu_s) / (cs * cv), -1.0, 1.0) : 1.0;
		float x = 0.5 + acos(cos_phi) / PI * float(SC_A - 1);
		float3 a = lerp(sc_fetch(table, is0, ir0, x, y), sc_fetch(table, is0 + 1.0, ir0, x, y), ws);
		float3 b = lerp(sc_fetch(table, is0, ir0 + 1.0, x, y), sc_fetch(table, is0 + 1.0, ir0 + 1.0, x, y), ws);
		return lerp(a, b, wr) * smoothstep(SC_MU_S_MIN - 0.05, SC_MU_S_MIN, mu_s);
	}

	float3 sc_lookup(int table, float r, float mu, float mu_s, float nu) {
		return sc_lookup_jittered(table, r, mu, mu_s, nu, 0.0);
	}
]]
local PASSES_GLSL = [[
	#define SC_T1 sc_pc.tables[1]
	#define SC_T2 sc_pc.tables[2]
	#define SC_T3 sc_pc.tables[3]
	#define SC_T4 sc_pc.tables[4]
	static const int SC_STEPS = 128;
	static const int SC_THETA = 16;
	static const int SC_PSI = 32;
	static const int SC_IRRADIANCE_SIZE = ]] .. IRRADIANCE_SIZE .. [[;

	void sc_decode(float2 uv, out float3 p, out float3 view, out float3 sun) {
		int2 px = clamp(int2(floor(uv * float2(SC_W, SC_H))), int2(0), int2(int(SC_W) - 1, int(SC_H) - 1));
		int is = px.x / SC_A;
		int ia = px.x - is * SC_A;
		int ir = px.y / (2 * SC_V);
		int iv = px.y - ir * 2 * SC_V;
		float r = PLANET_RADIUS + (ATMOSPHERE_RADIUS - PLANET_RADIUS) * pow(float(ir) / float(SC_R - 1), SC_RADIUS_POWER);
		float mu_s = SC_MU_S_MIN + (1.0 - SC_MU_S_MIN) * float(is) / float(SC_S - 1);
		float phi = PI * float(ia) / float(SC_A - 1);
		bool upper = iv >= SC_V;
		float t = (float(iv - (upper ? SC_V : 0)) + 0.5) / float(SC_V);
		float e0 = sc_horizon(r);
		float e = upper ? e0 + (0.5 * PI - e0) * t * t : e0 - (0.5 * PI + e0) * t * t;
		p = float3(0.0, r, 0.0);
		sun = float3(sqrt(max(1.0 - mu_s * mu_s, 0.0)), mu_s, 0.0);
		view = float3(cos(e) * cos(phi), sin(e), cos(e) * sin(phi));
	}

	float3 sc_path_transmittance(float3 o, float3 dir, float path_length) {
		float rayleigh_od = 0.0;
		float mie_od = 0.0;
		float ozone_od = 0.0;
		float step_size = path_length / 12.0;

		for (int i = 0; i < 12; i++) {
			float3 q = o + dir * (step_size * (float(i) + 0.5));
			rayleigh_od += rayleigh_density(q) * step_size;
			mie_od += mie_density(q) * step_size;
			ozone_od += ozone_density(q) * step_size;
		}

		return exp(-compute_view_tau(rayleigh_od, mie_od, ozone_od));
	}

	float sc_irradiance_x(float mu_s) {
		return (clamp((mu_s - SC_MU_S_MIN) / (1.0 - SC_MU_S_MIN), 0.0, 1.0) * float(SC_IRRADIANCE_SIZE - 1) + 0.5) / float(SC_IRRADIANCE_SIZE);
	}
]]
local SINGLE_GLSL = [[
	float4 shade(float2 uv, float3 _cube_dir) {
		float3 p0;
		float3 view;
		float3 sun;
		sc_decode(uv, p0, view, sun);
		float t_near;
		float t_far;
		bool hits_ground;

		if (!get_atmosphere_segment(p0, view, t_near, t_far, hits_ground)) return float4(0.0);

		float segment = t_far - t_near;
		float rayleigh_od = 0.0;
		float mie_od = 0.0;
		float ozone_od = 0.0;
		float3 total = float3(0.0);

		for (int i = 0; i < SC_STEPS; i++) {
			float s0 = float(i) / float(SC_STEPS);
			float s1 = float(i + 1) / float(SC_STEPS);
			float t0 = t_near + get_march_distance(s0, segment);
			float step_size = get_march_distance(s1, segment) - get_march_distance(s0, segment);
			float3 q = p0 + view * (t0 + 0.5 * step_size);
			float density_r = rayleigh_density(q);
			float density_m = mie_density(q);
			rayleigh_od += density_r * step_size;
			mie_od += density_m * step_size;
			ozone_od += ozone_density(q) * step_size;
			float3 view_t = exp(-compute_view_tau(rayleigh_od, mie_od, ozone_od));
			float3 beta = sc_pc.species < 0.5 ? RAYLEIGH_BETA * density_r : MIE_BETA * density_m;
			total += beta * sample_transmittance_lut(q, sun) * view_t * step_size;
		}

		return float4(total, 1.0);
	}
]]
local DENSITY_GLSL = [[
	float4 shade(float2 uv, float3 _cube_dir) {
		float3 p;
		float3 view;
		float3 sun;
		sc_decode(uv, p, view, sun);
		float r = p.y;
		float density_r = rayleigh_density(p);
		float density_m = mie_density(p);
		float3 total = float3(0.0);

		for (int i = 0; i < SC_THETA; i++) {
			float cos_t = 1.0 - 2.0 * (float(i) + 0.5) / float(SC_THETA);
			float sin_t = sqrt(max(1.0 - cos_t * cos_t, 0.0));

			for (int j = 0; j < SC_PSI; j++) {
				float psi = 2.0 * PI * (float(j) + 0.5) / float(SC_PSI);
				float3 wi = float3(sin_t * cos(psi), cos_t, sin_t * sin(psi));
				float nu_i = dot(wi, sun);
				float3 radiance;

				if (sc_pc.order == 2) {
					radiance = sc_lookup(SC_T1, r, wi.y, sun.y, nu_i) * phase_rayleigh(nu_i) + sc_lookup(SC_T2, r, wi.y, sun.y, nu_i) * mie_phase(nu_i);
				} else {
					radiance = sc_lookup(SC_T3, r, wi.y, sun.y, nu_i);
				}

				float2 ground = ray_sphere_intersect(p, wi, PLANET_RADIUS);

				if (ground.x > -1e-3 && ground.y > 1e-6) {
					float d = max(ground.x, 0.0);
					float3 g = p + wi * d;
					float mu_sg = dot(normalize(g), sun);
					float3 irradiance;

					if (sc_pc.order == 2) {
						irradiance = sample_transmittance_lut(g, sun) * max(mu_sg, 0.0);
					} else {
						irradiance = TEXTURE(SC_T4).SampleLevel(float2(sc_irradiance_x(mu_sg), 0.5), 0.0).rgb;
					}

					radiance += sc_path_transmittance(p, wi, d) * GROUND_ALBEDO / PI * irradiance;
				}

				float nu_o = dot(wi, view);
				total += radiance * (density_r * RAYLEIGH_BETA * phase_rayleigh(nu_o) + density_m * MIE_BETA * mie_phase(nu_o));
			}
		}

		return float4(total * (4.0 * PI / float(SC_THETA * SC_PSI)), 1.0);
	}
]]
local MULTI_GLSL = [[
	float4 shade(float2 uv, float3 _cube_dir) {
		float3 p0;
		float3 view;
		float3 sun;
		sc_decode(uv, p0, view, sun);
		float t_near;
		float t_far;
		bool hits_ground;

		if (!get_atmosphere_segment(p0, view, t_near, t_far, hits_ground)) return float4(0.0);

		float segment = t_far - t_near;
		float nu = dot(view, sun);
		float rayleigh_od = 0.0;
		float mie_od = 0.0;
		float ozone_od = 0.0;
		float3 total = float3(0.0);

		for (int i = 0; i < SC_STEPS; i++) {
			float s0 = float(i) / float(SC_STEPS);
			float s1 = float(i + 1) / float(SC_STEPS);
			float t0 = t_near + get_march_distance(s0, segment);
			float step_size = get_march_distance(s1, segment) - get_march_distance(s0, segment);
			float3 q = p0 + view * (t0 + 0.5 * step_size);
			rayleigh_od += rayleigh_density(q) * step_size;
			mie_od += mie_density(q) * step_size;
			ozone_od += ozone_density(q) * step_size;
			float rq = length(q);
			float3 up = q / rq;
			float3 density = sc_lookup(SC_T1, rq, dot(up, view), dot(up, sun), nu);
			total += density * exp(-compute_view_tau(rayleigh_od, mie_od, ozone_od)) * step_size;
		}

		return float4(total, 1.0);
	}
]]
local IRRADIANCE_GLSL = [[
	float4 shade(float2 uv, float3 _cube_dir) {
		float mu_s = SC_MU_S_MIN + (1.0 - SC_MU_S_MIN) * floor(uv.x * float(SC_IRRADIANCE_SIZE)) / float(SC_IRRADIANCE_SIZE - 1);
		float3 sun = float3(sqrt(max(1.0 - mu_s * mu_s, 0.0)), mu_s, 0.0);
		float3 total = float3(0.0);

		for (int i = 0; i < SC_THETA; i++) {
			float cos_t = (float(i) + 0.5) / float(SC_THETA);
			float sin_t = sqrt(max(1.0 - cos_t * cos_t, 0.0));

			for (int j = 0; j < SC_PSI; j++) {
				float psi = 2.0 * PI * (float(j) + 0.5) / float(SC_PSI);
				float3 wi = float3(sin_t * cos(psi), cos_t, sin_t * sin(psi));
				float nu = dot(wi, sun);
				float3 radiance;

				if (sc_pc.order == 1) {
					radiance = sc_lookup(SC_T1, PLANET_RADIUS, wi.y, mu_s, nu) * phase_rayleigh(nu) + sc_lookup(SC_T2, PLANET_RADIUS, wi.y, mu_s, nu) * mie_phase(nu);
				} else {
					radiance = sc_lookup(SC_T3, PLANET_RADIUS, wi.y, mu_s, nu);
				}

				total += radiance * cos_t;
			}
		}

		return float4(total * (2.0 * PI / float(SC_THETA * SC_PSI)), 1.0);
	}
]]
local AMBIENT_GLSL = [[
	float4 shade(float2 uv, float3 _cube_dir) {
		int2 px = clamp(int2(floor(uv * float2(float(2 * SC_S), float(SC_R)))), int2(0), int2(2 * SC_S - 1, SC_R - 1));
		bool irradiance = px.x >= SC_S;
		int is = px.x - (irradiance ? SC_S : 0);
		float mu_s = SC_MU_S_MIN + (1.0 - SC_MU_S_MIN) * float(is) / float(SC_S - 1);
		float r = PLANET_RADIUS + (ATMOSPHERE_RADIUS - PLANET_RADIUS) * pow(float(px.y) / float(SC_R - 1), SC_RADIUS_POWER);
		float3 sun = float3(sqrt(max(1.0 - mu_s * mu_s, 0.0)), mu_s, 0.0);
		float3 total = float3(0.0);

		for (int i = 0; i < SC_THETA; i++) {
			float cos_t = (float(i) + 0.5) / float(SC_THETA);
			float sin_t = sqrt(max(1.0 - cos_t * cos_t, 0.0));

			for (int j = 0; j < SC_PSI; j++) {
				float psi = 2.0 * PI * (float(j) + 0.5) / float(SC_PSI);
				float3 wi = float3(sin_t * cos(psi), cos_t, sin_t * sin(psi));
				float nu = dot(wi, sun);
				float3 radiance = sc_lookup(SC_T1, r, wi.y, mu_s, nu) * phase_rayleigh(nu) + sc_lookup(SC_T2, r, wi.y, mu_s, nu) * mie_phase(nu) + sc_lookup(SC_T3, r, wi.y, mu_s, nu);
				total += radiance * (irradiance ? cos_t : 1.0);
			}
		}

		return float4(total * (irradiance ? 2.0 * PI : 1.0) / float(SC_THETA * SC_PSI), 1.0);
	}
]]
local ZERO_GLSL = [[
	float4 shade(float2 uv, float3 _cube_dir) {
		return float4(0.0);
	}
]]
local ADD_GLSL = [[
	float4 shade(float2 uv, float3 _cube_dir) {
		return float4(TEXTURE(SC_T1).SampleLevel(uv, 0.0).rgb + TEXTURE(SC_T2).SampleLevel(uv, 0.0).rgb, 1.0);
	}
]]

-- 32 bits, as with the sun below the horizon the radiance per illuminance is under 1e-7, where half floats come in
-- steps of 6e-8 and the sky shows them as blocks
local function create_table(width, height)
	return Texture.New{
		width = width,
		height = height,
		format = "r32g32b32a32_sfloat",
		mip_map_levels = 1,
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
end

function scattering.Create(build_prelude, transmittance_texture, aerosol_extinction, aerosol_shape)
	local single_r = create_table(scattering.WIDTH, scattering.HEIGHT)
	local single_m = create_table(scattering.WIDTH, scattering.HEIGHT)
	local density = create_table(scattering.WIDTH, scattering.HEIGHT)
	local delta = create_table(scattering.WIDTH, scattering.HEIGHT)
	local total = create_table(scattering.WIDTH, scattering.HEIGHT)
	local total_next = create_table(scattering.WIDTH, scattering.HEIGHT)
	local source = create_table(scattering.WIDTH, scattering.HEIGHT)
	local source_next = create_table(scattering.WIDTH, scattering.HEIGHT)
	local defines = "#define ATMOSPHERE_LOG_MARCH 1\n#define ATMOSPHERE_TRANSMITTANCE_TEXTURE_INDEX sc_pc.tables[0]\n#define ATMOSPHERE_AEROSOL_EXTINCTION sc_pc.extinction\n#define ATMOSPHERE_AEROSOL_SHAPE sc_pc.shape\n"

	local function shade(tex, body, textures, order, species)
		tex:Shade(
			build_prelude(PASSES_GLSL .. body, defines),
			{
				textures = textures,
				custom_declarations = DECLARATIONS,
				push_constants = {
					size = ffi.sizeof(Constants),
					get_data = function(pipeline)
						local data = Constants{aerosol_shape, aerosol_extinction, species or 0, order or 0, {}}

						for i, texture in ipairs(textures) do
							data.tables[i - 1] = pipeline:GetTextureIndex(texture)
						end

						return data
					end,
				},
			}
		)
	end

	shade(single_r, SINGLE_GLSL, {transmittance_texture}, 0, 0)
	shade(single_m, SINGLE_GLSL, {transmittance_texture}, 0, 1)
	shade(total, ZERO_GLSL, {transmittance_texture})
	shade(source, ZERO_GLSL, {transmittance_texture})
	local irradiance = {}
	irradiance[1] = create_table(IRRADIANCE_SIZE, 1)
	shade(irradiance[1], IRRADIANCE_GLSL, {transmittance_texture, single_r, single_m}, 1)
	local previous = single_r

	for order = 2, scattering.ORDERS do
		shade(
			density,
			DENSITY_GLSL,
			{
				transmittance_texture,
				single_r,
				single_m,
				previous,
				irradiance[order - 2] or
				single_r,
			},
			order
		)
		shade(delta, MULTI_GLSL, {transmittance_texture, density}, order)
		shade(source_next, ADD_GLSL, {transmittance_texture, source, density}, 0)
		source, source_next = source_next, source
		shade(total_next, ADD_GLSL, {transmittance_texture, total, delta}, 0)
		total, total_next = total_next, total
		previous = delta

		if order + 2 <= scattering.ORDERS then
			irradiance[order] = create_table(IRRADIANCE_SIZE, 1)
			shade(
				irradiance[order],
				IRRADIANCE_GLSL,
				{transmittance_texture, single_r, single_m, delta},
				order
			)
		end
	end

	local ambient = create_table(2 * scattering.SUN_COUNT, scattering.RADIUS_COUNT)
	shade(ambient, AMBIENT_GLSL, {transmittance_texture, single_r, single_m, total}, 0)

	for _, tex in pairs(irradiance) do
		tex:Remove()
	end

	for _, tex in ipairs{single_r, single_m, density, delta, total_next, source_next} do
		tex:Remove()
	end

	return total, source, ambient
end

return scattering
