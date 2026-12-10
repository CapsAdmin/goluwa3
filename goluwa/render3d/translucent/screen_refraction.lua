local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local screen_refraction = {}
screen_refraction.WAVELENGTH_C = 0.6563
screen_refraction.WAVELENGTH_D = 0.5876
screen_refraction.WAVELENGTH_F = 0.4861
screen_refraction.WAVELENGTH_RGB = {0.61, 0.55, 0.465}

function screen_refraction.GetGLSL(block_name)
	return glsl_common.GetFresnelGLSL() .. [[

		float3 screen_refraction_dispersed_ior(float ior, float abbe) {
			if (abbe <= 0.0) return float3(ior);
			float b = (ior - 1.0) / abbe / (1.0 / (]] .. screen_refraction.WAVELENGTH_C .. [[ * ]] .. screen_refraction.WAVELENGTH_C .. [[) - 1.0 / (]] .. screen_refraction.WAVELENGTH_F .. [[ * ]] .. screen_refraction.WAVELENGTH_F .. [[));
			float a = ior - b / (]] .. screen_refraction.WAVELENGTH_D .. [[ * ]] .. screen_refraction.WAVELENGTH_D .. [[);
			static const float3 wavelengths = float3(]] .. table.concat(screen_refraction.WAVELENGTH_RGB, ", ") .. [[);
			return a + b / (wavelengths * wavelengths);
		}

		float3 screen_refraction_fresnel(float cos_i, float3 channel_ior) {
			return float3(
				fresnel_dielectric(cos_i, channel_ior.r),
				fresnel_dielectric(cos_i, channel_ior.g),
				fresnel_dielectric(cos_i, channel_ior.b)
			);
		}

		float3 screen_refraction_exit(float3 incident, float3 outward, float ior, out float transmitted) {
			float3 exit_dir = refract(incident, -outward, ior);

			if (dot(exit_dir, exit_dir) < 1e-6) {
				transmitted = 1.0;
				return incident;
			}

			transmitted = 1.0 - fresnel_dielectric(dot(incident, outward), ior);
			return exit_dir;
		}

		float3 screen_refraction_project(float3 world_pos) {
			float4 clip = mul((mul(float4(world_pos, 1.0), ]] .. block_name .. [[.view)), ]] .. block_name .. [[.projection);
			if (clip.w <= 1e-5) return float3(-1.0);
			return float3(clip.xy / clip.w * 0.5 + 0.5, clip.z / clip.w);
		}

		bool screen_refraction_on_screen(float2 uv) {
			return all((uv >= float2(0.0))) && all((uv <= float2(1.0)));
		}

		bool screen_refraction_uv(float3 surface_pos, float3 target_pos, out float2 uv) {
			float3 target = screen_refraction_project(target_pos);
			uv = target.xy;

			if (!screen_refraction_on_screen(uv)) return false;

			return sample_texture(TEXTURE(]] .. block_name .. [[.depth_tex), uv).r <= screen_refraction_project(surface_pos).z;
		}

		bool screen_refraction_behind(float3 p, float surface_depth) {
			float scene_depth = sample_texture(TEXTURE(]] .. block_name .. [[.depth_tex), p.xy).r;
			return scene_depth <= surface_depth && p.z <= scene_depth;
		}

		bool screen_refraction_trace(float3 surface_pos, float3 origin, float3 dir, float max_distance, float jitter, out float2 uv, out float hit_distance) {
			float surface_depth = screen_refraction_project(surface_pos).z;
			float previous = 0.0;

			for (int i = 1; i <= 16; i++) {
				float step = (float(i) - jitter) / 16.0;
				float t = max_distance * step * step;
				float3 p = screen_refraction_project(origin + dir * t);

				if (!screen_refraction_on_screen(p.xy)) {
					uv = p.xy;
					hit_distance = t;
					return false;
				}

				if (screen_refraction_behind(p, surface_depth)) {
					float near = previous;
					float far = t;

					for (int j = 0; j < 5; j++) {
						float middle = (near + far) * 0.5;

						if (screen_refraction_behind(screen_refraction_project(origin + dir * middle), surface_depth)) {
							far = middle;
						} else {
							near = middle;
						}
					}

					uv = screen_refraction_project(origin + dir * far).xy;
					hit_distance = far;
					return true;
				}

				previous = t;
			}

			hit_distance = 1000.0;
			uv = screen_refraction_project(origin + dir * hit_distance).xy;

			if (screen_refraction_on_screen(uv) && sample_texture(TEXTURE(]] .. block_name .. [[.depth_tex), uv).r <= 0.0) return true;

			hit_distance = max_distance;
			uv = screen_refraction_project(origin + dir * hit_distance).xy;
			return true;
		}
	]]
end

return screen_refraction
