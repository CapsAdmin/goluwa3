local ffi = require("ffi")
local pvars = import("goluwa/cli/pvars.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local scene_materials = import("goluwa/render3d/scene/materials.lua")
local Material = import("goluwa/render3d/material/material.lua")
local medium_common = import("goluwa/render3d/media/medium_common.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local media = import("goluwa/render3d/media/media.lua")
local projected_decals = import("goluwa/render3d/surfaces/projected_decals.lua")
local water = import("goluwa/render3d/water/water.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local fluid_volumes = import("goluwa/render3d/media/fluid_volumes.lua")
local planet = import("goluwa/planet.lua")
local ray_materials = {}
ray_materials.OPTICAL_VOLUME_SLOTS = water.MAX_VOLUMES + fluid_volumes.MAX_VOLUMES + 2
pvars.StartGroup("Rendering", "Ray traced hit shading", {store = false})
local hit_textures = pvars.Setup2{
	key = "r_rt_hit_textures",
	default = true,
	help = "the albedo of a hit comes from its material's texture, off uses the material's flat color and reads no uvs or textures",
}
local hit_texels = pvars.Setup2{
	key = "r_rt_hit_texels",
	default = 8,
	min = 1,
	help = "how many texels across the albedo texture of a probe ray's hit is read at, the mip is chosen from it, fewer is a smaller mip and less memory read",
}
local hit_sun = pvars.Setup2{
	key = "r_rt_hit_sun",
	default = true,
	help = "the sun lights what a ray hits",
}
local hit_lights = pvars.Setup2{
	key = "r_rt_hit_lights",
	default = true,
	help = "the local lights light what a ray hits, off leaves the sun and the world cache",
}
local hit_light_samples = pvars.Setup2{
	key = "r_rt_hit_light_samples",
	default = 1,
	integer = true,
	min = 0,
	max = 8,
	help = "how many of the local lights in a hit's light grid cell light it in a reflection or refraction ray, each picked with a probability of its share of the light and traced with a shadow ray. 0 lights it with every light that is bright enough, stochastically for the dim ones",
}
local hit_shadows = pvars.Setup2{
	key = "r_rt_hit_shadow_rays",
	default = true,
	help = "the sun and lights at a hit are tested with a shadow ray, off lights it unshadowed",
}
local hit_any_hit = pvars.Setup2{
	key = "r_rt_hit_any_hit",
	default = true,
	help = "a reflection ray looks through glass and cutout textures (every candidate hit of a non opaque instance is tested), off treats every instance as opaque",
}
local hit_probes = pvars.Setup2{
	key = "r_rt_hit_probes",
	default = true,
	help = "a hit also gets the light the world cache holds (further bounces), off lights it directly only",
}
pvars.EndGroup()

function ray_materials.GetHitDefinesGLSL()
	return string.format(
		"#ifndef RT_HIT_SUN\n#define RT_HIT_SUN %d\n#define RT_HIT_LIGHTS %d\n#define RT_HIT_SHADOWS %d\n#define RT_HIT_PROBES %d\n#define RT_HIT_TEXTURES %d\n#define RT_HIT_ANY_HIT %d\n#define RT_HIT_LIGHT_SAMPLES %d\n#endif\n",
		hit_sun:Get() and 1 or 0,
		hit_lights:Get() and 1 or 0,
		hit_shadows:Get() and 1 or 0,
		hit_probes:Get() and 1 or 0,
		hit_textures:Get() and 1 or 0,
		hit_any_hit:Get() and 1 or 0,
		hit_light_samples:Get()
	)
end

function ray_materials.AreHitTexturesOn()
	return hit_textures:Get()
end

local OPTICAL_VOLUME_STRUCT_GLSL = [[
		struct optical_volume {
			float4x4 to_local;
			float3 shape;
			float kind;
			float3 absorption;
			float ior;
			float3 scattering;
			float g;
			float3 extinction;
			float3 molecular;
			float wave;
			float surface_y;
			float falloff;
			float softness;
			float core_falloff;
			float core_sphere;
			float sun_scattering;
			float abbe;
			float foam;
			float caustics;
			float roughness;
			float closed;
			float wave_length;
			float wave_scale;
			float2 flow;
			float3 bounds_min;
			float3 bounds_max;
			float density_tex;
			float density_row;
		};
]]

function ray_materials.GetOpticalDeclarationsGLSL(binding)
	return OPTICAL_VOLUME_STRUCT_GLSL .. [[

		struct OpticalVolumes {
			int3 m_optical_counts;
			int4 m_optical_ranges;
			int m_optical_layer;
			float3 m_optical_fog_min;
			float3 m_optical_fog_max;
			optical_volume m_optical_volumes[]] .. ray_materials.OPTICAL_VOLUME_SLOTS .. [[];
		};
[vk::binding(]] .. binding .. [[, 0)] RWStructuredBuffer<OpticalVolumes, ScalarDataLayout> OpticalVolumes_block;
#define optical_counts OpticalVolumes_block[0].m_optical_counts
#define optical_ranges OpticalVolumes_block[0].m_optical_ranges
#define optical_layer OpticalVolumes_block[0].m_optical_layer
#define optical_fog_min OpticalVolumes_block[0].m_optical_fog_min
#define optical_fog_max OpticalVolumes_block[0].m_optical_fog_max
#define optical_volumes OpticalVolumes_block[0].m_optical_volumes

	]]
end

function ray_materials.GetOpticalTintGLSL()
	return planet.GLSL .. medium_common.GetGLSL() .. [[

		float3 optical_layer_depth(optical_volume volume, float3 origin, float3 dir, float distance) {
			float top = volume.shape.y;
			float start = volume.surface_y;
			float scale_height = volume.falloff;
			float from = 0.0;
			float to = distance;

			if (abs(dir.y) < 1e-5) {
				if (origin.y >= top) return float3(0.0);
			} else {
				float top_distance = (top - origin.y) / dir.y;

				if (dir.y > 0.0) to = min(to, top_distance); else from = max(from, top_distance);
			}

			if (to <= from) return float3(0.0);

			float below = 0.0;
			float above = 0.0;

			if (abs(dir.y) < 1e-5) {
				if (origin.y <= start) below = to - from; else above = (to - from) * exp(-(origin.y - start) / scale_height);
			} else {
				float split = clamp((start - origin.y) / dir.y, from, to);
				float above_from = dir.y > 0.0 ? split : from;
				float above_to = dir.y > 0.0 ? to : split;
				below = dir.y > 0.0 ? split - from : to - split;
				above = scale_height / dir.y * (exp(-(origin.y + dir.y * above_from - start) / scale_height) - exp(-(origin.y + dir.y * above_to - start) / scale_height));
			}

			return volume.extinction * (below + above) + float3(volume.softness * (to - from));
		}

		// a fog record's world box: a segment that misses it is not tinted, found without reading the record or its transform
		bool optical_fog_missed(int index, float3 origin, float3 dir, float distance) {
			if (!(optical_volumes[index].kind > 0.5 && optical_volumes[index].kind < 1.5)) return false;

			float3 inv = 1.0 / select((abs(dir) < float3(1e-7)), float3(1e-7), dir);
			float3 ta = (optical_volumes[index].bounds_min - origin) * inv;
			float3 tb = (optical_volumes[index].bounds_max - origin) * inv;
			float3 near = min(ta, tb);
			float3 far = max(ta, tb);
			float entry = max(max(near.x, near.y), near.z);
			return min(min(far.x, far.y), far.z) <= max(entry, 0.0) || entry >= distance;
		}

		// the box around every fog record: a segment that misses it skips them all, they are the last records
		int optical_volumes_end(int end, float3 origin, float3 dir, float distance) {
			if (end <= optical_ranges.z) return end;

			float3 inv = 1.0 / select((abs(dir) < float3(1e-7)), float3(1e-7), dir);
			float3 ta = (optical_fog_min - origin) * inv;
			float3 tb = (optical_fog_max - origin) * inv;
			float3 near = min(ta, tb);
			float3 far = max(ta, tb);
			float entry = max(max(near.x, near.y), near.z);
			return min(min(far.x, far.y), far.z) <= max(entry, 0.0) || entry >= distance ? optical_ranges.z : end;
		}

		// a fluid volume's mean density over the part of a ray inside it, from its slices in the density atlas, a few midpoints
		float optical_fluid_density(optical_volume volume, float3 origin, float3 dir, float start, float finish) {
			const float RES = ]] .. fluid_volumes.DENSITY_RES .. [[.0;
			static const int STEPS = 4;
			float2 atlas_size = float2(RES * RES, RES * ]] .. fluid_volumes.MAX_VOLUMES .. [[.0);
			float sum = 0.0;

			for (int i = 0; i < STEPS; i++) {
				float3 local = (mul(float4(origin + dir * lerp(start, finish, (float(i) + 0.5) / float(STEPS)), 1.0), volume.to_local)).xyz;
				float3 cell = clamp((local / volume.shape * 0.5 + 0.5) * RES, float3(0.5), float3(RES - 0.5));
				float z0 = floor(cell.z - 0.5);
				float z1 = min(z0 + 1.0, RES - 1.0);
				float2 inside = float2(cell.x, volume.density_row * RES + cell.y);
				float a = TEXTURE(int(volume.density_tex)).SampleLevel((float2(max(z0, 0.0) * RES, 0.0) + inside) / atlas_size, 0.0).r;
				float b = TEXTURE(int(volume.density_tex)).SampleLevel((float2(z1 * RES, 0.0) + inside) / atlas_size, 0.0).r;
				sum += lerp(a, b, clamp(cell.z - 0.5 - z0, 0.0, 1.0));
			}

			return sum / float(STEPS);
		}

		float3 optical_volume_tint(int index, float3 origin, float3 dir, float distance, bool light_ray, bool with_layer, bool caustic) {
			if (optical_fog_missed(index, origin, dir, distance)) return float3(1.0);

			optical_volume volume = optical_volumes[index];

			if (volume.kind > 2.5) {
				if (!with_layer) return float3(1.0);

				return exp(-optical_layer_depth(volume, origin, dir, distance));
			}

			if (volume.kind > 0.5 && volume.kind < 1.5) {
				float fog_entry;
				float fog_exit;

				if (!medium_box_intersect(volume.to_local, -volume.shape, volume.shape, origin, dir, fog_entry, fog_exit)) return float3(1.0);

				float start = clamp(fog_entry, 0.0, distance);
				float finish = min(fog_exit, distance);

				if (finish <= start) return float3(1.0);

				if (volume.density_tex >= 0.0) return optical_transmittance(volume.extinction * optical_fluid_density(volume, origin, dir, start, finish), finish - start);

				float density = 1.0;
				float3 mid = (mul(float4(origin + dir * (0.5 * (start + finish)), 1.0), volume.to_local)).xyz;

				if (volume.falloff > 0.0) density = exp(-(mid.y + volume.shape.y) / volume.falloff);

				if (volume.core_falloff > 0.0) {
					float3 edge = abs(mid) / volume.shape;
					density *= pow(clamp(1.0 - (volume.core_sphere > 0.5 ? length(edge) : max(edge.x, max(edge.y, edge.z))), 0.0, 1.0), volume.core_falloff);
				}

				return optical_transmittance(volume.extinction * density, finish - start);
			}

			if (volume.kind > 1.5) {
				float3 sea = float3(0.0);

				for (int w = 0; w < 3; w++) {
					float level = volume.surface_y + (float(w) - 1.0) * volume.wave;
					float2 hit = planet_sphere_intersect(origin, dir, level);
					float path = max(min(hit.y, distance) - max(hit.x, 0.0), 0.0);

					if (light_ray && hit.x <= 0.0 && hit.y > 0.0 && hit.y < distance) {
						float cosine = dot(dir, planet_up(origin));

						if (cosine > 1e-4) path = (level - origin.y - planet_drop(origin.xz)) / medium_refracted_cosine(cosine, volume.ior);
					}

					sea += (w == 1 ? 0.5 : 0.25) * optical_transmittance(volume.extinction, path);
				}

				return sea;
			}

			float3 local_origin = (mul(float4(origin, 1.0), volume.to_local)).xyz;
			float3 local_dir = (mul(float4(dir, 0.0), volume.to_local)).xyz;
			// the caustic photons carry light that crosses a water volume's top, either way
			if (caustic && volume.kind < 0.5 && abs(local_dir.y) > 1e-6) {
				float top_t = -local_origin.y / local_dir.y;
				float3 crossing = local_origin + local_dir * top_t;

				if (top_t > 0.0 && top_t < distance && abs(crossing.x) <= volume.shape.x && abs(crossing.z) <= volume.shape.z) return float3(0.0);
			}

			float3 averaged = float3(0.0);

			for (int w = 0; w < 3; w++) {
				float top = (float(w) - 1.0) * volume.wave;
				float t_entry;
				float t_exit;
				bool enters_through_top;
				float path = 0.0;

				if (medium_volume_intersect(volume.to_local, volume.shape, top, origin, dir, t_entry, t_exit, enters_through_top)) {
					path = min(t_exit, distance) - clamp(t_entry, 0.0, distance);

					if (light_ray && t_entry <= 0.0 && local_dir.y > 1e-4) {
						float top_t = (top - local_origin.y) / local_dir.y;

						if (top_t < distance && t_exit >= top_t - 1e-3) {
							path = (top - local_origin.y) / medium_refracted_cosine(local_dir.y, volume.ior);
						}
					}
				}

				averaged += (w == 1 ? 0.5 : 0.25) * optical_transmittance(volume.extinction, path);
			}

			return averaged;
		}

		float3 optical_range_tint(int first, int count, float3 origin, float3 dir, float distance, bool light_ray, bool with_layer, bool caustic) {
			float3 transmitted = float3(1.0);

			int end = optical_volumes_end(first + count, origin, dir, distance);

			for (int i = first; i < end; i++) {
				transmitted *= optical_volume_tint(i, origin, dir, distance, light_ray, with_layer, caustic);
			}

			return transmitted;
		}

		float3 optical_inscatter(float3 origin, float3 dir, float distance, float3 ambient, float3 ambient_visibility, float3 sun_radiance, float3 sun_dir, float3 sun_visibility, bool with_layer) {
			float3 scattered = float3(0.0);

			int end = optical_volumes_end(optical_counts.z, origin, dir, distance);

			for (int i = 0; i < end; i++) {
				if (optical_fog_missed(i, origin, dir, distance)) continue;

				optical_volume volume = optical_volumes[i];
				bool is_fog = volume.kind > 0.5 && volume.kind < 1.5;

				if (!(is_fog || (volume.kind > 2.5 && with_layer))) continue;

				float3 albedo = volume.scattering / max(volume.extinction, float3(1e-9));
				float mu = dot(dir, sun_dir);
				float3 previous = float3(1.0);

				// a segment no light reaches adds nothing: its transmittance is only needed as the start of a lit one after it
				for (int k = 0; k < 3; k++) {
					float3 segment_ambient = ambient * ambient_visibility[k];
					float3 segment_sun = sun_radiance * sun_visibility[k];
					bool lit = dot(segment_ambient, segment_ambient) + dot(segment_sun, segment_sun) > 0.0;

					if (!lit && (k == 2 || !(dot(ambient * ambient_visibility[k + 1], ambient * ambient_visibility[k + 1]) + dot(sun_radiance * sun_visibility[k + 1], sun_radiance * sun_visibility[k + 1]) > 0.0))) continue;

					float3 transmittance_end = optical_volume_tint(i, origin, dir, distance * float(k + 1) / 3.0, false, true, false);

					if (lit) {
						float3 light = segment_ambient;

						if (dot(segment_sun, segment_sun) > 0.0) {
							float3 sun_transmittance = optical_volume_tint(i, origin + dir * (distance * (float(k) + 0.5) / 3.0), sun_dir, 1.0e5, false, true, false);
							light += segment_sun * volume.sun_scattering * medium_multiple_scattering(-log(max(sun_transmittance, float3(1e-6))), mu, volume.g, 0.0, 0.0, 1.0 - dot(sun_transmittance, float3(1.0 / 3.0)));
						}

						scattered += light * albedo * (previous - transmittance_end);
					}

					previous = transmittance_end;
				}
			}

			return scattered;
		}
	]]
end

function ray_materials.GetMaterialDeclarationsGLSL(binding)
	return [[

		struct ray_material {
			float3 albedo;
			int albedo_tex;
			int double_sided;
			int terrain_tex;
			int4 terrain_layer_tex;
			float3 terrain_bounds;
			float4 terrain_detail;
			float4 terrain_additive_detail;
			int terrain_tex2;
			int4 terrain_layer_tex2;
			float4 terrain_detail2;
			float4 terrain_additive_detail2;
			uint decals_low;
			uint decals_high;
			int decal_receiver;
			float alpha;
			float alpha_cutoff;
			float light_opacity;
			int alpha_test;
			int glass;
			int albedo2_tex;
			int blend_tex;
			int transparent;
			int refractive;
			float glass_refraction;
			float glass_covering;
			float metallic;
			int metallic_tex;
			int metallic_channel;
			float roughness;
			float roughness_min;
			float roughness_max;
			int roughness_tex;
			int roughness_channel;
			float3 emissive;
			int emissive_alpha;
			float3 emissive_scale;
			int emissive_tex;
			int emissive_color;
			float emissive_albedo;
			float emissive_floor;
			int sky_tex;
			float sky_window;
			int emissive_light;
			float3 medium_extinction;
			float3 medium_scattering;
			float3 medium_porous_scattering;
			float medium_g;
			float medium_porosity;
			float medium_porosity_low;
			float medium_porosity_high;
			float medium_thickness;
			float medium_body;
			float medium_ior;
			float medium_wave_height;
			float medium_wave_length;
			float medium_caustics;
			float abbe;
			int caustic;
			int normal_tex;
			int normal2_tex;
			int normal_ssbump;
			float normal_scale;
			float3 bump_transform_u;
			float3 bump_transform_v;
			int4 terrain_layer_normal_tex;
			int4 terrain_layer_normal_tex2;
			float4 terrain_scales;
			float4 terrain_scales2;
			float terrain_triplanar_sharpness;
			float transmission;
			int transmission_tex;
			float3 transmission_color;
			float transmission_scattering;
			float specular;
			float diffuse_roughness;
			float medium_transmission;
			};

		]] .. OPTICAL_VOLUME_STRUCT_GLSL .. [[

		struct RayMaterials {
			int3 m_optical_counts;
			int4 m_optical_ranges;
			int m_optical_layer;
			float3 m_optical_fog_min;
			float3 m_optical_fog_max;
			optical_volume m_optical_volumes[]] .. ray_materials.OPTICAL_VOLUME_SLOTS .. [[];
			ray_material m_ray_materials[];
		};
[vk::binding(]] .. binding .. [[, 0)] GLSLShaderStorageBuffer<RayMaterials, ScalarDataLayout> RayMaterials_block;
#define optical_counts RayMaterials_block.m_optical_counts
#define optical_ranges RayMaterials_block.m_optical_ranges
#define optical_layer RayMaterials_block.m_optical_layer
#define optical_fog_min RayMaterials_block.m_optical_fog_min
#define optical_fog_max RayMaterials_block.m_optical_fog_max
#define optical_volumes RayMaterials_block.m_optical_volumes
#define ray_materials RayMaterials_block.m_ray_materials


		bool ray_material_has_medium(ray_material material) {
			return material.medium_extinction.x + material.medium_extinction.y + material.medium_extinction.z > 0.0;
		}
	]]
end

function ray_materials.GetMaterialGLSL()
	return medium_common.GetGLSL() .. glsl_common.GetEquirectGLSL() .. projected_decals.GetGLSL() .. [[

		// a zero N skips the facing test of box decals
		bool ray_material_decals(ray_material material, float3 P, float3 N, float lod, inout ProjectedDecalSurface s) {
			if (material.decal_receiver == 0) return false;

			return apply_projected_decals(packUint2x32(uint2(material.decals_low, material.decals_high)), P, float3(0.0), float3(0.0), N, material.decal_receiver, lod, s);
		}

		float3 ray_material_decal_albedo(ray_material material, float3 P, float3 N, float3 albedo) {
			ProjectedDecalSurface s;
			s.cover = 0.0;
			s.albedo = albedo;
			s.N = N;
			s.roughness = 1.0;
			s.metallic = 0.0;
			ray_material_decals(material, P, N, 16.0, s);
			return s.albedo;
		}

		float3 ray_material_albedo(ray_material material, float3 P) {
			if (material.terrain_tex >= 0) {
				float2 uv = (P.xz - material.terrain_bounds.xy) * material.terrain_bounds.z;
				float4 weights = max(TEXTURE(material.terrain_tex).SampleLevel(uv, 0.0), float4(0.0));
				float4 weights2 = material.terrain_tex2 >= 0 ? max(TEXTURE(material.terrain_tex2).SampleLevel(uv, 0.0), float4(0.0)) : float4(0.0);
				float weight_sum = dot(weights, float4(1.0)) + dot(weights2, float4(1.0));

				if (weight_sum <= 0.0001) return material.albedo;

				weights /= weight_sum;
				weights2 /= weight_sum;
				float3 base = material.albedo_tex >= 0 ? TEXTURE(material.albedo_tex).SampleLevel(uv, 0.0).rgb : float3(1.0);
				float3 albedo = float3(0.0);

				for (int i = 0; i < 8; i++) {
					float3 layer = base;
					bool second = i >= 4;
					int slot = second ? i - 4 : i;
					int layer_tex = second ? material.terrain_layer_tex2[slot] : material.terrain_layer_tex[slot];
					float weight = second ? weights2[slot] : weights[slot];

					if (weight <= 0.0) continue;

					if (layer_tex >= 0) {
						float3 average = texture_average(layer_tex).rgb;
						float detail = second ? material.terrain_detail2[slot] : material.terrain_detail[slot];
						float additive = second ? material.terrain_additive_detail2[slot] : material.terrain_additive_detail[slot];

						if (detail <= 0.0) {
							layer = average * base;
						} else if (additive > 0.0) {
							layer = max(base + (average - 0.5) * detail, float3(0.0)) * additive;
						}
					}

					albedo += layer * weight;
				}

				return albedo * material.albedo;
			}

			float3 albedo = material.albedo;

			if (material.albedo_tex >= 0) {
				albedo *= texture_average(material.albedo_tex).rgb;
			}

			return albedo;
		}

float3 ray_medium_albedo(ray_material material, float3 albedo) {
	if (!ray_material_has_medium(material)) return albedo;

	float brightness = pow(max(luminance(albedo), 0.0), 1.0 / 2.2);
	float porosity = max(material.medium_porosity, smoothstep(material.medium_porosity_low, material.medium_porosity_high, brightness));
	float3 scattering = medium_scattering_at(material.medium_scattering, material.medium_porous_scattering, porosity);
	return lerp(medium_scatter_color(material.medium_extinction, scattering, material.medium_g, material.medium_thickness) * MEDIUM_BOUNCE_SHARE, albedo, porosity);
}

float3 ray_material_emission(scene_triangle tri, float3 albedo) {
			ray_material material = ray_materials[tri.material];
			float3 emission = material.emissive * albedo * EMISSIVE_REFERENCE_LUMINANCE;

			if (material.emissive_alpha != 0 && material.albedo_tex >= 0) {
				emission *= texture_average(material.albedo_tex).a;
			}

			return min(emission, float3(EMISSIVE_MAX_LUMINANCE));
		}

		#ifndef RAY_EMISSIVE_TEXELS
		#define RAY_EMISSIVE_TEXELS 128.0
		#endif

		bool ray_material_emission_textured(ray_material material) {
			return material.emissive_tex >= 0 || material.emissive_alpha != 0 && material.albedo_tex >= 0;
		}

		int ray_material_emission_texture(ray_material material) {
			return material.emissive_alpha != 0 && material.albedo_tex >= 0 ? material.albedo_tex : material.emissive_tex;
		}

		float3 ray_material_texel_emission(ray_material material, float3 albedo, float4 texel) {
			bool alpha_mask = material.emissive_alpha != 0 && material.albedo_tex >= 0;
			float3 source;

			if (alpha_mask) {
				source = albedo * clamp((texel.a - material.emissive_floor) / (1.0 - material.emissive_floor), 0.0, 1.0);
			} else {
				source = material.emissive_color != 0 ? lerp(texel.rgb, texel.rgb * albedo, material.emissive_albedo) : albedo * texel.r;
			}

			return min(material.emissive_scale * source * EMISSIVE_REFERENCE_LUMINANCE, float3(EMISSIVE_MAX_LUMINANCE));
		}

		// dir is the direction the emitter is seen in, a sky window shows the sky behind it along it
		float3 ray_material_sky_window(ray_material material, float3 emission, float3 dir) {
			if (material.sky_tex < 0) return emission;

			float lod = material.roughness * float(texture_levels(TEXTURE(material.sky_tex)) - 1);
			float4 sky = TEXTURE(material.sky_tex).SampleLevel(dir_to_equirect_uv(float3(-dir.x, dir.y, dir.z)), lod);
			return lerp(emission, emission / EMISSIVE_REFERENCE_LUMINANCE * sky.rgb * sky.a, material.sky_window);
		}

		float3 ray_hit_emission(scene_triangle tri, float3 albedo, float3 P, uint instance, uint primitive, float3 dir) {
			ray_material material = ray_materials[tri.material];

			if (!ray_material_emission_textured(material)) return ray_material_sky_window(material, ray_material_emission(tri, albedo), dir);

			float3 p = P - tri.v0;
			float d00 = dot(tri.e1, tri.e1);
			float d01 = dot(tri.e1, tri.e2);
			float d11 = dot(tri.e2, tri.e2);
			float d20 = dot(p, tri.e1);
			float d21 = dot(p, tri.e2);
			float inv = 1.0 / (d00 * d11 - d01 * d01);
			float v = (d11 * d20 - d01 * d21) * inv;
			float w = (d00 * d21 - d01 * d20) * inv;
			scene_uv uv = scene_hit_uv(instance, primitive);
			int2 size = texture_size(TEXTURE(ray_material_emission_texture(material)), 0);
			return ray_material_sky_window(material, ray_material_texel_emission(material, albedo, TEXTURE(ray_material_emission_texture(material)).SampleLevel(uv.uv0 * (1.0 - v - w) + uv.uv1 * v + uv.uv2 * w, max(log2(float(max(size.x, size.y)) / RAY_EMISSIVE_TEXELS), 0.0))), dir);
		}
	]]
end

function ray_materials.GetHitAlbedoGLSL()
	if not hit_textures:Get() then
		return [[
			float3 ray_hit_albedo(ray_material material, float3 P, uint instance, uint primitive) {
				return ray_medium_albedo(material, ray_material_decal_albedo(material, P, float3(0.0), ray_material_albedo(material, P)));
			}

			float ray_hit_roughness(ray_material material, float3 P, uint instance, uint primitive) {
				return material.roughness;
			}

			float ray_hit_transmission(ray_material material, float3 P, uint instance, uint primitive) {
				return saturate(material.transmission);
			}

			float ray_hit_metallic(ray_material material, float3 P, uint instance, uint primitive) {
				return saturate(material.metallic);
			}
		]]
	end

	return [[

		#define RAY_HIT_ALBEDO_UV_TEXELS ]] .. string.format("%.1f", hit_texels:Get()) .. [[

		float2 ray_hit_coord(float3 P, uint instance, uint primitive, out float3 weights, out scene_uv uv) {
			scene_triangle tri = scene_hit_tri(instance, primitive);
			float3 p = P - tri.v0;
			float d00 = dot(tri.e1, tri.e1);
			float d01 = dot(tri.e1, tri.e2);
			float d11 = dot(tri.e2, tri.e2);
			float d20 = dot(p, tri.e1);
			float d21 = dot(p, tri.e2);
			float inv = 1.0 / (d00 * d11 - d01 * d01);
			float v = (d11 * d20 - d01 * d21) * inv;
			float w = (d00 * d21 - d01 * d20) * inv;
			weights = float3(1.0 - v - w, v, w);
			uv = scene_hit_uv(instance, primitive);
			return uv.uv0 * weights.x + uv.uv1 * weights.y + uv.uv2 * weights.z;
		}

		float ray_hit_roughness(ray_material material, float3 P, uint instance, uint primitive) {
			if (material.terrain_tex >= 0 || material.roughness_tex < 0) return material.roughness;

			float3 weights;
			scene_uv uv;
			float2 coord = ray_hit_coord(P, instance, primitive, weights, uv);
			int2 size = texture_size(TEXTURE(material.roughness_tex), 0);
			float lod = max(log2(float(max(size.x, size.y)) / RAY_HIT_ALBEDO_UV_TEXELS), 0.0);
			return material.roughness * lerp(material.roughness_min, material.roughness_max, TEXTURE(material.roughness_tex).SampleLevel(coord, lod)[material.roughness_channel]);
		}

		float ray_hit_metallic(ray_material material, float3 P, uint instance, uint primitive) {
			if (material.terrain_tex >= 0 || material.metallic_tex < 0) return saturate(material.metallic);

			float3 weights;
			scene_uv uv;
			float2 coord = ray_hit_coord(P, instance, primitive, weights, uv);
			int2 size = texture_size(TEXTURE(material.metallic_tex), 0);
			float lod = max(log2(float(max(size.x, size.y)) / RAY_HIT_ALBEDO_UV_TEXELS), 0.0);
			return saturate(material.metallic * TEXTURE(material.metallic_tex).SampleLevel(coord, lod)[material.metallic_channel]);
		}

		float ray_hit_transmission(ray_material material, float3 P, uint instance, uint primitive) {
			if (material.transmission <= 0.0 || material.transmission_tex < 0) return saturate(material.transmission);

			float3 weights;
			scene_uv uv;
			float2 coord = ray_hit_coord(P, instance, primitive, weights, uv);
			int2 size = texture_size(TEXTURE(material.transmission_tex), 0);
			float lod = max(log2(float(max(size.x, size.y)) / RAY_HIT_ALBEDO_UV_TEXELS), 0.0);
			return saturate(material.transmission * luminance(TEXTURE(material.transmission_tex).SampleLevel(coord, lod).rgb));
		}

		float3 ray_hit_albedo_plain(ray_material material, float3 P, uint instance, uint primitive) {
			if (material.terrain_tex >= 0 || material.albedo_tex < 0) return ray_material_albedo(material, P);

			float3 weights;
			scene_uv uv;
			float2 coord = ray_hit_coord(P, instance, primitive, weights, uv);
			int2 size = texture_size(TEXTURE(material.albedo_tex), 0);
			float lod = max(log2(float(max(size.x, size.y)) / RAY_HIT_ALBEDO_UV_TEXELS), 0.0);
			float3 rgb = TEXTURE(material.albedo_tex).SampleLevel(coord, lod).rgb;

			if (material.albedo2_tex >= 0) {
				float blend = dot(uv.blend, weights);

				if (material.blend_tex >= 0) {
					float2 modulate = TEXTURE(material.blend_tex).SampleLevel(coord, lod).rg;
					blend = smoothstep(clamp(modulate.g - modulate.r, 0.0, 1.0), clamp(modulate.g + modulate.r, 0.0, 1.0), blend);
				}

				if (blend != 0.0) {
					int2 size2 = texture_size(TEXTURE(material.albedo2_tex), 0);
					float lod2 = max(log2(float(max(size2.x, size2.y)) / RAY_HIT_ALBEDO_UV_TEXELS), 0.0);
					rgb = lerp(rgb, TEXTURE(material.albedo2_tex).SampleLevel(coord, lod2).rgb, blend);
				}
			}

			return material.albedo * rgb;
		}

		float3 ray_hit_albedo(ray_material material, float3 P, uint instance, uint primitive) {
			return ray_medium_albedo(material, ray_material_decal_albedo(material, P, float3(0.0), ray_hit_albedo_plain(material, P, instance, primitive)));
		}
	]]
end

function ray_materials.GetAlphaTestGLSL()
	return glsl_common.GetHashGLSL() .. [[

		bool ray_alpha_passes(uint instance, uint primitive, float2 barycentrics) {
			ray_material material = ray_materials[scene_instance_material(instance)];

			if (material.alpha_test == 0) return true;

			float alpha = material.alpha;

			if (material.alpha_test == 2) {
				scene_uv uv = scene_hit_uv(instance, primitive);
				float2 coord = uv.uv0 * (1.0 - barycentrics.x - barycentrics.y) + uv.uv1 * barycentrics.x + uv.uv2 * barycentrics.y;
				alpha *= TEXTURE(material.albedo_tex).SampleLevel(coord, 0.0).a;
			}

			if (alpha < material.alpha_cutoff) return false;

			return material.light_opacity >= 1.0 || pcg_unorm(pcg3d(uint3(asuint(barycentrics), primitive)).x) < material.light_opacity;
		}
	]]
end

function ray_materials.GetShadowRayGLSL()
	return [[
		bool ray_alpha_passes(uint instance, uint primitive, float2 barycentrics);

		bool ray_shadow_visible(float3 origin, float3 dir, float dist, uint skip_mask, bool leave_body) {
			float start = 0.0;

			for (int attempt = 0; attempt < 8; attempt++) {
				RayQuery<RAY_FLAG_NONE> query;
				query.TraceRayInline(scene_tlas, leave_body ? RAY_FLAG_NONE : RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH, ]] .. string.format("0x%02X", scene_instances.MASK_SURFACES) .. [[, ray_desc(origin, start, dir, dist));

				while (query.Proceed()) {
					uint candidate = uint(int(query.CandidateInstanceID()));

					if ((scene_instances[candidate].mask_lod & skip_mask) == 0u && ray_materials[scene_instance_material(candidate)].transparent == 0 && ray_alpha_passes(candidate, scene_query_primitive(query, false), query.CandidateTriangleBarycentrics())) query.CommitNonOpaqueTriangleHit();
				}

				if (query.CommittedStatus() == COMMITTED_NOTHING) return true;

				// a ray that starts inside the body it leaves (the facet faces away from the light, the shading normal does not) first meets that body's far side from within
				if (leave_body && query.CommittedTriangleFrontFace()) {
					leave_body = false;
					start = query.CommittedRayT() + 0.002;
					continue;
				}

				leave_body = false;

				if ((scene_instances[uint(int(query.CommittedInstanceID()))].mask_lod & skip_mask) == 0u) return false;

				start = query.CommittedRayT() + 0.002;
			}

			return true;
		}
	]]
end

local MaterialEntry = ffi.typeof([[struct {
	float albedo[3];
	int32_t albedo_tex;
	int32_t double_sided;
	int32_t terrain_tex;
	int32_t terrain_layer_tex[4];
	float terrain_bounds[3];
	float terrain_detail[4];
	float terrain_additive_detail[4];
	int32_t terrain_tex2;
	int32_t terrain_layer_tex2[4];
	float terrain_detail2[4];
	float terrain_additive_detail2[4];
	uint32_t decals_low;
	uint32_t decals_high;
	int32_t decal_receiver;
	float alpha;
	float alpha_cutoff;
	float light_opacity;
	int32_t alpha_test;
	int32_t glass;
	int32_t albedo2_tex;
	int32_t blend_tex;
	int32_t transparent;
	int32_t refractive;
	float glass_refraction;
	float glass_covering;
	float metallic;
	int32_t metallic_tex;
	int32_t metallic_channel;
	float roughness;
	float roughness_min;
	float roughness_max;
	int32_t roughness_tex;
	int32_t roughness_channel;
	float emissive[3];
	int32_t emissive_alpha;
	float emissive_scale[3];
	int32_t emissive_tex;
	int32_t emissive_color;
	float emissive_albedo;
	float emissive_floor;
	int32_t sky_tex;
	float sky_window;
	int32_t emissive_light;
	float medium_extinction[3];
	float medium_scattering[3];
	float medium_porous_scattering[3];
	float medium_g;
	float medium_porosity;
	float medium_porosity_low;
	float medium_porosity_high;
	float medium_thickness;
	float medium_body;
	float medium_ior;
	float medium_wave_height;
	float medium_wave_length;
	float medium_caustics;
	float abbe;
	int32_t caustic;
	int32_t normal_tex;
	int32_t normal2_tex;
	int32_t normal_ssbump;
	float normal_scale;
	float bump_transform_u[3];
	float bump_transform_v[3];
	int32_t terrain_layer_normal_tex[4];
	int32_t terrain_layer_normal_tex2[4];
	float terrain_scales[4];
	float terrain_scales2[4];
	float terrain_triplanar_sharpness;
	float transmission;
	int32_t transmission_tex;
	float transmission_color[3];
	float transmission_scattering;
	float specular;
	float diffuse_roughness;
	float medium_transmission;
	}]])
ray_materials.MaterialEntry = MaterialEntry
local MaterialEntryPointer = ffi.typeof("$*", MaterialEntry)
local MaterialEntryArray = ffi.typeof("$[?]", MaterialEntry)
local MATERIAL_ENTRY_SIZE = ffi.sizeof(MaterialEntry)
local OpticalHeader = ffi.typeof(
	"struct {int32_t glass; int32_t media; int32_t volumes; int32_t water_first; int32_t water_count; int32_t fog_first; int32_t fog_count; int32_t layer; float fog_min[3]; float fog_max[3];}"
)
local OpticalHeaderPointer = ffi.typeof("$*", OpticalHeader)
local OpticalVolume = ffi.typeof(
	"struct {float to_local[16]; float shape[3]; float kind; float absorption[3]; float ior; float scattering[3]; float g; float extinction[3]; float molecular[3]; float wave; float surface_y; float falloff; float softness; float core_falloff; float core_sphere; float sun_scattering; float abbe; float foam; float caustics; float roughness; float closed; float wave_length; float wave_scale; float flow[2]; float bounds_min[3]; float bounds_max[3]; float density_tex; float density_row;}"
)
local OpticalVolumePointer = ffi.typeof("$*", OpticalVolume)
local OPTICAL_HEADER_SIZE = ffi.sizeof(OpticalHeader)
local OPTICAL_VOLUME_SIZE = ffi.sizeof(OpticalVolume)
local OPTICAL_PREFIX_SIZE = OPTICAL_HEADER_SIZE + ray_materials.OPTICAL_VOLUME_SLOTS * OPTICAL_VOLUME_SIZE
local BytePointer = ffi.typeof("uint8_t*")

function ray_materials.GetMaterialEntries(buffer)
	local base = ffi.cast(BytePointer, buffer:Map(0, buffer:GetSize()))
	return ffi.cast(MaterialEntryPointer, base + OPTICAL_PREFIX_SIZE),
	(buffer:GetSize() - OPTICAL_PREFIX_SIZE) / MATERIAL_ENTRY_SIZE
end

function ray_materials.GetOpticalVolumes(buffer)
	local base = ffi.cast(BytePointer, buffer:Map(0, buffer:GetSize()))
	return ffi.cast(OpticalHeaderPointer, base),
	ffi.cast(OpticalVolumePointer, base + OPTICAL_HEADER_SIZE)
end

local material_states = {}
local glass_count = 0
local medium_count = 0

function ray_materials.HasGlass()
	return glass_count > 0
end

local AXES = {"x", "y", "z"}
local volume_count = 0
local OCEAN_WAVE_SCALE = 3.5
local OCEAN_WAVE_FLOOR = 0.05

function ray_materials.HasMedium()
	return medium_count > 0 or volume_count > 0
end

function ray_materials.HasBodies()
	return medium_count > 0 or glass_count > 0
end

function ray_materials.HasVolumes()
	return volume_count > 0
end

function ray_materials.HasDirectTint()
	return glass_count > 0 or volume_count > 0
end

local function set_vec3(target, value)
	target[0], target[1], target[2] = value.x, value.y, value.z
end

local function write_ocean_record(volume)
	local params = water.GetOcean()
	local medium = media.presets[params.Medium]
	volume.kind = 2
	set_vec3(volume.absorption, medium.Absorption)
	set_vec3(volume.scattering, medium.Scattering)
	set_vec3(volume.extinction, media.GetExtinction(params.Medium))
	set_vec3(volume.molecular, medium.Molecular)
	volume.g = medium.PhaseG
	volume.ior = medium.IOR
	volume.abbe = medium.AbbeNumber
	volume.wave = water.GetOceanWaves().height_std * OCEAN_WAVE_SCALE + OCEAN_WAVE_FLOOR
	volume.surface_y = render3d.GetOceanLevel()
end

local function write_water_record(volume, water_volume)
	local size = water_volume:GetSize()
	local transform = water_volume.Owner.transform
	local medium = media.presets[water_volume:GetMedium()]
	local flow = water_volume:GetFlow()
	transform:GetWorldMatrixInverse():CopyToFloatPointer(volume.to_local)
	volume.shape[0], volume.shape[1], volume.shape[2] = size.x / 2, size.y, size.z / 2
	volume.kind = 0
	set_vec3(volume.absorption, medium.Absorption)
	set_vec3(volume.scattering, medium.Scattering)
	set_vec3(volume.extinction, media.GetExtinction(water_volume:GetMedium()))
	set_vec3(volume.molecular, medium.Molecular)
	volume.g = medium.PhaseG
	volume.ior = medium.IOR
	volume.abbe = medium.AbbeNumber
	local wave_length, wave_bound = water_volume:GetWindWaves(atmosphere.GetWind())
	volume.wave = wave_bound
	volume.surface_y = transform:GetWorldPosition().y
	volume.foam = water_volume:GetFoam()
	volume.caustics = water_volume:GetCaustics()
	volume.roughness = water_volume:GetRoughness()
	volume.closed = water_volume:GetOpen() and 0 or 1
	volume.wave_length = wave_length
	volume.wave_scale = water_volume:GetWaves()
	volume.flow[0], volume.flow[1] = flow.x, flow.y
end

local BOUNDS_MARGIN = 0.01

local function write_fog_record(volume, fluid_volume, density_tex)
	local size = fluid_volume:GetSize()
	local medium = media.presets[fluid_volume:GetMedium()]
	local row = fluid_volumes.GetDensityRow(fluid_volume)
	-- with its density in the atlas the extinction is per unit of that density (fill and shape are in it), otherwise the uniform box of its fill
	local density = fluid_volume:GetDensity() * (
			row and
			density_tex >= 0 and
			1 or
			fluid_volume:GetFill()
		)
	volume.density_tex = row and density_tex or -1
	volume.density_row = row or 0
	fluid_volume.Owner.transform:GetWorldMatrixInverse():CopyToFloatPointer(volume.to_local)
	volume.shape[0], volume.shape[1], volume.shape[2] = size.x / 2, size.y / 2, size.z / 2
	volume.kind = 1
	set_vec3(volume.absorption, medium.Absorption * density)
	set_vec3(volume.scattering, medium.Scattering * density)
	set_vec3(volume.extinction, (medium.Absorption + medium.Scattering) * density)
	volume.g = medium.PhaseG
	volume.ior = medium.IOR
	volume.softness = fluid_volume:GetEdgeSoftness()
	volume.falloff = fluid_volume:GetHeightFalloff()
	volume.core_falloff = fluid_volume:GetCoreFalloff()
	volume.core_sphere = fluid_volume:GetCoreShape() == "sphere" and 1 or 0
	volume.sun_scattering = fluid_volume:GetSunScattering()
	local world = fluid_volume.Owner.transform:GetWorldMatrix()
	local min_x, min_y, min_z, max_x, max_y, max_z = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

	for corner = 0, 7 do
		local x, y, z = world:TransformVectorUnpacked(
			(bit.band(corner, 1) == 0 and -1 or 1) * volume.shape[0],
			(bit.band(corner, 2) == 0 and -1 or 1) * volume.shape[1],
			(bit.band(corner, 4) == 0 and -1 or 1) * volume.shape[2]
		)
		min_x, min_y, min_z = math.min(min_x, x), math.min(min_y, y), math.min(min_z, z)
		max_x, max_y, max_z = math.max(max_x, x), math.max(max_y, y), math.max(max_z, z)
	end

	-- the shaders test the transformed box with a slightly different degenerate direction guard, the margin keeps this one outside it
	volume.bounds_min[0], volume.bounds_min[1], volume.bounds_min[2] = min_x - BOUNDS_MARGIN, min_y - BOUNDS_MARGIN, min_z - BOUNDS_MARGIN
	volume.bounds_max[0], volume.bounds_max[1], volume.bounds_max[2] = max_x + BOUNDS_MARGIN, max_y + BOUNDS_MARGIN, max_z + BOUNDS_MARGIN
end

local function write_layer_record(volume)
	local per_meter = atmosphere.METERS_TO_UNITS
	local extinction = media.GetTint("fog") * (atmosphere.GetGroundFogExtinction() * per_meter)
	volume.kind = 3
	volume.surface_y = (atmosphere.GetGroundFogStartAltitude() - atmosphere.SEA_LEVEL_HEIGHT) / per_meter
	volume.shape[1] = (
			atmosphere.GetGroundFogTopAltitude() - atmosphere.SEA_LEVEL_HEIGHT - atmosphere.GROUND_FOG_TOP_SOFTNESS / 2
		) / per_meter
	volume.falloff = atmosphere.ground_fog_scale_height / per_meter
	volume.softness = atmosphere.precipitation_extinction * per_meter
	set_vec3(volume.extinction, extinction)
	set_vec3(volume.scattering, extinction * media.GetAlbedo("fog"))
	volume.g = media.presets.fog.PhaseG
	volume.sun_scattering = 1
end

local function refresh_volumes(state, self)
	local header, volumes = ray_materials.GetOpticalVolumes(state.buffer)
	header.glass, header.media = glass_count, medium_count
	local frame_number = system.GetFrameNumber()

	if state.volume_frame == frame_number then return end

	state.volume_frame = frame_number
	local count = 0

	if render3d.IsOceanEnabled() then
		ffi.fill(volumes, OPTICAL_VOLUME_SIZE)
		write_ocean_record(volumes[0])
		count = 1
	end

	local layer = -1

	if atmosphere.GetGroundFogExtinction() + atmosphere.precipitation_extinction > 0 then
		ffi.fill(volumes + count, OPTICAL_VOLUME_SIZE)
		write_layer_record(volumes[count])
		layer = count
		count = count + 1
	end

	local water_first = count

	for _, water_volume in ipairs(water.GetNearestVolumes(render3d.GetCamera():GetPosition())) do
		if count >= ray_materials.OPTICAL_VOLUME_SLOTS then break end

		ffi.fill(volumes + count, OPTICAL_VOLUME_SIZE)
		write_water_record(volumes[count], water_volume)
		count = count + 1
	end

	local fog_first = count
	local density_atlas = fluid_volumes.GetDensityAtlas()
	local density_tex = density_atlas and self:GetTextureIndex(density_atlas) or -1

	for _, fluid_volume in ipairs(fluid_volumes.GetVolumes()) do
		if count >= ray_materials.OPTICAL_VOLUME_SLOTS then break end

		if
			fluid_volume:GetSimulation() == "procedural" or
			fluid_volumes.GetDensityRow(fluid_volume) and
			density_tex >= 0
		then
			ffi.fill(volumes + count, OPTICAL_VOLUME_SIZE)
			write_fog_record(volumes[count], fluid_volume, density_tex)
			count = count + 1
		end
	end

	local fog_min, fog_max = header.fog_min, header.fog_max
	fog_min[0], fog_min[1], fog_min[2] = math.huge, math.huge, math.huge
	fog_max[0], fog_max[1], fog_max[2] = -math.huge, -math.huge, -math.huge

	for i = fog_first, count - 1 do
		for axis = 0, 2 do
			fog_min[axis] = math.min(fog_min[axis], volumes[i].bounds_min[axis])
			fog_max[axis] = math.max(fog_max[axis], volumes[i].bounds_max[axis])
		end
	end

	header.volumes = count
	header.water_first, header.water_count = water_first, fog_first - water_first
	header.fog_first, header.fog_count = fog_first, count - fog_first
	header.layer = layer
	volume_count = count
end

function ray_materials.BindOpticalVolumes(self, desc, binding)
	local buffer = ray_materials.WriteMaterialBuffer(self)
	self:UpdateDescriptorSet("storage_buffer", desc, binding, 0, buffer, buffer:GetSize())
end

do
	local WEAK_KEYS = {__mode = "k"}

	local function texture_index(self, state, i, tex)
		local users = state.users[tex]

		if not users then
			users = {}
			state.users[tex] = users
		end

		users[i] = true
		return self:GetTextureIndex(tex)
	end

	function ray_materials.WriteMaterialBuffer(self)
		local frame = render.GetCurrentFrame()
		local materials = scene_materials.list
		local count = #materials
		local state = material_states[frame]

		if
			not state or
			state.buffer:GetSize() < OPTICAL_PREFIX_SIZE + count * MATERIAL_ENTRY_SIZE
		then
			local capacity = math.max(count, 1) * 2
			local buffer = render.CreateBuffer{
				byte_size = OPTICAL_PREFIX_SIZE + capacity * MATERIAL_ENTRY_SIZE,
				buffer_usage = {"storage_buffer"},
				memory_property = {"host_visible", "host_coherent"},
				label = "ray_materials",
				data = ffi.new("uint8_t[?]", OPTICAL_PREFIX_SIZE + capacity * MATERIAL_ENTRY_SIZE),
			}
			local entries = MaterialEntryArray(capacity)

			-- the entries written so far move to the larger buffer from the host copy (the buffer's own memory is slow to
			-- read), so growing does not write every material again
			if state then
				ffi.copy(entries, state.entries, state.written * MATERIAL_ENTRY_SIZE)
				ffi.copy(ray_materials.GetMaterialEntries(buffer), entries, state.written * MATERIAL_ENTRY_SIZE)
				state.buffer:Remove()
				state.buffer = buffer
				state.entries = entries
				state.volume_frame = nil
			else
				state = {
					buffer = buffer,
					entries = entries,
					written = 0,
					generation = 0,
					releases = -1,
					users = setmetatable({}, WEAK_KEYS),
				}
				material_states[frame] = state
			end
		end

		local decals_address = 0ULL + projected_decals.GetAddress(self)
		local generation = Material.ray_material_generation
		local releases = self:GetTextureIndexReleases()
		local glass_enabled = not Material.GlassCastsShadow()

		if
			state.written == count and
			state.generation == generation and
			state.releases == releases and
			state.glass == glass_enabled and
			state.medium_thickness == medium_common.assumed_thickness and
			state.media_generation == media.generation and
			state.decals_generation == projected_decals.generation
		then
			glass_count = state.glass_count or 0
			medium_count = state.medium_count or 0
			refresh_volumes(state, self)
			return state.buffer
		end

		local rewrite_all = state.releases < 0 or
			state.glass ~= glass_enabled or
			state.medium_thickness ~= medium_common.assumed_thickness or
			state.media_generation ~= media.generation or
			state.decals_generation ~= projected_decals.generation
		state.decals_generation = projected_decals.generation
		state.medium_thickness = medium_common.assumed_thickness
		state.media_generation = media.generation
		local released

		-- only the materials that use a released texture are written again, all of them once the release log has moved on
		if state.releases ~= releases and not rewrite_all then
			released = {}

			for serial = state.releases + 1, releases do
				local tex = self:GetReleasedTexture(serial)

				if tex == false then
					rewrite_all = true

					break
				end

				local users = tex and state.users[tex]

				if users then
					for i in pairs(users) do
						released[i] = true
					end

					state.users[tex] = nil
				end
			end
		end

		local written = state.written
		local stamp = state.generation
		local out = state.entries
		local first, last

		for i = 1, count do
			local material = materials[i]

			if
				rewrite_all or
				i > written or
				material.ray_material_stamp > stamp or
				released and
				released[i]
			then
				first = first or i - 1
				last = i - 1
				local entry = out[i - 1]
				local color = material:GetColorMultiplier()
				entry.albedo[0] = color.r
				entry.albedo[1] = color.g
				entry.albedo[2] = color.b
				local paint = material:GetSkinPaint()

				-- the texture of a head is 0.5 where it is as the color says
				if paint > 0 then
					local painted = material:GetSkinPaintColor()
					entry.albedo[0] = math.lerp(paint, color.r, painted.r * 2)
					entry.albedo[1] = math.lerp(paint, color.g, painted.g * 2)
					entry.albedo[2] = math.lerp(paint, color.b, painted.b * 2)
				end

				entry.decal_receiver = decals_address ~= 0ULL and math.floor(material:GetDecalReceiver() + 0.5) or 0
				entry.decals_low = tonumber(decals_address % 4294967296ULL)
				entry.decals_high = tonumber(decals_address / 4294967296ULL)
				local albedo = material:GetAlbedoTexture() or NULL
				entry.albedo_tex = albedo:IsValid() and texture_index(self, state, i, albedo) or -1
				entry.double_sided = material:GetDoubleSided() and 1 or 0
				entry.alpha = color.a
				entry.alpha_cutoff = material:GetAlphaCutoff()
				entry.light_opacity = material:GetLightOpacity()

				if not material:GetAlphaTest() then
					entry.alpha_test = 0
				else
					entry.alpha_test = material:HasShadowTexture() and 2 or 1
				end

				local was_glass = entry.glass
				entry.glass = (glass_enabled and material:IsGlass()) and 1 or 0
				state.glass_count = (state.glass_count or 0) + entry.glass - was_glass
				entry.glass_refraction = material:GetRefraction()
				entry.glass_covering = material:GetTranslucent() and color.a or 1
				entry.metallic = material:GetMetallicMultiplier()
				local metallic_texture = material:GetMetallicTexture()
				entry.metallic_channel = 0

				if not metallic_texture then
					metallic_texture = material:GetMetallicRoughnessTexture()
					entry.metallic_channel = material:GetMetallicRoughnessIsMR() and 0 or 2
				end

				entry.metallic_tex = metallic_texture and
					metallic_texture:IsValid() and
					texture_index(self, state, i, metallic_texture) or
					-1
				entry.roughness = material:GetRoughnessMultiplier()
				entry.roughness_min = material:GetRoughnessMin()
				entry.roughness_max = material:GetRoughnessMax()
				local roughness_texture = material:GetRoughnessTexture()
				entry.roughness_channel = 0

				if not roughness_texture then
					roughness_texture = material:GetMetallicRoughnessTexture()
					entry.roughness_channel = 1
				end

				entry.roughness_tex = roughness_texture and
					roughness_texture:IsValid() and
					texture_index(self, state, i, roughness_texture) or
					-1
				entry.emissive[0], entry.emissive[1], entry.emissive[2] = scene_materials.GetEmissive(material)
				entry.emissive_alpha = material:GetAlbedoAlphaIsEmissive() and 1 or 0
				local emissive_multiplier = material:GetEmissiveMultiplier()
				entry.emissive_scale[0] = emissive_multiplier.r * emissive_multiplier.a
				entry.emissive_scale[1] = emissive_multiplier.g * emissive_multiplier.a
				entry.emissive_scale[2] = emissive_multiplier.b * emissive_multiplier.a
				local emissive_texture = material:GetEmissiveTexture()
				entry.emissive_tex = emissive_texture and
					emissive_texture:IsValid() and
					not material:GetAdditive()
					and
					not material:GetAlbedoAlphaIsEmissive()
					and
					texture_index(self, state, i, emissive_texture) or
					-1
				entry.emissive_color = material:GetEmissiveTextureIsColor() and 1 or 0
				entry.emissive_albedo = material:GetEmissiveAlbedoFactor()
				entry.emissive_floor = material:GetEmissiveAlphaFloor()
				entry.sky_window = material:GetSkyWindow()
				entry.emissive_light = material:GetEmissiveLightIndex()
				entry.sky_tex = entry.sky_window > 0 and
					render3d.GetEnvironmentTexture() and
					texture_index(self, state, i, render3d.GetEnvironmentTexture()) or
					-1
				local from_albedo = material:GetMediumPorosityFromAlbedo() > 0
				local medium_slot = material:GetMediumSlot()

				if medium_slot > 0 then
					local slot = media.slots[medium_slot]
					local preset = media.presets[slot.name]

					for i = 0, 2 do
						local axis = AXES[i + 1]
						entry.medium_extinction[i] = preset.Absorption[axis] * slot.density
						entry.medium_scattering[i] = preset.Scattering[axis] * slot.density
						entry.medium_porous_scattering[i] = preset.PorousScattering[axis] * slot.density
					end

					entry.medium_g = preset.PhaseG
				else
					for i = 0, 2 do
						entry.medium_extinction[i] = 0
						entry.medium_scattering[i] = 0
						entry.medium_porous_scattering[i] = 0
					end

					entry.medium_g = 0
				end

				entry.medium_porosity = material:GetMediumPorosity()
				entry.medium_porosity_low = from_albedo and medium_common.porosity_low or 2
				entry.medium_porosity_high = from_albedo and medium_common.porosity_high or 3
				local body = material:GetMediumThickness()
				entry.medium_thickness = body > 0 and
					body or
					(
						medium_common.assumed_thickness > 0 and
						medium_common.assumed_thickness or
						3
					)
				entry.medium_body = body > 0 and 1 or 0
				entry.medium_ior = material:GetEffectiveIOR()
				entry.medium_wave_height = material:GetMediumWaveHeight()
				entry.medium_wave_length = material:GetMediumWaveLength()
				entry.medium_caustics = material:GetMediumCaustics()
				entry.abbe = material:GetAbbeNumber()
				entry.caustic = (
						entry.glass ~= 0 and
						material:GetCastsCaustics() and
						not material:GetDoubleSided()
					)
					and
					1 or
					0
				entry.transmission = medium_slot > 0 and 0 or material:GetDiffuseTransmission()
				entry.medium_transmission = medium_slot > 0 and material:GetDiffuseTransmission() or 0
				local transmission_texture = material:GetTransmissionTexture()
				entry.transmission_tex = transmission_texture and
					transmission_texture:IsValid() and
					texture_index(self, state, i, transmission_texture) or
					-1
				local tint = material:GetTransmissionColor()
				local tint_luminance = math.max(tint.r * 0.2126 + tint.g * 0.7152 + tint.b * 0.0722, 0.001)
				entry.transmission_color[0] = tint.r / tint_luminance
				entry.transmission_color[1] = tint.g / tint_luminance
				entry.transmission_color[2] = tint.b / tint_luminance
				entry.transmission_scattering = math.min(material:GetTransmissionScattering(), 1)
				entry.specular = material:GetSpecularMultiplier()
				entry.diffuse_roughness = material:GetDiffuseRoughness()
				entry.transparent = material:IsTransparent() and 1 or 0
				entry.refractive = material:IsSeeThrough() and 1 or 0
				local normal = material:GetNormalTexture()
				entry.normal_tex = normal and normal:IsValid() and texture_index(self, state, i, normal) or -1
				local normal2 = material:GetNormal2Texture()
				entry.normal2_tex = normal2 and normal2:IsValid() and texture_index(self, state, i, normal2) or -1
				entry.normal_ssbump = material:GetNormalTextureIsSSBump() and 1 or 0
				entry.normal_scale = material:GetNormalMapMultiplier()
				local bump_u, bump_v = material:GetBumpTransformU(), material:GetBumpTransformV()
				entry.bump_transform_u[0], entry.bump_transform_u[1], entry.bump_transform_u[2] = bump_u.x, bump_u.y, bump_u.z
				entry.bump_transform_v[0], entry.bump_transform_v[1], entry.bump_transform_v[2] = bump_v.x, bump_v.y, bump_v.z
				local albedo2 = material:GetAlbedo2Texture()
				entry.albedo2_tex = albedo2 and albedo2:IsValid() and texture_index(self, state, i, albedo2) or -1
				local blend_texture = material:GetBlendTexture()
				entry.blend_tex = blend_texture and
					blend_texture:IsValid() and
					texture_index(self, state, i, blend_texture) or
					-1
				local terrain = material:GetTerrainMaterialTexture()

				if terrain and terrain:IsValid() then
					entry.terrain_tex = texture_index(self, state, i, terrain)

					for layer = 1, 4 do
						local tex = material["GetTerrainLayer" .. layer .. "Texture"](material)
						entry.terrain_layer_tex[layer - 1] = tex and tex:IsValid() and texture_index(self, state, i, tex) or -1
					end

					for layer = 1, 4 do
						local tex = material["GetTerrainLayer" .. layer .. "NormalTexture"](material)
						entry.terrain_layer_normal_tex[layer - 1] = tex and tex:IsValid() and texture_index(self, state, i, tex) or -1
					end

					local scales = material:GetTerrainLayerScales()
					entry.terrain_scales[0] = scales.r
					entry.terrain_scales[1] = scales.g
					entry.terrain_scales[2] = scales.b
					entry.terrain_scales[3] = scales.a
					entry.terrain_triplanar_sharpness = material:GetTerrainTriplanarSharpness()
					local bounds = material:GetTerrainBounds()
					entry.terrain_bounds[0] = bounds.x
					entry.terrain_bounds[1] = bounds.y
					entry.terrain_bounds[2] = 1 / bounds.z
					local detail = material:GetTerrainLayerDetailStrength()
					local additive = material:GetTerrainLayerAdditiveDetail()
					entry.terrain_detail[0] = detail.r
					entry.terrain_detail[1] = detail.g
					entry.terrain_detail[2] = detail.b
					entry.terrain_detail[3] = detail.a
					entry.terrain_additive_detail[0] = additive.r
					entry.terrain_additive_detail[1] = additive.g
					entry.terrain_additive_detail[2] = additive.b
					entry.terrain_additive_detail[3] = additive.a
					local terrain2 = material:GetTerrainMaterial2Texture()

					if terrain2 and terrain2:IsValid() then
						entry.terrain_tex2 = texture_index(self, state, i, terrain2)

						for layer = 5, 8 do
							local tex = material["GetTerrainLayer" .. layer .. "Texture"](material)
							entry.terrain_layer_tex2[layer - 5] = tex and tex:IsValid() and texture_index(self, state, i, tex) or -1
						end

						for layer = 5, 8 do
							local tex = material["GetTerrainLayer" .. layer .. "NormalTexture"](material)
							entry.terrain_layer_normal_tex2[layer - 5] = tex and tex:IsValid() and texture_index(self, state, i, tex) or -1
						end

						local scales2 = material:GetTerrainLayerScales2()
						entry.terrain_scales2[0] = scales2.r
						entry.terrain_scales2[1] = scales2.g
						entry.terrain_scales2[2] = scales2.b
						entry.terrain_scales2[3] = scales2.a
						local detail2 = material:GetTerrainLayerDetailStrength2()
						local additive2 = material:GetTerrainLayerAdditiveDetail2()
						entry.terrain_detail2[0] = detail2.r
						entry.terrain_detail2[1] = detail2.g
						entry.terrain_detail2[2] = detail2.b
						entry.terrain_detail2[3] = detail2.a
						entry.terrain_additive_detail2[0] = additive2.r
						entry.terrain_additive_detail2[1] = additive2.g
						entry.terrain_additive_detail2[2] = additive2.b
						entry.terrain_additive_detail2[3] = additive2.a
					else
						entry.terrain_tex2 = -1
					end
				else
					entry.terrain_tex = -1
					entry.terrain_tex2 = -1
				end
			end
		end

		if first then
			ffi.copy(
				ray_materials.GetMaterialEntries(state.buffer) + first,
				out + first,
				(last - first + 1) * MATERIAL_ENTRY_SIZE
			)
		end

		state.written = count
		state.generation = generation
		state.releases = releases
		state.glass = glass_enabled
		glass_count = state.glass_count or 0
		state.medium_count = 0

		for i = 1, count do
			if materials[i]:GetMediumSlot() > 0 then
				state.medium_count = state.medium_count + 1
			end
		end

		medium_count = state.medium_count
		refresh_volumes(state, self)
		return state.buffer
	end
end

return ray_materials
