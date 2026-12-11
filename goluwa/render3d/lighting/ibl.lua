local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local pvars = import("goluwa/cli/pvars.lua")
local media = import("goluwa/render3d/media/media.lua")
local ibl = {}
pvars.StartGroup("Lighting", "Reflections", {store = false, prefix = "reflection_"})
local gi_threshold = pvars.Setup2{
	key = "reflection_gi_threshold",
	default = 0.5,
	min = 0,
	max = 1,
	help = "the perceptual roughness where a reflection starts to be the light computed from the gi (the probes and the environment) in place of what the rays traced, it is fully the gi reflection_gi_fade above. 1 is never: the rays are traced, and used, at every roughness. above the fade nothing is traced",
}
local gi_fade = pvars.Setup2{
	key = "reflection_gi_fade",
	default = 0.15,
	min = 0.01,
	max = 1,
	help = "how much perceptual roughness the fall from the traced reflection to the gi's light takes, starting at reflection_gi_threshold. a small value is a sharp edge on the surface where the roughness crosses it, a large one a smooth blend, and the rays are traced up to the end of it",
}
pvars.EndGroup()

function ibl.GetReflectionGIRange()
	local start = gi_threshold:Get()
	return start, start + gi_fade:Get()
end

function ibl.GetEONGLSL()
	return [[
		#ifndef EON_GLSL
		#define EON_GLSL
		float3 Fd_EON(float3 albedo, float roughness, float NoL, float NoV, float LoV) {
			float A = 1.0 / (1.0 + (0.5 - 2.0 / (3.0 * 3.14159265359)) * roughness);
			float B = roughness * A;
			float s = LoV - NoL * NoV;
			float t = s > 0.0 ? max(max(NoL, NoV), 1e-4) : 1.0;
			float3 single_scatter = albedo * (A + B * s / t);
			float mean_albedo = A * (1.0 + (2.0 / 3.0 - 28.0 / (15.0 * 3.14159265359)) * roughness);
			float inv_i = 1.0 - NoL;
			float inv_o = 1.0 - NoV;
			float E_i = A + B * inv_i * (0.0571085289 + inv_i * (0.491881867 + inv_i * (-0.332181442 + inv_i * 0.0714429953)));
			float E_o = A + B * inv_o * (0.0571085289 + inv_o * (0.491881867 + inv_o * (-0.332181442 + inv_o * 0.0714429953)));
			float multi_denominator = max(1.0 - mean_albedo, 1e-4);
			float3 multi_scatter = albedo * albedo * (mean_albedo / max(float3(1.0) - albedo * (1.0 - mean_albedo), float3(1e-4))) * ((1.0 - E_i) * (1.0 - E_o) / multi_denominator);
			return (single_scatter + multi_scatter) / 3.14159265359;
		}
		float3 EON_directional_albedo(float3 albedo, float roughness, float NoV) {
			float A = 1.0 / (1.0 + (0.5 - 2.0 / (3.0 * 3.14159265359)) * roughness);
			float B = roughness * A;
			float mean_albedo = A * (1.0 + (2.0 / 3.0 - 28.0 / (15.0 * 3.14159265359)) * roughness);
			float inv_o = 1.0 - NoV;
			float E_o = A + B * inv_o * (0.0571085289 + inv_o * (0.491881867 + inv_o * (-0.332181442 + inv_o * 0.0714429953)));
			return albedo * E_o + albedo * albedo * (mean_albedo / max(float3(1.0) - albedo * (1.0 - mean_albedo), float3(1e-4))) * (1.0 - E_o);
		}
		#endif
	]]
end

function ibl.GetBRDFGLSLCode()
	return glsl_common.GetConstantsGLSL() .. glsl_common.GetFresnelGLSL() .. [[
			#ifndef IBL_BRDF_GLSL
			#define IBL_BRDF_GLSL

			float pow5(float x) {
				float x2 = x * x;
				return x2 * x2 * x;
			}

			float D_GGXAlpha(float alpha, float NoH) {
				alpha = max(alpha, 0.0001);
				float alpha2 = alpha * alpha;
				float NoH2 = NoH * NoH;
				float denom = max(NoH2 * (alpha2 - 1.0) + 1.0, 1e-6);
				return alpha2 / (PI * denom * denom);
			}

			float D_GGXPerceptual(float perceptual_roughness, float NoH) {
				return D_GGXAlpha(perceptual_roughness * perceptual_roughness, NoH);
			}

			float V_SmithGGXCorrelated(float alpha, float NoV, float NoL) {
				float a2 = max(alpha * alpha, 1e-3);
				float lambdaV = NoL * sqrt((NoV - a2 * NoV) * NoV + a2);
				float lambdaL = NoV * sqrt((NoL - a2 * NoL) * NoL + a2);
				return 0.5 / (lambdaV + lambdaL);
			}

			static const float CLEARCOAT_F0 = ]] .. string.format("%.5f", media.GetF0("rain")) .. [[;

			float V_Kelemen(float LoH) {
				return 0.25 / max(LoH * LoH, 1e-4);
			}

			float F_SchlickScalar(float f0, float VoH) {
				float f = pow5(1.0 - VoH);
				return f0 + (1.0 - f0) * f;
			}

			float F90(float3 f0) {
				return clamp(dot(f0, float3(50.0 * 0.33)), 0.0, 1.0);
			}

			float3 F_Schlick(const float3 f0, float VoH) {
				float f = pow5(1.0 - VoH);
				return f0 + (float3(F90(f0)) - f0) * f;
			}

			float3 F_Surface(float3 f0, float dielectric_f0, float metallic, float VoH) {
				float root = sqrt(clamp(dielectric_f0, 0.0, 0.99));
				float exact = (fresnel_dielectric(VoH, (1.0 - root) / (1.0 + root)) - dielectric_f0) / max(1.0 - dielectric_f0, 1e-4);
				return f0 + (float3(F90(f0)) - f0) * lerp(saturate(exact), pow5(1.0 - VoH), metallic);
			}

			float3 F_SchlickRoughness(float3 f0, float NdotV, float perceptual_roughness) {
				float f = pow5(1.0 - NdotV);
				return f0 + (max(float3((1.0 - perceptual_roughness) * F90(f0)), f0) - f0) * f;
			}

			]] .. ibl.GetEONGLSL() .. [[

			float SpecularOcclusion(float NoV, float ambient_occlusion, float perceptual_roughness) {
				float exponent = exp2(-16.0 * perceptual_roughness - 1.0);
				return saturate(pow(NoV + ambient_occlusion, exponent) - 1.0 + ambient_occlusion);
			}

			float3 GGXEnergyCompensation(float3 f0, float2 env_brdf) {
				float3 average_fresnel = f0 + (float3(F90(f0)) - f0) / 21.0;
				return 1.0 / (1.0 - (1.0 - min(env_brdf.x + env_brdf.y, 1.0)) * average_fresnel);
			}

			float3 GGXSpecularAlbedo(float3 f0, float2 env_brdf) {
				return (f0 * env_brdf.x + F90(f0) * env_brdf.y) * GGXEnergyCompensation(f0, env_brdf);
			}

			float3 GGXDiffuseCoupling(float3 f0, float2 light_env_brdf, float2 average_env_brdf) {
				return max(1.0 - GGXSpecularAlbedo(f0, light_env_brdf), float3(0.0)) / max(1.0 - GGXSpecularAlbedo(f0, average_env_brdf), float3(0.001));
			}

			float RadicalInverse_Vdc(uint bits) {
				bits = (bits << 16u) | (bits >> 16u);
				bits = ((bits & 0x55555555u) << 1u) | ((bits & 0xAAAAAAAAu) >> 1u);
				bits = ((bits & 0x33333333u) << 2u) | ((bits & 0xCCCCCCCCu) >> 2u);
				bits = ((bits & 0x0F0F0F0Fu) << 4u) | ((bits & 0xF0F0F0F0u) >> 4u);
				bits = ((bits & 0x00FF00FFu) << 8u) | ((bits & 0xFF00FF00u) >> 8u);
				return float(bits) * 2.3283064365386963e-10;
			}

			float2 Hammersley(uint i, uint N) {
				return float2(float(i) / float(N), RadicalInverse_Vdc(i));
			}

			float3 ImportanceSampleGGX(float2 Xi, float3 N, float perceptual_roughness) {
				float a = perceptual_roughness * perceptual_roughness;
				float phi = 2.0 * PI * Xi.x;
				float cosTheta = sqrt((1.0 - Xi.y) / (1.0 + (a * a - 1.0) * Xi.y));
				float sinTheta = sqrt(1.0 - cosTheta * cosTheta);

				float3 H;
				H.x = cos(phi) * sinTheta;
				H.y = sin(phi) * sinTheta;
				H.z = cosTheta;

				float3 up = abs(N.z) < 0.999 ? float3(0.0, 0.0, 1.0) : float3(1.0, 0.0, 0.0);
				float3 tangent = normalize(cross(up, N));
				float3 bitangent = cross(N, tangent);

				float3 sampleVec = tangent * H.x + bitangent * H.y + N * H.z;
				return normalize(sampleVec);
			}

			float3 ImportanceSampleGGXVNDF(float3 Ve, float alpha, float2 xi) {
				float3 Vh = normalize(float3(alpha * Ve.x, alpha * Ve.y, Ve.z));
				float lensq = Vh.x * Vh.x + Vh.y * Vh.y;
				float3 T1 = lensq > 0.0 ? float3(-Vh.y, Vh.x, 0.0) / sqrt(lensq) : float3(1.0, 0.0, 0.0);
				float3 T2 = cross(Vh, T1);
				float r = sqrt(xi.x);
				float phi = 2.0 * PI * xi.y;
				float t1 = r * cos(phi);
				float t2 = r * sin(phi);
				float s = 0.5 * (1.0 + Vh.z);
				t2 = (1.0 - s) * sqrt(1.0 - t1 * t1) + s * t2;
				float3 Nh = t1 * T1 + t2 * T2 + sqrt(max(0.0, 1.0 - t1 * t1 - t2 * t2)) * Vh;
				return normalize(float3(alpha * Nh.x, alpha * Nh.y, max(0.0, Nh.z)));
			}

			#endif
		]]
end

function ibl.GetHitBRDFGLSL()
	return ibl.GetBRDFGLSLCode() .. [[
		#ifndef IBL_HIT_BRDF_GLSL
		#define IBL_HIT_BRDF_GLSL

		// Karis' fit of the split sum terms, ray hits have no brdf lut bound
		float2 env_brdf_approx(float perceptual_roughness, float NoV) {
			const float4 c0 = float4(-1.0, -0.0275, -0.572, 0.022);
			const float4 c1 = float4(1.0, 0.0425, 1.04, -0.04);
			float4 r = perceptual_roughness * c0 + c1;
			float a004 = min(r.x * r.x, exp2(-9.28 * NoV)) * r.x + r.y;
			return float2(-1.04, 1.04) * a004 + r.zw;
		}

		struct hit_brdf {
			float3 albedo;
			float3 F0;
			float dielectric_f0;
			float metallic;
			float alpha;
			float perceptual_roughness;
			float diffuse_roughness;
			float NoV;
			float3 energy_compensation;
			float3 specular_albedo;
			float3 diffuse_view;
			float3 diffuse_light_scale;
		};

		hit_brdf hit_brdf_prepare(float3 albedo, float metallic, float specular, float perceptual_roughness, float diffuse_roughness, float NoV) {
			hit_brdf b;
			b.albedo = albedo;
			b.dielectric_f0 = 0.04 * specular;
			b.metallic = metallic;
			b.F0 = lerp(float3(b.dielectric_f0), albedo, metallic);
			b.alpha = perceptual_roughness * perceptual_roughness;
			b.perceptual_roughness = perceptual_roughness;
			b.diffuse_roughness = diffuse_roughness;
			b.NoV = max(NoV, 1e-4);
			float2 env = env_brdf_approx(perceptual_roughness, b.NoV);
			b.energy_compensation = GGXEnergyCompensation(b.F0, env);
			b.specular_albedo = (b.F0 * env.x + F90(b.F0) * env.y) * b.energy_compensation;
			b.diffuse_view = max(1.0 - b.specular_albedo, float3(0.0)) * (1.0 - metallic);
			float3 average = 0.1739 * (GGXSpecularAlbedo(b.F0, env_brdf_approx(perceptual_roughness, 0.2634)) + GGXSpecularAlbedo(b.F0, env_brdf_approx(perceptual_roughness, 0.9647))) + 0.3261 * (GGXSpecularAlbedo(b.F0, env_brdf_approx(perceptual_roughness, 0.5744)) + GGXSpecularAlbedo(b.F0, env_brdf_approx(perceptual_roughness, 0.8186)));
			b.diffuse_light_scale = 1.0 / max(1.0 - average, float3(0.001));
			return b;
		}

		float3 hit_brdf_light(hit_brdf b, float3 N, float3 V, float3 L, float lobe_alpha) {
			float NoL = dot(N, L);

			if (NoL <= 0.0) return float3(0.0);

			float3 H = normalize(V + L);
			float3 specular = D_GGXAlpha(max(b.alpha, lobe_alpha), saturate(dot(N, H))) * V_SmithGGXCorrelated(b.alpha, b.NoV, NoL) * F_Surface(b.F0, b.dielectric_f0, b.metallic, saturate(dot(L, H))) * b.energy_compensation;
			float3 diffuse_light = max(1.0 - GGXSpecularAlbedo(b.F0, env_brdf_approx(b.perceptual_roughness, NoL)), float3(0.0)) * b.diffuse_light_scale;
			return (specular + Fd_EON(b.albedo, b.diffuse_roughness, NoL, b.NoV, dot(L, V)) * b.diffuse_view * diffuse_light) * NoL;
		}

		float3 hit_brdf_ambient_diffuse(hit_brdf b) {
			return EON_directional_albedo(b.albedo, b.diffuse_roughness, b.NoV) * b.diffuse_view;
		}

		// the specular lobe reads irradiance (E/pi) around its dominant direction (Frostbite's fit)
		float3 hit_brdf_specular_direction(hit_brdf b, float3 N, float3 V) {
			float3 R = reflect(-V, N);
			return normalize(lerp(N, R, (1.0 - b.alpha) * (sqrt(1.0 - b.alpha) + b.alpha)));
		}

		#endif
	]]
end

ibl.ENVIRONMENT_ROUGHEST_MIP_FACE_SIZE = 16

function ibl.GetPrefilterMipCount(size)
	return math.max(
			math.floor(math.log(size / ibl.ENVIRONMENT_ROUGHEST_MIP_FACE_SIZE) / math.log(2) + 0.5),
			0
		) + 1
end

ibl.BEND_NORMAL_GLSL = [[

			#ifndef BEND_NORMAL_TO_VIEW
			#define BEND_NORMAL_TO_VIEW
			float3 bend_normal_to_view(float3 normal, float3 V) {
				float NoV = dot(normal, V);
				return NoV < 0.01 ? normalize(normal + V * (0.01 - NoV)) : normal;
			}
			#endif
]]

function ibl.GetEnvironmentGLSLCode()
	return [[
			static const int ENVIRONMENT_ROUGHEST_MIP_SKIP = ]] .. (
			math.floor(math.log(ibl.ENVIRONMENT_ROUGHEST_MIP_FACE_SIZE) / math.log(2) + 0.5)
		) .. [[;

]] .. glsl_common.GetEquirectGLSL() .. [[

			float get_environment_max_mip(int env_tex) {
				if (env_tex == -1) return 0.0;
				return max(float(texture_levels(TEXTURE(env_tex)) - 1 - ENVIRONMENT_ROUGHEST_MIP_SKIP), 0.0);
			}

			float3 correct_environment_lookup_dir(float3 dir) {
				return normalize(float3(-dir.x, dir.y, dir.z));
			}

]] .. ibl.BEND_NORMAL_GLSL .. [[
			float3 get_specular_dominant_direction(float3 reflection_dir, float3 normal, float perceptual_roughness) {
				float alpha = perceptual_roughness * perceptual_roughness;
				// a decoded roughness of 1 can land an ulp above it once the optimizer folds the decode's divide and square into one multiply
				float lerp_factor = (1.0 - alpha) * (sqrt(max(1.0 - alpha, 0.0)) + alpha);
				return normalize(lerp(normal, reflection_dir, lerp_factor));
			}

			// cubic b-spline in four bilinear taps: the coarse mips span degrees per texel, and bilinear creases between them show as rings on large smooth reflectors
			float4 sample_environment_bspline(int env_tex, float2 uv, int lod) {
				float2 size = float2(texture_size(TEXTURE(env_tex), lod));
				float2 t = uv * size - 0.5;
				float2 i = floor(t);
				float2 f = t - i;
				float2 f2 = f * f;
				float2 f3 = f2 * f;
				float2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
				float2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
				float2 w2 = (1.0 + 3.0 * f + 3.0 * f2 - 3.0 * f3) / 6.0;
				float2 w3 = f3 / 6.0;
				float2 g0 = w0 + w1;
				float2 g1 = w2 + w3;
				float2 h0 = (i - 0.5 + w1 / g0) / size;
				float2 h1 = (i + 1.5 + w3 / g1) / size;
				float l = float(lod);
				return g0.y * (g0.x * TEXTURE(env_tex).SampleLevel(h0, l) + g1.x * TEXTURE(env_tex).SampleLevel(float2(h1.x, h0.y), l)) + g1.y * (g0.x * TEXTURE(env_tex).SampleLevel(float2(h0.x, h1.y), l) + g1.x * TEXTURE(env_tex).SampleLevel(h1, l));
			}

			float3 sample_environment_specular_lod(int env_tex, float3 reflection_dir, float3 normal, float perceptual_roughness, float min_lod) {
				if (env_tex == -1) return float3(0.0);
				float max_mip = get_environment_max_mip(env_tex);
				float3 sample_dir = correct_environment_lookup_dir(get_specular_dominant_direction(reflection_dir, normal, perceptual_roughness));
				float horizon = saturate(1.0 + dot(reflection_dir, normal));
				float2 uv = dir_to_equirect_uv(sample_dir);
				float lod = max(perceptual_roughness * max_mip, min_lod);
				float4 stored = TEXTURE(env_tex).SampleLevel(uv, lod);
				float smooth_weight = smoothstep(2.0, 3.0, lod);

				if (smooth_weight > 0.0) {
					int lower = int(floor(lod));
					float4 smoothed = lerp(sample_environment_bspline(env_tex, uv, lower), sample_environment_bspline(env_tex, uv, lower + 1), lod - float(lower));
					stored = lerp(stored, smoothed, smooth_weight);
				}

				return stored.rgb * stored.a * horizon * horizon;
			}

			float3 sample_environment_specular(int env_tex, float3 reflection_dir, float3 normal, float perceptual_roughness) {
				return sample_environment_specular_lod(env_tex, reflection_dir, normal, perceptual_roughness, 0.0);
			}

			float3 sample_environment_irradiance(int irradiance_tex, float3 normal) {
				if (irradiance_tex == -1) return float3(0.0);
				float4 stored = sample_texture(TEXTURE(irradiance_tex), dir_to_equirect_uv(correct_environment_lookup_dir(normal)));
				return stored.rgb * stored.a;
			}
		]]
end

function ibl.GetReflectionQuadGLSL()
	return [[
			// integer division is emulated on gpus; a float quotient corrected by one either way is exact for non negative values
			int2 reflection_floor_div(int2 a, int2 b) {
				int2 q = int2(float2(a) / float2(b));
				q -= int2((q * b > a));
				q += int2(((q + 1) * b <= a));
				return q;
			}

			int2 get_reflection_gbuffer_pos(int2 pos, int phase, int2 gbuffer_size, int2 reflection_size) {
				const int2 offsets[4] = int2[4](int2(0, 0), int2(1, 1), int2(1, 0), int2(0, 1));
				int2 first = reflection_floor_div(pos * gbuffer_size, reflection_size);
				int2 last = reflection_floor_div((pos + 1) * gbuffer_size, reflection_size);
				return first + min(offsets[phase & 3], last - first - 1);
			}

			int2 get_reflection_block(int2 gbuffer_pos, int2 gbuffer_size, int2 reflection_size) {
				return reflection_floor_div((gbuffer_pos + 1) * reflection_size - 1, gbuffer_size);
			}
	]]
end

function ibl.GetReflectionGLSLCode(uniform_name)
	uniform_name = uniform_name or "lighting_data"
	return [[
			float3 blend_environment_sources(float3 global_env, float3 local_env, float local_weight) {
				return lerp(global_env, local_env, clamp(local_weight, 0.0, 1.0));
			}

		]]
end

function ibl.GetProbeReflectionGLSLCode(uniform_name)
	uniform_name = uniform_name or "lighting_data"
	return [[
			float3 correct_probe_depth_lookup_dir(float3 dir) {
				return normalize(float3(-dir.x, dir.y, dir.z));
			}

			float3 correct_probe_color_lookup_dir(float3 dir) {
				return normalize(float3(-dir.x, dir.y, dir.z));
			}

			float probe_depth_hit_amount(int depth_tex, float3 ray_dir, float ray_dist) {
				float2 uv = dir_to_equirect_uv(correct_probe_depth_lookup_dir(ray_dir));
				float stored_depth = sample_texture(TEXTURE(depth_tex), uv).r;
				return ray_dist >= stored_depth ? 1.0 : 0.0;
			}

			float3 parallax_depth(float3 R, float3 ray_origin, float sphere_radius, int depth_tex, out float hit_confidence) {
				const int MAX_MARCH_STEPS = 16;
				const int MAX_BINARY_STEPS = 6;
				float origin_len2 = dot(ray_origin, ray_origin);
				float radius2 = sphere_radius * sphere_radius;
				float b = dot(ray_origin, R);
				float c = origin_len2 - radius2;
				float discriminant = b * b - c;

				if (discriminant <= 0.0) {
					hit_confidence = 0.0;
					return normalize(ray_origin + R * sphere_radius);
				}

				float sphere_exit = -b + sqrt(discriminant);

				if (sphere_exit <= 0.0) {
					hit_confidence = 0.0;
					return normalize(ray_origin + R * sphere_radius);
				}

				float t_prev = 0.0;
				float march_step = max(sphere_exit / float(MAX_MARCH_STEPS), sphere_radius * 0.02);
				float t = min(march_step, sphere_exit);

				for (int i = 0; i < MAX_MARCH_STEPS; i++) {
					float3 ray_pos = ray_origin + R * t;
					float3 ray_dir = normalize(ray_pos);
					float ray_dist = length(ray_pos);
					float hit_amount = probe_depth_hit_amount(depth_tex, ray_dir, ray_dist);

					if (hit_amount >= 0.5) {
						float3 hit_pos = ray_pos;
						float start_t = t_prev;
						float end_t = t;
						float final_hit_amount = hit_amount;

						for (int j = 0; j < MAX_BINARY_STEPS; j++) {
							float mid_t = (start_t + end_t) * 0.5;
							float3 mid_pos = ray_origin + R * mid_t;
							float3 mid_dir = normalize(mid_pos);
							float mid_dist = length(mid_pos);
							float mid_hit_amount = probe_depth_hit_amount(depth_tex, mid_dir, mid_dist);

							if (mid_hit_amount >= 0.5) {
								end_t = mid_t;
								hit_pos = mid_pos;
								final_hit_amount = mid_hit_amount;
							} else {
								start_t = mid_t;
							}
						}

						hit_confidence = final_hit_amount;
						return normalize(hit_pos);
					}

					if (t >= sphere_exit) {
						break;
					}

					t_prev = t;
					march_step *= 1.15;
					t = min(t + march_step, sphere_exit);
				}

				float3 exit_pos = ray_origin + R * sphere_exit;
				hit_confidence = 0.0;
				return normalize(exit_pos);
			}

			float3 blend_probe_reflections(float3 global_env, float3 R, float roughness, float3 world_pos) {
				float3 probes_env = float3(0.0);
				float total_weight = 0.0;
				float normalized_weight_sum = 0.0;
				float max_weight = 0.0;

				for (int i = 0; i < ]] .. uniform_name .. [[.probe_count; i++) {
					int color_tex = ]] .. uniform_name .. [[.probe_color_textures[i];
					int depth_tex = ]] .. uniform_name .. [[.probe_depth_textures[i];
					if (color_tex == -1) continue;

					float3 probe_pos = ]] .. uniform_name .. [[.probe_positions[i].xyz;
					float sphere_radius = ]] .. uniform_name .. [[.probe_positions[i].w;
					float3 probe_to_point = world_pos - probe_pos;
					float dist_to_point = length(probe_to_point);

					if (dist_to_point < sphere_radius) {
						float3 dir_to_point = normalize(probe_to_point);
						float stored_depth = sample_texture(TEXTURE(depth_tex), dir_to_equirect_uv(correct_probe_depth_lookup_dir(dir_to_point))).r;
						float bias = 0.3;
						float fade_band = 0.75;
						float penetration = dist_to_point - (stored_depth + bias);
						float occlusion_weight = 1.0 - smoothstep(0.0, fade_band, max(penetration, 0.0));
						float depth_diff = abs(stored_depth - dist_to_point);

						if (occlusion_weight <= 0.001) continue;

						float depth_weight = exp(-depth_diff * 0.5);
						float edge_weight = smoothstep(sphere_radius, sphere_radius * 0.3, dist_to_point);
						float weight = depth_weight * edge_weight * occlusion_weight;

						if (weight > 0.001) {
							float normalized_weight = pow(weight, lerp(4.0, 1.5, roughness));
							float hit_confidence;
							float3 reflected = parallax_depth(R, probe_to_point, sphere_radius, depth_tex, hit_confidence);
							float probe_max_mip = get_environment_max_mip(color_tex);
							float probe_mip = roughness * probe_max_mip;
							float3 probe_sample = TEXTURE(color_tex).SampleLevel(dir_to_equirect_uv(correct_probe_color_lookup_dir(R)), probe_mip).rgb;
							float3 corrected_sample = TEXTURE(color_tex).SampleLevel(dir_to_equirect_uv(correct_probe_color_lookup_dir(reflected)), probe_mip).rgb;
							float3 sample_color = lerp(probe_sample, corrected_sample, hit_confidence);
							probes_env += sample_color * normalized_weight;
							total_weight += weight;
							normalized_weight_sum += normalized_weight;
							max_weight = max(max_weight, weight);
						}
					}
				}

				if (normalized_weight_sum > 0.001) {
					float3 local_env = probes_env / normalized_weight_sum;
					float local_coverage = clamp(max_weight + total_weight * 0.35, 0.0, 1.0);
					return lerp(global_env, local_env, local_coverage);
				}

				return global_env;
			}
		]]
end

return ibl
