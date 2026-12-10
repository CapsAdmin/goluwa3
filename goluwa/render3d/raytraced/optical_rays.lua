local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render = import("goluwa/render/render.lua")
local hit = import("goluwa/render3d/scene/hit.lua")
local Material = import("goluwa/render3d/material/material.lua")
local scene_instances = import("goluwa/render3d/scene/instances.lua")
local optical_rays = {}
optical_rays.RAY_QUERY = render.GetDevice().ray_query_supported
optical_rays.SUN_DISTANCE = 300
optical_rays.TRANSMITTANCE = 0.9
pvars.StartGroup("Lighting", "Optical rays", {store = false})
local enabled = pvars.Setup2{
	key = "r_light_transmittance",
	default = true,
	friendly = "transparent bodies tint light",
	help = "light passing through glass and media bodies takes on their colour and absorption along a ray instead of being blocked by the shadow map, so glass casts no shadow of its own",
}
local max_distance = pvars.Setup2{
	key = "r_optical_ray_distance",
	default = 4000,
	min = 1,
	help = "how far optical rays (light transmittance, body exits) look for transparent bodies, in meters. built into the shaders",
}
pvars.EndGroup()

function optical_rays.GetMaxDistance()
	return max_distance:Get()
end

function optical_rays.IsEnabled()
	return optical_rays.RAY_QUERY and enabled:Get()
end

Material.GlassCastsShadow = function()
	return not optical_rays.IsEnabled()
end

function optical_rays.GetDeclarationGLSL(bindings)
	return hit.GetSceneGLSL("scene_tlas", bindings.scene) .. hit.GetGLSL(bindings.hit) .. ray_materials.GetMaterialDeclarationsGLSL(bindings.materials)
end

function optical_rays.GetGlassThroughGLSL()
	return [[
		#ifndef OPTICAL_GLASS_THROUGH
		#define OPTICAL_GLASS_THROUGH
		float3 optical_glass_through(ray_material material, uint instance, uint primitive, float2 barycentrics) {
			if (material.albedo_tex < 0) return material.albedo * ]] .. string.format("%.2f", optical_rays.TRANSMITTANCE) .. [[;

			scene_uv uv = scene_hit_uv(instance, primitive);
			int2 size = texture_size(TEXTURE(material.albedo_tex), 0);
			float4 texel = TEXTURE(material.albedo_tex).SampleLevel(uv.uv0 * (1.0 - barycentrics.x - barycentrics.y) + uv.uv1 * barycentrics.x + uv.uv2 * barycentrics.y, max(log2(float(max(size.x, size.y)) / 64.0), 0.0));
			return lerp(float3(1.0), material.albedo * texel.rgb, texel.a) * ]] .. string.format("%.2f", optical_rays.TRANSMITTANCE) .. [[;
		}
		#endif
	]]
end

-- included by the lighting and by the scene hits, whichever comes first defines them
function optical_rays.GetMediumPathGLSL(ray_queries)
	return [[
		#ifndef MEDIUM_PATH_GLSL
		#define MEDIUM_PATH_GLSL
		float get_medium_light_path(float3 origin, float3 dir, float max_distance) {
			]] .. (
			ray_queries and
			[[
			rayQueryEXT query;
			rayQueryInitializeEXT(query, scene_tlas, gl_RayFlagsOpaqueEXT, ]] .. string.format("0x%02X", scene_instances.MASK_SOLID) .. [[, origin, 0.0, dir, max_distance);
			while (rayQueryProceedEXT(query)) {}
			float solid = rayQueryGetIntersectionTypeEXT(query, true) == gl_RayQueryCommittedIntersectionNoneEXT ? 0.0 : rayQueryGetIntersectionTEXT(query, true);
			#ifdef OPTICAL_RAYS
			float3 exit_normal;
			float body = get_body_exit(origin, dir, solid > 0.0 ? solid : max_distance, exit_normal);

			if (body > 0.0 && (solid <= 0.0 || body < solid)) return body;
			#endif
			return solid;
			]] or
			"return 0.0;"
		) .. [[
		}

		// where light crossing a medium body leaves it along dir, a pane when the mesh has no far side, and whether an opaque surface lies before that exit or just past it (a wall the body rests on)
		float get_medium_exit(float3 origin, float3 dir, out bool walled) {
			walled = false;
			]] .. (
			ray_queries and
			[[
			#ifdef OPTICAL_RAYS
			rayQueryEXT query;
			rayQueryInitializeEXT(query, scene_tlas, gl_RayFlagsOpaqueEXT, ]] .. string.format("0x%02X", scene_instances.MASK_SOLID) .. [[, origin, 0.0, dir, MEDIUM_SOLID_PATH);
			while (rayQueryProceedEXT(query)) {}

			float exit_path = MEDIUM_PANE_PATH;

			if (rayQueryGetIntersectionTypeEXT(query, true) != gl_RayQueryCommittedIntersectionNoneEXT) {
				exit_path = rayQueryGetIntersectionTEXT(query, true);

				if (!ray_material_has_medium(ray_materials[scene_instance_material(uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, true)))])) {
					walled = true;
					return exit_path;
				}
			}

			// starts short of the exit: a wall in the plane of the body's far side is at no distance from it
			rayQueryEXT beyond;
			rayQueryInitializeEXT(beyond, scene_tlas, gl_RayFlagsNoOpaqueEXT, ]] .. string.format("0x%02X", scene_instances.MASK_SOLID) .. [[, origin + dir * (exit_path - 0.01), 0.0, dir, MEDIUM_WALL_REACH + 0.01);

			while (rayQueryProceedEXT(beyond)) {
				if (!ray_material_has_medium(ray_materials[scene_instance_material(uint(rayQueryGetIntersectionInstanceCustomIndexEXT(beyond, false)))])) rayQueryConfirmIntersectionEXT(beyond);
			}

			walled = rayQueryGetIntersectionTypeEXT(beyond, true) != gl_RayQueryCommittedIntersectionNoneEXT;
			return exit_path;
			#endif
			]] or
			""
		) .. [[
			return MEDIUM_PANE_PATH;
		}

		#endif
	]]
end

function optical_rays.GetGLSL()
	return ray_materials.GetOpticalTintGLSL() .. hit.GetOccludedGLSL("scene_tlas") .. optical_rays.GetGlassThroughGLSL() .. [[
		#define OPTICAL_RAYS
		#define OPTICAL_SUN_DISTANCE ]] .. string.format("%.1f", optical_rays.SUN_DISTANCE) .. [[

		float3 get_material_medium_transmittance(ray_material material) {
			return medium_transmittance(material.medium_extinction, medium_scattering_at(material.medium_scattering, material.medium_porous_scattering, material.medium_porosity), material.medium_g, material.medium_thickness);
		}

		int3 get_optical_header() {
			return optical_counts;
		}

		float3 get_optical_tint_ray(float3 origin, float3 dir, float distance, bool through_medium, bool caustic) {
			int3 header = get_optical_header();

			if (header.x == 0 && (!through_medium || header.y == 0)) return float3(1.0);

			float3 transmitted = float3(1.0);
			rayQueryEXT query;
			rayQueryInitializeEXT(query, scene_tlas, gl_RayFlagsCullOpaqueEXT, ]] .. string.format("0x%02X", scene_instances.MASK_GLASS) .. [[, origin, 0.0, dir, min(distance, ]] .. string.format("%.1f", max_distance:Get()) .. [[));

			while (rayQueryProceedEXT(query)) {
				uint instance = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, false));
				ray_material material = ray_materials[scene_instance_material(instance)];
				bool front = rayQueryGetIntersectionFrontFaceEXT(query, false);

				if (material.glass != 0) {
					// the caustic photons carry this light
					if (caustic && material.caustic != 0) return float3(0.0);

					if (material.double_sided == 0 && front) continue;

					float3 through = ray_material_has_medium(material) ? get_material_medium_transmittance(material) : optical_glass_through(material, instance, scene_query_primitive(query, false), rayQueryGetIntersectionBarycentricsEXT(query, false));

					transmitted *= clamp(material.glass_refraction * through + (1.0 - material.glass_refraction) * (1.0 - material.glass_covering), float3(0.0), float3(1.0));
				} else if (through_medium && ray_material_has_medium(material)) {
					if (material.medium_body > 0.0 && front) continue;

					transmitted *= get_material_medium_transmittance(material);
				}
			}

			return transmitted;
		}

		float3 get_medium_volume_tint(float3 origin, float3 dir, float distance, bool light_ray, bool with_layer, bool caustic) {
			return optical_range_tint(0, get_optical_header().z, origin, dir, distance, light_ray, with_layer, caustic);
		}

		float get_body_exit(float3 origin, float3 dir, float max_distance, out float3 outward_normal) {
			outward_normal = float3(0.0);

			if (dot(dir, dir) < 0.5 || get_optical_header().x + get_optical_header().y == 0) return 0.0;

			float exit_distance = 0.0;
			uint exit_instance = 0u;
			uint exit_primitive = 0u;
			float2 exit_barycentrics = float2(0.0);
			rayQueryEXT query;
			rayQueryInitializeEXT(query, scene_tlas, gl_RayFlagsCullBackFacingTrianglesEXT, ]] .. string.format("0x%02X", scene_instances.MASK_GLASS) .. [[, origin, 0.001, normalize(dir), max_distance);

			// committing each accepted face shortens the ray to it, or traversal hands back every face of every layer up to max_distance
			while (rayQueryProceedEXT(query)) {
				ray_material material = ray_materials[scene_instance_material(uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, false)))];

				if (!rayQueryGetIntersectionFrontFaceEXT(query, false) || (material.glass == 0 && !ray_material_has_medium(material))) continue;

				float t = rayQueryGetIntersectionTEXT(query, false);

				if (exit_distance == 0.0 || t < exit_distance) {
					exit_distance = t;
					exit_instance = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, false));
					exit_primitive = scene_query_primitive(query, false);
					exit_barycentrics = rayQueryGetIntersectionBarycentricsEXT(query, false);
					rayQueryConfirmIntersectionEXT(query);
				}
			}

			if (exit_distance > 0.0) {
				float3 normal = scene_hit_smooth_normal(exit_instance, exit_primitive, exit_barycentrics);
				outward_normal = dot(normal, dir) < 0.0 ? -normal : normal;
			}

			return exit_distance;
		}

		float3 get_optical_tint(float3 origin, float3 dir, float distance, bool with_layer) {
			return get_optical_tint_ray(origin, dir, distance, true, false) * get_medium_volume_tint(origin, dir, min(distance, ]] .. string.format("%.1f", max_distance:Get()) .. [[), false, with_layer, false);
		}

		float3 get_light_transmittance(float3 origin, float3 dir, float distance, float search_radius, bool local, bool caustic) {
			float3 tangent = normalize(cross(dir, abs(dir.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0))) * search_radius;
			float3 bitangent = normalize(cross(dir, tangent)) * search_radius;
			float3 transmitted = float3(1.0);

			// a single call site: each call of the traversal is inlined and the driver compiles every copy
			for (int k = 0; k < 5; k++) {
				float3 offset = k == 0 ? float3(0.0) : (k < 3 ? tangent : bitangent) * (k % 2 == 1 ? 1.0 : -1.0);
				float3 through = get_optical_tint_ray(origin + offset, dir, distance, false, caustic);
				transmitted = k == 0 ? through : min(transmitted, through);

				if (k == 0 && !(search_radius > 0.0 && min(transmitted.r, min(transmitted.g, transmitted.b)) > 0.999)) break;
			}

			return transmitted * get_medium_volume_tint(origin, dir, min(distance, ]] .. string.format("%.1f", max_distance:Get()) .. [[), true, local, caustic);
		}

		// segment_pick in [0, 1) traces the visibility of one of the three segments and weighs it by three, below 0 traces all of them
		float3 optical_inscatter_lit(float3 origin, float3 dir, float distance, float3 ambient, float3 sun_radiance, float3 sun_dir, bool with_layer, float segment_pick) {
			if (get_optical_header().y + get_optical_header().z == 0) return float3(0.0);

			// what scatters in is what the volumes take out along the ray: a ray that loses nothing to them needs none of the visibility rays below
			float3 through = get_medium_volume_tint(origin, dir, distance, false, with_layer, false);

			if (min(through.r, min(through.g, through.b)) > 0.9999) return float3(0.0);

			int first = segment_pick < 0.0 ? 0 : min(int(segment_pick * 3.0), 2);
			int last = segment_pick < 0.0 ? 2 : first;
			float visible = segment_pick < 0.0 ? 1.0 : 3.0;
			float3 sun_visibility = float3(0.0);

			if (dot(sun_radiance, sun_radiance) > 0.0) {
				for (int k = first; k <= last; k++) sun_visibility[k] = scene_occluded(origin + dir * (distance * (float(k) + 0.5) / 3.0), sun_dir, 0.01, 1.0e4) ? 0.0 : visible;
			}

			float3 ambient_visibility = float3(0.0);

			if (dot(ambient, ambient) > 0.0) {
				for (int k = first; k <= last; k++) ambient_visibility[k] = scene_occluded(origin + dir * (distance * (float(k) + 0.5) / 3.0), float3(0.0, 1.0, 0.0), 0.01, 1.0e4) ? 0.0 : visible;
			}

			return optical_inscatter(origin, dir, distance, ambient, ambient_visibility, sun_radiance, sun_dir, sun_visibility, with_layer);
		}

]] .. optical_rays.GetMediumPathGLSL(true)
end

function optical_rays.GetStubGLSL()
	return [[
		float3 get_light_transmittance(float3 origin, float3 dir, float distance, float search_radius, bool local, bool caustic) {
			return float3(1.0);
		}

		float3 optical_inscatter_lit(float3 origin, float3 dir, float distance, float3 ambient, float3 sun_radiance, float3 sun_dir, bool with_layer, float segment_pick) {
			return float3(0.0);
		}

		float3 get_optical_tint(float3 origin, float3 dir, float distance, bool with_layer) {
			return float3(1.0);
		}
	]]
end

return optical_rays
