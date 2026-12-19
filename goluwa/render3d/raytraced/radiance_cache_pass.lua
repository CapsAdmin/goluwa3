local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local media = import("goluwa/render3d/media/media.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local render = import("goluwa/render/render.lua")
local Texture = import("goluwa/render/texture.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local scene_hit = import("goluwa/render3d/scene/hit.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local screen_reconstruct = import("goluwa/render3d/core/screen_reconstruct.lua")
local compute_helpers = import("goluwa/render3d/core/compute_helpers.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local world_cache = import("goluwa/render3d/raytraced/world_cache.lua")
local radiance_cache = import("goluwa/render3d/raytraced/radiance_cache.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local caustics = import("goluwa/render3d/raytraced/caustics.lua")
local post_source = import("goluwa/render3d/core/post_source.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local P = radiance_cache.PROBES_PER_AXIS
local CASCADES = radiance_cache.CASCADES
local BINDING_RAY_HITS = 2
local BINDING_HIT = 30
local BINDING_MATERIALS = 5
local BINDING_EMITTERS = 8
local BINDING_SCENE = 10
local BINDING_LIGHT_GRID = 11
local VISIBILITY_RAYS = render.GetDevice().ray_query_supported
local SCENE_DESCRIPTOR = scene_hit.GetDescriptorSets(BINDING_HIT, "compute", VISIBILITY_RAYS and BINDING_SCENE or nil)
local SCENE_GLSL = VISIBILITY_RAYS and
	[[
	#define RADIANCE_CACHE_VISIBILITY_RAYS
	[vk::binding(]] .. BINDING_SCENE .. [[, 0)] RaytracingAccelerationStructure scene_tlas;
]] or
	""
local GUIDE_SHARED_GLSL = [[
	groupshared float4 s_guide[]] .. radiance_cache.GUIDE_TEXELS * radiance_cache.GUIDE_TEXELS .. [[];
	#define RADIANCE_CACHE_GUIDE_FETCH(texel) s_guide[((texel).y % RADIANCE_CACHE_GUIDE_TEXELS) * RADIANCE_CACHE_GUIDE_TEXELS + (texel).x % RADIANCE_CACHE_GUIDE_TEXELS]
]]

local function data_uniform()
	return {
		Name = "radiance_cache_data",
		Block = radiance_cache.GetBlockLayout(),
		Write = function(self, block)
			return radiance_cache.WriteBlock(self, block)
		end,
	}
end

local function common_glsl()
	return glsl_common.GetConstantsGLSL() .. render3d.GetEmissiveGLSL() .. compute_helpers.GetScreenHelpersGLSL() .. gbuffer_layout.GetDecodeGLSL("radiance_cache_data") .. ibl.GetEnvironmentGLSLCode() .. radiance_cache.GetCommonGLSL()
end

local function record_ray_info(name, state)
	local updating = 0

	for c = 0, state.cascade_count - 1 do
		if bit.band(state.update_mask, bit.lshift(1, c)) ~= 0 then
			updating = updating + 1
		end
	end

	local per_cascade = (radiance_cache.RAYS_PER_PROBE + radiance_cache.EMITTER_SAMPLES) * P ^ 3
	gpu_timing.SetInfo(name, "cascades", state.cascade_count)
	gpu_timing.SetInfo(name, "mask", state.update_mask)
	gpu_timing.SetInfo(name, "updating", updating)
	gpu_timing.SetInfo(name, "dispatched", per_cascade * state.cascade_count)
	gpu_timing.SetInfo(name, "rays", per_cascade * updating)
end

local function pass_trace()
	return {
		Name = "radiance_cache_trace",
		ComputePass = true,
		OnPreDraw = function(self, cmd, frame, desc)
			local state = radiance_cache.GetFrameState()
			local tlas = radiance_cache.RTSupported() and scene_rt.GetTLAS(cmd) or nil
			state.rt_ready = tlas ~= nil
			state.tlas = tlas

			if not tlas then return end

			local rt = radiance_cache.GetRTPipeline()
			local params = radiance_cache.WriteRTParams()
			local hits = radiance_cache.GetRayHitBuffer()
			rt:UpdateDescriptorSet("uniform_buffer", desc, 0, 0, params, params:GetSize())
			rt:UpdateDescriptorSet("storage_buffer", desc, 1, 0, hits, hits:GetSize())
			local emitters = scene_emitters.BuildActive(cmd)
			scene_hit.Bind(rt, desc, 10)
			rt:UpdateDescriptorSet("storage_buffer", desc, 6, 0, emitters, emitters:GetSize())

			if radiance_cache.ALPHA_TEST then
				local materials = ray_materials.WriteMaterialBuffer(rt)
				rt:UpdateDescriptorSet("storage_buffer", desc, 9, 0, materials, materials:GetSize())
			end

			rt:UpdateDescriptorSet("acceleration_structure_khr", desc, 2, 0, tlas)
			local probe_data = render3d.pipelines.radiance_cache_probe_data:GetFramebuffer(1):GetAttachment("radiance_cache_probe_data")
			rt:UpdateDescriptorSet(
				"combined_image_sampler",
				desc,
				3,
				0,
				probe_data:GetView(),
				render.CreateSampler(probe_data:GetSamplerConfig())
			)
			local guide = render3d.pipelines.radiance_cache_guide:GetFramebuffer(1):GetAttachment("radiance_cache_guide")
			rt:UpdateDescriptorSet(
				"combined_image_sampler",
				desc,
				4,
				0,
				guide:GetView(),
				render.CreateSampler(guide:GetSamplerConfig())
			)
		end,
		OnDraw = function(self, cmd, fb, frame, desc)
			local state = radiance_cache.GetFrameState()

			if not state.rt_ready then return end

			record_ray_info("radiance_cache_trace", state)
			local hits = radiance_cache.GetRayHitBuffer()
			cmd:PipelineBarrier{
				srcStage = "compute",
				dstStage = "ray_tracing_shader_khr",
				bufferBarriers = {
					{buffer = hits, srcAccessMask = "shader_read", dstAccessMask = "shader_write"},
				},
			}
			radiance_cache.GetRTPipeline():DispatchRays(
				cmd,
				radiance_cache.RAYS_PER_PROBE + radiance_cache.EMITTER_SAMPLES,
				P ^ 3,
				radiance_cache.GetFrameState().cascade_count,
				desc
			)
			cmd:PipelineBarrier{
				srcStage = "ray_tracing_shader_khr",
				dstStage = "compute",
				bufferBarriers = {
					{buffer = hits, srcAccessMask = "shader_write", dstAccessMask = "shader_read"},
				},
			}
		end,
	}
end

local function pass_shade()
	local shade_buffers = {
		{binding_index = BINDING_RAY_HITS},
		{binding_index = BINDING_MATERIALS},
		{binding_index = BINDING_EMITTERS},
		{binding_index = BINDING_LIGHT_GRID},
	}
	return {
		Name = "radiance_cache_shade",
		ComputePass = true,
		ColorFormat = {
			{
				radiance_cache.HALF_PRECISION_RAYS and "r16g16b16a16_sfloat" or "r32g32b32a32_sfloat",
				{"radiance_cache_ray_radiance", "rgba"},
			},
			{
				radiance_cache.HALF_PRECISION_RAYS and "r16g16b16a16_sfloat" or "r32g32b32a32_sfloat",
				{"radiance_cache_ray_local", "rgba"},
			},
		},
		FramebufferSize = {
			x = (radiance_cache.RAYS_PER_PROBE + radiance_cache.EMITTER_SAMPLES) * CASCADES,
			y = P ^ 3,
		},
		FramebufferCount = 1,
		LocalSize = {x = 64, y = 1, z = 1},
		RayGeneration = VISIBILITY_RAYS and
			render.GetDevice().ray_tracing_supported and
			radiance_cache.IsShadeRayGeneration() and
			{declarations = ""} or
			nil,
		StorageImages = {
			{
				Name = "out_ray",
				Format = radiance_cache.HALF_PRECISION_RAYS and "rgba16f" or "rgba32f",
				Access = "writeonly",
				Attachment = "radiance_cache_ray_radiance",
				DstStage = "compute",
			},
			{
				Name = "out_ray_local",
				Format = radiance_cache.HALF_PRECISION_RAYS and "rgba16f" or "rgba32f",
				Access = "writeonly",
				Attachment = "radiance_cache_ray_local",
				DstStage = "compute",
			},
		},
		StorageBuffers = shade_buffers,
		UniformBuffers = {data_uniform()},
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			record_ray_info("radiance_cache_shade", radiance_cache.GetFrameState())
			self.pipeline:DispatchForSize(
				cmd,
				fb.height,
				(
						radiance_cache.RAYS_PER_PROBE + radiance_cache.EMITTER_SAMPLES
					) * radiance_cache.GetFrameState().cascade_count,
				1,
				desc,
				self.dynamic_offsets
			)
		end,
		OnPreDraw = function(self, cmd, frame, desc)
			local hits = radiance_cache.GetRayHitBuffer()
			local materials = ray_materials.WriteMaterialBuffer(self)
			local emitters = scene_emitters.BuildActive(cmd)
			self:UpdateDescriptorSet("storage_buffer", desc, BINDING_EMITTERS, 0, emitters, emitters:GetSize())
			self:UpdateDescriptorSet("storage_buffer", desc, BINDING_RAY_HITS, 0, hits, hits:GetSize())
			self:UpdateDescriptorSet("storage_buffer", desc, BINDING_MATERIALS, 0, materials, materials:GetSize())
			light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)

			if VISIBILITY_RAYS then
				self:UpdateDescriptorSet("acceleration_structure_khr", desc, BINDING_SCENE, 0, scene_rt.GetTLAS(cmd))
			end

			scene_hit.Bind(self, desc, BINDING_HIT)
		end,
		DescriptorSets = SCENE_DESCRIPTOR,
		CustomDeclarations = SCENE_GLSL .. scene_hit.GetGLSL(BINDING_HIT) .. [[
			[vk::binding(]] .. BINDING_RAY_HITS .. [[, 0)] StructuredBuffer<uint4, Std430DataLayout> radiance_cache_hits;
		]] .. light_grid.GetGLSL(BINDING_LIGHT_GRID) .. ray_materials.GetMaterialDeclarationsGLSL(BINDING_MATERIALS) .. scene_emitters.GetDeclarationGLSL(BINDING_EMITTERS),
		Shader = "#define RADIANCE_CACHE_UNSCALED\n" .. ray_materials.GetHitDefinesGLSL() .. common_glsl() .. scene_lights.GetLightGLSLCode() .. scene_emitters.GetGLSL() .. ray_materials.GetMaterialGLSL() .. ray_materials.GetHitAlbedoGLSL() .. ibl.GetEONGLSL() .. ibl.GetHitBRDFGLSL() .. media.GetTransmissionPhaseGLSL() .. clouds.GetShadowGLSL("radiance_cache_data") .. (
				VISIBILITY_RAYS and
				optical_rays.GetGLSL() or
				optical_rays.GetStubGLSL()
			) .. caustics.GetHitGLSL() .. (
				VISIBILITY_RAYS and
				world_cache.GetLookupGLSL("RADIANCE_CACHE_SCENE_MASK") or
				"bool world_cache_irradiance(float3 P, float3 N, float3 shade_point, float4 u, uint depth, out float3 direct, out float3 indirect) { direct = float3(0.0); indirect = float3(0.0); return false; }\n"
			) .. [[

			void store_ray(int2 pos, float4 ray, float3 local) {
				out_ray[pos] = float4(min(ray.rgb, float3(RADIANCE_CACHE_RAY_MAX)), ray.a);
				out_ray_local[pos] = float4(min(local, float3(RADIANCE_CACHE_RAY_MAX)), 0.0);
			}

			float3 radiance_cache_direct_light(float3 P, float3 N, float3 V, hit_brdf brdf, float3 transmitted, float transmission_scattering, bool sun_visible, float radius, float4 u, out float3 local) {
				local = float3(0.0);
				float3 L = normalize(radiance_cache_data.radiance_cache_sun_direction.xyz);
				float sun_NoL = dot(N, L);
				float3 direct = float3(0.0);

				if (RT_HIT_SUN != 0 && sun_visible) {
					float3 fog = radiance_cache_ground_fog_sun_transmittance(P, L);
					float3 response = sun_NoL > 0.0 ? hit_brdf_light(brdf, N, V, L, brdf.alpha + ]] .. string.format("%.9e", atmosphere.SUN_ANGULAR_RADIUS * 0.5) .. [[) : transmitted * transmission_phase(V, L, -sun_NoL, transmission_scattering) * -sun_NoL;
					float3 shadow_origin = P + N * ((sun_NoL > 0.0 ? 0.02 : -0.06) * radiance_cache_data.radiance_cache_view_scale);
					direct += radiance_cache_data.radiance_cache_sun_radiance.rgb * response * get_cloud_shadow(P) * fog;

					if (radiance_cache_data.light_transmittance != 0) direct *= get_light_transmittance(shadow_origin, L, radiance_cache_data.radiance_cache_max_distance, 0.0, false, caustic_hit_covered(int(radiance_cache_data.caustic_sun.w), float3(0.0), P));
				}

				direct += (hit_brdf_ambient_diffuse(brdf) + brdf.specular_albedo) * caustic_world_irradiance(P, N) / 3.14159265359;

				#if RT_HIT_LIGHTS == 0
				return direct;
				#endif

				float total = 0.0;
				float3 picked_light[RADIANCE_CACHE_LIGHT_SAMPLES];
				float4 picked_ray[RADIANCE_CACHE_LIGHT_SAMPLES];
				float picked_weight[RADIANCE_CACHE_LIGHT_SAMPLES];
				int picked_index[RADIANCE_CACHE_LIGHT_SAMPLES];

				for (int k = 0; k < RADIANCE_CACHE_LIGHT_SAMPLES; k++) {
					picked_weight[k] = 0.0;
				}

				int light_cell = light_grid_cell(P);

				for (int w = 0; w < light_grid_words(radiance_cache_data.light_count); w++) {
				uint light_bits = light_grid_word(light_cell, w, radiance_cache_data.light_count);

				while (light_bits != 0u) {
					int i = w * 32 + firstbitlow(light_bits);
					light_bits &= light_bits - 1u;

					float4 light_position = scene_light(radiance_cache_data.lights, i).position;
					float3 to_light = light_position.xyz - P;

					if (light_position.w == 0.0 || dot(to_light, to_light) >= scene_light(radiance_cache_data.lights, i).params.x * scene_light(radiance_cache_data.lights, i).params.x || (light_position.w != 2.0 && dot(N, to_light) <= 0.0)) continue;

					lights_t light = scene_light(radiance_cache_data.lights, i);

					float3 light_to_surface;
					float attenuation;

					if (!get_light_vector_and_attenuation(light, P, light_to_surface, attenuation)) continue;

					if (dot(N, light_to_surface) <= 0.0) continue;

					float light_dist = length(to_light);
					attenuation *= get_light_falloff(light, light_dist) / max(get_light_falloff(light, max(light_dist, radius)), 0.0025);
					float3 light_radiance = light.color.rgb * light.color.a * attenuation * hit_brdf_light(brdf, N, V, light_to_surface, brdf.alpha);
					float weight = luminance(light_radiance);

					if (weight <= 0.0) continue;

					total += weight;
					float p = weight / total;

					for (int k = 0; k < RADIANCE_CACHE_LIGHT_SAMPLES; k++) {
						if (u[k] < p) {
							picked_light[k] = light_radiance;
							picked_ray[k] = float4(light_to_surface, dot(to_light, light_to_surface));
							picked_weight[k] = weight;
							picked_index[k] = i;
							u[k] /= p;
						} else {
							u[k] = (u[k] - p) / (1.0 - p);
						}
					}
				}
				}

				for (int k = 0; k < RADIANCE_CACHE_LIGHT_SAMPLES; k++) {
					if (picked_weight[k] <= 0.0) continue;

					float shadow_distance = max(picked_ray[k].w - RADIANCE_CACHE_SHADOW_OFFSET, 0.0);
					#if defined(RADIANCE_CACHE_VISIBILITY_RAYS) && RT_HIT_SHADOWS
					RayQuery<RAY_FLAG_NONE> query;
					query.TraceRayInline(scene_tlas, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH, RADIANCE_CACHE_SCENE_MASK, ray_desc(P, 0.0, picked_ray[k].xyz, shadow_distance));

					while (query.Proceed()) {
						if (ray_materials[scene_instance_material(uint(int(query.CandidateInstanceID())))].glass == 0) query.CommitNonOpaqueTriangleHit();
					}

					bool visible = query.CommittedStatus() == COMMITTED_NOTHING;
					#else
					bool visible = true;
					#endif

					if (visible) {
						float3 sample_light = picked_light[k];

						if (radiance_cache_data.light_transmittance != 0) sample_light *= get_light_transmittance(P, picked_ray[k].xyz, shadow_distance, 0.0, true, caustic_hit_covered(picked_index[k], scene_light(radiance_cache_data.lights, picked_index[k]).position.xyz, P));

						local += sample_light * (total / (picked_weight[k] * float(RADIANCE_CACHE_LIGHT_SAMPLES)));
					}
				}

				return direct + local;
			}

			void main() {
				int2 pos = get_screen_pos().yx;
				int2 size = image_size(out_ray);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				uint ray = uint(pos.x % RADIANCE_CACHE_RAY_STRIDE);
				int c = pos.x / RADIANCE_CACHE_RAY_STRIDE;
				int probe = pos.y;

				if ((radiance_cache_data.radiance_cache_update_mask & (1 << c)) == 0 || probe >= radiance_cache_probe_count(c)) return;

				int3 slot = radiance_cache_slot_from_index(probe, c);
				int3 world = radiance_cache_world_from_slot(slot, c);

				if (radiance_cache_probe_is_idle(slot, world, probe, c)) return;

				float3 origin = radiance_cache_probe_origin(slot, c, world);
				uint hit_index = uint(probe + RADIANCE_CACHE_P * RADIANCE_CACHE_P * RADIANCE_CACHE_P * c) * uint(RADIANCE_CACHE_RAY_STRIDE) + ray;

				if (ray >= uint(RADIANCE_CACHE_RAYS)) {
					uint4 hit = radiance_cache_hits[hit_index];
					float weight = asfloat(hit.x);
					float4 result = float4(0.0);

					if (radiance_cache_data.radiance_cache_rt_ready != 0 && weight > 0.0) {
						int emitter_index = int(hit.y & 0x03FFFFFFu);
						uint emitter_instance = emitter_instance(emitter_index);
						uint emitter_triangle = emitter_triangle(emitter_index) & ~EMITTER_DOUBLE_SIDED;
						scene_triangle tri = scene_hit_tri(emitter_instance, emitter_triangle);
						float4 u = emitter_random(hit_index, uint(radiance_cache_data.radiance_cache_frame), hit.y >> 26u);
						float3 point = emitter_point(tri, u.yz);
						float3 dir = normalize(point - origin);
						float3 emission = ray_hit_emission(tri, ray_hit_albedo(ray_materials[tri.material], point, emitter_instance, emitter_triangle), point, emitter_instance, emitter_triangle, dir);
						float emissive_luma = emitter_luminance(emitter_index, tri);
						float3 estimate = emission / emissive_luma * weight;
						if (radiance_cache_data.light_transmittance != 0) estimate *= get_light_transmittance(origin, dir, length(point - origin), 0.0, true, false);

						result = float4(estimate / (float(RADIANCE_CACHE_EMITTER_SAMPLES) * 3.14159265359), radiance_cache_pack_direction(dir));
					}

					store_ray(pos, result, result.rgb);
					return;
				}

				int2 tile = radiance_cache_tile(slot, c);
				float3 dir = radiance_cache_ray(ray, tile, radiance_cache_guide_valid(tile, world, c));

				if (radiance_cache_data.radiance_cache_rt_ready == 0) {
					store_ray(pos, float4(radiance_cache_sky(dir), RADIANCE_CACHE_MISS_DISTANCE), float3(0.0));
					return;
				}

				uint4 hit = radiance_cache_hits[hit_index];
				float t = asfloat(hit.x);
				float3 glass = float3(1.0);

				if (radiance_cache_data.light_transmittance != 0 || radiance_cache_data.medium_gi != 0) glass = get_optical_tint(origin, dir, t < 0.0 ? radiance_cache_data.radiance_cache_max_distance : t, t >= 0.0);

				float wall = air_grid_ray_wall_distance(origin, float3(0.0), float3(0.0), 0.0, dir, t < 0.0 ? radiance_cache_data.radiance_cache_max_distance : t);

				if (wall >= 0.0) {
					store_ray(pos, float4(0.0, 0.0, 0.0, wall), float3(0.0));
					return;
				}

				if (t < 0.0) {
					store_ray(pos, float4(radiance_cache_sky(dir) * glass, RADIANCE_CACHE_MISS_DISTANCE * lerp(0.5, 1.0, luminance(glass))), float3(0.0));
					return;
				}

				scene_triangle tri = scene_hit_tri(hit.y, hit.z);
				ray_material material = ray_materials[tri.material];
				float3 N = -tri.normal;

				if (dot(dir, N) > 0.0) {
					if (material.double_sided == 0) {
						store_ray(pos, float4(0.0, 0.0, 0.0, -RADIANCE_CACHE_BACKFACE_SCALE * t), float3(0.0));
						return;
					}

					N = -N;
				}

				float3 P = origin + dir * t;
				float3 albedo = radiance_cache_bounce_albedo(ray_hit_albedo(material, P, hit.y, hit.z));
				float3 surface = P + N * 0.02 * radiance_cache_data.radiance_cache_view_scale;
				float light_radius = radiance_cache_data.radiance_cache_light_radius * radiance_cache_spacing(c);
				float4 u = emitter_random(hit_index, uint(radiance_cache_data.radiance_cache_frame), 0u);
				float metallic = ray_hit_metallic(material, P, hit.y, hit.z);
				hit_brdf brdf = hit_brdf_prepare(albedo, metallic, material.specular, clamp(ray_hit_roughness(material, P, hit.y, hit.z), 0.045, 1.0), material.diffuse_roughness, dot(N, -dir));
				float3 transmitted = ray_hit_transmission(material, P, hit.y, hit.z) * material.transmission_color * albedo * (1.0 - metallic);
				bool sun_visible = hit.w != 0u && !air_grid_ray_crosses_wall(surface, N, -dir, t, normalize(radiance_cache_data.radiance_cache_sun_direction.xyz), 1e5);
				float3 local;
				float3 radiance;

				if (]] .. (
				VISIBILITY_RAYS and
				"world_cache_available()" or
				"false"
			) .. [[) {
					// the hit's light comes from its cell of the world cache. the part of it that is not the sun's is the local light the medium atlas keeps apart
					float3 L = normalize(radiance_cache_data.radiance_cache_sun_direction.xyz);
					float sun_NoL = dot(N, L);
					float3 sun = float3(0.0);

					if (RT_HIT_SUN != 0 && sun_visible && sun_NoL > 0.0) sun = radiance_cache_data.radiance_cache_sun_radiance.rgb * hit_brdf_light(brdf, N, -dir, L, brdf.alpha) * get_cloud_shadow(surface) * radiance_cache_ground_fog_sun_transmittance(surface, L);

					radiance = float3(0.0);
					local = float3(0.0);
					float3 share = radiance_cache_local_share(P);

					[loop]
					for (int side = 0; side < (material.transmission > 0.0 ? 2 : 1); side++) {
						float3 side_N = side == 0 ? N : -N;
						float3 cell_direct;
						float3 cell_indirect;
						world_cache_irradiance(P, side_N, P + side_N * 0.02 * radiance_cache_data.radiance_cache_view_scale, emitter_random(hit_index, uint(radiance_cache_data.radiance_cache_frame), 2u + uint(side)), 2u, cell_direct, cell_indirect);
						float3 response = side == 0 ? hit_brdf_ambient_diffuse(brdf) + brdf.specular_albedo : transmitted;
						float3 direct_response = side == 0 ? hit_brdf_ambient_diffuse(brdf) + brdf.specular_albedo * sqrt(brdf.alpha) : transmitted;
						radiance += direct_response * cell_direct + response * cell_indirect;
						local += max(direct_response * cell_direct - (side == 0 ? sun : float3(0.0)), float3(0.0)) + response * cell_indirect * share;
					}
				} else {
					radiance = radiance_cache_direct_light(surface, N, -dir, brdf, transmitted, material.transmission_scattering, sun_visible, light_radius, u, local);

					float weight;
				#if RT_HIT_PROBES
					radiance_cache_hit_distance = t;
					float3 indirect = float3(0.0);

					// one call site for the front and the transmitted back side, so the probe lookup is inlined once
					[loop]
					for (int side = 0; side < (material.transmission > 0.0 ? 2 : 1); side++) {
						float3 side_N = side == 0 ? N : -N;
						float4 specular_irradiance;
						float side_weight;
						float4 diffuse_irradiance = radiance_cache_sample_irradiance_pair(P, side_N, side_N, side == 0 ? hit_brdf_specular_direction(brdf, N, -dir) : side_N, -dir, false, RADIANCE_CACHE_NO_VISIBILITY_RAYS, side_weight, specular_irradiance);

						if (side == 0) {
							weight = side_weight;
							indirect += hit_brdf_ambient_diffuse(brdf) * diffuse_irradiance.rgb + brdf.specular_albedo * specular_irradiance.rgb;
						} else {
							indirect += transmitted * diffuse_irradiance.rgb;
						}
					}

					radiance += indirect;
					local += indirect * radiance_cache_local_share(P);
				#endif
				}

				store_ray(pos, float4(radiance * glass + optical_inscatter_lit(origin, dir, t, radiance_cache_fog_ambient(), radiance_cache_data.radiance_cache_sun_radiance.rgb, normalize(radiance_cache_data.radiance_cache_sun_direction.xyz), true, emitter_random(hit_index, uint(radiance_cache_data.radiance_cache_frame), 1u).x), t), local * glass);
			}
		]],
	}
end

local function pass_update(name, texels, integrate)
	local color_formats = {{integrate.atlas_format[1], {name, "rgba"}}}
	local storage_images = {
		{
			Name = "atlas",
			Format = integrate.atlas_format[2],
			Attachment = name,
			DstStage = "compute",
		},
		{
			Name = "state_atlas",
			Format = "rgba16f",
			GetTexture = function(self)
				if not self.owned_textures then
					local state = Texture.New{
						width = P * P,
						height = P * CASCADES,
						format = "r16g16b16a16_sfloat",
						image = {usage = {"storage", "sampled"}},
					}
					state:SetDebugName(name .. " probe state")
					self.owned_textures = {state}
				end

				return self.owned_textures[1]
			end,
			DstStage = "compute",
		},
	}

	if integrate.probe then
		list.insert(
			storage_images,
			{
				Name = "probe_atlas",
				Format = "rgba16f",
				GetTexture = function(self)
					if not self.owned_probe_texture then
						self.owned_probe_texture = Texture.New{
							width = P * P * 3,
							height = P * CASCADES,
							format = "r16g16b16a16_sfloat",
							image = {usage = {"storage", "sampled"}},
						}
						self.owned_probe_texture:SetDebugName(name .. " probe")
					end

					return self.owned_probe_texture
				end,
				DstStage = "compute",
			}
		)
	end

	return {
		Name = name,
		ComputePass = true,
		ColorFormat = color_formats,
		FramebufferSize = {x = P * P * texels, y = P * texels * CASCADES},
		FramebufferCount = 1,
		LocalSize = {x = texels, y = texels, z = 1},
		StorageImages = storage_images,
		UniformBuffers = {data_uniform()},
		StorageBuffers = {{binding_index = BINDING_LIGHT_GRID}},
		OnPreDraw = function(self, cmd, frame, desc)
			light_grid.Bind(self, cmd, desc, BINDING_LIGHT_GRID)
		end,
		CustomDeclarations = light_grid.GetGLSL(BINDING_LIGHT_GRID),
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			self.pipeline:DispatchForSize(
				cmd,
				fb.width,
				P * texels * radiance_cache.GetFrameState().cascade_count,
				1,
				desc,
				self.dynamic_offsets
			)
		end,
		Shader = GUIDE_SHARED_GLSL .. common_glsl() .. scene_lights.GetLightGLSLCode() .. [[
			// frames since a local light in the probe's light grid cell that gives it more than a tenth of its mean light moved, turned or changed
			float radiance_cache_light_change_age(float3 P, float mean_luminance) {
				float age = 1e9;

				if (radiance_cache_data.radiance_cache_lights_changed == 0) return age;

				int light_cell = light_grid_cell(P);

				for (int w = 0; w < light_grid_words(radiance_cache_data.light_count); w++) {
					uint light_bits = light_grid_word(light_cell, w, radiance_cache_data.light_count);

					while (light_bits != 0u) {
						int i = w * 32 + firstbitlow(light_bits);
						light_bits &= light_bits - 1u;
						lights_t light = scene_light(radiance_cache_data.lights, i);
						float light_age = float(radiance_cache_data.radiance_cache_frame - light.slots.y);

						if (light_age >= age || light_age >= ]] .. scene_lights.CHANGE_FRAMES .. [[.0 || get_light_type(light) == 0) continue;

						float d = max(distance(light.position.xyz, P), 0.05);

						if (luminance(light.color.rgb) * light.color.a * light.params.w / (3.14159265 * d * d) > 0.1 * mean_luminance) age = light_age;
					}
				}

				return age;
			}

			#define TEXELS ]] .. texels .. [[

			#define RADIANCE_CACHE_CHANGE_MARGIN 1.15

			groupshared float4 s_ray[RADIANCE_CACHE_RAYS];
			groupshared float3 s_dir[RADIANCE_CACHE_RAYS];
			groupshared float s_q[RADIANCE_CACHE_RAYS];
			groupshared float s_mean[RADIANCE_CACHE_RAYS];
			groupshared float s_keep;

			void main() {
				int2 tile = int2(workgroup_id.xy);
				int2 local = int2(workgroup_thread_id.xy);
				int c = tile.y / RADIANCE_CACHE_P;
				int probe = tile.x + RADIANCE_CACHE_P * RADIANCE_CACHE_P * (tile.y % RADIANCE_CACHE_P);

				if ((radiance_cache_data.radiance_cache_update_mask & (1 << c)) == 0 || probe >= radiance_cache_probe_count(c)) return;

				int3 slot = radiance_cache_slot_from_index(probe, c);
				int3 world = radiance_cache_world_from_slot(slot, c);

				if (radiance_cache_probe_is_idle(slot, world, probe, c)) return;

				for (int i = local.y * TEXELS + local.x; i < RADIANCE_CACHE_GUIDE_CELLS; i += TEXELS * TEXELS) {
					s_guide[i] = fetch_texel(TEXTURE(radiance_cache_data.radiance_cache_guide_tex), radiance_cache_guide_texel(tile, i), 0);
				}

				GroupMemoryBarrierWithGroupSync();
				float spacing = radiance_cache_spacing(c);
				bool guided = radiance_cache_guide_valid(tile, world, c);

				for (int r = local.y * TEXELS + local.x; r < RADIANCE_CACHE_RAYS; r += TEXELS * TEXELS) {
					s_ray[r] = fetch_texel(TEXTURE(radiance_cache_data.radiance_cache_ray_tex), radiance_cache_ray_texel(uint(r), slot, c), 0);
					s_dir[r] = radiance_cache_ray(uint(r), tile, guided);
					s_q[r] = radiance_cache_ray_q(s_dir[r], tile, guided);
					s_mean[r] = s_ray[r].a < 0.0 ? 0.0 : sqrt(luminance(s_ray[r].rgb)) * s_q[r];
				}

				GroupMemoryBarrierWithGroupSync();
				float3 texel_dir = radiance_cache_texel_direction(local, TEXELS);
				float4 sum = float4(0.0);
				float weight_sum = 0.0;
				]] .. (
				integrate.declare or
				""
			) .. [[

				for (int r = 0; r < RADIANCE_CACHE_RAYS; r++) {
					float4 ray = s_ray[r];
					]] .. integrate.loop .. [[
				}

				]] .. (
				integrate.finish or
				""
			) .. [[

				int2 texel = tile * TEXELS + local;
				float4 result = weight_sum > 0.0 ? sum / weight_sum : float4(0.0);
				]] .. (
				integrate.result or
				""
			) .. [[

				if (all(local == int2(0))) {
					float4 data = radiance_cache_probe_data(slot, c);
					bool current = !radiance_cache_cascade_reset(c) && radiance_cache_probe_is_current(data, world) && !radiance_cache_probe_disabled(data) && !radiance_cache_probe_moved(data);
					float4 state = current ? state_atlas[tile] : float4(0.0);
					float probe_mean = 0.0;
					float probe_weight = 0.0;

					for (int r = 0; r < RADIANCE_CACHE_RAYS; r++) {
						probe_mean += s_mean[r];
						probe_weight += s_ray[r].a < 0.0 ? 0.0 : s_q[r];
					}

					probe_mean /= max(probe_weight, 1e-4);
					float change = abs(state.z);
					float direction = probe_mean > state.y ? 1.0 : -1.0;
					float side = probe_mean > state.y * RADIANCE_CACHE_CHANGE_MARGIN ? 1.0 : (probe_mean < state.y / RADIANCE_CACHE_CHANGE_MARGIN ? -1.0 : 0.0);
					float average = state.w;
					state.z = state.x > 0.0 ? lerp(side, state.z, 0.8) : 0.0;
					state.y = state.x > 0.0 ? (direction > 0.0 ? state.y + 0.01 * max(average, 1e-3) : state.y * 0.99) : probe_mean;
					state.w = state.x > 0.0 ? lerp(probe_mean, average, 0.97) : probe_mean;
					float keep = radiance_cache_data.radiance_cache_cascade_update[c].x;
					keep = lerp(keep, pow(keep, radiance_cache_data.radiance_cache_change_power), clamp((change - 0.6) / 0.3, 0.0, 1.0));
					if (radiance_cache_data.radiance_cache_cascade_update[c].y > 0.0) keep = min(keep, 0.4);
					// after a light near it changed, the probe keeps only what it gathered since, and while the bounces still grow no more than a few updates
					float3 probe_origin = radiance_cache_probe_origin(slot, c, world);
					state.x = min(state.x, min(min(radiance_cache_change_age(probe_origin, average), radiance_cache_light_change_age(probe_origin, average)), RADIANCE_CACHE_CHANGE_HISTORY));
					s_keep = min(keep, state.x / (state.x + 1.0));
					state.x = min(state.x + 1.0, 1024.0);
					state_atlas[tile] = state;
					]] .. (
				integrate.probe or
				""
			) .. [[
				}

				GroupMemoryBarrierWithGroupSync();
				atlas[texel] = lerp(result, atlas[texel], s_keep);
			}
		]],
	}
end

local IRRADIANCE_INTEGRATE = {
	atlas_format = {"r16g16b16a16_sfloat", "rgba16f"},
	declare = [[

		float ray_cap = 1e30;
		float ray_q_mean = 1.0;

		if (radiance_cache_data.radiance_cache_ray_clamp > 0.0) {
			float ray_sum = 0.0;
			float ray_count = 0.0;
			float ray_hits = 0.0;
			float top_contribution = 0.0;
			float top_q = 0.0;

			for (int r = 0; r < RADIANCE_CACHE_RAYS; r++) {
				if (s_ray[r].a < 0.0) continue;

				float contribution = luminance(s_ray[r].rgb) * s_q[r];
				ray_sum += contribution;
				ray_count += s_q[r];
				ray_hits += 1.0;

				if (contribution > top_contribution) {
					top_contribution = contribution;
					top_q = s_q[r];
				}
			}

			ray_q_mean = max(ray_count / max(ray_hits, 1.0), 1e-6);
			ray_cap = radiance_cache_data.radiance_cache_ray_clamp * max((ray_sum - top_contribution) / max(ray_count - top_q, 1e-4), 1e-4);
		}
	]],
	loop = [[
		if (ray.a < 0.0) continue;

		float w = max(0.0, dot(texel_dir, s_dir[r])) * s_q[r];

		if (w <= 0.0) continue;

		float3 radiance = ray.rgb;
		float contribution = luminance(radiance) * s_q[r] / ray_q_mean;

		if (contribution > ray_cap) radiance *= ray_cap / contribution;

		sum += float4(radiance * w, ray.a >= RADIANCE_CACHE_MISS_DISTANCE * 0.5 ? w * (ray.a / RADIANCE_CACHE_MISS_DISTANCE * 2.0 - 1.0) : 0.0);
		weight_sum += w;
	]],
	probe = [[
		float3 medium_sum = float3(0.0);
		float3 medium_local_sum = float3(0.0);
		float medium_weight = 0.0;

		for (int r = 0; r < RADIANCE_CACHE_RAYS; r++) {
			if (s_ray[r].a < 0.0) continue;

			float3 radiance = s_ray[r].rgb;
			float3 local = fetch_texel(TEXTURE(radiance_cache_data.radiance_cache_ray_local_tex), radiance_cache_ray_texel(uint(r), slot, c), 0).rgb;
			float contribution = luminance(radiance) * s_q[r] / ray_q_mean;

			if (contribution > ray_cap) {
				radiance *= ray_cap / contribution;
				local *= ray_cap / contribution;
			}

			medium_sum += radiance * s_q[r];
			medium_local_sum += min(local, radiance) * s_q[r];
			medium_weight += s_q[r];
		}

		float3 emitters = float3(0.0);
		// where the emitters' light comes from, its directions averaged by its luminance, kept in the three spare alphas: as long as 1 where all of it comes from one way, and as a mean it stays in range where a sum would not in half floats
		float3 emitters_toward = float3(0.0);
		float emitters_luminance = 0.0;

		for (int k = 0; k < RADIANCE_CACHE_EMITTER_SAMPLES; k++) {
			float4 emitter = fetch_texel(TEXTURE(radiance_cache_data.radiance_cache_ray_tex), radiance_cache_ray_texel(uint(RADIANCE_CACHE_RAYS + k), slot, c), 0);
			emitters += emitter.rgb * 0.25;

			if (luminance(emitter.rgb) > 0.0) {
				emitters_toward += radiance_cache_unpack_direction(emitter.a) * luminance(emitter.rgb);
				emitters_luminance += luminance(emitter.rgb);
			}
		}

		emitters_toward /= max(emitters_luminance, 1e-30);

		float4 medium[3] = float4[3](
			float4(medium_weight > 0.0 ? medium_sum / medium_weight : float3(0.0), emitters_toward.x),
			float4(medium_weight > 0.0 ? medium_local_sum / medium_weight : float3(0.0), emitters_toward.y),
			float4(emitters, emitters_toward.z)
		);

		for (int k = 0; k < 3; k++) {
			int2 texel = radiance_cache_medium_texel(tile, k);
			// the texture starts undefined, a NaN there survives a mix weighted 0
			probe_atlas[texel] = s_keep > 0.0 ? lerp(medium[k], probe_atlas[texel], s_keep) : medium[k];
		}
	]],
	result = [[
		for (int k = 0; k < RADIANCE_CACHE_EMITTER_SAMPLES; k++) {
			float4 emitter = fetch_texel(TEXTURE(radiance_cache_data.radiance_cache_ray_tex), radiance_cache_ray_texel(uint(RADIANCE_CACHE_RAYS + k), slot, c), 0);
			result.rgb += emitter.rgb * max(0.0, dot(texel_dir, radiance_cache_unpack_direction(emitter.a)));
		}
	]],
}
local DISTANCE_INTEGRATE = {
	atlas_format = {"r16g16_sfloat", "rg16f"},
	declare = [[
		float min_cos = exp2(-16.6 / radiance_cache_data.radiance_cache_distance_exponent);
	]],
	loop = [[
		float cos_angle = dot(texel_dir, s_dir[r]);

		if (cos_angle < min_cos) continue;

		float w = pow(cos_angle, radiance_cache_data.radiance_cache_distance_exponent) * s_q[r];

		float d = min(abs(ray.a), spacing * 2.6);
		sum += float4(d, d * d, 0.0, 0.0) * w;
		weight_sum += w;
	]],
}

local function pass_probe_data()
	return {
		Name = "radiance_cache_probe_data",
		ComputePass = true,
		ColorFormat = {{"r32g32b32a32_sfloat", {"radiance_cache_probe_data", "rgba"}}},
		FramebufferSize = {x = P * P, y = P * CASCADES},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "out_data",
				Format = "rgba32f",
				Attachment = "radiance_cache_probe_data",
				DstStage = radiance_cache.RTSupported() and
					{"compute", "ray_tracing_shader_khr"} or
					"compute",
			},
		},
		UniformBuffers = {data_uniform()},
		DescriptorSets = VISIBILITY_RAYS and SCENE_DESCRIPTOR or nil,
		OnPreDraw = VISIBILITY_RAYS and
			function(self, cmd, frame, desc)
				self:UpdateDescriptorSet(
					"acceleration_structure_khr",
					desc,
					BINDING_SCENE,
					0,
					radiance_cache.GetFrameState().tlas
				)
			end or
			nil,
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			self.pipeline:DispatchForSize(
				cmd,
				fb.width,
				P * radiance_cache.GetFrameState().cascade_count,
				1,
				desc,
				self.dynamic_offsets
			)
		end,
		CustomDeclarations = SCENE_GLSL .. [[
		]],
		Shader = common_glsl() .. [[
			bool radiance_cache_relocation_clear(float3 from, float3 dir, float distance) {
				#ifdef RADIANCE_CACHE_VISIBILITY_RAYS
				RayQuery<RAY_FLAG_NONE> query;
				query.TraceRayInline(scene_tlas, RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH, RADIANCE_CACHE_VISIBILITY_MASK, ray_desc(from, 0.0, dir, distance));

				while (query.Proceed()) {}

				return query.CommittedStatus() == COMMITTED_NOTHING;
				#else
				return false;
				#endif
			}
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_data);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				int c = pos.y / RADIANCE_CACHE_P;
				int probe = pos.x + RADIANCE_CACHE_P * RADIANCE_CACHE_P * (pos.y % RADIANCE_CACHE_P);

				if ((radiance_cache_data.radiance_cache_update_mask & (1 << c)) == 0 || probe >= radiance_cache_probe_count(c)) return;

				int3 slot = radiance_cache_slot_from_index(probe, c);
				int3 world = radiance_cache_world_from_slot(slot, c);
				float4 previous = out_data[pos];

				if (radiance_cache_probe_idle(previous.w, !radiance_cache_cascade_reset(c) && radiance_cache_probe_is_current(previous, world), probe, c, uint(radiance_cache_data.radiance_cache_frame))) return;

				float spacing = radiance_cache_spacing(c);
				float3 offset = !radiance_cache_cascade_reset(c) && radiance_cache_probe_is_current(previous, world) ? (previous.xyz - float3(world)) * spacing : float3(0.0);
				float backfaces = 0.0;
				float closest_back = 1e30;
				float closest_front = 1e30;
				float3 closest_back_dir = float3(0.0);
				float short_back = 0.0;
				float3 short_back_sum = float3(0.0);
				float min_distance = radiance_cache_data.radiance_cache_relocation_distance * spacing;
				int2 tile = radiance_cache_tile(slot, c);

				for (int r = 0; r < radiance_cache_data.radiance_cache_uniform_rays; r++) {
					float a = fetch_texel(TEXTURE(radiance_cache_data.radiance_cache_ray_tex), radiance_cache_ray_texel(uint(r), slot, c), 0).a;

					if (a > 0.0) closest_front = min(closest_front, a);

					if (a < 0.0) {
						backfaces += 1.0;
						float d = -a / RADIANCE_CACHE_BACKFACE_SCALE;
						float3 dir = radiance_cache_ray(uint(r), tile, false);

						if (d < min_distance * 2.0) {
							short_back += 1.0;
							short_back_sum += dir;
						}

						if (d < closest_back) {
							closest_back = d;
							closest_back_dir = dir;
						}
					}
				}

				float3 surface_side = short_back_sum / max(length(short_back_sum), 1e-6);
				bool resting = short_back > 0.0 && length(short_back_sum) > 0.3 * short_back;

				for (int r = 0; r < radiance_cache_data.radiance_cache_uniform_rays && resting; r++) {
					float a = fetch_texel(TEXTURE(radiance_cache_data.radiance_cache_ray_tex), radiance_cache_ray_texel(uint(r), slot, c), 0).a;

					if (a < 0.0 && -a / RADIANCE_CACHE_BACKFACE_SCALE < min_distance * 2.0 && dot(radiance_cache_ray(uint(r), tile, false), surface_side) < -0.25) resting = false;
				}

				bool settled = !radiance_cache_cascade_reset(c) && radiance_cache_probe_is_current(previous, world) && !radiance_cache_probe_moved(previous);
				float backface_fraction = backfaces / float(radiance_cache_data.radiance_cache_uniform_rays);
				float smoothed = settled ? lerp(backface_fraction, radiance_cache_probe_backfaces(previous), 0.8) : backface_fraction;
				bool disabled = smoothed > radiance_cache_data.radiance_cache_backface_threshold * (settled && radiance_cache_probe_disabled(previous) ? 0.6 : 1.0);
				float3 previous_offset = offset;
				float3 moved = offset;

				bool inside = short_back < backfaces * 0.8;
				float3 move_from = inside ? closest_back_dir : surface_side;
				float3 axis = abs(move_from);
				float3 move_dir = sign(move_from) * float3(axis.x >= axis.y && axis.x >= axis.z, axis.y > axis.x && axis.y >= axis.z, axis.z > axis.x && axis.z > axis.y);
				float move_length = closest_back + min_distance * 0.5;

				if (min_distance > 0.0 && disabled && !inside && resting) {
					resting = radiance_cache_relocation_clear(float3(world) * spacing + offset + move_dir * (RADIANCE_CACHE_ORIGIN_PULL * spacing), move_dir, move_length + min_distance * 0.5);
				}

				if (min_distance > 0.0 && disabled && (inside || resting)) moved += move_dir * move_length;

				if (min_distance <= 0.0) {
					offset = float3(0.0);
				} else if (all((abs(moved) < float3(radiance_cache_data.radiance_cache_max_offset * spacing)))) {
					offset = moved;
				}

				// a probe wedged into a crease (relocation only keeps it off backfaces) sees a few centimetres of it, and its rays slip through where the two surfaces meet
				if (min_distance > 0.0 && closest_front < 0.2 * min_distance) disabled = true;

				bool relocated = dot(offset - previous_offset, offset - previous_offset) > 1e-8 * spacing * spacing;
				out_data[pos] = float4(float3(world) + offset / spacing, 1.0 + smoothed + (relocated ? 2.0 : 0.0) + (disabled ? 4.0 : 0.0));
			}
		]],
	}
end

local function pass_guide()
	return {
		Name = "radiance_cache_guide",
		ComputePass = true,
		ColorFormat = {{"r32g32b32a32_sfloat", {"radiance_cache_guide", "rgba"}}},
		FramebufferSize = {
			x = P * P * radiance_cache.GUIDE_TEXELS,
			y = P * radiance_cache.GUIDE_TEXELS * CASCADES,
		},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "guide_atlas",
				Format = "rgba32f",
				Attachment = "radiance_cache_guide",
				DstStage = radiance_cache.RTSupported() and
					{"compute", "ray_tracing_shader_khr"} or
					"compute",
			},
		},
		UniformBuffers = {data_uniform()},
		OnDraw = function(self, cmd, fb, frame, desc)
			self:UploadConstants()
			self.pipeline:DispatchForSize(
				cmd,
				fb.width,
				P * radiance_cache.GUIDE_TEXELS * radiance_cache.GetFrameState().cascade_count,
				1,
				desc,
				self.dynamic_offsets
			)
		end,
		Shader = GUIDE_SHARED_GLSL .. common_glsl() .. [[
			groupshared float4 s_ray[RADIANCE_CACHE_RAYS];
			groupshared float3 s_dir[RADIANCE_CACHE_RAYS];
			groupshared float s_q[RADIANCE_CACHE_RAYS];
			groupshared int s_cell[RADIANCE_CACHE_RAYS];
			groupshared float2 s_inner[RADIANCE_CACHE_RAYS];
			groupshared float s_value[RADIANCE_CACHE_GUIDE_CELLS];
			groupshared float s_cdf[RADIANCE_CACHE_GUIDE_CELLS];
			groupshared float s_floor;
			groupshared float s_total;

			void main() {
				int2 tile = int2(workgroup_id.xy);
				int2 local = int2(workgroup_thread_id.xy);
				int c = tile.y / RADIANCE_CACHE_P;
				int probe = tile.x + RADIANCE_CACHE_P * RADIANCE_CACHE_P * (tile.y % RADIANCE_CACHE_P);

				if ((radiance_cache_data.radiance_cache_update_mask & (1 << c)) == 0 || probe >= radiance_cache_probe_count(c)) return;

				int3 slot = radiance_cache_slot_from_index(probe, c);
				int3 world = radiance_cache_world_from_slot(slot, c);
				int cell = local.y * RADIANCE_CACHE_GUIDE_TEXELS + local.x;
				float4 previous_texel = guide_atlas[tile * RADIANCE_CACHE_GUIDE_TEXELS + local];
				s_guide[cell] = previous_texel;
				GroupMemoryBarrierWithGroupSync();
				bool guided = radiance_cache_guide_valid(tile, world, c);
				bool has_history = guided && !radiance_cache_cascade_reset(c);
				float previous = previous_texel.r;

				for (int r = cell; r < RADIANCE_CACHE_RAYS; r += RADIANCE_CACHE_GUIDE_CELLS) {
					s_ray[r] = fetch_texel(TEXTURE(radiance_cache_data.radiance_cache_ray_tex), radiance_cache_ray_texel(uint(r), slot, c), 0);
					s_dir[r] = radiance_cache_ray(uint(r), tile, guided);
					s_q[r] = radiance_cache_ray_q(s_dir[r], tile, guided);
					float2 scaled = (oct_encode(s_dir[r]) * 0.5 + 0.5) * float(RADIANCE_CACHE_GUIDE_TEXELS);
					int2 ray_cell = clamp(int2(scaled), int2(0), int2(RADIANCE_CACHE_GUIDE_TEXELS - 1));
					s_cell[r] = ray_cell.y * RADIANCE_CACHE_GUIDE_TEXELS + ray_cell.x;
					s_inner[r] = clamp(scaled - float2(ray_cell), 0.0, 1.0);
				}

				GroupMemoryBarrierWithGroupSync();
				float sum = 0.0;
				float weight = 0.0;
				float all_sum = 0.0;
				float all_weight = 0.0;
				float peak = 0.0;
				float2 spot_sum = float2(0.0);
				float spot_weight = 0.0;

				for (int r = 0; r < RADIANCE_CACHE_RAYS; r++) {
					float luma = luminance(s_ray[r].rgb);
					all_sum += luma * s_q[r];
					all_weight += s_q[r];

					if (s_cell[r] == cell) {
						sum += luma * s_q[r];
						weight += s_q[r];
						peak = max(peak, luma);
						spot_sum += s_inner[r] * luma * luma;
						spot_weight += luma * luma;
					}
				}

				float value = weight > 0.0 ? sum / weight : (has_history ? previous : all_sum / all_weight);

				if (weight > 0.0 && has_history) value = lerp(value, previous, RADIANCE_CACHE_GUIDE_HISTORY);

				float3 aim = has_history ? radiance_cache_guide_aim_stored(previous_texel.a) : float3(0.5, 0.5, 0.0);

				if (weight > 0.0) {
					float ratio = peak / max(value, 1e-6);

					if (ratio > 3.0 && spot_weight > 0.0) {
						float2 spot = spot_sum / spot_weight;
						aim.xy = aim.z > 0.0 ? lerp(spot, aim.xy, 0.7) : spot;
					}

					aim.z = has_history ? lerp(clamp((ratio - 3.0) / 9.0, 0.0, 1.0), aim.z, 0.9) : clamp((ratio - 3.0) / 9.0, 0.0, 1.0);
				}

				uint3 aim_bits = uint3(aim * 255.0 + 0.5);
				float stored_aim = float(aim_bits.x | (aim_bits.y << 8u) | (aim_bits.z << 16u));
				s_value[cell] = value;
				GroupMemoryBarrierWithGroupSync();

				if (cell == 0) {
					float total = 0.0;

					for (int i = 0; i < RADIANCE_CACHE_GUIDE_CELLS; i++) total += s_value[i];

					s_floor = total / float(RADIANCE_CACHE_GUIDE_CELLS) * 0.25 + 1e-6;
					s_total = total + s_floor * float(RADIANCE_CACHE_GUIDE_CELLS);
					float running = 0.0;

					for (int i = 0; i < RADIANCE_CACHE_GUIDE_CELLS; i++) {
						running += s_value[i] + s_floor;
						s_cdf[i] = running / s_total;
					}

					s_cdf[RADIANCE_CACHE_GUIDE_CELLS - 1] = 1.0;
				}

				GroupMemoryBarrierWithGroupSync();
				guide_atlas[tile * RADIANCE_CACHE_GUIDE_TEXELS + local] = float4(value, (value + s_floor) / s_total, cell == RADIANCE_CACHE_GUIDE_STAMP_CELL ? radiance_cache_guide_stamp(world, c) : s_cdf[cell], stored_aim);
			}
		]],
	}
end

local function pass_probe_debug()
	return {
		Name = "radiance_cache_probe_debug",
		IsEnabled = function()
			return radiance_cache.GetDebugProbes() ~= 0
		end,
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {"radiance_cache_probe_debug", "rgba"}}},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "radiance_cache_probe_debug",
				DstStage = {"compute", "fragment"},
			},
		},
		UniformBuffers = {data_uniform()},
		OnDraw = function(self, cmd, fb, frame, desc)
			if radiance_cache.GetDebugProbes() == 0 then return end

			self:UploadConstants()
			self.pipeline:DispatchForSize(cmd, fb.width, fb.height, 1, desc, self.dynamic_offsets)
		end,
		Shader = common_glsl() .. post_source.GetPreExposureGLSL("radiance_cache_data") .. screen_reconstruct.GetWorldPosFromUVGLSL("radiance_cache_data") .. [[
			static float2 in_uv;
		]] .. screen_reconstruct.GetWorldRayGLSL("radiance_cache_data") .. [[

			float radiance_cache_capsule(float3 ro, float3 rd, float3 pa, float3 pb, float r) {
				float3 ba = pb - pa;
				float3 oa = ro - pa;
				float baba = dot(ba, ba);
				float bard = dot(ba, rd);
				float baoa = dot(ba, oa);
				float a = baba - bard * bard;
				float b = baba * dot(rd, oa) - baoa * bard;
				float c = baba * dot(oa, oa) - baoa * baoa - r * r * baba;
				float h = b * b - a * c;

				if (h < 0.0 || a <= 0.0) return -1.0;

				float t = (-b - sqrt(h)) / a;
				float y = baoa + t * bard;
				return y > 0.0 && y < baba ? t : -1.0;
			}

			float radiance_cache_sphere(float3 ro, float3 rd, float3 center, float r) {
				float3 oc = ro - center;
				float b = dot(oc, rd);
				float h = b * b - dot(oc, oc) + r * r;
				return h < 0.0 ? -1.0 : -b - sqrt(h);
			}

			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				in_uv = get_screen_uv(pos, size);
				float depth = gbuffer_depth(in_uv);
				float3 O = radiance_cache_data.camera_position.xyz;
				float3 D = get_world_ray();
				int c = min(radiance_cache_data.radiance_cache_debug_cascade, radiance_cache_data.radiance_cache_cascade_count - 1);
				float spacing = radiance_cache_spacing(c);
				float best = depth <= 0.0 ? 1e9 : length(get_world_pos(in_uv, depth) - O);
				float radius = spacing * 0.12;
				float exposure = get_pre_exposure() * ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[;
				float3 inv = 1.0 / (D + float3((D == float3(0.0))) * 1e-7);
				float3 box_min = float3(radiance_cache_volume_base(c) - 1) * spacing;
				float3 box_max = float3(radiance_cache_volume_base(c) + radiance_cache_volume_size(c)) * spacing;
				float3 ta = (box_min - O) * inv;
				float3 tb = (box_max - O) * inv;
				float3 t_near = min(ta, tb);
				float3 t_far = max(ta, tb);
				float t = max(max(t_near.x, max(t_near.y, t_near.z)), 0.0);
				float t_exit = min(min(t_far.x, min(t_far.y, t_far.z)), best);
				float4 result = float4(0.0);

				if (t < t_exit) {
					float3 o = O / spacing;
					float3 d = D / spacing;
					int3 cell = int3(floor(o + d * (t + 1e-4)));
					int3 step_dir = int3((D >= float3(0.0))) * 2 - 1;
					float3 t_delta = abs(inv) * spacing;
					float3 t_next = (float3(cell) + max(float3(step_dir), float3(0.0)) - o) * spacing * inv;
					int3 volume_min = radiance_cache_volume_base(c);
					int3 volume_max = volume_min + radiance_cache_volume_size(c) - 1;
					float3 hit_color = float3(0.0);

					int3 n = radiance_cache_volume_size(c);

					for (int i = 0; i < (n.x + n.y + n.z) * 2 && t < min(t_exit, best); i++) {
						for (int corner = 0; corner < 8; corner++) {
							int3 world = cell + int3(corner & 1, (corner >> 1) & 1, (corner >> 2) & 1);

							if (any((world < volume_min)) || any((world > volume_max))) continue;

							int3 slot = radiance_cache_slot(world, c);
							float4 data = radiance_cache_probe_data(slot, c);

							if (!radiance_cache_probe_is_current(data, world)) continue;

							float3 center = data.xyz * spacing;
							float3 grid = float3(world) * spacing;
							bool disabled = radiance_cache_probe_disabled(data);
							float hit = radiance_cache_sphere(O, D, center, radius);

							if (hit > 0.0 && hit < best) {
								best = hit;
								float3 n = normalize(O + D * hit - center);

								if (radiance_cache_data.radiance_cache_debug_probes == 2) {
									float mean = sample_texture(TEXTURE(radiance_cache_data.radiance_cache_distance_tex), radiance_cache_atlas_uv(slot, c, n, RADIANCE_CACHE_DISTANCE_TEXELS)).r;
									hit_color = float3(mean / (spacing * 2.6));
								} else {
									float3 shown = sample_texture(TEXTURE(radiance_cache_data.radiance_cache_irradiance_tex), radiance_cache_atlas_uv(slot, c, n, RADIANCE_CACHE_IRRADIANCE_TEXELS)).rgb / 3.14159265359 * exposure;
									hit_color = shown / (1.0 + shown);
								}

								if (disabled) hit_color = float3(0.8, 0.0, 0.0);
							}

							if (distance(center, grid) > radius) {
								float3 marker = float3(0.7, 0.42, 0.0);
								hit = radiance_cache_capsule(O, D, grid, center, radius * 0.15);

								if (hit > 0.0 && hit < best) {
									best = hit;
									hit_color = marker;
								}

								hit = radiance_cache_sphere(O, D, grid, radius * 0.3);

								if (hit > 0.0 && hit < best) {
									best = hit;
									hit_color = marker;
								}
							}
						}

						if (t_next.x < t_next.y && t_next.x < t_next.z) {
							t = t_next.x;
							t_next.x += t_delta.x;
							cell.x += step_dir.x;
						} else if (t_next.y < t_next.z) {
							t = t_next.y;
							t_next.y += t_delta.y;
							cell.y += step_dir.y;
						} else {
							t = t_next.z;
							t_next.z += t_delta.z;
							cell.z += step_dir.z;
						}
					}

					if (best < 1e9 && (depth <= 0.0 || best < length(get_world_pos(in_uv, depth) - O) - 1e-4)) {
						result = float4(hit_color * (0.8 * radiance_cache_data.radiance_cache_debug_scale / ]] .. string.format("%.1f", post_source.PRE_EXPOSURE_HEADROOM) .. [[), 1.0);
					}
				}

				out_color[pos] = result;
			}
		]],
	}
end

local function pass_scene_debug()
	local rays = VISIBILITY_RAYS and radiance_cache.RTSupported()
	local alpha_test = rays and radiance_cache.ALPHA_TEST
	local uvs = alpha_test or ray_materials.AreHitTexturesOn()
	local storage_buffers = {
		{binding_index = BINDING_MATERIALS},
	}
	local trace_glsl

	if rays then
		trace_glsl = radiance_cache.SCENE_FLAGS_GLSL .. (
				alpha_test and
				ray_materials.GetAlphaTestGLSL() or
				""
			) .. [[
			bool debug_trace(float3 O, float3 D, out radiance_cache_debug_hit hit) {
				RayQuery<RAY_FLAG_NONE> query;
				query.TraceRayInline(scene_tlas, RADIANCE_CACHE_SCENE_FLAGS, RADIANCE_CACHE_SCENE_MASK, ray_desc(O, 0.0, D, radiance_cache_data.radiance_cache_max_distance));

				while (query.Proceed()) {
		]] .. (
				alpha_test and
				[[
					uint candidate = uint(int(query.CandidateInstanceID()));

					if (ray_materials[scene_instance_material(candidate)].refractive == 0 && ray_alpha_passes(candidate, scene_query_primitive(query, false), query.CandidateTriangleBarycentrics())) query.CommitNonOpaqueTriangleHit();
		]] or
				""
			) .. [[
				}

				if (query.CommittedStatus() == COMMITTED_NOTHING) return false;

				hit.distance = query.CommittedRayT();
				hit.position = O + D * hit.distance;
				hit.instance = uint(int(query.CommittedInstanceID()));
				hit.primitive = scene_query_primitive(query, true);
				hit.origin = query.CommittedObjectToWorld4x3()[3];
				return true;
			}
		]]
	else
		trace_glsl = [[
			bool debug_trace(float3 O, float3 D, out radiance_cache_debug_hit hit) {
				return false;
			}
		]]
	end

	return {
		Name = "radiance_cache_scene_debug",
		IsEnabled = function()
			return radiance_cache.GetDebugSceneMode() ~= 0
		end,
		ComputePass = true,
		ColorFormat = {{"r16g16b16a16_sfloat", {"radiance_cache_scene_debug", "rgba"}}},
		FramebufferCount = 1,
		StorageImages = {
			{
				Name = "out_color",
				Format = "rgba16f",
				Access = "writeonly",
				Attachment = "radiance_cache_scene_debug",
				DstStage = {"compute", "fragment"},
			},
		},
		PresentTexture = function()
			if radiance_cache.GetDebugSceneMode() == 0 then return nil end

			return render3d.pipelines.radiance_cache_scene_debug:GetFramebuffer(1):GetAttachment("radiance_cache_scene_debug")
		end,
		StorageBuffers = storage_buffers,
		DescriptorSets = SCENE_DESCRIPTOR,
		UniformBuffers = {data_uniform()},
		OnPreDraw = function(self, cmd, frame, desc)
			if radiance_cache.GetDebugSceneMode() == 0 then return end

			local materials = ray_materials.WriteMaterialBuffer(self)
			self:UpdateDescriptorSet("storage_buffer", desc, BINDING_MATERIALS, 0, materials, materials:GetSize())
			scene_hit.Bind(self, desc, BINDING_HIT)

			if rays then
				self:UpdateDescriptorSet("acceleration_structure_khr", desc, BINDING_SCENE, 0, scene_rt.GetTLAS(cmd))
			end
		end,
		OnDraw = function(self, cmd, fb, frame, desc)
			if radiance_cache.GetDebugSceneMode() == 0 then return end

			self:UploadConstants()
			self.pipeline:DispatchForSize(cmd, fb.width, fb.height, 1, desc, self.dynamic_offsets)
		end,
		CustomDeclarations = (
				rays and
				SCENE_GLSL or
				""
			) .. scene_hit.GetGLSL(BINDING_HIT) .. [[
		]] .. ray_materials.GetMaterialDeclarationsGLSL(BINDING_MATERIALS),
		Shader = common_glsl() .. [[
			struct radiance_cache_debug_hit {
				float3 position;
				float distance;
				uint instance;
				uint primitive;
				float3 origin;
			};
		]] .. ray_materials.GetMaterialGLSL() .. ray_materials.GetHitAlbedoGLSL() .. trace_glsl .. screen_reconstruct.GetWorldPosFromUVGLSL("radiance_cache_data") .. [[
			static float2 in_uv;
		]] .. screen_reconstruct.GetWorldRayGLSL("radiance_cache_data") .. [[
			void main() {
				int2 pos = get_screen_pos();
				int2 size = image_size(out_color);

				if (!is_screen_pos_in_bounds(pos, size)) return;

				in_uv = get_screen_uv(pos, size);
				float3 O = radiance_cache_data.camera_position.xyz;
				float3 D = get_world_ray();
				float3 color = float3(0.01, 0.015, 0.03);
				radiance_cache_debug_hit hit;

				if (radiance_cache_data.radiance_cache_rt_ready != 0 && debug_trace(O, D, hit)) {
					scene_triangle tri = scene_hit_tri(hit.instance, hit.primitive);
					ray_material material = ray_materials[tri.material];
					float3 N = -tri.normal;
					bool back = dot(D, N) > 0.0;

					if (back) N = -N;

					float facing = 0.3 + 0.7 * max(dot(N, -D), 0.0);

					if (back && material.double_sided == 0) {
						color = float3(0.8, 0.0, 0.0) * facing;
					} else if (radiance_cache_data.radiance_cache_debug_scene == 2) {
						color = (N * 0.5 + 0.5) * facing;
					} else if (radiance_cache_data.radiance_cache_debug_scene == 3) {
						color = float3(1.0 / (1.0 + hit.distance / (radiance_cache_spacing(0) * 4.0)));
					} else if (radiance_cache_data.radiance_cache_debug_scene == 4) {
						uint3 cell = uint3(int3(floor(hit.origin * 16.0)));
						uint id = cell.x * 73856093u ^ cell.y * 19349663u ^ cell.z * 83492791u;
						id = (id ^ (id >> 16u)) * 0x45d9f3bu;
						color = float3(uint3(id, id >> 8u, id >> 16u) & 0xFFu) / 255.0;
					} else {
						color = ray_hit_albedo(material, hit.position, hit.instance, hit.primitive) * facing;
					}
				}

				color = clamp(color * radiance_cache_data.radiance_cache_debug_scale, 0.0, 1.0);

				if (radiance_cache_data.radiance_cache_debug_manual_gamma == 1) {
					color = lerp(color * 12.92, 1.055 * pow(color, float3(1.0 / 2.4)) - 0.055, step(0.0031308, color));
				}

				out_color[pos] = float4(color, 1.0);
			}
		]],
	}
end

if not radiance_cache.RTSupported() then
	return RenderPass.RegisterPass{
		Name = "radiance_cache",
		Group = "global illumination",
		ShouldBuild = function()
			return render3d.GetRadianceCacheMode() == "probes"
		end,
		Pipelines = {},
	}
end

local passes = {
	pass_trace(),
	pass_shade(),
	pass_update(
		"radiance_cache_irradiance",
		radiance_cache.IRRADIANCE_TEXELS,
		IRRADIANCE_INTEGRATE
	),
	pass_update("radiance_cache_distance", radiance_cache.DISTANCE_TEXELS, DISTANCE_INTEGRATE),
	pass_probe_data(),
	pass_guide(),
}

for _, pass in ipairs(passes) do
	pass.Queue = "compute"
end

list.insert(passes, pass_probe_debug())
list.insert(passes, pass_scene_debug())
return RenderPass.RegisterPass{
	Name = "radiance_cache",
	Group = "global illumination",
	ShouldBuild = function()
		return render3d.GetRadianceCacheMode() == "probes"
	end,
	Pipelines = passes,
}
