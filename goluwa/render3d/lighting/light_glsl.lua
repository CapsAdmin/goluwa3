return [=[
			#ifndef SCENE_LIGHTS_GLSL
			#define SCENE_LIGHTS_GLSL
			struct lights_t {
				float4 position;
				float4 direction;
				float4 color;
				float4 params;
				float4 falloff;
				int4 slots;
				float4 shape;
				float4 profile;
			};

			struct SceneLights_t { lights_t l[]; }; typealias SceneLights = Ptr<SceneLights_t>;

			lights_t scene_light(uint64_t lights, int i) {
				return SceneLights(lights).l[i];
			}

			int get_light_type(lights_t light) {
				return int(light.position.w);
			}

			float3 get_light_direction(lights_t light) {
				return normalize(light.direction.xyz);
			}

			float get_light_falloff(lights_t light, float dist) {
				return light.falloff.x + dist * (light.falloff.y + dist * light.falloff.z);
			}

			float get_light_distance_attenuation(lights_t light, float dist, float range) {
				float ratio = dist / range;
				float window = clamp(1.0 - ratio * ratio * ratio * ratio, 0.0, 1.0);
				return window * window / max(get_light_falloff(light, dist), 0.0025);
			}

			// the light's measured share of its peak intensity along dir: polar angle from its axis, azimuth from its up, counterclockwise looking along its axis (IES type C seen from above a light facing down)
			float get_light_profile(lights_t light, float3 dir) {
				if (light.profile.w < 0.0) return 1.0;

				float3 axis = get_light_direction(light);
				float3 right = cross(light.profile.xyz, axis);
				float polar = acos(clamp(dot(dir, axis), -1.0, 1.0)) * (1.0 / 3.14159265359);
				float azimuth = atan2(dot(dir, right), dot(dir, light.profile.xyz)) * (0.5 / 3.14159265359);
				return textureLod(TEXTURE(int(light.profile.w)), float2(frac(azimuth), polar), 0.0).r;
			}

			float get_spot_shape(lights_t light, float3 dir) {
				float inner_cone = clamp(light.params.y, -1.0, 1.0);
				float outer_cone = clamp(light.params.z, -1.0, inner_cone);
				float cosine = dot(get_light_direction(light), dir);

				if (cosine <= outer_cone) return 0.0;

				float shape = smoothstep(outer_cone, inner_cone, cosine);

				if (light.shape.w >= 0.0) shape *= 1.0 - smoothstep(-light.shape.w, light.shape.w, dot(dir, light.shape.xyz));

				return shape;
			}

			float get_light_intensity(lights_t light, float3 dir) {
				int type = get_light_type(light);

				if (type == 1) return light.color.a * light.params.w * get_light_profile(light, dir);

				if (type == 3) return light.color.a * light.params.w * get_spot_shape(light, dir) * get_light_profile(light, dir);

				return 0.0;
			}

			// index -1 is a surface without a light, -2 one whose light is off
			float get_emissive_light_factor(uint64_t lights, int index, float3 to_viewer, float3 normal) {
				if (index < 0) return index == -1 ? 1.0 : 0.0;

				return get_light_intensity(scene_light(lights, index), to_viewer) / max(abs(dot(normal, to_viewer)), 0.05);
			}

			bool get_light_vector_and_attenuation(lights_t light, float3 world_pos, out float3 L, out float attenuation) {
				int type = get_light_type(light);
				attenuation = 1.0;

				if (type == 0) {
					L = -get_light_direction(light);
					return true;
				}

				if (type == 1) {
					float3 light_to_pos = light.position.xyz - world_pos;
					float dist = length(light_to_pos);
					float range = max(light.params.x, 0.0001);

					if (dist <= 0.0001 || dist >= range) {
						return false;
					}

					L = light_to_pos / dist;
					attenuation = get_light_distance_attenuation(light, dist, range) * light.params.w * get_light_profile(light, -L);
					return true;
				}

				if (type == 2) {
					float3 from_light = world_pos - light.position.xyz;
					float dist = length(from_light);
					float range = max(light.params.x, 0.0001);

					if (dist <= 0.0001 || dist >= range) {
						return false;
					}

					float3 light_dir = get_light_direction(light);
					float in_front = 1.0 - smoothstep(-0.1, 0.2, dot(from_light / dist, light_dir));

					if (in_front <= 0.0) {
						return false;
					}

					L = light_dir;
					attenuation = in_front * get_light_distance_attenuation(light, dist, range) * light.params.w;
					return true;
				}

				if (type == 3) {
					float3 from_light = world_pos - light.position.xyz;
					float dist = length(from_light);
					float range = max(light.params.x, 0.0001);

					if (dist <= 0.0001 || dist >= range) {
						return false;
					}

					float cone_attenuation = get_spot_shape(light, from_light / dist) * get_light_profile(light, from_light / dist);

					if (cone_attenuation <= 0.0) return false;

					L = normalize(light.position.xyz - world_pos);
					attenuation = cone_attenuation * get_light_distance_attenuation(light, dist, range) * light.params.w;
					return true;
				}

				return false;
			}
			#endif
		]=]
