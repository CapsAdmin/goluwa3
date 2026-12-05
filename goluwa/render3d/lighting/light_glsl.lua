return [=[
			#ifndef SCENE_LIGHTS_GLSL
			#define SCENE_LIGHTS_GLSL
			struct lights_t {
				vec4 position;
				vec4 direction;
				vec4 color;
				vec4 params;
				vec4 falloff;
				ivec4 slots;
				vec4 shape;
			};

			layout(buffer_reference, std430, buffer_reference_align = 16) readonly buffer SceneLights { lights_t l[]; };

			lights_t scene_light(uint64_t lights, int i) {
				return SceneLights(lights).l[i];
			}

			int get_light_type(lights_t light) {
				return int(light.position.w);
			}

			vec3 get_light_direction(lights_t light) {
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

			float get_spot_shape(lights_t light, vec3 dir) {
				float inner_cone = clamp(light.params.y, -1.0, 1.0);
				float outer_cone = clamp(light.params.z, -1.0, inner_cone);
				float cosine = dot(get_light_direction(light), dir);

				if (cosine <= outer_cone) return 0.0;

				float shape = smoothstep(outer_cone, inner_cone, cosine);

				if (light.shape.w >= 0.0) shape *= 1.0 - smoothstep(-light.shape.w, light.shape.w, dot(dir, light.shape.xyz));

				return shape;
			}

			float get_light_intensity(lights_t light, vec3 dir) {
				int type = get_light_type(light);

				if (type == 1) return light.color.a * light.params.w;

				if (type == 3) return light.color.a * light.params.w * get_spot_shape(light, dir);

				return 0.0;
			}

			// index -1 is a surface without a light, -2 one whose light is off
			float get_emissive_light_factor(uint64_t lights, int index, vec3 to_viewer, vec3 normal) {
				if (index < 0) return index == -1 ? 1.0 : 0.0;

				return get_light_intensity(scene_light(lights, index), to_viewer) / max(abs(dot(normal, to_viewer)), 0.05);
			}

			bool get_light_vector_and_attenuation(lights_t light, vec3 world_pos, out vec3 L, out float attenuation) {
				int type = get_light_type(light);
				attenuation = 1.0;

				if (type == 0) {
					L = -get_light_direction(light);
					return true;
				}

				if (type == 1) {
					vec3 light_to_pos = light.position.xyz - world_pos;
					float dist = length(light_to_pos);
					float range = max(light.params.x, 0.0001);

					if (dist <= 0.0001 || dist >= range) {
						return false;
					}

					L = light_to_pos / dist;
					attenuation = get_light_distance_attenuation(light, dist, range) * light.params.w;
					return true;
				}

				if (type == 2) {
					vec3 from_light = world_pos - light.position.xyz;
					float dist = length(from_light);
					float range = max(light.params.x, 0.0001);

					if (dist <= 0.0001 || dist >= range) {
						return false;
					}

					vec3 light_dir = get_light_direction(light);
					float in_front = 1.0 - smoothstep(-0.1, 0.2, dot(from_light / dist, light_dir));

					if (in_front <= 0.0) {
						return false;
					}

					L = light_dir;
					attenuation = in_front * get_light_distance_attenuation(light, dist, range) * light.params.w;
					return true;
				}

				if (type == 3) {
					vec3 from_light = world_pos - light.position.xyz;
					float dist = length(from_light);
					float range = max(light.params.x, 0.0001);

					if (dist <= 0.0001 || dist >= range) {
						return false;
					}

					float cone_attenuation = get_spot_shape(light, from_light / dist);

					if (cone_attenuation <= 0.0) return false;

					L = normalize(light.position.xyz - world_pos);
					attenuation = cone_attenuation * get_light_distance_attenuation(light, dist, range) * light.params.w;
					return true;
				}

				return false;
			}
			#endif
		]=]
