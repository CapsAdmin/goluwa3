local render3d = import("goluwa/render3d/render3d.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local directional_shadows = import("goluwa/render3d/shadows/directional_shadows.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local froxel_media_light = import("goluwa/render3d/media/froxel_media_light.lua")
local medium_lighting = {}

-- every medium that lights by medium_lighting carries this field, and WriteLightsBlock fills it
function medium_lighting.GetFroxelLightBlockField()
	return {"froxel_light", froxel_media_light.GetBlockLayout()}
end

function medium_lighting.WriteFroxelLightBlock(self, block)
	froxel_media_light.WriteBlock(self, block.froxel_light)
end

function medium_lighting.GetFroxelLightGLSL(data_block)
	return froxel_media_light.GetGLSL(data_block .. ".froxel_light")
end

-- after the froxel light GLSL and gi.GetMediumGLSL: the probes' light for a medium at P from their irradiance there. the irradiance holds the emitters' direct light through the probes' emitter samples, and where the froxel lights cover P they give a medium that light already; the mean of the probes' rays leaves it out
function medium_lighting.GetProbeAmbientGLSL(data_block)
	return [[
		float3 medium_probe_ambient(float3 P, float3 irradiance) {
			if (]] .. data_block .. [[.froxel_light.emitter_count == 0 || froxel_light_visibility(P) < 0.0) return irradiance;

			float weight;
			float3 local;
			float3 emitters;
			float3 emitters_toward;
			float4 medium = gi_sample_medium(P, weight, local, emitters, emitters_toward);
			// the medium is the probes' mean radiance times pi; the irradiance is stored over pi, the radiance of an even sky
			return weight > 0.0 ? medium.rgb / 3.14159265 : irradiance;
		}
	]]
end

function medium_lighting.GetSunHelpersGLSL(data_block)
	return [[
		int get_current_primary_sun_index() {
			for (int i = 0; i < ]] .. data_block .. [[.light_count; i++) {
				if (get_light_type(scene_light(]] .. data_block .. [[.lights, i)) == 0) return i;
			}

			return -1;
		}

		float3 get_current_primary_sun_direction() {
			int sun_index = get_current_primary_sun_index();

			if (sun_index < 0) return float3(0.0, 1.0, 0.0);

			return normalize(-scene_light(]] .. data_block .. [[.lights, sun_index).direction.xyz);
		}

		float get_current_primary_sun_illuminance() {
			int sun_index = get_current_primary_sun_index();
			return sun_index < 0 ? ]] .. string.format("%.17g", atmosphere.GetSunIlluminance()) .. [[ : scene_light(]] .. data_block .. [[.lights, sun_index).color.a;
		}
	]]
end

function medium_lighting.WriteLightsBlock(self, block)
	local lights = render3d.GetLights()
	block.lights = scene_lights.GetAddress(lights, self)
	block.light_count = #lights
	scene_lights.WriteShadowBlock(self, block.shadows, lights)
	medium_lighting.WriteFroxelLightBlock(self, block)
	atmosphere.WriteBlock(
		self,
		block,
		render3d.GetCamera():GetPosition(),
		directional_shadows.GetPrimarySunDirection(render3d.GetLights())
	)
	return lights
end

function medium_lighting.GetLightVisibilityGLSL(data_block)
	return medium_lighting.GetFroxelLightGLSL(data_block) .. [[
		float calculateLocalDirectionalMediumShadow(float3 world_pos, float3 light_dir) {
			int shadow_map_idx = ]] .. data_block .. [[.shadows.local_directional_shadow_map_index;

			if (shadow_map_idx < 0) return 1.0;

			float3 proj_coords;

			if (!projectMediumShadowMap(]] .. data_block .. [[.shadows.local_directional_light_space_matrix, world_pos, proj_coords)) return 1.0;

			return sampleMediumShadowProjection(shadow_map_idx, proj_coords, 1.35);
		}

		float get_medium_light_visibility(int i, lights_t light, float3 world_pos, float3 L) {
			// in view the froxel lights traced every local light against the scene; the maps cover only some lights and kinds, and nothing for spots
			float froxel = froxel_light_visibility(world_pos);

			if (froxel >= 0.0) return froxel;

			float occlusion = light_oct_shadow_factor(light.slots.x, light.position.xyz, light.params.x, world_pos, 0.0, float3(0.0));

			if (occlusion <= 0.0) return 0.0;

			int type = get_light_type(light);
			float shadow = 1.0;

			if (type == 1) {
				int point_shadow_slot = getPointShadowSlot(i);

				if (point_shadow_slot >= 0) shadow = calculatePointShadow(point_shadow_slot, world_pos, L, L);
			} else if (type == 2 && i == ]] .. data_block .. [[.shadows.local_directional_shadow_light_index) {
				shadow = calculateLocalDirectionalMediumShadow(world_pos, L);
			}

			return shadow * occlusion;
		}

	]]
end

function medium_lighting.GetLocalLightsGLSL(data_block, limit, options)
	options = options or {}
	return [[
		]] .. (
			options.visibility == false and
			"" or
			medium_lighting.GetLightVisibilityGLSL(data_block)
		) .. [[
		float3 ]] .. (
			options.name or
			"get_local_light_scattering"
		) .. [[(float3 ray_dir, float3 world_pos, ]] .. (
			options.params or
			"float g"
		) .. [[) {
			float3 result = float3(0.0);
			int processed = 0;
			]] .. (
			options.field and
			[[
			// inside the froxel grid the froxel lights hold every local light and emitter arriving here, shadowed by the scene and dimmed by the media on the way: taken under this medium's phase at their mean direction, pulled toward no direction as far as they come from all around
			if (froxel_light_visibility(world_pos) >= 0.0) {
				float3 field_direction;
				float field_alignment;
				float3 field_light = froxel_incident_light(world_pos, true, field_direction, field_alignment);
				float mu = field_alignment * dot(ray_dir, field_direction);
				return field_light * ]] .. (
				options.phase or
				"phase_henyey_greenstein(mu, g)"
			) .. [[;
			}
			]] or
			""
		) .. [[

			int light_cell = light_grid_cell(world_pos);

			for (int word = 0; word < light_grid_words(]] .. data_block .. [[.light_count) && processed < ]] .. limit .. [[; word++) {
			uint light_bits = light_grid_word(light_cell, word, ]] .. data_block .. [[.light_count);

			while (light_bits != 0u && processed < ]] .. limit .. [[) {
				int i = word * 32 + firstbitlow(light_bits);
				light_bits &= light_bits - 1u;
				lights_t light = scene_light(]] .. data_block .. [[.lights, i);
				int type = get_light_type(light);

				if (type == 0) continue;

				float3 L;
				float attenuation;

				if (!get_light_vector_and_attenuation(light, world_pos, L, attenuation) || attenuation <= 0.0001) continue;

				float visibility = get_medium_light_visibility(i, light, world_pos, L);

				if (visibility <= 0.0) continue;

				processed++;
				float core_falloff = get_light_falloff(light, length(light.position.xyz - world_pos));
				attenuation *= core_falloff / max(core_falloff + light.falloff.w * light.falloff.w, 0.0001);
				float mu = dot(ray_dir, L);
				float dist = dot(light.position.xyz - world_pos, L);
				result += light.color.rgb * light.color.a * attenuation * visibility * ]] .. (
			options.phase or
			"phase_henyey_greenstein(mu, g)"
		) .. [[ * ]] .. (
			options.attenuation or
			"float3(1.0)"
		) .. [[;
			}
			}
			]] .. (
			(
				options.emitters == nil and
				options.visibility ~= false or
				options.emitters
			)
			and
			[[
			// the emitters' light from the froxel lights, under this medium's phase at its mean direction, pulled toward no direction as far as it comes from all around
			float3 emitter_direction;
			float emitter_alignment;
			float3 emitter_light = froxel_incident_light(world_pos, false, emitter_direction, emitter_alignment);

			if (dot(emitter_light, emitter_light) > 0.0) {
				float mu = emitter_alignment * dot(ray_dir, emitter_direction);
				result += emitter_light * ]] .. (
				options.phase or
				"phase_henyey_greenstein(mu, g)"
			) .. [[;
			}
			]] or
			""
		) .. [[

			return result;
		}
	]]
end

return medium_lighting
