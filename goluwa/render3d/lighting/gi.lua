local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local indirect_look = import("goluwa/render3d/lighting/indirect_look.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local scene_emitters = import("goluwa/render3d/scene/emitters.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local air_grid = import("goluwa/render3d/media/air_grid.lua")
local world_cache = import("goluwa/render3d/raytraced/world_cache.lua")
local air_cache = import("goluwa/render3d/raytraced/air_cache.lua")
local radiance = import("goluwa/render3d/raytraced/radiance.lua")
local sky_occlusion = import("goluwa/render3d/lighting/sky_occlusion.lua")
local gi = {}

function gi.IsPerPixel()
	return render3d.IsPassEnabled("radiance")
end

function gi.GetScreenTexture()
	if gi.IsPerPixel() then return radiance.GetOutputTexture(1) end

	return nil
end

function gi.GetScreenGeometryTexture()
	if gi.IsPerPixel() then return radiance.GetOutputTexture(2) end

	return nil
end

function gi.GetScreenSpecularTexture()
	if gi.IsPerPixel() then return radiance.GetSpecularTexture() end

	return nil
end

function gi.GetScreenReflectionTexture()
	if gi.IsPerPixel() then return radiance.GetReflectionTexture() end

	return nil
end

function gi.GetScreenLightChangeTexture()
	if gi.IsPerPixel() then return radiance.GetFlagsTexture() end

	return nil
end

function gi.GetScreenReflectionRoughness()
	return radiance.reflection_roughness:Get()
end

function gi.IsDebugGI()
	if gi.IsPerPixel() then return radiance.IsDebugGI() end

	return false
end

function gi.ResetHistory()
	world_cache.ResetHistory()
	air_cache.ResetHistory()
	radiance.ResetHistory()
end

function gi.GetScreenSampleGLSL(block_name)
	return glsl_common.GetEdgeWeightsGLSL() .. [[

		float3 gi_screen_ray(float2 uv) {
			float4 p = mul(float4(uv * 2.0 - 1.0, 0.5, 1.0), ]] .. block_name .. [[.inv_projection);
			return float3(p.xy / -p.z, -1.0);
		}

		// lobe 0 is the diffuse estimate, above it the specular one is also stopped by how far apart the reflection directions are
		float4 gi_screen_sample_texture(int screen_tex, float2 uv, float3 N, float view_depth, float lobe) {
			int2 size = texture_size(TEXTURE(screen_tex), 0);

			if (all(size == int2(]] .. block_name .. [[.render_size))) return fetch_texel(TEXTURE(screen_tex), int2(uv * float2(size)), 0);

			// the gi texels stand for their centres in the unjittered image
			float2 position = (uv - ]] .. block_name .. [[.jitter / ]] .. block_name .. [[.render_size) * float2(size) - 0.5;
			int2 base = int2(floor(position));
			float3 ray = gi_screen_ray(uv);
			float3 ray_x = gi_screen_ray(uv + float2(1.0 / float(size.x), 0.0)) - ray;
			float3 ray_y = gi_screen_ray(uv + float2(0.0, 1.0 / float(size.y))) - ray;
			float3 P = ray * view_depth;
			float3 n = mul(N, float3x3(]] .. block_name .. [[.view));
			float3 R = reflect(normalize(P), n);
			// a gi texel stands for one of the screen pixels under it, its position is only known to about a texel
			float plane_tolerance = view_depth * (0.01 + 2.0 * max(length(ray_x), length(ray_y)));
			float4 sum = float4(0.0);
			float total = 0.0;
			float4 best = float4(0.0);
			float best_weight = -1.0;

			// the outer ring is only read where no texel of the bilinear quad lies on this surface
			for (int ring = 0; ring < 2; ring++) {
				if (ring == 1 && total > 0.2) break;

				for (int y = -1; y <= 2; y++) {
					for (int x = -1; x <= 2; x++) {
						if ((x >= 0 && x <= 1 && y >= 0 && y <= 1) != (ring == 0)) continue;

						int2 texel = base + int2(x, y);

						if (any((texel < int2(0))) || any((texel >= size))) continue;

						float2 offset = float2(texel) - position;
						float spatial = ring == 0 ? (1.0 - abs(offset.x)) * (1.0 - abs(offset.y)) : 0.01;

						if (spatial <= 0.0) continue;

						float4 geometry = fetch_texel(TEXTURE(]] .. block_name .. [[.gi_screen_geometry_tex), texel, 0);
						float3 q_n = mul(geometry.xyz, float3x3(]] .. block_name .. [[.view));
						float3 Q = (ray + ray_x * offset.x + ray_y * offset.y) * geometry.w;
						float w = edge_two_sided_plane_weight(n, P, q_n, Q, plane_tolerance) * edge_normal_weight(n, q_n, 16.0);

						if (lobe > 0.0) w *= pow(max(dot(R, reflect(normalize(Q), q_n)), 0.0), lobe);

						float4 value = fetch_texel(TEXTURE(screen_tex), texel, 0);

						if (w > best_weight) {
							best_weight = w;
							best = value;
						}

						sum += value * w * spatial;
						total += w * spatial;
					}
				}
			}

			// no texel lies on this surface (an edge thinner than a gi texel): the closest match beats a blend across the edge
			return (sum + best * 1e-3) / (total + 1e-3);
		}

		float4 gi_screen_sample(float2 uv, float3 N, float view_depth) {
			return gi_screen_sample_texture(]] .. block_name .. [[.gi_screen_tex, uv, N, view_depth, 0.0);
		}

		float4 gi_screen_specular_sample(float2 uv, float3 N, float view_depth, float perceptual_roughness) {
			float limit = ]] .. block_name .. [[.gi_screen_reflection_roughness;
			float4 reflection = float4(0.0);

			if (]] .. block_name .. [[.gi_screen_reflection_tex >= 0 && perceptual_roughness < limit) {
				int2 size = texture_size(TEXTURE(]] .. block_name .. [[.gi_screen_reflection_tex), 0);
				reflection = fetch_texel(TEXTURE(]] .. block_name .. [[.gi_screen_reflection_tex), min(int2(uv * float2(size)), size - 1), 0);

				if (reflection.a > 1e-4 && perceptual_roughness < 0.75 * limit) return float4(reflection.rgb / reflection.a, 1.0);
			}

			float a = max(perceptual_roughness * perceptual_roughness, 0.02);
			float4 weighted = gi_screen_sample_texture(]] .. block_name .. [[.gi_screen_specular_tex, uv, N, view_depth, 2.0 / (a * a));
			float3 upsampled = weighted.rgb / max(weighted.a, 1e-4);

			if (reflection.a > 1e-4) upsampled = lerp(reflection.rgb / reflection.a, upsampled, smoothstep(0.75 * limit, limit, perceptual_roughness));

			return float4(upsampled, 1.0);
		}
	]]
end

-- what every pass that traces or reads gi shares: the sun, the ground fog, the sky, the air grid and the two caches
function gi.GetBlockLayout()
	return {
		{"sun_direction", "vec4"},
		{"sun_radiance", "vec4"},
		{"ground_fog", "vec4"},
		{"ground_fog_range", "vec4"},
		{"rain_rect", "vec4"},
		{"rain_map", "int"},
		{"view_scale", "float"},
		{"sky_intensity", "float"},
		{"bounce_gain", "float"},
		{"bounce_saturation", "float"},
		{"rt_ready", "int"},
		{"env_tex", "int"},
		{"env_irradiance_tex", "int"},
		{"emitter_count", "int"},
		{"frame", "int"},
		{"light_change_frame", "int"},
		{"light_jump_frame", "int"},
		clouds.GetShadowBlockLayout(),
		air_grid.GetBlockLayout(),
		world_cache.GetBlockLayout(),
		air_cache.GetBlockLayout(),
		sky_occlusion.GetBlockLayout(),
		-- imported here: caustics needs the render device, and this module loads before it exists
		import("goluwa/render3d/raytraced/caustics.lua").hit_block,
	}
end

function gi.WriteBlock(self, block)
	local lights = render3d.GetLights()
	local sun_direction = directional_shadows.GetPrimarySunDirection(lights)
	local sun_color = directional_shadows.GetPrimarySunColor(lights)
	local sun_illuminance = directional_shadows.GetPrimarySunIlluminance(lights) * math.smoothstep(-0.08, 0.02, sun_direction.y)
	sun_direction:CopyToFloatPointer(block.sun_direction)
	block.sun_direction[3] = 0
	block.sun_radiance[0] = sun_color.x * sun_illuminance
	block.sun_radiance[1] = sun_color.y * sun_illuminance
	block.sun_radiance[2] = sun_color.z * sun_illuminance
	block.sun_radiance[3] = 0
	block.ground_fog[0] = atmosphere.GetGroundFogExtinction()
	block.ground_fog[1] = atmosphere.precipitation_extinction
	block.ground_fog[2] = atmosphere.ground_fog_scale_height
	block.ground_fog_range[0] = atmosphere.GetGroundFogStartAltitude()
	block.ground_fog_range[1] = atmosphere.GetGroundFogTopAltitude()
	block.ground_fog[3] = atmosphere.GetPrecipitationTopAltitude()
	local rain_map = atmosphere.GetRainMap()
	block.rain_map = rain_map and self:GetTextureIndex(rain_map.texture) or -1
	block.rain_rect[0] = rain_map and rain_map.min_x or 0
	block.rain_rect[1] = rain_map and rain_map.min_z or 0
	block.rain_rect[2] = rain_map and rain_map.inv_size or 0
	block.rain_rect[3] = rain_map and rain_map.mean or 1
	block.view_scale = render3d.GetSnappedViewScale()
	block.sky_intensity = indirect_look.sky_gain:Get()
	block.bounce_gain = indirect_look.bounce_gain:Get()
	block.bounce_saturation = indirect_look.bounce_saturation:Get()
	block.rt_ready = render.GetDevice().ray_query_supported and 1 or 0
	block.env_tex = self:GetTextureIndex(render3d.GetEnvironmentTexture())
	block.env_irradiance_tex = self:GetTextureIndex(render3d.GetEnvironmentIrradianceTexture())
	block.emitter_count = scene_emitters.GetActiveCount()
	block.frame = system.GetFrameNumber()
	block.light_change_frame = radiance.GetLightChangeFrame()
	block.light_jump_frame = radiance.GetLightJumpFrame()
	clouds.WriteShadowBlock(self, block)
	air_grid.WriteBlock(block)
	world_cache.WriteBlock(block)
	air_cache.WriteBlock(block)
	sky_occlusion.WriteBlock(block)
	return block
end

function gi.GetCommonGLSL()
	return medium_common.GetGLSL() .. air_grid.GetGLSL("gi_data") .. world_cache.GetGLSL() .. air_cache.GetGLSL() .. glsl_common.GetLuminanceGLSL() .. [[

		]] .. atmosphere.GetRainGLSL(
			"gi_",
			"gi_data.ground_fog.y",
			"gi_data.ground_fog.w",
			"gi_data.rain_map",
			"gi_data.rain_rect"
		) .. [[

		float3 gi_ground_fog_sun_transmittance(float3 P, float3 L) {
			float4 fog = gi_data.ground_fog;
			float4 range = gi_data.ground_fog_range;
			float3 point = float3(P.x * ]] .. string.format("%.17g", atmosphere.METERS_TO_UNITS) .. [[, ]] .. string.format("%.17g", atmosphere.PLANET_RADIUS + atmosphere.SEA_LEVEL_HEIGHT) .. [[ + P.y * ]] .. string.format("%.17g", atmosphere.METERS_TO_UNITS) .. [[, P.z * ]] .. string.format("%.17g", atmosphere.METERS_TO_UNITS) .. [[);
			return exponential_layer_transmittance(length(point) - RAIN_PLANET_RADIUS, L.y, fog.x, 0.0, fog.z, range.x, range.y, ]] .. atmosphere.GROUND_FOG_TINT_GLSL .. [[) * exp(-gi_rain_sun_depth(point, L));
		}

		float3 gi_sky(float3 dir) {
			if (gi_data.env_tex < 0) return float3(0.0);

			float4 stored = TEXTURE(gi_data.env_tex).SampleLevel(dir_to_equirect_uv(correct_environment_lookup_dir(dir)), 1.0);
			return stored.rgb * stored.a * gi_data.sky_intensity;
		}

		float3 gi_bounce_albedo(float3 albedo) {
			float grey = dot(albedo, float3(0.2126, 0.7152, 0.0722));
			float3 boosted = max(float3(grey) + (albedo - grey) * gi_data.bounce_saturation, float3(0.0)) * gi_data.bounce_gain;
			// an albedo of 1 or more makes the multi-bounce feedback create light and run away
			return min(boosted, max(albedo, float3(0.95)));
		}

		// the mean radiance over all directions: the environment's irradiance is stored over pi, so each half's mean is half of it
		float3 gi_fog_ambient() {
			return 0.5 * (sample_environment_irradiance(gi_data.env_irradiance_tex, float3(0.0, 1.0, 0.0)) + sample_environment_irradiance(gi_data.env_irradiance_tex, float3(0.0, -1.0, 0.0)));
		}

		// whether a surface lies between two points in the air, for a shader that declares the scene (GI_VISIBILITY_RAYS); without it nothing is hidden
		bool gi_hidden(float3 origin, float3 target) {
			#ifdef GI_VISIBILITY_RAYS
			float3 to_target = target - origin;
			float len = length(to_target);

			// a ray query with a nan or zero direction is undefined
			if (!(len > 1e-4) || gi_data.rt_ready == 0) return false;

			RayQuery<RAY_FLAG_NONE> query;
			query.TraceRayInline(scene_tlas, RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH, ]] .. scene_instances.MASK_GI_SOLID .. [[, ray_desc(origin, 0.0, to_target / len, len));

			while (query.Proceed()) {}

			return query.CommittedStatus() != COMMITTED_NOTHING;
			#else
			return false;
			#endif
		}
	]] .. air_cache.GetSampleGLSL() .. sky_occlusion.GetGLSL() .. [[

		bool gi_available() {
			return sky_occlusion_available() || air_cache_available();
		}

		bool gi_in_volume(float3 P) {
			return sky_occlusion_available() || air_cache_covers(P);
		}

		// the light a face at P looking along L takes from the air around it, over pi, and how open the sky is to it; weight 0 where the air cache has no cell
		float4 gi_sample_irradiance(float3 P, float3 N, float3 L, out float weight) {
			if (sky_occlusion_available()) {
				float visibility = sky_occlusion_visibility(P, N);
				weight = 1.0;
				return float4(sky_occlusion_light(sample_environment_irradiance(gi_data.env_irradiance_tex, L), gi_fog_ambient(), visibility), visibility);
			}

			float4 air;
			weight = air_cache_irradiance(P + N * 0.05 * gi_data.view_scale, L, air) ? 1.0 : 0.0;
			return air;
		}
	]]
end

function gi.GetMediumGLSL()
	return [[
		// the light arriving at a point in a medium from all around, as mean radiance times pi, and how open the sky is to it; local is the part of it that comes from surfaces, the rest comes from the sky. the emitters' own light is in it only where the froxel lights do not sample them
		float4 gi_sample_medium(float3 P, out float weight, out float3 local) {
			float3 surfaces;
			float3 sky;
			float3 toward;
			float sky_visibility;
			weight = 0.0;
			local = float3(0.0);

			if (sky_occlusion_available()) {
				sky_visibility = sky_occlusion_visibility(P, float3(0.0));
				weight = 1.0;
				return float4(sky_occlusion_light(gi_fog_ambient(), gi_fog_ambient(), sky_visibility) * 3.14159265359, sky_visibility);
			}

			if (!air_cache_sample(P, surfaces, sky, sky_visibility, toward)) return float4(0.0);

			weight = 1.0;
			local = surfaces * 3.14159265359;
			return float4((surfaces + sky) * 3.14159265359, sky_visibility);
		}
	]]
end

return gi
