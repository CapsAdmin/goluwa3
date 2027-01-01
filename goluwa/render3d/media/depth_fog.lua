local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
-- the air and the ground fog in front of a point from its distance and height alone, for when the volumetric fog is off:
-- nothing is marched or shadowed, so there are no shafts and no glow around lamps
local depth_fog = {}

-- after atmosphere.GetAerialPerspectiveGLSLCode
function depth_fog.GetGLSL()
	return string.format(
			"static const float METERS_TO_KM = %.9f;\nstatic const float SEA_LEVEL_KM = %.9f;\n",
			atmosphere.METERS_TO_UNITS,
			atmosphere.SEA_LEVEL_HEIGHT
		) .. [[
		// in km over the planet, by the planet's curve instead of the length of the point, which floats round to half a meter
		float depth_fog_altitude(float3 world_km) {
			return world_km.y + SEA_LEVEL_KM + dot(world_km.xz, world_km.xz) / (2.0 * PLANET_RADIUS);
		}

		// the mean of exp(-altitude / scale) between two altitudes
		float depth_fog_mean_density(float a, float b, float scale) {
			float x = (b - a) / scale;
			float start = exp(-max(a, 0.0) / scale);
			return abs(x) < 1e-3 ? start : start * (1.0 - exp(-x)) / x;
		}

		// the ground fog under an altitude: even up to its start height, thinning out above it until its top
		float depth_fog_column(float altitude) {
			float above = clamp(altitude, GROUND_FOG_START_HEIGHT, GROUND_FOG_TOP_HEIGHT) - GROUND_FOG_START_HEIGHT;
			return min(altitude, GROUND_FOG_START_HEIGHT) + GROUND_FOG_SCALE_HEIGHT * (1.0 - exp(-above / GROUND_FOG_SCALE_HEIGHT));
		}

		// color with what stands in front of it along to_surface (meters). The sky holds its own air, so with is_sky only the
		// ground fog goes over it
		float3 get_depth_fog(float3 camera, float3 to_surface, bool is_sky, out float3 transmittance) {
			transmittance = float3(1.0);

			if (ATMOSPHERE_ENABLED == 0) return float3(0.0);

			float meters = length(to_surface);

			if (meters < 1e-3) return float3(0.0);

			float3 dir = to_surface / meters;
			float3 origin = get_atmosphere_camera_origin(camera);
			float3 from = camera * METERS_TO_KM;
			float reach = meters * METERS_TO_KM;
			float2 shell = ray_sphere_intersect(origin, dir, ATMOSPHERE_RADIUS);

			if (shell.y <= 0.0) return float3(0.0);

			float near = max(shell.x, 0.0);
			float far = min(reach, shell.y);

			if (far <= near) return float3(0.0);

			float a = depth_fog_altitude(from + dir * near);
			float b = depth_fog_altitude(from + dir * far);
			float3 scattered = float3(0.0);

			if (!is_sky) {
				float length_km = far - near;
				float3 tau = compute_view_tau(
					depth_fog_mean_density(a, b, RAYLEIGH_SCALE_HEIGHT) * length_km,
					(depth_fog_mean_density(a, b, MIE_SCALE_HEIGHT) + 0.07 * depth_fog_mean_density(a, b, 8.0)) * length_km,
					0.0
				);
				transmittance = exp(-tau);
				// the sky behind is the light of all the air in that direction, the surface has the share of it that is in front
				float3 sky_dir = get_sky_lookup_dir(dir, origin, ATMOSPHERE_SKY_SUN_DIRECTION);
				float to_space = 1.0 / (max(dot(sky_dir, normalize(origin)), 0.0) + 0.03);
				float3 all_tau = compute_view_tau(
					exp(-max(a, 0.0) / RAYLEIGH_SCALE_HEIGHT) * RAYLEIGH_SCALE_HEIGHT * to_space,
					(exp(-max(a, 0.0) / MIE_SCALE_HEIGHT) * MIE_SCALE_HEIGHT + 0.07 * exp(-max(a, 0.0) / 8.0) * 8.0) * to_space,
					0.0
				);
				float3 share = min((1.0 - transmittance) / max(1.0 - exp(-all_tau), float3(1e-4)), float3(1.0));
				scattered = sample_sky_view_lut_from_origin(sky_dir, origin).rgb * get_skybox_feel(dir, camera) * share;
			}

			float fog_near;
			float fog_length;

			if (!get_ground_fog_segment_with_ground_clip(origin, dir, is_sky ? 0.0 : reach, is_sky, fog_near, fog_length)) return scattered;

			float c = depth_fog_altitude(from + dir * fog_near);
			float d = depth_fog_altitude(from + dir * (fog_near + fog_length));
			float density = abs(d - c) < 1e-5 ? depth_fog_column(c + 1e-3) - depth_fog_column(c) : (depth_fog_column(d) - depth_fog_column(c)) / (d - c);
			density *= abs(d - c) < 1e-5 ? 1e3 : 1.0;
			// lit as it is at its lower end, where most of it is
			float3 up = normalize(origin + dir * (c < d ? fog_near : fog_near + fog_length));
			float3 lit_point = up * (PLANET_RADIUS + clamp(min(c, d), 0.0, 0.5 * (GROUND_FOG_START_HEIGHT + GROUND_FOG_TOP_HEIGHT)));
			float rain = rain_extinction(lit_point);
			float3 fog_transmittance = exp(-(ATMOSPHERE_GROUND_FOG_EXTINCTION * max(density, 0.0) + rain) * fog_length * GROUND_FOG_TINT);
			bool day = ATMOSPHERE_SKY_SUN_DIRECTION.y > -0.1;
			float3 light_dir = day ? ATMOSPHERE_SKY_SUN_DIRECTION : ATMOSPHERE_MOON_DIRECTION;
			float illuminance = ATMOSPHERE_SUN_DISC_ILLUMINANCE * (day ? 1.0 : ATMOSPHERE_MOON_SKY_SCALE);
			float3 ambient = get_ground_fog_sky_ambient(origin) * (1.0 + get_ground_fog_sky_lean(origin, dir, 1.0));
			float3 light = get_ground_fog_lit_scatter(lit_point, ambient) + get_ground_fog_sun_scatter(lit_point, dir, light_dir, illuminance, rain_sun_depth(lit_point, light_dir));
			float3 source = light / max(ground_fog_extinction(lit_point) * GROUND_FOG_TINT, float3(1e-9));
			scattered = scattered * fog_transmittance + source * (1.0 - fog_transmittance);
			transmittance *= fog_transmittance;
			return scattered;
		}
	]]
end

return depth_fog
