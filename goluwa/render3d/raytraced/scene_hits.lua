local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local render = import("goluwa/render/render.lua")
local pvars = import("goluwa/cli/pvars.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local world_cache = import("goluwa/render3d/raytraced/world_cache.lua")
local shared_block = import("goluwa/render3d/core/shared_block.lua")
local gi = import("goluwa/render3d/lighting/gi.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local ibl = import("goluwa/render3d/lighting/ibl.lua")
local hit = import("goluwa/render3d/scene/hit.lua")
local rt = import("goluwa/render3d/scene/rt.lua")
local scene_lights = import("goluwa/render3d/lighting/scene_lights.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
local optical_rays = import("goluwa/render3d/raytraced/optical_rays.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local caustics = import("goluwa/render3d/raytraced/caustics.lua")
local ray_reorder = import("goluwa/render3d/raytraced/ray_reorder.lua")
local media = import("goluwa/render3d/media/media.lua")
local scene_hits = {}
scene_hits.RAY_QUERY = render.GetDevice().ray_query_supported
pvars.StartGroup("Rendering", "Ray traced hit shading", {store = false})
scene_hits.fog = pvars.Setup2{
	key = "r_rt_hit_fog",
	default = true,
	help = "the ground fog between a reflection ray's origin and what it hit is applied to the hit (analytic, unshadowed), the volumetric fog only covers what the camera sees. the reflections, the glass and the water use it",
}
scene_hits.refraction = pvars.Setup2{
	key = "r_rt_refraction",
	default = true,
	help = "refracted rays (through glass and other translucent bodies, and the view from inside a body) find what they hit with a ray query and shade it by ray tracing when it is off screen or hidden, off they march the screen and keep what it holds. costs a ray per refracted sample",
}
scene_hits.max_distance = pvars.Setup2{
	key = "r_rt_hit_distance",
	default = 1000000,
	min = 1,
	help = "how far reflection and refraction rays travel, in meters, a ray that goes no further finds the sky or the environment. the reflections, the glass and the water use it",
}
pvars.EndGroup()
pvars.StartGroup("Lighting", "Reflections", {store = false, prefix = "reflection_"})
scene_hits.rough_rays = pvars.Setup2{
	key = "reflection_rough_rays",
	default = 4,
	integer = true,
	min = 1,
	max = 16,
	help = "rays a pixel traces once its surface is rough (the count rises from 1 between roughness 0.1 and 0.4), each in its own direction over the lobe, and their results are averaged. a single ray is one sharp point of the scene. the reflections and the water use it",
}
scene_hits.filter_radius = pvars.Setup2{
	key = "reflection_filter_radius",
	default = 3,
	min = 1,
	max = 16,
	help = "radius in texels of the half resolution (a full resolution texel counts as half) the denoiser averages a fully rough reflection over, it falls to 1 as the surface gets smooth. the taps are weighted by plane distance, normal and roughness so it stays on the surface. the water's resolve uses it too, by its distance",
}
local enabled = pvars.Setup2{
	key = "reflection_ray_query",
	default = true,
	help = "reflections are ray traced with ray queries, off (or without ray query hardware) only the screen space march traces them",
}
local screenspace_roughness = pvars.Setup2{
	key = "reflection_screenspace_roughness",
	default = 0,
	min = 0,
	max = 1,
	help = "perceptual roughness below which the screen space reflection is used first and the ray trace only fills what the screen does not hold. from there up, and everywhere at 0, the trace is the reflection and the screen is not traced",
}
pvars.EndGroup()

function scene_hits.GetDescriptorSets(bindings, stage)
	local sets = hit.GetDescriptorSets(bindings.hit, stage, bindings.scene)
	sets[#sets + 1] = {
		type = "storage_buffer",
		binding_index = bindings.materials,
		stageFlags = stage,
	}

	if bindings.light_grid then
		sets[#sets + 1] = {
			type = "storage_buffer",
			binding_index = bindings.light_grid,
			stageFlags = stage,
		}
	end

	return sets
end

do
	local bound = setmetatable({}, {__mode = "k"})

	function scene_hits.Bind(self, cmd, desc, bindings)
		local materials = ray_materials.WriteMaterialBuffer(self)
		local tlas = rt.GetTLAS(cmd)
		bound[self] = bound[self] or {}
		local last = bound[self][desc]

		if not last then
			last = {}
			bound[self][desc] = last
		end

		if bindings.light_grid then
			light_grid.Bind(self, cmd, desc, bindings.light_grid)
		end

		if last.materials ~= materials then
			self:UpdateDescriptorSet("storage_buffer", desc, bindings.materials, 0, materials, materials:GetSize())
			last.materials = materials
		end

		if last.tlas ~= tlas then
			self:UpdateDescriptorSet("acceleration_structure_khr", desc, bindings.scene, 0, tlas)
			last.tlas = tlas
		end

		hit.Bind(self, desc, bindings.hit)
	end
end

function scene_hits.GetDeclarationGLSL(bindings, shared)
	return [[
		]] .. (
			shared and
			"" or
			"#define GI_VISIBILITY_RAYS"
		) .. [[

		#define SCENE_HITS
		#define SCENE_HIT_CONE 0.0017
	]] .. optical_rays.GetDeclarationGLSL(bindings) .. (
			bindings.light_grid and
			light_grid.GetGLSL(bindings.light_grid) or
			""
		)
end

function scene_hits.GetRayGeneration(reordered)
	if not (reordered and ray_reorder.IsSupported()) then return nil end

	return {
		declarations = "#define SCENE_HIT_SER\n",
		anyhit = ray_materials.GetAlphaTestGLSL() .. [[

			void main(inout RayGenerationPayload payload, BuiltInTriangleIntersectionAttributes attributes) {
				uint instance = uint(InstanceID());

				if (ray_materials[scene_instance_material(instance)].transparent != 0 || !ray_alpha_passes(instance, scene_shader_primitive(), attributes.barycentrics)) IgnoreHit();
			}
		]],
	}
end

scene_hits.CONSTANTS_GLSL = [[

		#define REFLECTION_MIRROR_THRESHOLD 0.06
		#define REFLECTION_MAX_HIT_LUMINANCE 8.0
]]

function scene_hits.GetDirectionGLSL()
	return scene_hits.CONSTANTS_GLSL .. [[

		int reflection_ray_count(float roughness, int rough_rays) {
			return 1 + int(float(rough_rays - 1) * smoothstep(0.03, 0.25, roughness) + 0.5);
		}

		float3 reflection_direction(float3 N, float3 V, float roughness, float2 xi, out float environment_roughness) {
			float3 mirror = reflect(-V, N);
			environment_roughness = roughness;

			if (roughness <= REFLECTION_MIRROR_THRESHOLD) return mirror;

			float3 up = abs(N.y) < 0.999 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
			float3 T = normalize(cross(up, N));
			float3 B = cross(N, T);
			float3 V_local = float3(dot(V, T), dot(V, B), dot(V, N));
			float3 H_local = ImportanceSampleGGXVNDF(V_local, max(0.001, roughness * roughness), xi);
			float3 H = normalize(T * H_local.x + B * H_local.y + N * H_local.z);
			float rough_mix = smoothstep(REFLECTION_MIRROR_THRESHOLD, REFLECTION_MIRROR_THRESHOLD * 3.0, roughness);
			float3 R = normalize(lerp(mirror, reflect(-V, H), rough_mix));
			environment_roughness = roughness * (1.0 - rough_mix);
			return R;
		}

		float3 reflection_above(float3 N, float3 R, float margin) {
			float below = dot(N, R);
			return below < margin ? normalize(R + N * (margin - 2.0 * below)) : R;
		}

		float3 reflection_limit_hit(float3 traced, float limit) {
			float traced_luma = dot(traced, float3(0.2126, 0.7152, 0.0722));

			return traced_luma > limit ? traced * (limit / traced_luma) : traced;
		}
	]]
end

scene_hits.block = {
	{"lights", "uint64_t"},
	{"light_count", "int"},
	{"reflection_screenspace_roughness", "float"},
	{"hit_max_distance", "float"},
	{"hit_fog", "int"},
	{"light_transmittance", "int"},
	{"optical_tint", "int"},
	{"refraction_rays", "int"},
}

function scene_hits.WriteBlock(self, block)
	local lights = render3d.GetLights()
	block.light_count = #lights
	block.reflection_screenspace_roughness = screenspace_roughness:Get()
	block.hit_max_distance = scene_hits.max_distance:Get()
	block.hit_fog = scene_hits.fog:Get() and 1 or 0
	block.light_transmittance = ray_materials.HasDirectTint() and 1 or 0
	block.optical_tint = (ray_materials.HasGlass() or ray_materials.HasMedium()) and 1 or 0
	block.refraction_rays = scene_hits.refraction:Get() and 1 or 0
	block.lights = scene_lights.GetAddress(lights, self)
end

scene_hits.block.Write = scene_hits.WriteBlock

function scene_hits.WriteGIBlock(self, block)
	gi.WriteBlock(self, block)

	if not enabled:Get() then block.rt_ready = 0 end

	return block
end

scene_hits.WriteSharedGIBlock = shared_block.Writer(scene_hits.WriteGIBlock)

function scene_hits.GetGIUniformBuffer()
	return {
		Name = "gi_data",
		Block = gi.GetBlockLayout(),
		Write = scene_hits.WriteSharedGIBlock,
	}
end

function scene_hits.GetGLSL(block_name, shared)
	return ray_materials.GetHitDefinesGLSL() .. (
			shared and
			"" or
			gi.GetCommonGLSL() .. clouds.GetShadowGLSL("gi_data") .. scene_lights.GetLightGLSLCode()
		) .. ray_materials.GetMaterialGLSL() .. ray_materials.GetAlphaTestGLSL() .. ibl.GetEONGLSL() .. ibl.GetHitBRDFGLSL() .. (
			shared and
			"" or
			optical_rays.GetGLSL()
		) .. glsl_common.GetHashGLSL() .. media.GetTransmissionPhaseGLSL() .. caustics.GetHitGLSL() .. [[
		#define SCENE_HIT_MAX_DISTANCE (]] .. block_name .. [[.hit_max_distance)

		// the light of the lamps and surfaces around that the fog along a gi ray scatters into it (optical_inscatter_lit has the sky's and the sun's part): what the fog takes from the ray it gives back as the light all around it, or a foggy room loses the light its fog scatters. one of the ray's three segments, picked by segment_pick, lit by the air cache at its middle. a ray that hit nothing takes the fog near it
		float3 gi_fog_local_inscatter(float3 origin, float3 dir, bool hit, float t, float segment_pick) {
			if (get_optical_header().y + get_optical_header().z == 0 || !air_cache_available()) return float3(0.0);

			float reach = hit ? t : 64.0 * gi_data.view_scale;
			int k = min(int(clamp(segment_pick, 0.0, 1.0) * 3.0), 2);
			float3 light = air_cache_fluence(origin + dir * (reach * (float(k) + 0.5) / 3.0));

			if (!(dot(light, light) > 0.0)) return float3(0.0);

			float3 picked = float3(0.0);
			picked[k] = 3.0;
			// fog scatters at most the light it is given: without the bound, the surface cache, the air cache and the gi rays hand each other this light round with a gain over one and it runs away into infinitely bright pockets of fog
			return min(light * optical_inscatter(origin, dir, reach, float3(1.0), picked, float3(0.0), float3(0.0, 1.0, 0.0), float3(0.0), true), light * 0.9);
		}

		#ifdef DEVICE_OPACITY_MICROMAP
		#define SCENE_HIT_COARSE_ALPHA ray_flag_force_opacity_micromap_2_state()
		#else
		#define SCENE_HIT_COARSE_ALPHA RAY_FLAG_NONE
		#endif

		static bool scene_hit_coarse_alpha = false;

		#define SCENE_HIT_FLAGS (RT_HIT_ANY_HIT == 0 ? RAY_FLAG_FORCE_OPAQUE : scene_hit_coarse_alpha ? SCENE_HIT_COARSE_ALPHA : RAY_FLAG_NONE)
		#define SCENE_HIT_LIGHT_FULL_RADIANCE 0.02
		#ifndef SCENE_HIT_SKY_RAYS
		#define SCENE_HIT_SKY_RAYS 4
		#endif
		#ifndef SCENE_HIT_EMISSION
		#define SCENE_HIT_EMISSION true
		#endif
		#define SCENE_HIT_BOUNCE_MIN_ROUGHNESS 0.5
		#ifndef SCENE_HIT_BOUNCE
		#define SCENE_HIT_BOUNCE false
		#endif
		// a lamp's lens is only for what looks at it: the lamp already lights what a bounce ray stands for
		#ifndef SCENE_HIT_LENSES
		#define SCENE_HIT_LENSES (!SCENE_HIT_BOUNCE)
		#endif
		#ifndef SCENE_HIT_MASK
		#define SCENE_HIT_MASK 0xFF
		#endif
		#ifndef SCENE_HIT_WORLD_CACHE_STEADY
		#define SCENE_HIT_WORLD_CACHE_STEADY false
		#endif

		#ifndef SCENE_HIT_WORLD_CACHE_DEPTH
		#define SCENE_HIT_WORLD_CACHE_DEPTH 0u
		#endif

		float scene_hit_random(float3 p, int light) {
			return pcg_unorm(pcg3d(uint3(asuint(p.x), asuint(p.y), asuint(p.z) ^ (uint(light) * 2654435761u + uint(gi_data.frame) * 40503u))).x);
		}

		float scene_hit_light_weight(float3 contribution, float3 p, int light) {
			float probability = min(max(max(contribution.r, contribution.g), contribution.b) * get_exposure() / SCENE_HIT_LIGHT_FULL_RADIANCE, 1.0);

			if (probability >= 1.0) return 1.0;

			return scene_hit_random(p, light) < probability ? 1.0 / probability : 0.0;
		}

		bool scene_hits_ready() {
			return gi_data.rt_ready != 0;
		}

		bool reflection_screen_first(float roughness) {
			return roughness < ]] .. block_name .. [[.reflection_screenspace_roughness;
		}

		#define SCENE_HIT_PROCEED(query) \
			while (query.Proceed()) { \
				uint candidate = uint(int(query.CandidateInstanceID())); \
				if (ray_materials[scene_instance_material(candidate)].transparent == 0 && ray_alpha_passes(candidate, scene_query_primitive(query, false), query.CandidateTriangleBarycentrics())) query.CommitNonOpaqueTriangleHit(); \
			}

	]] .. world_cache.GetLookupGLSL("SCENE_HIT_MASK") .. [[
		bool scene_hit_visible(float3 origin, float3 dir, float dist) {
			RayQuery<RAY_FLAG_NONE> query;
			query.TraceRayInline(scene_tlas, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | (RT_HIT_ANY_HIT != 0 ? SCENE_HIT_COARSE_ALPHA : RAY_FLAG_FORCE_OPAQUE), SCENE_HIT_MASK, ray_desc(origin, 0.0, dir, dist));

			SCENE_HIT_PROCEED(query)

			return query.CommittedStatus() == COMMITTED_NOTHING;
		}

		// whether the first surface along the ray is met from behind: the origin lies inside the scene's surfaces
		bool scene_hit_inside(float3 origin, float3 dir, float max_distance) {
			RayQuery<RAY_FLAG_NONE> query;
			query.TraceRayInline(scene_tlas, SCENE_HIT_FLAGS, SCENE_HIT_MASK, ray_desc(origin, 0.0, dir, max_distance));

			SCENE_HIT_PROCEED(query)

			// ray queries call clockwise triangles front facing, the meshes wind their outsides counter clockwise
			return query.CommittedStatus() != COMMITTED_NOTHING && query.CommittedTriangleFrontFace();
		}

		float scene_hit_distance(float3 origin, float3 dir, float max_distance) {
			RayQuery<RAY_FLAG_NONE> query;
			query.TraceRayInline(scene_tlas, SCENE_HIT_FLAGS, SCENE_HIT_MASK, ray_desc(origin, 0.0, dir, max_distance));

			SCENE_HIT_PROCEED(query)

			if (query.CommittedStatus() == COMMITTED_NOTHING) return max_distance;

			return query.CommittedRayT();
		}

		bool trace_scene_interval(float3 origin, float3 dir, float t_min, float t_max, out float t, out uint instance, out uint primitive, out float2 barycentrics) {
			RayQuery<RAY_FLAG_NONE> query;
			query.TraceRayInline(scene_tlas, SCENE_HIT_FLAGS, SCENE_HIT_MASK, ray_desc(origin, t_min, dir, t_max));

			SCENE_HIT_PROCEED(query)

			if (query.CommittedStatus() == COMMITTED_NOTHING) return false;

			t = query.CommittedRayT();
			instance = uint(int(query.CommittedInstanceID()));
			primitive = scene_query_primitive(query, true);
			barycentrics = query.CommittedTriangleBarycentrics();
			return true;
		}

		bool trace_scene_hit(float3 origin, float3 dir, float t_min, float t_max, out float t, out uint instance, out uint primitive, out float2 barycentrics) {
			#ifdef SCENE_HIT_SER
			RayDesc ray;
			ray.Origin = origin;
			ray.TMin = t_min;
			ray.Direction = dir;
			ray.TMax = t_max;
			RayGenerationPayload payload;
			payload.value = 0;
			HitObject hit_object = HitObject::TraceRay(scene_tlas, SCENE_HIT_FLAGS, SCENE_HIT_MASK, 0, 0, 0, ray, payload);
			ReorderThread(hit_object);

			if (!hit_object.IsHit()) return false;

			t = hit_object.GetRayDesc().TMax;
			instance = hit_object.GetInstanceID();
			primitive = scene_hit_object_primitive(hit_object);
			barycentrics = hit_object.GetAttributes<BuiltInTriangleIntersectionAttributes>().barycentrics;
			return true;
			#else
			return trace_scene_interval(origin, dir, t_min, t_max, t, instance, primitive, barycentrics);
			#endif
		}

		float3 shade_scene_hit(float3 origin, float3 dir, float roughness, float t, uint hit_instance, uint hit_primitive, float2 hit_barycentrics);

		float3 trace_scene_radiance_unfogged(float3 origin, float3 dir, float3 N, float roughness, float max_distance, out float hit_t) {
			hit_t = max_distance;
			float t;
			uint hit_instance;
			uint hit_primitive;
			float2 hit_barycentrics;

			if (!trace_scene_hit(origin, dir, 0.0, max_distance, t, hit_instance, hit_primitive, hit_barycentrics)) {
				return sample_environment_specular(]] .. block_name .. [[.env_tex, dir, N, roughness);
			}

			hit_t = t;
			return shade_scene_hit(origin, dir, roughness, t, hit_instance, hit_primitive, hit_barycentrics);
		}

		float scene_hit_open_sky(float3 surface, float3 N, float3 P) {
			float3 tangent = normalize(cross(N, abs(N.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0)));
			float3 bitangent = cross(N, tangent);
			float spin = frac(sin(dot(P, float3(12.9898, 78.233, 37.719))) * 43758.5453) * 6.28318530718;
			float open_sky = 0.0;

			for (int k = 0; k < SCENE_HIT_SKY_RAYS; k++) {
				float phi = spin + float(k) * (6.28318530718 / float(SCENE_HIT_SKY_RAYS));
				float3 sky_dir = normalize(N + tangent * cos(phi) + bitangent * sin(phi));

				if (scene_hit_visible(surface, sky_dir, SCENE_HIT_MAX_DISTANCE)) open_sky += 1.0 / float(SCENE_HIT_SKY_RAYS);
			}

			return open_sky;
		}

		#ifdef SCENE_HIT_DEFER_SUN_SHADOW
		static float3 scene_hit_deferred_sun = float3(0.0);
		static float3 scene_hit_deferred_sun_origin = float3(0.0);
		#endif


		// light from behind a transmissive hit enters its back face and, through a medium body, leaves its far side; a bounce takes the body's depth along the normal for every direction
		float3 scene_hit_back_light_origin(ray_material material, float3 P, float3 N, float3 L, float3 back_surface, float body_depth, bool body_walled, out float3 light_origin) {
			light_origin = back_surface;

			if (!ray_material_has_medium(material)) return float3(1.0);

			if (body_walled) return float3(0.0);

			float path = min(body_depth / max(-dot(N, L), 0.2), MEDIUM_SOLID_PATH);
			light_origin = P + L * (path + 0.02);
			return optical_transmittance(material.medium_extinction, path);
		}

		float3 shade_scene_hit(float3 origin, float3 dir, float roughness, float t, uint hit_instance, uint hit_primitive, float2 hit_barycentrics) {
			scene_triangle tri = scene_hit_tri(hit_instance, hit_primitive);
			ray_material material = ray_materials[tri.material];
			float3 hit_N = -tri.normal;

			if (dot(dir, hit_N) > 0.0) {
				if (material.double_sided == 0) return float3(0.0);

				hit_N = -hit_N;
			}

			float3 P = origin + dir * t;
			// lights are traced from back along the ray, air it just crossed: any offset along the normal can cross a surface the hit one touches (a sphere resting on a floor, two planes meeting at a seam)
			float3 surface = P - dir * min(0.02 * ]] .. block_name .. [[.view_scale, 0.5 * t);
			float3 albedo = ray_material_albedo(material, P);
			float hit_roughness = material.roughness;
			float metallic = material.metallic;
			float transmission = saturate(ray_material_has_medium(material) ? material.medium_transmission : material.transmission);

			#if RT_HIT_TEXTURES
			if (material.terrain_tex < 0 && material.albedo_tex >= 0) {
				float2 barycentrics = hit_barycentrics;
				scene_uv uv = scene_hit_uv(hit_instance, hit_primitive);
				float3 weights = float3(1.0 - barycentrics.x - barycentrics.y, barycentrics);
				float2 coord = uv.uv0 * weights.x + uv.uv1 * weights.y + uv.uv2 * weights.z;
				float cone_width = t * (SCENE_HIT_CONE + roughness * roughness * 0.25);
				float3 rgb = TEXTURE(material.albedo_tex).SampleLevel(coord, scene_hit_texture_lod(tri, uv, texture_size(TEXTURE(material.albedo_tex), 0), cone_width)).rgb;

				if (material.albedo2_tex >= 0) {
					float blend = dot(uv.blend, weights);

					if (material.blend_tex >= 0) {
						float2 modulate = TEXTURE(material.blend_tex).SampleLevel(coord, scene_hit_texture_lod(tri, uv, texture_size(TEXTURE(material.blend_tex), 0), cone_width)).rg;
						blend = smoothstep(clamp(modulate.g - modulate.r, 0.0, 1.0), clamp(modulate.g + modulate.r, 0.0, 1.0), blend);
					}

					rgb = lerp(rgb, TEXTURE(material.albedo2_tex).SampleLevel(coord, scene_hit_texture_lod(tri, uv, texture_size(TEXTURE(material.albedo2_tex), 0), cone_width)).rgb, blend);
				}

				albedo = material.albedo * rgb;

				if (material.roughness_tex >= 0) hit_roughness *= lerp(material.roughness_min, material.roughness_max, TEXTURE(material.roughness_tex).SampleLevel(coord, scene_hit_texture_lod(tri, uv, texture_size(TEXTURE(material.roughness_tex), 0), cone_width))[material.roughness_channel]);

				if (material.metallic_tex >= 0) metallic *= TEXTURE(material.metallic_tex).SampleLevel(coord, scene_hit_texture_lod(tri, uv, texture_size(TEXTURE(material.metallic_tex), 0), cone_width))[material.metallic_channel];

				if (transmission > 0.0 && material.transmission_tex >= 0) transmission = saturate(transmission * luminance(TEXTURE(material.transmission_tex).SampleLevel(coord, scene_hit_texture_lod(tri, uv, texture_size(TEXTURE(material.transmission_tex), 0), cone_width)).rgb));
			}
			#endif

			albedo = ray_medium_albedo(material, ray_material_decal_albedo(material, P, hit_N, albedo));
			float3 radiance = SCENE_HIT_EMISSION && (SCENE_HIT_LENSES || material.emissive_light < 0) ? ray_hit_emission(tri, albedo, P, hit_instance, hit_primitive, dir) * get_emissive_light_factor(]] .. block_name .. [[.lights, material.emissive_light, -dir, hit_N) : float3(0.0);

			if (SCENE_HIT_BOUNCE) albedo = gi_bounce_albedo(albedo);

			metallic = saturate(metallic);
			// a gi bounce sees a smooth hit's sun glint only in the rare ray that lines up with it, a firefly the reuse then spreads: bounces light hits as at least this rough
			hit_brdf brdf = hit_brdf_prepare(albedo, metallic, material.specular, clamp(hit_roughness, SCENE_HIT_BOUNCE ? SCENE_HIT_BOUNCE_MIN_ROUGHNESS : 0.045, 1.0), material.diffuse_roughness, dot(hit_N, -dir));
			float3 sun_L = normalize(gi_data.sun_direction.xyz);
			float sun_NoL = dot(hit_N, sun_L);
			float3 transmitted = transmission * material.transmission_color * albedo * (1.0 - metallic);
			float3 back_surface = P - hit_N * 0.02 * ]] .. block_name .. [[.view_scale;

			#ifdef SCENE_HIT_WORLD_CACHE
			if (SCENE_HIT_WORLD_CACHE && world_cache_available()) {
				// side 0 is the front, side 1 the transmitted back: one call site, so the lookup is inlined once
				[loop]
				for (int side = 0; side < (transmission > 0.0 ? 2 : 1); side++) {
					float3 direct;
					float3 indirect;
					world_cache_steady = SCENE_HIT_WORLD_CACHE_STEADY;
					world_cache_irradiance(P, side == 0 ? hit_N : -hit_N, side == 0 ? surface : back_surface, float4(scene_hit_random(P, 0x61 + side), scene_hit_random(P, 0x63 + side), scene_hit_random(P, 0x65 + side), scene_hit_random(P, 0x67 + side)), SCENE_HIT_WORLD_CACHE_DEPTH, direct, indirect);
					world_cache_steady = false;
					// a smooth surface sends the light of a lamp or the sun one way, not to whoever looks: only its rough share of that light is the cell's to give
					radiance += side == 0 ? hit_brdf_ambient_diffuse(brdf) * (direct + indirect) + brdf.specular_albedo * (direct * sqrt(brdf.alpha) + indirect) : transmitted * (direct + indirect);
				}

				return radiance;
			}
			#endif
			bool body_walled = false;
			float body_depth = transmission > 0.0 && ray_material_has_medium(material) ? get_medium_exit(P - hit_N * 0.003, -hit_N, body_walled) : 0.0;
			float3 sun_surface = surface;
			float3 sun_through = float3(1.0);

			if (sun_NoL <= 0.0 && transmission > 0.0) sun_through = scene_hit_back_light_origin(material, P, hit_N, sun_L, back_surface, body_depth, body_walled, sun_surface);

			if (RT_HIT_SUN != 0 && (sun_NoL > 0.0 || (transmission > 0.0 && any(sun_through != float3(0.0)))) && !air_grid_ray_crosses_wall(sun_surface, sun_NoL > 0.0 ? hit_N : -hit_N, -dir, t, sun_L, SCENE_HIT_MAX_DISTANCE)
				#ifndef SCENE_HIT_DEFER_SUN_SHADOW
				&& (RT_HIT_SHADOWS == 0 || scene_hit_visible(sun_surface, sun_L, SCENE_HIT_MAX_DISTANCE))
				#endif
			) {
				float3 response = sun_NoL > 0.0 ? hit_brdf_light(brdf, hit_N, -dir, sun_L, brdf.alpha + ]] .. string.format("%.9e", atmosphere.SUN_ANGULAR_RADIUS * 0.5) .. [[) : transmitted * sun_through * transmission_phase(-dir, sun_L, -sun_NoL, material.transmission_scattering) * -sun_NoL;
				float3 sun_radiance = response * gi_data.sun_radiance.rgb * get_cloud_shadow(P) * gi_ground_fog_sun_transmittance(P, sun_L);

				if (]] .. block_name .. [[.light_transmittance != 0) sun_radiance *= get_light_transmittance(sun_surface, sun_L, OPTICAL_SUN_DISTANCE, 0.0, false, caustic_hit_covered(int(gi_data.caustic_sun.w), float3(0.0), P));

				#ifdef SCENE_HIT_DEFER_SUN_SHADOW
				if (RT_HIT_SHADOWS != 0) {
					scene_hit_deferred_sun = sun_radiance;
					scene_hit_deferred_sun_origin = sun_surface;
				} else
				#endif
				radiance += sun_radiance;
			}

			#if RT_HIT_LIGHTS && RT_HIT_LIGHT_SAMPLES > 0
			{
				int light_cell = light_grid_cell(surface);
				int light_count = ]] .. block_name .. [[.light_count;
				float total = 0.0;
				float3 picked_light[RT_HIT_LIGHT_SAMPLES];
				float3 picked_ray[RT_HIT_LIGHT_SAMPLES];
				float picked_weight[RT_HIT_LIGHT_SAMPLES];
				int picked_index[RT_HIT_LIGHT_SAMPLES];
				float u[RT_HIT_LIGHT_SAMPLES];

				for (int k = 0; k < RT_HIT_LIGHT_SAMPLES; k++) {
					picked_weight[k] = 0.0;
					u[k] = scene_hit_random(P, -1 - k);
				}

				for (int w = 0; w < light_grid_words(light_count); w++) {
					uint light_bits = light_grid_word(light_cell, w, light_count);

					while (light_bits != 0u) {
						int i = w * 32 + firstbitlow(light_bits);
						light_bits &= light_bits - 1u;
						lights_t light = scene_light(]] .. block_name .. [[.lights, i);

						if (get_light_type(light) == 0) continue;

						float3 L;
						float attenuation;

						if (!get_light_vector_and_attenuation(light, surface, L, attenuation)) continue;

						float NoL = dot(hit_N, L);

						if (NoL <= 0.0 && transmission <= 0.0) continue;

						float3 light_origin;
						float3 contribution = light.color.rgb * light.color.a * attenuation * (NoL > 0.0 ? hit_brdf_light(brdf, hit_N, -dir, L, brdf.alpha) : transmitted * transmission_phase(-dir, L, -NoL, material.transmission_scattering) * -NoL * scene_hit_back_light_origin(material, P, hit_N, L, back_surface, body_depth, body_walled, light_origin));
						float weight = max(max(contribution.r, contribution.g), contribution.b);

						if (weight <= 0.0) continue;

						total += weight;
						float p = weight / total;

						for (int k = 0; k < RT_HIT_LIGHT_SAMPLES; k++) {
							if (u[k] < p) {
								picked_light[k] = contribution;
								picked_ray[k] = L;
								picked_weight[k] = weight;
								picked_index[k] = i;
								u[k] /= p;
							} else {
								u[k] = (u[k] - p) / (1.0 - p);
							}
						}
					}
				}

				for (int k = 0; k < RT_HIT_LIGHT_SAMPLES; k++) {
					if (picked_weight[k] <= 0.0) continue;

					float3 light_origin = surface;
					float3 contribution = picked_light[k];

					if (dot(hit_N, picked_ray[k]) <= 0.0) scene_hit_back_light_origin(material, P, hit_N, picked_ray[k], back_surface, body_depth, body_walled, light_origin);

					float dist = dot(scene_light(]] .. block_name .. [[.lights, picked_index[k]).position.xyz - light_origin, picked_ray[k]);

					if (RT_HIT_SHADOWS != 0 && dist > 0.05 * ]] .. block_name .. [[.view_scale && !scene_hit_visible(light_origin, picked_ray[k], dist - 0.05 * ]] .. block_name .. [[.view_scale)) continue;

					if (]] .. block_name .. [[.light_transmittance != 0) contribution *= get_light_transmittance(light_origin, picked_ray[k], max(dist - 0.05 * ]] .. block_name .. [[.view_scale, 0.0), 0.0, true, caustic_hit_covered(picked_index[k], scene_light(]] .. block_name .. [[.lights, picked_index[k]).position.xyz, P));

					radiance += contribution * (total / (picked_weight[k] * float(RT_HIT_LIGHT_SAMPLES)));
				}
			}
			#elif RT_HIT_LIGHTS
			int light_cell = light_grid_cell(surface);
			int light_count = ]] .. block_name .. [[.light_count;

			for (int w = 0; w < light_grid_words(light_count); w++) {
				uint light_bits = light_grid_word(light_cell, w, light_count);

				while (light_bits != 0u) {
					int i = w * 32 + firstbitlow(light_bits);
					light_bits &= light_bits - 1u;
					lights_t light = scene_light(]] .. block_name .. [[.lights, i);

					if (get_light_type(light) == 0) continue;

					float3 L;
					float attenuation;

					if (!get_light_vector_and_attenuation(light, surface, L, attenuation)) continue;

					float NoL = dot(hit_N, L);

					if (NoL <= 0.0 && transmission <= 0.0) continue;

					float3 light_origin = surface;
					float3 contribution = light.color.rgb * light.color.a * attenuation * (NoL > 0.0 ? hit_brdf_light(brdf, hit_N, -dir, L, brdf.alpha) : transmitted * transmission_phase(-dir, L, -NoL, material.transmission_scattering) * -NoL * scene_hit_back_light_origin(material, P, hit_N, L, back_surface, body_depth, body_walled, light_origin));
					float light_weight = scene_hit_light_weight(contribution, P, i);

					if (light_weight == 0.0) continue;

					float dist = dot(light.position.xyz - light_origin, L);

					if (RT_HIT_SHADOWS != 0 && dist > 0.05 * ]] .. block_name .. [[.view_scale && !scene_hit_visible(light_origin, L, dist - 0.05 * ]] .. block_name .. [[.view_scale)) continue;

					if (]] .. block_name .. [[.light_transmittance != 0) contribution *= get_light_transmittance(light_origin, L, max(dist - 0.05 * ]] .. block_name .. [[.view_scale, 0.0), 0.0, true, caustic_hit_covered(i, light.position.xyz, P));

					radiance += contribution * light_weight;
				}
			}
			#endif

			radiance += (hit_brdf_ambient_diffuse(brdf) + brdf.specular_albedo) * caustic_world_irradiance(P, hit_N) / 3.14159265359;

			#if !RT_HIT_PROBES
			return radiance;
			#endif

			#ifdef SCENE_HIT_WORLD_CACHE_INDIRECT
			// the hit's own lamps and sun were shaded above as a mirror needs them, its cell gives the light of emissive surfaces and what reached it by a bounce
			if (SCENE_HIT_WORLD_CACHE_INDIRECT && world_cache_available()) {
				[loop]
				for (int side = 0; side < (transmission > 0.0 ? 2 : 1); side++) {
					float3 direct;
					float3 indirect;
					// a mirror shows each cell as it is: its long average, picked from twice as far around the hit, where a diffuse ray's own averaging hides the cells' noise
					world_cache_steady = SCENE_HIT_WORLD_CACHE_STEADY;
					float cell_spread = SCENE_HIT_WORLD_CACHE_STEADY ? 2.0 : 1.0;
					world_cache_irradiance(P, side == 0 ? hit_N : -hit_N, side == 0 ? surface : back_surface, float4((scene_hit_random(P, 0x61 + side) - 0.5) * cell_spread + 0.5, (scene_hit_random(P, 0x63 + side) - 0.5) * cell_spread + 0.5, scene_hit_random(P, 0x65 + side), scene_hit_random(P, 0x67 + side)), SCENE_HIT_WORLD_CACHE_DEPTH, direct, indirect);
					world_cache_steady = false;
					radiance += side == 0 ? hit_brdf_ambient_diffuse(brdf) * (world_cache_emitted + indirect) + brdf.specular_albedo * (world_cache_emitted * sqrt(brdf.alpha) + indirect) : transmitted * (world_cache_emitted + indirect);
				}

				return radiance;
			}
			#endif

			// no cell of the world cache: the air around the hit, or the sky where the hit sees it
			[loop]
			for (int side = 0; side < (transmission > 0.0 ? 2 : 1); side++) {
				float3 side_N = side == 0 ? hit_N : -hit_N;
				float3 specular_direction = side == 0 ? hit_brdf_specular_direction(brdf, hit_N, -dir) : side_N;
				float weight;
				float4 specular_gi;
				float4 gi = gi_sample_irradiance(P, side_N, side_N, weight);
				specular_gi = gi;

				if (weight > 0.0 && any(specular_direction != side_N)) specular_gi = gi_sample_irradiance(P, side_N, specular_direction, weight);

				if (!(weight > 0.0)) {
					float open_sky = scene_hit_open_sky(side == 0 ? P + hit_N * 0.02 * ]] .. block_name .. [[.view_scale : back_surface, side_N, P);
					gi.rgb = sample_environment_irradiance(gi_data.env_irradiance_tex, side_N) * open_sky;
					specular_gi.rgb = sample_environment_irradiance(gi_data.env_irradiance_tex, specular_direction) * open_sky;
				}

				if (side == 0) {
					radiance += hit_brdf_ambient_diffuse(brdf) * gi.rgb + brdf.specular_albedo * specular_gi.rgb;
				} else {
					if (ray_material_has_medium(material)) gi.rgb *= body_walled ? float3(0.0) : optical_transmittance(material.medium_extinction, body_depth);

					radiance += transmitted * gi.rgb;
				}
			}

			return radiance;
		}

		float3 scene_radiance_through_air(float3 radiance, float3 origin, float3 dir, float hit_t, float max_distance, float segment_pick) {
			bool fog_hit = ]] .. block_name .. [[.hit_fog != 0 && hit_t < max_distance;

			if (]] .. block_name .. [[.optical_tint != 0) radiance *= get_optical_tint(origin, dir, hit_t, fog_hit);

			if (fog_hit) {
				float3 fog_origin = get_atmosphere_camera_origin(origin);
				float3 fog_ambient = gi_fog_ambient();
				float3 fog_sun = ATMOSPHERE_SUN_ILLUMINANCE * SUN_COLOR * sample_transmittance_lut(fog_origin, ATMOSPHERE_SKY_SUN_DIRECTION) * ATMOSPHERE_FOG_RAY_STRENGTH;
				radiance += optical_inscatter_lit(origin, dir, hit_t, fog_ambient, fog_sun, ATMOSPHERE_SKY_SUN_DIRECTION, true, segment_pick);
				radiance += gi_fog_local_inscatter(origin, dir, true, hit_t, segment_pick < 0.0 ? 0.5 : segment_pick);
			}

			return radiance;
		}

		float3 trace_scene_radiance(float3 origin, float3 dir, float3 N, float roughness, float max_distance, out float hit_t) {
			float3 radiance = trace_scene_radiance_unfogged(origin, dir, N, roughness, max_distance, hit_t);
			return scene_radiance_through_air(radiance, origin, dir, hit_t, max_distance, -1.0);
		}
	]]
end

return scene_hits
