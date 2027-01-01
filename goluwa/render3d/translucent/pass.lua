local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local event = import("goluwa/event.lua")
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local model_pipeline = import("goluwa/render3d/gbuffer/model_pipeline.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local surface_lighting = import("goluwa/render3d/lighting/surface_lighting.lua")
local projected_decals = import("goluwa/render3d/surfaces/projected_decals.lua")
local surface_overlays = import("goluwa/render3d/surfaces/overlays.lua")
local exposure_compensation = import("goluwa/render3d/translucent/exposure_compensation.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local light_occlusion = import("goluwa/render3d/lighting/light_occlusion.lua")
local screen_refraction = import("goluwa/render3d/translucent/screen_refraction.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local scene_hits = import("goluwa/render3d/raytraced/scene_hits.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local froxel_fog = import("goluwa/render3d/media/froxel_fog.lua")
local depth_fog = import("goluwa/render3d/media/depth_fog.lua")
local froxel_lights = import("goluwa/render3d/media/froxel_lights.lua")
local media_reference = import("goluwa/render3d/media/media_reference.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local translucent_moments = import("goluwa/render3d/translucent/moments.lua")
local translucent_extras = import("goluwa/render3d/translucent/extras.lua")
local blur = import("goluwa/render/blur.lua")
local shader_features = import("goluwa/render3d/gbuffer/shader_features.lua")
local scene_draw = import("goluwa/render3d/scene/draw.lua")
local air_grid = import("goluwa/render3d/media/air_grid.lua")
local fragments = import("goluwa/render3d/translucent/fragments.lua")
local strand_passes = import("goluwa/render3d/strands/passes.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local surface_features = import("goluwa/render3d/gbuffer/surface_features.lua")
local surface_weather = import("goluwa/render3d/weather/surface_weather.lua")
local BINDING_LIGHT_GRID = 20
local BINDING_OCCLUSION_MAP = 21
local TRANSLUCENT_LIGHT_LIMIT = 8
local SCENE_BINDINGS = {scene = 22, hit = 30, materials = 24}
local surface_descriptor_sets = {
	{
		type = "storage_buffer",
		binding_index = BINDING_LIGHT_GRID,
		stageFlags = "fragment",
	},
	{
		type = "combined_image_sampler",
		binding_index = BINDING_OCCLUSION_MAP,
		stageFlags = "fragment",
	},
	{
		type = "combined_image_sampler",
		binding_index = 0,
		set_index = 2,
		args = froxel_fog.GetVolumeDescriptor,
	},
}

if scene_hits.RAY_QUERY then
	table.add(
		surface_descriptor_sets,
		scene_hits.GetDescriptorSets(SCENE_BINDINGS, "fragment")
	)
end

local state = RenderPass.GetState("translucent", {})
state.refraction_source = state.refraction_source or
	blur.Pyramid{
		name = "translucent refraction source",
		edge = "mirror",
		min_size = 2,
		include_source = true,
	}

local function update_refraction_source(cmd)
	local scene = post_source.GetRawSceneSourceTexture()
	state.refraction_source:Resize(scene:GetWidth(), scene:GetHeight())
	render.TransitionResourceTo(
		scene,
		"shader_read_only_optimal",
		{cmd = cmd, dstStage = {"fragment", "compute"}}
	)
	state.refraction_source:Build(cmd, scene)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "fragment", memoryBarrier = true}
end

local TRANSLUCENT_GLSL = [[
				#ifndef TRANSLUCENT_INPUT
				#define TRANSLUCENT_INPUT
				struct TranslucentInput {
					Surface surface;
					float2 frag_coord;
					float3 world_pos;
					float transmittance;
					float2 motion;
					float curvature;
					bool unlit;
					bool additive;
					bool simple_lighting;
					bool display_referred;
					bool vertex_tint;
					bool refractive;
					float4 tint;
					float3 additive_emission;
					float4 refraction_params;
				};

				struct TranslucentOutput {
					float4 color;
					float4 motion;
					float3 additive;
				};

				#endif
]]
-- the pixel the lit fragment covers, for the refraction and reflection noise
local FRAG_COORD_GLSL = "\n#ifndef TL_FRAG_COORD\n#define TL_FRAG_COORD\nstatic float2 tl_frag_coord;\n#endif\n"
local SHADE_GLSL = [[
				TranslucentOutput translucent_shade(TranslucentInput t) {
					TranslucentOutput o;
					o.color = float4(0.0);
					o.motion = float4(0.0);
					o.additive = float3(0.0);
					tl_frag_coord = t.frag_coord;
					refraction_ray_count = 0;
					screen_read_count = 0;
					float2 screen_uv = t.frag_coord / lighting_data.render_size;
					float3 world_pos = t.world_pos;
					float transmittance = t.transmittance;
					float3 fog_transmittance = float3(1.0);
					// the halo and the droplet spread are fog in front too: the composite added them under this surface, so what covers the screen there must bring their share back
					float3 fog_scattered = float3(0.0);

					if (lighting_data.fog == 1) {
						fog_scattered = get_volumetric_fog(screen_uv, distance(world_pos, lighting_data.camera_position.xyz), fog_transmittance) + froxel_halo(screen_uv) + froxel_droplet(screen_uv);
					} else if (lighting_data.fog == 2) {
						fog_scattered = get_depth_fog(lighting_data.camera_position.xyz, world_pos - lighting_data.camera_position.xyz, false, fog_transmittance);
					}

					if (t.unlit) {
						o.additive = min(t.additive_emission * fog_transmittance, float3(65504.0)) * transmittance;
						return o;
					}

					float2 motion = t.motion;
					float3 geometric_N = t.surface.geometric_N;
					float curvature = t.curvature;
					float3 V = normalize(lighting_data.camera_position.xyz - world_pos);
					float3 N = t.surface.N;
					float3 albedo = t.surface.albedo;
					float alpha = t.surface.alpha;
					float metallic = t.surface.metallic;
					float roughness = t.surface.roughness_alpha;
					float perceptual_roughness = sqrt(roughness);
					float refraction_amount = t.refraction_params.x;
					bool refractive = t.refractive;
					float refraction_roughness = roughness;
					float ior_f0 = (t.refraction_params.y - 1.0) / (t.refraction_params.y + 1.0);
					float3 F0 = t.simple_lighting ? float3(0.04) : lerp(float3(refractive ? ior_f0 * ior_f0 : t.surface.specular * 0.04), albedo, metallic);
					float NdotV = max(dot(N, V), 0.001);
					float3 diffuse_albedo = albedo * (refractive ? 1.0 - refraction_amount : alpha);
					float specular_coverage = refractive ? 1.0 : smoothstep(0.0, 0.1, alpha);

					float3 direct_specular;
					Surface surface = t.surface;
					surface.F0 = F0;
					surface.NdotV = NdotV;
					surface.albedo = diffuse_albedo;
					surface.roughness_alpha = roughness;
					surface.perceptual_roughness = perceptual_roughness;
					surface.metallic = metallic;
					surface.V = V;
					surface.N = N;
					finish_surface_features(surface);
					float3 direct_diffuse = get_direct_light(surface, direct_specular);

					if (t.simple_lighting) {
						float3 simple_irradiance = sample_environment_irradiance(lighting_data.env_irradiance_tex, N);

						if (gi_available() && gi_in_volume(world_pos)) {
							float simple_weight;
							float4 simple_air = gi_sample_irradiance(world_pos, N, N, simple_weight);

							if (simple_weight > 0.0) simple_irradiance = simple_air.rgb;
						}

						float3 simple_color = direct_diffuse + simple_irradiance * albedo * alpha;
						simple_color = simple_color * fog_transmittance + fog_scattered * alpha;
						o.color = float4(min(simple_color * get_pre_exposure(), float3(65504.0)), alpha) * transmittance;
						o.motion = float4(motion, 1.0, 0.0) * alpha * transmittance;
						return o;
					}

					bool traced_only = false;
					#ifdef SCENE_HITS
					float traced_weight = 1.0 - smoothstep(lighting_data.reflection_gi_start, lighting_data.reflection_gi_end, clamp(perceptual_roughness, 0.0, 1.0));
					if (!refractive && perceptual_roughness > REFLECTION_MIRROR_THRESHOLD) traced_weight = 0.0;
					traced_only = traced_weight >= 1.0 && scene_hits_ready();
					#endif
					float sky_visibility = 1.0;
					float3 irradiance = float3(0.0);
					bool gi_known = !(refractive && refraction_amount >= 1.0 && traced_only);
					bool use_probes = !(refractive && refraction_amount >= 1.0);

					exit_world_pos = world_pos;
					exit_N = N;
					exit_perceptual_roughness = sqrt(refraction_roughness);
					float3 raw_R = reflect(-V, N);
					float3 reflection = float3(0.0);

					float3 trace_origin = world_pos + (dot(geometric_N, V) < 0.0 ? -geometric_N : geometric_N) * 0.02 * lighting_data.view_scale;
					int reflection_rays = 0;
					float reflection_limit = 0.0;
					#ifdef SCENE_HITS
					bool reflection_rough = perceptual_roughness > REFLECTION_MIRROR_THRESHOLD;
					if (traced_weight > 0.0 && scene_hits_ready()) {
						reflection_rays = refractive ? reflection_ray_count(perceptual_roughness, lighting_data.rough_rays) : 1;
						reflection_limit = REFLECTION_MAX_HIT_LUMINANCE / get_exposure();
					}
					#endif

					bool refracts = refractive && !t.additive;
					int channel_count = t.refraction_params.z > 0.0 ? 3 : 1;
					float3 channel_known[3] = float3[3](float3(0.0), float3(0.0), float3(0.0));
					float channel_env[3] = float[3](0.0, 0.0, 0.0);
					float3 channel_exit_dir[3] = float3[3](float3(0.0), float3(0.0), float3(0.0));
					float exit_transmitted = 0.0;
					float path_length = 0.0;
					float flat_exit = 0.0;
					bool thick_body = t.refraction_params.w > 0.0;

					if (refracts) {
						float3 I = -V;
						float3 facing_N = dot(geometric_N, V) < 0.0 ? -geometric_N : geometric_N;
						float3 channel_ior = screen_refraction_dispersed_ior(t.refraction_params.y, t.refraction_params.z);

						for (int channel = 0; channel < channel_count; channel++) {
							float ior = channel_ior[channel];
							float eta = 1.0 / ior;
							float3 T = refract(I, N, eta);
							float3 exit_pos = world_pos;
							float3 exit_dir;
							float3 exit_outward = facing_N;
							float traced_distance = 0.0;
							float3 traced_normal = float3(0.0);
							#ifdef OPTICAL_RAYS
							traced_distance = get_body_exit(world_pos, T, MEDIUM_MAX_PATH, traced_normal);
							#endif
							bool channel_thick = traced_distance > 0.0 || t.refraction_params.w > 0.0;

							if (traced_distance > 0.0) {
								exit_pos = world_pos + T * traced_distance;
								exit_outward = traced_normal;
								float channel_transmitted;
								exit_dir = screen_refraction_exit(T, traced_normal, ior, channel_transmitted);
								exit_transmitted += channel_transmitted;
								path_length += traced_distance;
								flat_exit += dot(traced_normal, -facing_N) > 0.98 ? 1.0 : 0.0;
								thick_body = true;
							} else if (t.refraction_params.w > 0.0) {
								float radius = max(1.0 / max(curvature, 1e-4), t.refraction_params.w * 0.5);
								float cos_in = max(-dot(T, facing_N), 0.05);
								float sphere_length = 2.0 * radius * cos_in;
								float slab_length = t.refraction_params.w / cos_in;
								exit_pos = world_pos + T * min(sphere_length, slab_length);
								float3 exit_N = sphere_length < slab_length ? normalize(exit_pos - (world_pos - facing_N * radius)) : -facing_N;
								exit_outward = exit_N;
								float channel_transmitted;
								exit_dir = screen_refraction_exit(T, exit_N, ior, channel_transmitted);
								exit_transmitted += channel_transmitted;

								path_length += min(sphere_length, slab_length);
								flat_exit += sphere_length < slab_length ? 0.0 : 1.0;
							} else {
								exit_dir = normalize(I + T - refract(I, facing_N, eta));
							}

							channel_exit_dir[channel] = exit_dir;
							channel_env[channel] = 0.0;

							if (lighting_data.refraction_tex < 0) {
								channel_env[channel] = 1.0;
							} else if (channel_thick) {
								float scene_depth = sample_texture(TEXTURE(lighting_data.depth_tex), screen_uv).r;
								float surface_distance = distance(lighting_data.camera_position.xyz, exit_pos);
								float reach = 2.0 * surface_distance;

								if (scene_depth > 0.0) {
									float3 scene_pos = get_scene_pos(screen_uv, scene_depth);
									reach = 3.0 * max(distance(lighting_data.camera_position.xyz, scene_pos) - surface_distance, 0.0) + 0.5;
								}

								queue_refracted_background(channel, world_pos, exit_pos, exit_outward, exit_dir, reach, refraction_roughness, channel_env[channel]);
							} else {
								float2 slope = (mul(float4(N - facing_N, 0.0), lighting_data.view)).xy;
								float2 uv = clamp(screen_uv + float2(slope.x, -slope.y) * (ior - 1.0), float2(0.0), float2(1.0));
								queue_screen_read(channel, uv, refraction_roughness * lighting_data.render_size.y * 0.05, float3(1.0 / get_pre_exposure()));
							}
						}

						for (int i = 0; i < screen_read_count; i++) {
							int c = screen_read_channel[i];
							channel_known[c] += refraction_background(screen_read_uv[i], screen_read_blur[i]) * screen_read_scale[i];
						}
					}

					// every call site inlines the whole hit shading and gi lookup, so reflection and refraction rays share one trace call
					float3 reflection_sum = float3(0.0);
					#ifdef SCENE_HITS

					for (int ray = 0; ray < reflection_rays + refraction_ray_count; ray++) {
						bool reflected = ray < reflection_rays;
						int k = ray - reflection_rays;
						float3 origin = trace_origin;
						float3 dir = raw_R;
						float3 trace_N = N;
						float environment_roughness = perceptual_roughness;

						if (reflected) {
							if (reflection_rough) {
								float2 xi = pcg3d_unorm(uint3(uint2(t.frag_coord), uint(lighting_data.frame_index) * 16u + uint(ray))).xy;
								dir = reflection_above(N, reflection_direction(N, V, perceptual_roughness, xi, environment_roughness), 0.001);
							}
						} else {
							origin = refraction_ray_origin[k];
							dir = refraction_ray_dir[k];
							trace_N = dir;
							environment_roughness = refraction_roughness;
						}

						float traced_t;
						float3 traced = trace_scene_radiance(origin, dir, trace_N, environment_roughness, SCENE_HIT_MAX_DISTANCE, traced_t);

						if (reflected) {
							if (reflection_rough && traced_t < SCENE_HIT_MAX_DISTANCE) traced = reflection_limit_hit(traced, reflection_limit);

							reflection_sum += traced;
						} else {
							int c = refraction_ray_channel[k];

							if (traced_t < SCENE_HIT_MAX_DISTANCE) {
								channel_known[c] += (fog_scattered + fog_transmittance * traced) * refraction_ray_weight[k];
							} else {
								channel_env[c] += refraction_ray_weight[k];
							}
						}
					}

					#endif

					// the surface's gi and the exit environment's are never both needed: one call site for either
					bool exit_needs_gi = !gi_known && refracts && (channel_env[0] > 0.0 || channel_env[1] > 0.0 || channel_env[2] > 0.0);

					if (gi_known || exit_needs_gi) {
						float gi_sky_visibility;
						float3 gi_irradiance = get_gi_irradiance(screen_uv, world_pos, dot(geometric_N, V) < 0.0 ? -geometric_N : geometric_N, V, gi_known ? use_probes : true, gi_sky_visibility);
						exit_irradiance = gi_irradiance;
						exit_sky_visibility = gi_sky_visibility;

						if (gi_known) {
							irradiance = gi_irradiance;
							sky_visibility = gi_sky_visibility;
						}
					}

					if (!traced_only) {
						float3 R = get_specular_dominant_direction(raw_R, N, perceptual_roughness);
						float3 sky_reflection = sample_environment_specular(lighting_data.env_tex, raw_R, N, perceptual_roughness);
						reflection = blend_probe_reflections(lerp(irradiance, sky_reflection, sky_visibility), R, perceptual_roughness, world_pos);
					}

					#ifdef SCENE_HITS
					if (reflection_rays > 0) reflection = lerp(reflection, reflection_sum / float(reflection_rays), traced_weight);
					#endif

					float3 background = float3(0.0);

					for (int channel = 0; refracts && channel < channel_count; channel++) {
						float3 channel_background = channel_known[channel];

						if (channel_env[channel] > 0.0) channel_background += channel_env[channel] * (fog_scattered + fog_transmittance * get_exit_environment(channel_exit_dir[channel]));

						if (channel_count == 1) {
							background = channel_background;
						} else {
							background[channel] = channel_background[channel];
						}
					}

					float2 env_brdf = sample_texture(TEXTURE(lighting_data.brdf_lut_tex), float2(NdotV, perceptual_roughness)).rg;
					float3 F_ambient = F_SchlickRoughness(F0, NdotV, perceptual_roughness);
					float3 ambient_diffuse = (1.0 - F_ambient) * (1.0 - metallic) * irradiance * diffuse_albedo;
					float3 ambient_specular = reflection * (F0 * env_brdf.x + F90(F0) * env_brdf.y) * GGXEnergyCompensation(F0, env_brdf);
					float fresnel_front = fresnel_dielectric(NdotV, 1.0 / t.refraction_params.y);
					float3 pane_reflectance = float3(fresnel_front);
					float3 pane_transmittance = float3(1.0 - fresnel_front);

					int glass_medium = int(t.surface.medium_slot + 0.5);
					float3 glass_extinction = glass_medium > 0 ? get_medium_slot_extinction(glass_medium).rgb + get_medium_slot_scattering(glass_medium).rgb * (1.0 - get_medium_slot_scattering(glass_medium).a) : float3(0.0);

					if (refractive && !thick_body) {
						float3 tau = glass_medium > 0 ? albedo * optical_transmittance(glass_extinction, max(get_medium_assumed_thickness(world_pos), MEDIUM_PANE_PATH)) : albedo;
						float3 bounces = 1.0 - fresnel_front * fresnel_front * tau * tau;
						pane_reflectance = fresnel_front + (1.0 - fresnel_front) * (1.0 - fresnel_front) * fresnel_front * tau * tau / bounces;
						pane_transmittance = (1.0 - fresnel_front) * (1.0 - fresnel_front) * tau / bounces;
					}


					if (t.additive) {
						float3 specular = (direct_specular + ambient_specular) * specular_coverage * get_pre_exposure();

						if (t.vertex_tint) {
							specular *= t.tint.rgb / max(max(t.tint.r, max(t.tint.g, t.tint.b)), 1e-4) * t.tint.a;
						}

						float3 diffuse = t.display_referred ? float3(0.0) : (direct_diffuse + ambient_diffuse) * get_pre_exposure();

						if (t.vertex_tint) diffuse *= t.tint.rgb * t.tint.a;

						float3 added = t.additive_emission + diffuse + specular;
						o.additive = min(added * fog_transmittance, float3(65504.0)) * transmittance;
						return o;
					}

					if (!refractive) {
						float3 emissive = t.surface.emissive * alpha;
						float3 color = direct_diffuse + ambient_diffuse + (direct_specular + ambient_specular) * specular_coverage + emissive;
						color = color * fog_transmittance + fog_scattered * alpha;
						o.color = float4(min(color * get_pre_exposure(), float3(65504.0)), alpha) * transmittance;
						o.motion = float4(motion, 1.0, 0.0) * alpha * transmittance;
						return o;
					}

					float3 transmission = pane_transmittance;
					float3 reflectance = pane_reflectance;

					if (thick_body) {
						float inside = path_length / float(channel_count);
						float3 absorbed = glass_medium > 0 ? optical_transmittance(glass_extinction, inside) : albedo;
						transmission = (1.0 - fresnel_front) * absorbed * (exit_transmitted / float(channel_count));
						reflectance = float3(fresnel_front);

						float slab = flat_exit / float(channel_count);

						if (slab > 0.0) {
							float3 bounces = 1.0 - fresnel_front * fresnel_front * absorbed * absorbed;
							float3 slab_reflectance = fresnel_front + (1.0 - fresnel_front) * (1.0 - fresnel_front) * fresnel_front * absorbed * absorbed / bounces;
							float3 slab_transmittance = (1.0 - fresnel_front) * (1.0 - fresnel_front) * absorbed / bounces;
							transmission = lerp(transmission, slab_transmittance, slab);
							reflectance = lerp(reflectance, slab_reflectance, slab);
						}
					}

					float schlick_front = F0.x + (1.0 - F0.x) * pow(1.0 - NdotV, 5.0);
					float3 reflectance_scale = reflectance / max(schlick_front, 1e-4);
					ambient_specular *= reflectance_scale;
					direct_specular *= reflectance_scale;
					transmission *= (1.0 - metallic) * refraction_amount;
					float3 emissive = t.surface.emissive;
					float3 color = (direct_diffuse + ambient_diffuse + direct_specular + ambient_specular + emissive) * fog_transmittance + fog_scattered * (1.0 - transmission) + background * transmission;
					o.color = float4(min(color * (alpha * get_pre_exposure()), float3(65504.0)), alpha) * transmittance;
					o.motion = float4(motion, 1.0, 0.0) * alpha * transmittance * (1.0 - dot(transmission, float3(1.0 / 3.0)));
					return o;
								}
]]
local MATERIAL_GLSL = [[
				float2 get_screen_motion(float3 world_pos, float3 prev_world_pos) {
					float4 clip = mul(float4(world_pos, 1.0), mul(lighting_data.view, lighting_data.projection));
					float4 prev_clip = mul(float4(prev_world_pos, 1.0), mul(lighting_data.prev_view, lighting_data.prev_projection));

					if (clip.w <= 0.0001 || prev_clip.w <= 0.0001) return float2(0.0);

					return (clip.xy / clip.w - prev_clip.xy / prev_clip.w) * 0.5;
				}

				// fills what translucent_shade lights, or writes a modulating fragment itself and returns false
				bool translucent_material(out TranslucentInput t) {
					float alpha = get_alpha();

					if (AlphaTest && alpha < factor_model.AlphaCutoff) discard;

					float3 world_pos = in_position;
					int2 pixel = int2(frag_position.xy);
					float transmittance = moments_transmittance(
						fetch_texel(TEXTURE(lighting_data.b0_tex), pixel, 0).r,
						fetch_texel(TEXTURE(lighting_data.moments_tex), pixel, 0),
						moments_warp_depth(distance(world_pos, lighting_data.camera_position.xyz), moments_depth_warp(lighting_data.depth_range, lighting_data.depth_limits))
					);
					float3 geometric_N = get_vertex_normal();
					float curvature = max(
						length(ddx(geometric_N)) / max(length(ddx(world_pos)), 1e-6),
						length(ddy(geometric_N)) / max(length(ddy(world_pos)), 1e-6)
					);
					float3 V = normalize(lighting_data.camera_position.xyz - world_pos);
					float3x3 tbn = get_tbn();
					prepare_terrain_layers(in_uv, in_position);
					float3 N = bend_normal_to_view(get_normal(in_uv, tbn), V);
					float3 albedo = get_albedo();
					float metallic = get_metallic(in_uv);
					float roughness = get_antialiased_roughness(N, get_roughness(in_uv));
					float overlay_cover = 0.0;
					float3 overlay_emissive = float3(0.0);

					if (in_instance_overlay > 0.0) {
						Surface overlay_surface;
						overlay_surface.world_pos = world_pos;
						overlay_surface.geometric_N = geometric_N;
						init_surface_features(overlay_surface, in_uv);
						overlay_surface.albedo = albedo;
						overlay_surface.roughness_alpha = roughness;
						overlay_surface.metallic = metallic;
						overlay_surface.N = N;
						overlay_surface.alpha = 0.0;
						overlay_surface.emissive = float3(0.0);
						SurfaceWeather overlay_weather = SurfaceWeather(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 0.0);
						apply_surface_overlays(overlay_surface, overlay_weather, in_instance_overlay, in_effect_position, in_effect_normal, in_uv);
						albedo = overlay_surface.albedo;
						roughness = overlay_surface.roughness_alpha;
						metallic = overlay_surface.metallic;
						N = overlay_surface.N;
						overlay_emissive = overlay_surface.emissive;
						overlay_cover = overlay_surface.alpha;
						alpha = max(alpha, overlay_cover);
					}

					t.unlit = Unlit;
					t.additive = Additive;
					t.simple_lighting = SimpleLighting;
					t.display_referred = DisplayReferred;
					t.vertex_tint = VertexTint;
					t.tint = in_vertex_color;
					t.additive_emission = float3(0.0);

					if (Unlit) {
						float3 unlit_emission = DisplayReferred ? get_albedo_uv(in_uv) * color_model.ColorMultiplier.a / PRE_EXPOSURE_HEADROOM : get_emissive(in_uv) * color_model.ColorMultiplier.a * get_pre_exposure();

						if (VertexTint) {
							unlit_emission = DisplayReferred ? unlit_emission * in_vertex_color.rgb * in_vertex_color.a : min(get_emissive(in_uv) * in_vertex_color.rgb, float3(EMISSIVE_MAX_LUMINANCE)) * in_vertex_color.a * get_pre_exposure();
						}

						if (!DisplayReferred) unlit_emission *= effect_exposure_gain(lighting_data.exposure_compensation_tex, color_model.ExposureCompensation);

						t.additive_emission = unlit_emission + overlay_emissive * alpha * (VertexTint ? in_vertex_color.a : 1.0) * get_pre_exposure();

						// the empty corners of a glow would take most of the fragment pool when it is drawn large
						if (all(t.additive_emission <= float3(0.0))) {
							set_color(float4(0.0));
							set_motion(float4(0.0));
							set_additive(float4(0.0));
							set_modulate(float4(1.0));
							return false;
						}
					}

					if (VertexTint && !Additive) {
						albedo *= in_vertex_color.rgb;
						alpha *= in_vertex_color.a;
					}

					if (!Unlit && Modulate && !SimpleLighting) {
						float3 factor = 4.5948 * albedo * color_model.ColorMultiplier.rgb;
						set_color(float4(0.0));
						set_motion(float4(0.0));
						set_additive(float4(0.0));
						set_modulate(float4(lerp(float3(1.0), factor, transmittance * color_model.ColorMultiplier.a), 1.0));
						return false;
					}

					if (SimpleLighting) {
						roughness = 1.0;
						metallic = 0.0;
					}

					if (Additive && !Unlit) {
						float3 emission = DisplayReferred ? get_albedo_uv(in_uv) * color_model.ColorMultiplier.a / PRE_EXPOSURE_HEADROOM : get_emissive(in_uv) * color_model.ColorMultiplier.a * get_pre_exposure();

						if (VertexTint) {
							emission = DisplayReferred ? emission * in_vertex_color.rgb * in_vertex_color.a : min(get_emissive(in_uv) * in_vertex_color.rgb, float3(EMISSIVE_MAX_LUMINANCE)) * in_vertex_color.a * get_pre_exposure();
						}

						if (!DisplayReferred) emission *= effect_exposure_gain(lighting_data.exposure_compensation_tex, color_model.ExposureCompensation);

						t.additive_emission = emission;
					}

					Surface surface;
					surface.geometric_N = geometric_N;
					surface.vertex_N = geometric_N;
					surface.world_pos = world_pos;
					init_surface_features(surface, in_uv);
					surface.strand_T = DoubleSided && front_facing ? -tbn[1] : tbn[1];
					surface.strand_tilt = strand_tilt_at(in_uv);
					surface.albedo = albedo;
					surface.alpha = alpha;
					surface.N = N;
					surface.roughness_alpha = roughness;
					surface.metallic = metallic;
					surface.specular = get_specular(in_uv);
					surface.medium_slot = get_medium_slot();
					surface.emissive = get_emissive(in_uv) + overlay_emissive;
					int receiver = int(surface.decal_receiver * 15.0 + 0.5);
					float decal_cover = 0.0;

					if (!Decal && receiver != 0) {
						ProjectedDecalSurface s;
						s.albedo = surface.albedo;
						s.N = surface.N;
						s.roughness = surface.roughness_alpha;
						s.metallic = surface.metallic;
						s.cover = 0.0;

						if (apply_projected_decals(lighting_data.decals, world_pos, ddx(world_pos), ddy(world_pos), geometric_N, receiver, -1.0, s)) {
							surface.albedo = s.albedo;
							surface.N = s.N;
							surface.roughness_alpha = s.roughness;
							surface.metallic = s.metallic;
							surface.alpha = max(surface.alpha, s.cover);
							decal_cover = s.cover;
						}
					}

					t.surface = surface;
					t.frag_coord = frag_position.xy;
					t.world_pos = world_pos;
					t.transmittance = transmittance;
					t.motion = get_screen_motion(world_pos, in_prev_position);
					t.curvature = curvature;
					t.refractive = !SimpleLighting && refraction.amount > 0.0;
					t.refraction_params = float4(refraction.amount * (1.0 - max(overlay_cover, decal_cover)), refraction.ior, refraction.abbe, refraction.thickness);
					return true;
				}
]]

local function get_material_glsl()
	return string.format("#define PRE_EXPOSURE_HEADROOM %.1f\n", post_source.PRE_EXPOSURE_HEADROOM) .. model_pipeline.BuildPBRSurfaceGlsl("lighting_data", true, "lighting_data") .. surface_overlays.GetGLSL("lighting_data") .. projected_decals.GetGLSL() .. exposure_compensation.GetGLSL() .. translucent_moments.GLSL .. post_source.GetPreExposureGLSL("lighting_data") .. ibl.BEND_NORMAL_GLSL .. TRANSLUCENT_GLSL .. MATERIAL_GLSL
end

local function get_lighting_glsl()
	return FRAG_COORD_GLSL .. blur.GetEdgeDefine("mirror") .. blur.GLSL .. [[
				// a box of w pixels has the variance of a gaussian of w / sqrt(12)
				float3 refraction_background(float2 uv, float blur_pixels) {
					return blur_sample_sigma(TEXTURE(lighting_data.refraction_tex), uv, blur_pixels * 0.28867513, float2(texture_size(TEXTURE(lighting_data.refraction_tex), 0))).rgb;
				}
			]] .. medium_common.GetGLSL() .. glsl_common.GetHashGLSL() .. glsl_common.GetFresnelGLSL() .. (
			scene_hits.RAY_QUERY and
			optical_rays.GetGLSL() or
			""
		) .. air_grid.GetGLSL("gi_data") .. surface_lighting.GetGLSL("lighting_data", scene_hits.RAY_QUERY, TRANSLUCENT_LIGHT_LIMIT) .. gi.GetCommonGLSL() .. (
			scene_hits.RAY_QUERY and
			scene_hits.GetGLSL("lighting_data", true) .. scene_hits.GetDirectionGLSL()
			or
			""
		) .. screen_refraction.GetGLSL("lighting_data") .. froxel_fog.GetSliceGLSL("lighting_data") .. froxel_fog.GetViewDirGLSL("lighting_data") .. [[
				float get_fog_sun_visibility(float3 world_pos, float3 sun_dir) {
					return calculateShadow(world_pos, sun_dir, sun_dir) * get_cloud_shadow(world_pos);
				}
			]] .. froxel_fog.GetGLSL("lighting_data") .. froxel_fog.GetHaloGLSL("lighting_data") .. depth_fog.GetGLSL() .. [[

				float3 get_gi_irradiance(float2 screen_uv, float3 world_pos, float3 facing_N, float3 V, bool use_probes, out float sky_visibility) {
					float3 irradiance;
					bool behind_is_sky = sample_texture(TEXTURE(lighting_data.depth_tex), screen_uv).r <= 0.0;

					if (lighting_data.gi_screen_tex < 0 || behind_is_sky) {
						sky_visibility = 1.0;
						irradiance = sample_environment_irradiance(lighting_data.env_irradiance_tex, facing_N);
					} else {
						float4 gi = sample_texture(TEXTURE(lighting_data.gi_screen_tex), screen_uv);
						sky_visibility = gi.a;
						irradiance = gi.rgb;
					}

					if (!use_probes) return irradiance;

					#ifdef SCENE_HITS
					if (world_cache_available()) {
						// a translucent surface is a surface: it reads the cell it lies in, as a gi ray landing on it would. the pick among the cells around the pixel changes per frame, which the temporal resolve averages. it has no denoiser, so it takes the cell's long average: a cell in dim light changes visibly from one sample to the next
						float3 direct;
						float3 cached;
						float3 u = pcg3d_unorm(uint3(uint2(tl_frag_coord), uint(lighting_data.time * 60.0) + 0x51u));
						world_cache_steady = true;

						if (world_cache_irradiance(world_pos, facing_N, world_pos + facing_N * 0.02 * gi_data.view_scale, float4(u, frac(u.x * 61.0 + u.y * 17.0)), 0u, direct, cached)) return cached + world_cache_emitted;
					}
					#endif

					if (!gi_available() || !gi_in_volume(world_pos)) return irradiance;

					float weight;
					float4 air = gi_sample_irradiance(world_pos, facing_N, facing_N, weight);

					if (!(weight > 0.0)) return irradiance;

					sky_visibility = air.a;
					return air.rgb;
				}

]] .. screen_reconstruct.GetWorldPosFromUVGLSL("lighting_data", {function_name = "get_scene_pos"}) .. [[

				static float3 exit_irradiance;
				static float exit_sky_visibility;
				static float3 exit_world_pos;
				static float3 exit_N;
				static float exit_perceptual_roughness;

				float3 get_exit_environment(float3 dir) {
					return blend_probe_reflections(
						lerp(exit_irradiance, sample_environment_specular(lighting_data.env_tex, dir, exit_N, exit_perceptual_roughness), exit_sky_visibility),
						dir,
						exit_perceptual_roughness,
						exit_world_pos
					);
				}

				static const int MAX_REFRACTION_RAYS = 12;
				static int refraction_ray_count = 0;
				static float3 refraction_ray_origin[MAX_REFRACTION_RAYS];
				static float3 refraction_ray_dir[MAX_REFRACTION_RAYS];
				static int refraction_ray_channel[MAX_REFRACTION_RAYS];
				static float refraction_ray_weight[MAX_REFRACTION_RAYS];

				static const int MAX_SCREEN_READS = 12;
				static int screen_read_count = 0;
				static float2 screen_read_uv[MAX_SCREEN_READS];
				static float screen_read_blur[MAX_SCREEN_READS];
				static float3 screen_read_scale[MAX_SCREEN_READS];
				static int screen_read_channel[MAX_SCREEN_READS];

				void queue_screen_read(int channel, float2 uv, float blur_pixels, float3 scale) {
					screen_read_uv[screen_read_count] = uv;
					screen_read_blur[screen_read_count] = blur_pixels;
					screen_read_scale[screen_read_count] = scale;
					screen_read_channel[screen_read_count] = channel;
					screen_read_count++;
				}

				// the environment, scene traces and screen reads are left to the caller (env_weight, refraction_ray_*, screen_read_*), so each has one call site
				void queue_refracted_background(int channel, float3 surface_pos, float3 exit_pos, float3 exit_normal, float3 dir, float reach, float roughness, out float env_weight) {
					float3 hash_state = pcg3d_unorm(uint3(uint2(tl_frag_coord), uint(lighting_data.time * 60.0)));
					float spin = hash_state.x;
					float jitter = hash_state.y;

					env_weight = 0.0;

					int samples = roughness < 0.04 ? 1 : 4;
					float3 tangent = normalize(cross(dir, abs(dir.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
					float3 bitangent = cross(dir, tangent);
					float weight = 1.0 / float(samples);

					float to_absolute = 1.0 / get_pre_exposure();

					for (int s = 0; s < samples; s++) {
						float3 ray_dir = dir;

						if (samples > 1) {
							float radius = roughness * sqrt((float(s) + jitter) / float(samples));
							float phi = 6.2831853 * (float(s) / float(samples) + spin);
							ray_dir = normalize(dir + (tangent * cos(phi) + bitangent * sin(phi)) * radius);
						}

						float2 uv;
						float travel;
						float3 through_tint = float3(1.0);
						#ifdef SCENE_HITS
						if (lighting_data.refraction_rays != 0 && scene_hits_ready()) {
							// a ray that leaves a solid nearly along its surface must start outside it, or it meets the solid again
							float3 origin = exit_pos + exit_normal * 0.05 * lighting_data.view_scale + ray_dir * 0.02 * lighting_data.view_scale;
							float hit_t = scene_hit_distance(origin, ray_dir, SCENE_HIT_MAX_DISTANCE);

							if (hit_t >= SCENE_HIT_MAX_DISTANCE) {
								env_weight += weight;
								continue;
							}

							float3 hit_screen = screen_refraction_project(origin + ray_dir * hit_t);

							if (hit_screen.z <= -1.0 || !screen_refraction_on_screen(hit_screen.xy) || sample_texture(TEXTURE(lighting_data.depth_tex), hit_screen.xy).r > hit_screen.z * 1.02 + 1e-6) {
								refraction_ray_origin[refraction_ray_count] = origin;
								refraction_ray_dir[refraction_ray_count] = ray_dir;
								refraction_ray_channel[refraction_ray_count] = channel;
								refraction_ray_weight[refraction_ray_count] = weight;
								refraction_ray_count++;
								continue;
							}

							uv = hit_screen.xy;
							travel = distance(exit_pos, origin + ray_dir * hit_t);

							// the screen already holds the fog and water volumes on the way, only the glass drawn with this pass is missing from it
							if (lighting_data.optical_tint != 0) through_tint = get_optical_tint_ray(origin, ray_dir, hit_t, true, false);
						} else
						#endif
						if (!screen_refraction_trace(surface_pos, exit_pos, ray_dir, reach, jitter, uv, travel)) {
							float outside = length(uv - clamp(uv, float2(0.0), float2(1.0)));
							float edge_blur = 1.0 + outside * lighting_data.render_size.y * 0.25;
							float far_outside = smoothstep(0.5, 2.0, outside);
							queue_screen_read(channel, clamp(uv, float2(0.0), float2(1.0)), edge_blur, float3((1.0 - far_outside) * weight * to_absolute));
							env_weight += far_outside * weight;
							continue;
						}

						float3 target = exit_pos + ray_dir * travel;
						float view_depth = max(-(mul(float4(target, 1.0), lighting_data.view)).z, 1e-3);
						float blur_pixels = roughness * travel * abs(lighting_data.projection[1][1]) * 0.5 * lighting_data.render_size.y / view_depth;

						if (samples > 1) blur_pixels *= 0.5;

						queue_screen_read(channel, uv, blur_pixels, through_tint * (to_absolute * weight));
					}
				}
	]] .. TRANSLUCENT_GLSL .. SHADE_GLSL
end

local FORWARD_MAIN = [[
				void main() {
					TranslucentInput t;

					if (!translucent_material(t)) return;

					TranslucentOutput o = translucent_shade(t);
					set_color(o.color);
					set_motion(o.motion);
					set_additive(float4(o.additive, 0.0));
					set_modulate(float4(1.0));
				}
]]
-- the deferred material pass stores each lit fragment for translucent_light instead of lighting it
local DEFERRED_MAIN = [[
				// storing a fragment is a side effect, which would run before the depth test without this; translucent draws write no depth, so testing early is exact
				[earlydepthstencil]
				void main() {
					set_color(float4(0.0));
					set_motion(float4(0.0));
					set_additive(float4(0.0));
					set_modulate(float4(1.0));
					TranslucentInput t;

					if (!translucent_material(t)) return;

					uint index = tf_alloc(int2(frag_position.xy));

					if (index == TF_NONE) return;

					gbuffer_set_defaults();
					write_surface_features(t.surface);
					tf_store_targets(index);
					tf_store(index, 2u, asuint(distance(t.world_pos, lighting_data.camera_position.xyz)));
					tf_store(index, 3u, asuint(t.transmittance));
					tf_store(index, 4u, asuint(t.surface.alpha));
					tf_store(index, 5u, packHalf2x16(t.motion));
					tf_store(index, 6u, (t.unlit ? 1u : 0u) | (t.additive ? 2u : 0u) | (t.simple_lighting ? 4u : 0u) | (t.display_referred ? 8u : 0u) | (t.vertex_tint ? 16u : 0u) | (t.refractive ? 32u : 0u));
					tf_store(index, 7u, packHalf2x16(t.refraction_params.xy));
					tf_store(index, 8u, packHalf2x16(t.refraction_params.zw));
					tf_store(index, 9u, asuint(t.curvature));
					tf_store(index, 10u, packHalf2x16(min(t.additive_emission.xy, float2(65504.0))));
					tf_store(index, 11u, packHalf2x16(float2(min(t.additive_emission.z, 65504.0), 0.0)));
					tf_store(index, 12u, packUnorm4x8(clamp(t.tint, 0.0, 1.0)));
				}
]]

local function get_surface_shader()
	if fragments.deferred:Get() then
		return get_material_glsl() .. fragments.GetWriteGLSL("lighting_data") .. gbuffer_layout.GetFieldEncodeGLSL() .. DEFERRED_MAIN
	end

	return get_material_glsl() .. get_lighting_glsl() .. FORWARD_MAIN
end

local camera_block = {
	Name = "translucent_camera",
	Block = {
		render3d.camera_block,
		render3d.prev_camera_block,
		surface_overlays.block,
		exposure_compensation.block,
	},
	UploadScope = "frame",
}
-- the surface pass takes its camera from the lighting block, as a separate camera block would put it one dynamic
-- uniform buffer over the 15 a pipeline layout may have on nvidia
local surface_uniform_buffers = model_pipeline.GetPBRUniformBuffers()
table.insert(
	surface_uniform_buffers,
	1,
	{
		Name = "lighting_data",
		Block = {
			surface_lighting.block,
			render3d.prev_camera_block,
			surface_overlays.block,
			exposure_compensation.block,
			{"reflection_screenspace_roughness", "float"},
			{"reflection_gi_start", "float"},
			{"reflection_gi_end", "float"},
			{"rough_rays", "int"},
			{"hit_max_distance", "float"},
			{"hit_fog", "int"},
			{"frame_index", "int"},
			{"depth_tex", "int"},
			{"refraction_tex", "int"},
			{"b0_tex", "int"},
			{"moments_tex", "int"},
			{"depth_range", "uint64_t"},
			{"depth_limits", "vec4"},
			{"fog", "int"},
			{"refraction_rays", "int"},
			froxel_fog.halo_block,
			fragments.block,
			surface_weather.rain_surface_block,
			{"decals", "uint64_t"},
		},
		Write = function(self, block)
			block.refraction_rays = scene_hits.refraction:Get() and 1 or 0
			block.reflection_screenspace_roughness = 0
			block.reflection_gi_start, block.reflection_gi_end = ibl.GetReflectionGIRange()
			block.rough_rays = scene_hits.rough_rays:Get()
			block.hit_max_distance = scene_hits.max_distance:Get()
			block.hit_fog = scene_hits.fog:Get() and 1 or 0
			block.frame_index = render3d.GetTemporalFrame()
			block.fog = render3d.IsPassEnabled("volumetric_fog") and
				1 or
				render3d.IsPassEnabled("depth_fog") and
				2 or
				0
			froxel_fog.WriteHaloBlock(
				self,
				block,
				block.fog == 1 and froxel_lights.HasHalo() and not media_reference.IsShown(),
				block.fog == 1 and froxel_fog.droplet_spread:Get()
			)
			block.depth_tex = self:GetTextureIndex(gbuffer_layout.GetDepthTexture())
			local b0, moments = translucent_moments.GetTextures()
			block.b0_tex = self:GetTextureIndex(b0)
			block.moments_tex = self:GetTextureIndex(moments)
			translucent_moments.WriteDepthRange(block)
			block.refraction_tex = render3d.refraction_source_requested and
				self:GetTextureIndex(state.refraction_source:GetTexture()) or
				-1
			fragments.WriteBlock(block)
			surface_weather.WriteRainSurfaceBlock(self, block)
			block.decals = projected_decals.GetAddress(self)
			return block
		end,
		UploadScope = "frame",
	}
)
table.insert(
	surface_uniform_buffers,
	{
		Name = "gi_data",
		Block = gi.GetBlockLayout(),
		Write = scene_hits.WriteSharedGIBlock,
		UploadScope = "frame",
	}
)
local moments_uniform_buffers = model_pipeline.GetPBRUniformBuffers()
table.insert(moments_uniform_buffers, 1, camera_block)
table.insert(
	moments_uniform_buffers,
	{
		Name = "moments_data",
		Block = {
			{"depth_range", "uint64_t"},
			{"depth_limits", "vec4"},
		},
		Write = function(self, block)
			translucent_moments.WriteDepthRange(block)
			return block
		end,
		UploadScope = "frame",
	}
)
local CLASSIC_FEATURES = shader_features.TERRAIN + shader_features.PARAMS - shader_features.GRIME + shader_features.REFRACTION
local SURFACE_VARIANTS = "translucent_surface_multi_draw"
local MOMENTS_VARIANTS = "translucent_moments_surface_multi_draw"

-- frame: the descriptor set to bind, the current frame's unless a compute pass names the slot it dispatches with
local function bind_surface(surface, cmd, frame)
	if not surface then return end

	frame = frame or render.GetCurrentFrame()

	if not surface.pipeline.descriptor_sets[frame] then frame = 1 end

	surface.surface_lighting_sets = surface.surface_lighting_sets or {}
	froxel_fog.BindVolume(surface, frame)
	local grid = light_grid.GetBuffer(cmd)
	local occlusion = light_occlusion.GetOcclusionTexture()
	local bound = surface.surface_lighting_sets[frame]

	if not bound or bound.grid ~= grid or bound.occlusion ~= occlusion then
		surface.surface_lighting_sets[frame] = {grid = grid, occlusion = occlusion}
		surface:UpdateDescriptorSet("storage_buffer", frame, BINDING_LIGHT_GRID, 0, grid, grid:GetSize())
		surface:UpdateDescriptorSet(
			"combined_image_sampler",
			frame,
			BINDING_OCCLUSION_MAP,
			0,
			unpack(light_occlusion.GetOcclusionDescriptor())
		)
	end

	if scene_hits.RAY_QUERY then
		scene_hits.Bind(surface, cmd, frame, SCENE_BINDINGS)
	end
end

local light_descriptor_sets = {
	{
		type = "storage_buffer",
		binding_index = BINDING_LIGHT_GRID,
		stageFlags = "compute",
	},
	{
		type = "combined_image_sampler",
		binding_index = BINDING_OCCLUSION_MAP,
		stageFlags = "compute",
	},
	{
		type = "combined_image_sampler",
		binding_index = 0,
		set_index = 2,
		stageFlags = "compute",
		args = froxel_fog.GetVolumeDescriptor,
	},
}

if scene_hits.RAY_QUERY then
	table.add(light_descriptor_sets, scene_hits.GetDescriptorSets(SCENE_BINDINGS, "compute"))
end

-- lights the fragments the deferred material pass stored, per pixel, and adds them to the accumulation
local function get_light_shader()
	if not fragments.deferred:Get() then return "void main() {}" end

	return get_lighting_glsl() .. surface_weather.GetRainSurfaceGLSL("lighting_data") .. fragments.GetReadGLSL("lighting_data") .. surface_features.GetDecodeFunctionGLSL() .. [[
				TranslucentInput tf_read(uint index) {
					TFWords w = TFWords(lighting_data.fragment_records);
					uint o = index * TF_WORDS;
					uint pixel = w.w[o];
					TranslucentInput t;
					t.frag_coord = float2(float(pixel & 0xFFFFu), float(pixel >> 16u)) + 0.5;
					float2 uv = t.frag_coord / lighting_data.render_size;
					float3 dir = normalize(get_scene_pos(uv, 0.5) - lighting_data.camera_position.xyz);
					t.world_pos = lighting_data.camera_position.xyz + dir * asfloat(w.w[o + 2u]);
					t.transmittance = asfloat(w.w[o + 3u]);
					t.motion = unpackHalf2x16ToFloat(w.w[o + 5u]);
					uint flags = w.w[o + 6u];
					t.unlit = (flags & 1u) != 0u;
					t.additive = (flags & 2u) != 0u;
					t.simple_lighting = (flags & 4u) != 0u;
					t.display_referred = (flags & 8u) != 0u;
					t.vertex_tint = (flags & 16u) != 0u;
					t.refractive = (flags & 32u) != 0u;
					t.refraction_params = float4(unpackHalf2x16ToFloat(w.w[o + 7u]), unpackHalf2x16ToFloat(w.w[o + 8u]));
					t.curvature = asfloat(w.w[o + 9u]);
					t.additive_emission = float3(unpackHalf2x16ToFloat(w.w[o + 10u]), unpackHalf2x16ToFloat(w.w[o + 11u]).x);
					t.tint = unpackUnorm4x8ToFloat(w.w[o + 12u]);
					float2 c = float2(float(index), 0.0);
					Surface s;
					s.world_pos = t.world_pos;
					s.V = -dir;
					s.N = gbuffer_normal(c);
					s.geometric_N = normalize(gbuffer_geometric_normal(c));
					s.vertex_N = s.geometric_N;
					decode_surface_features(s, c, int2(lighting_data.render_size));
					s.alpha = asfloat(w.w[o + 4u]);
					t.surface = s;
					return t;
				}

				void main() {
					int2 pixel = int2(thread_id.xy);

					if (any((pixel >= int2(lighting_data.render_size))) || lighting_data.fragment_heads == 0ul) return;

					TFWords heads = TFWords(lighting_data.fragment_heads);
					uint slot = uint(pixel.y) * uint(lighting_data.fragment_width) + uint(pixel.x);
					uint index = heads.w[slot];

					if (index == TF_NONE) return;

					heads.w[slot] = TF_NONE;
					float4 color = float4(0.0);
					float4 motion = float4(0.0);
					float3 additive = float3(0.0);

					while (index != TF_NONE) {
						TranslucentOutput o = translucent_shade(tf_read(index));
						color += o.color;
						motion += o.motion;
						additive += o.additive;
						index = TFWords(lighting_data.fragment_records).w[index * TF_WORDS + 1u];
					}

					out_color[pixel] = out_color[pixel] + color;
					out_motion[pixel] = out_motion[pixel] + motion;
					out_additive[pixel] = out_additive[pixel] + float4(additive, 0.0);
				}
	]]
end

local passes = {
	{
		Name = "translucent_moments",
		ColorFormat = {
			{"r32_sfloat", {"b0", "r"}},
			{"r32g32b32a32_sfloat", {"moments", "rgba"}},
		},
		DepthFormat = gbuffer_layout.DEPTH_FORMAT,
		ReadOnlyDepth = gbuffer_layout.GetDepthTexture,
		ClearColors = {{0, 0, 0, 0}, {0, 0, 0, 0}},
		OnPreDraw = function(self, cmd)
			bind_surface(render3d.pipelines.translucent_surface, cmd)

			for _, name in ipairs({"translucent_surface", "translucent_moments_surface"}) do
				if render3d.HasPipelineVariants(name) then
					for _, pipeline in pairs(render3d.GetPipelineVariants(name)) do
						if render3d.IsPipelineReady(pipeline) then
							if name == "translucent_surface" then bind_surface(pipeline, cmd) end

							pipeline.prepared_frame = system.GetFrameNumber()
						end
					end
				end
			end

			if render3d.HasPipelineVariants(SURFACE_VARIANTS) then
				for variant, drawn in pairs(scene_draw.GetDrawnVariants(1)) do
					if drawn then
						bind_surface(render3d.GetPipelineVariant(SURFACE_VARIANTS, variant), cmd)
					end
				end
			end

			if fragments.deferred:Get() then
				local size = render3d.GetRenderSize()
				fragments.Prepare(cmd, size.x, size.y)
			end

			render3d.refraction_source_requested = false
			render3d.translucent_depth_near = math.huge
			render3d.translucent_depth_far = 0
			event.Call("PreDraw3DTranslucent")

			if scene_draw.GetTranslucentRangeAddress() ~= 0 and scene_draw.HasRefractiveRows() then
				render3d.RequestRefractionSource()
			end

			if render3d.refraction_source_requested then update_refraction_source(cmd) end
		end,
		OnDraw = function(self, cmd)
			if not translucent_moments.HasWork() then return end

			render3d.translucent_pipeline = "translucent_moments_surface"
			render3d.translucent_features = CLASSIC_FEATURES
			render3d.translucent_scope = "translucent_moments"
			render3d.translucent_variants = MOMENTS_VARIANTS
			event.Call("Draw3DTranslucent")
			translucent_extras.Draw("moments", cmd)
		end,
		Fragment = {Shader = "void main() { set_b0(0.0); set_moments(float4(0.0)); }"},
	},
	{
		Name = "translucent_moments_surface",
		DrawInPrerender = false,
		DontCreateFramebuffers = true,
		ColorFormat = {
			{"r32_sfloat", {"b0", "r"}},
			{"r32g32b32a32_sfloat", {"moments", "rgba"}},
		},
		DepthFormat = gbuffer_layout.DEPTH_FORMAT,
		Vertex = model_pipeline.CreateVertexStage{
			normal = true,
			tangent = true,
			uv = true,
			texture_blend = true,
			vertex_color = true,
			camera_block_name = "translucent_camera",
			uniform_buffers = {camera_block},
		},
		Fragment = {
			UniformBuffers = moments_uniform_buffers,
			Shader = model_pipeline.BuildPBRSurfaceGlsl("translucent_camera", true) .. translucent_moments.GLSL .. [[
				void main() {
					float alpha = get_alpha();

					if (AlphaTest && alpha < factor_model.AlphaCutoff) discard;

					if (VertexTint && !Unlit) alpha *= in_vertex_color.a;

					float absorbance = (Additive || Modulate) ? 0.0 : -log(max(1.0 - alpha, 1e-3));
					float depth = moments_warp_depth(distance(in_position, translucent_camera.camera_position), moments_depth_warp(moments_data.depth_range, moments_data.depth_limits));
					float depth2 = depth * depth;
					set_b0(absorbance);
					set_moments(float4(depth, depth2, depth2 * depth, depth2 * depth2) * absorbance);
				}
			]],
		},
		CullMode = orientation.CULL_MODE,
		FrontFace = orientation.FRONT_FACE,
		Blend = true,
		SrcColorBlendFactor = "one",
		DstColorBlendFactor = "one",
		ColorBlendOp = "add",
		SrcAlphaBlendFactor = "one",
		DstAlphaBlendFactor = "one",
		AlphaBlendOp = "add",
		ColorBlend = {attachments = {{}, translucent_moments.ADDITIVE}},
		DepthTest = true,
		DepthWrite = false,
		DepthCompareOp = "greater_or_equal",
	},
	{
		Name = "translucent_accumulate",
		ColorImageUsage = {"storage"},
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r16g16b16a16_sfloat", {"motion", "rgba"}},
			{"r16g16b16a16_sfloat", {"additive", "rgba"}},
			{"r16g16b16a16_sfloat", {"modulate", "rgba"}},
		},
		DepthFormat = gbuffer_layout.DEPTH_FORMAT,
		ReadOnlyDepth = gbuffer_layout.GetDepthTexture,
		ClearColors = {{0, 0, 0, 0}, {0, 0, 0, 0}, {0, 0, 0, 0}, {1, 1, 1, 1}},
		OnDraw = function(self, cmd)
			if not translucent_moments.HasWork() then return end

			render3d.translucent_pipeline = "translucent_surface"
			render3d.translucent_features = CLASSIC_FEATURES
			render3d.translucent_scope = "translucent_accumulate"
			render3d.translucent_variants = SURFACE_VARIANTS
			event.Call("Draw3DTranslucent")
			translucent_extras.Draw("accumulate", cmd)
		end,
		Fragment = {
			Shader = "void main() { set_color(float4(0.0)); set_motion(float4(0.0)); set_additive(float4(0.0)); set_modulate(float4(1.0)); }",
		},
	},
	{
		Name = "translucent_surface",
		DescriptorSetCount = scene_hits.RAY_QUERY and render.GetSwapchainImageCount() or nil,
		DrawInPrerender = false,
		DontCreateFramebuffers = true,
		ColorFormat = {
			{"r16g16b16a16_sfloat", {"color", "rgba"}},
			{"r16g16b16a16_sfloat", {"motion", "rgba"}},
			{"r16g16b16a16_sfloat", {"additive", "rgba"}},
			{"r16g16b16a16_sfloat", {"modulate", "rgba"}},
		},
		DepthFormat = gbuffer_layout.DEPTH_FORMAT,
		Vertex = model_pipeline.CreateVertexStage{
			normal = true,
			tangent = true,
			uv = true,
			texture_blend = true,
			vertex_color = true,
			velocity = true,
			instance_overlay = true,
			effect_space = true,
			camera_block_name = "lighting_data",
			uniform_buffers = {surface_uniform_buffers[1]},
		},
		Fragment = {
			PushConstants = {
				{
					Name = "refraction",
					Block = {
						{"amount", "float"},
						{"ior", "float"},
						{"abbe", "float"},
						{"thickness", "float"},
					},
					Write = function(self, block)
						local material = render3d.GetMaterial()
						block.amount = material:GetRefraction()
						block.ior = material:GetEffectiveIOR()
						block.abbe = material:GetAbbeNumber()
						block.thickness = render3d.translucent_thickness
						return block
					end,
				},
			},
			UniformBuffers = surface_uniform_buffers,
			DescriptorSets = surface_descriptor_sets,
			CustomDeclarations = light_grid.GetGLSL(BINDING_LIGHT_GRID) .. light_occlusion.GetDeclarationGLSL(BINDING_OCCLUSION_MAP) .. (
					scene_hits.RAY_QUERY and
					scene_hits.GetDeclarationGLSL(SCENE_BINDINGS, true) or
					""
				) .. [[
				[vk::binding(0, 2)] Sampler3D froxel_volume;
			]],
			Shader = get_surface_shader(),
		},
		CullMode = orientation.CULL_MODE,
		FrontFace = orientation.FRONT_FACE,
		Blend = true,
		SrcColorBlendFactor = "one",
		DstColorBlendFactor = "one",
		ColorBlendOp = "add",
		SrcAlphaBlendFactor = "one",
		DstAlphaBlendFactor = "one",
		AlphaBlendOp = "add",
		ColorBlend = {
			attachments = {
				{},
				translucent_moments.ADDITIVE,
				translucent_moments.ADDITIVE,
				translucent_moments.MULTIPLY,
			},
		},
		DepthTest = true,
		DepthWrite = false,
		DepthCompareOp = "greater_or_equal",
	},
	{
		Name = "translucent_light",
		ComputePass = true,
		LocalSize = {x = 8, y = 8, z = 1},
		IsEnabled = function()
			return fragments.deferred:Get() and translucent_moments.HasWork()
		end,
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba16f",
				DstStage = "fragment",
				GetTexture = function()
					return render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("color")
				end,
			},
			{
				Name = "out_motion",
				Format = "rgba16f",
				DstStage = "fragment",
				GetTexture = function()
					return render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("motion")
				end,
			},
			{
				Name = "out_additive",
				Format = "rgba16f",
				DstStage = "fragment",
				GetTexture = function()
					return render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("additive")
				end,
			},
		},
		UniformBuffers = {surface_uniform_buffers[1], surface_uniform_buffers[#surface_uniform_buffers]},
		DescriptorSets = light_descriptor_sets,
		CustomDeclarations = light_grid.GetGLSL(BINDING_LIGHT_GRID) .. light_occlusion.GetDeclarationGLSL(BINDING_OCCLUSION_MAP) .. (
				scene_hits.RAY_QUERY and
				scene_hits.GetDeclarationGLSL(SCENE_BINDINGS, true) or
				""
			) .. [[
			[vk::binding(0, 2)] Sampler3D froxel_volume;
		]],
		OnDraw = function(self, cmd, fb, frame, desc)
			cmd:PipelineBarrier{
				srcStage = {"fragment", "color_attachment_output"},
				dstStage = "compute",
				memoryBarrier = true,
			}
			bind_surface(self, cmd, desc)
			self:UploadConstants()
			local size = render3d.GetRenderSize()
			self.pipeline:DispatchForSize(cmd, size.x, size.y, 1, desc, self.dynamic_offsets)
		end,
		Shader = get_light_shader(),
	},
	{
		Name = "translucent_modulate",
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		DontCreateFramebuffers = true,
		TargetFramebuffer = post_source.GetRawSceneSourceFramebuffer,
		OnDraw = function(self, cmd)
			if not translucent_moments.HasWork() then return end

			self:UploadConstants()
			cmd:Draw(3, 1, 0, 0)
		end,
		Fragment = {
			UniformBuffers = {
				{
					Name = "modulate_composite",
					Block = {
						{"modulate_tex", "int"},
					},
					Write = function(self, block)
						block.modulate_tex = self:GetTextureIndex(render3d.pipelines.translucent_accumulate:GetFramebuffer():GetAttachment("modulate"))
						return block
					end,
				},
			},
			Shader = [[
				void main() {
					set_color(float4(fetch_texel(TEXTURE(modulate_composite.modulate_tex), int2(frag_position.xy), 0).rgb, 1.0));
				}
			]],
		},
		Blend = true,
		SrcColorBlendFactor = "zero",
		DstColorBlendFactor = "src_color",
		ColorBlendOp = "add",
		SrcAlphaBlendFactor = "zero",
		DstAlphaBlendFactor = "one",
		AlphaBlendOp = "add",
	},
	{
		Name = "translucent",
		ColorFormat = {{"r16g16b16a16_sfloat", {"color", "rgba"}}},
		DontCreateFramebuffers = true,
		TargetFramebuffer = post_source.GetRawSceneSourceFramebuffer,
		OnDraw = function(self, cmd)
			if not translucent_moments.HasWork() then return end

			self:UploadConstants()
			cmd:Draw(3, 1, 0, 0)
		end,
		Fragment = {
			UniformBuffers = {
				{
					Name = "translucent_composite",
					Block = {
						{"b0_tex", "int"},
						{"accumulated_tex", "int"},
						{"additive_tex", "int"},
					},
					Write = function(self, block)
						block.b0_tex = self:GetTextureIndex(translucent_moments.GetTextures())
						local accumulate = render3d.pipelines.translucent_accumulate:GetFramebuffer()
						block.accumulated_tex = self:GetTextureIndex(accumulate:GetAttachment("color"))
						block.additive_tex = self:GetTextureIndex(accumulate:GetAttachment("additive"))
						return block
					end,
				},
			},
			Shader = [[
				void main() {
					int2 pixel = int2(frag_position.xy);
					float4 accumulated = fetch_texel(TEXTURE(translucent_composite.accumulated_tex), pixel, 0);

					float3 additive = fetch_texel(TEXTURE(translucent_composite.additive_tex), pixel, 0).rgb;

					if (accumulated.a <= 0.0 && dot(additive, float3(1.0)) <= 0.0) discard;

					float transmittance = exp(-fetch_texel(TEXTURE(translucent_composite.b0_tex), pixel, 0).r);
					float3 covering = accumulated.a > 0.0 ? accumulated.rgb * ((1.0 - transmittance) / accumulated.a) : float3(0.0);
					set_color(float4(covering + additive, transmittance));
				}
			]],
		},
		Blend = true,
		SrcColorBlendFactor = "one",
		DstColorBlendFactor = "src_alpha",
		ColorBlendOp = "add",
		SrcAlphaBlendFactor = "zero",
		DstAlphaBlendFactor = "one",
		AlphaBlendOp = "add",
	},
}

if strands.IsSupported() then
	-- hairs are behind everything translucent
	local built = strand_passes.BuildPasses{
		UniformBuffers = {surface_uniform_buffers[1], surface_uniform_buffers[#surface_uniform_buffers]},
		DescriptorSets = light_descriptor_sets,
		CustomDeclarations = light_grid.GetGLSL(BINDING_LIGHT_GRID) .. light_occlusion.GetDeclarationGLSL(BINDING_OCCLUSION_MAP) .. (
				scene_hits.RAY_QUERY and
				scene_hits.GetDeclarationGLSL(SCENE_BINDINGS, true) or
				""
			) .. [[
			[vk::binding(0, 2)] Sampler3D froxel_volume;
		]],
		Bind = bind_surface,
		Shader = get_lighting_glsl() .. surface_weather.GetRainSurfaceGLSL("lighting_data"),
	}

	for i, pass in ipairs(built) do
		table.insert(passes, i, pass)
	end

	for i, pass in ipairs(passes) do
		if pass.Name == "translucent_light" then
			table.insert(passes, i + 1, strand_passes.BuildMotionPass())

			break
		end
	end
end

local multi_draw_block = {
	Name = "translucent_draw",
	Block = {
		{"batches", "uint64_t"},
		{"instances", "uint64_t"},
		{"prev_instances", "uint64_t"},
		{"thicknesses", "uint64_t"},
		{"draw_groups", "uint64_t"},
		{"time", "float"},
		{"prev_time", "float"},
		{"detail_time", "float"},
		{"prev_detail_time", "float"},
	},
	Write = function(self, block)
		block.batches = self.draw_batches_address
		block.instances = self.draw_instances_address
		block.prev_instances = self.draw_prev_instances_address
		block.thicknesses = self.draw_thicknesses_address or 0
		block.draw_groups = self.draw_groups_address or 0
		block.time = atmosphere.GetWindTime()
		block.prev_time = atmosphere.GetPreviousWindTime()
		block.detail_time = atmosphere.GetWindDetailTime()
		block.prev_detail_time = atmosphere.GetPreviousWindDetailTime()
		return block
	end,
}

local function build_multi_draw_pass(source, uniform_buffers, with_thickness, bits)
	local pass = {}

	for k, v in pairs(source) do
		pass[k] = v
	end

	pass.Name = source.Name .. "_multi_draw"
	pass.Vertex = model_pipeline.CreateMultiDrawVertexStage{
		normal = true,
		tangent = true,
		uv = true,
		texture_blend = true,
		vertex_color = true,
		velocity = true,
		instance_overlay = with_thickness or nil,
		effect_space = with_thickness or nil,
		camera_block_name = uniform_buffers[1].Name,
		uniform_buffers = {uniform_buffers[1], multi_draw_block},
		batches_expr = "translucent_draw.batches",
		instances_expr = "translucent_draw.instances",
		prev_instances_expr = "translucent_draw.prev_instances",
		batch_index_expr = "(translucent_draw.draw_groups != 0ul ? PBRDrawGroupData(translucent_draw.draw_groups).g[draw_id] : uint(draw_id))",
		instance_thickness_expr = with_thickness and
			"PBRBatchThicknessData(translucent_draw.thicknesses).t[instance_id]" or
			nil,
		time_expr = "translucent_draw.time",
		prev_time_expr = "translucent_draw.prev_time",
		detail_time_expr = "translucent_draw.detail_time",
		prev_detail_time_expr = "translucent_draw.prev_detail_time",
	}
	local fragment = {}

	for k, v in pairs(source.Fragment) do
		fragment[k] = v
	end

	fragment.PushConstants = nil
	fragment.UniformBuffers = {}

	for _, ubo in ipairs(uniform_buffers) do
		table.insert(fragment.UniformBuffers, ubo)
	end

	table.insert(fragment.UniformBuffers, multi_draw_block)
	fragment.CustomDeclarations = (
			source.Fragment.CustomDeclarations or
			""
		) .. shader_features.GetDefines(bits) .. string.format(
			"[vk::location(%d)] nointerpolation in uint in_batch;\n",
			pass.Vertex.BatchLocation
		) .. model_pipeline.BuildPBRBatchRecordGlsl("translucent_draw.batches", "in_batch")

	if with_thickness then
		fragment.CustomDeclarations = fragment.CustomDeclarations .. [[
			struct RefractionView {
				float amount;
				float ior;
				float abbe;
				float thickness;
			};
			static RefractionView refraction;
		]]
		local main
		local init = 1

		while true do
			local found = source.Fragment.Shader:find("void main() {", init, true)

			if not found then break end

			main = found
			init = found + 1
		end

		assert(main, "no main in the surface shader")
		fragment.Shader = source.Fragment.Shader:sub(1, main - 1) .. [[
			void main() {
				refraction = RefractionView(SURFACE_REFRACTION != 0 ? refraction_record.amount : 0.0, refraction_record.ior, refraction_record.abbe, in_instance_thickness);
		]] .. source.Fragment.Shader:sub(main + #"void main() {")
	end

	pass.Fragment = fragment
	return pass
end

do
	local FEATURES = shader_features.TERRAIN + shader_features.OVERLAYS + shader_features.PARAMS - shader_features.GRIME + shader_features.REFRACTION
	local sources = {}

	for _, pass in ipairs(passes) do
		sources[pass.Name] = pass
	end

	local function with_features(source, bits)
		local pass = table.shallow_copy(source)
		pass.Fragment = table.shallow_copy(source.Fragment)
		pass.Fragment.CustomDeclarations = (source.Fragment.CustomDeclarations or "") .. shader_features.GetDefines(bits)
		return pass
	end

	for i, pass in ipairs(passes) do
		if pass.Name == "translucent_surface" or pass.Name == "translucent_moments_surface" then
			passes[i] = with_features(pass, 0)
			render3d.RegisterPipelineVariants(
				pass.Name,
				{
					prewarm = {},
					label = shader_features.GetName,
					save = shader_features.GetName,
					load = shader_features.GetBits,
					build = function(bits)
						return with_features(pass, bits)
					end,
				}
			)
		end
	end

	local function register(name, build)
		render3d.RegisterPipelineVariants(
			name,
			{
				prewarm = {scene_draw.GetVariant(scene_draw.SHAPE_PLAIN, 0)},
				save = scene_draw.SaveVariant,
				load = scene_draw.LoadVariant,
				label = function(variant)
					local features = shader_features.GetName(scene_draw.GetVariantBits(variant))
					return features ~= "" and features or "lean"
				end,
				build = build,
			}
		)
	end

	register(MOMENTS_VARIANTS, function(variant)
		return build_multi_draw_pass(
			sources.translucent_moments_surface,
			{camera_block, moments_uniform_buffers[#moments_uniform_buffers]},
			false,
			scene_draw.GetVariantBits(variant)
		)
	end)

	register(SURFACE_VARIANTS, function(variant)
		return build_multi_draw_pass(
			sources.translucent_surface,
			{surface_uniform_buffers[1], surface_uniform_buffers[#surface_uniform_buffers]},
			true,
			scene_draw.GetVariantBits(variant)
		)
	end)

	scene_draw.SetVariantKind(1, {MOMENTS_VARIANTS, SURFACE_VARIANTS}, FEATURES, false)
end

-- before the accumulation is laid over the scene
for i, pass in ipairs(passes) do
	if pass.Name == "translucent_modulate" then
		for j, phantom_pass in ipairs(import("goluwa/render3d/vfx/phantoms_pass.lua")) do
			table.insert(passes, i + j - 1, phantom_pass)
		end

		break
	end
end

for _, extra in ipairs(translucent_extras.list) do
	for _, pass in ipairs(extra.BuildPasses()) do
		table.insert(passes, pass)
	end
end

return RenderPass.RegisterPass{
	Name = "translucent",
	Group = "translucency",
	Pipelines = passes,
}
