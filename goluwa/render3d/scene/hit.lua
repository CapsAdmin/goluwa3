local render = import("goluwa/render/render.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local hit = {}
hit.BINDING_COUNT = 3

function hit.GetDescriptorSets(binding, stage, tlas_binding)
	local sets = {}

	if tlas_binding then
		sets[1] = {
			type = "acceleration_structure_khr",
			binding_index = tlas_binding,
			stageFlags = stage,
		}
	end

	for i = 0, hit.BINDING_COUNT - 1 do
		sets[#sets + 1] = {type = "storage_buffer", binding_index = binding + i, stageFlags = stage}
	end

	return sets
end

do
	local bound = setmetatable({}, {__mode = "k"})

	function hit.Bind(pipeline, desc, binding)
		local tlas_buffer, data_buffer = instances.GetTracedBuffers()
		bound[pipeline] = bound[pipeline] or {}
		local last = bound[pipeline][desc]

		if not last then
			last = {}
			bound[pipeline][desc] = last
		end

		local buffers = {meshes.GetTable():GetBuffer(), data_buffer, tlas_buffer}

		for i = 1, 3 do
			if last[i] ~= buffers[i] then
				pipeline:UpdateDescriptorSet("storage_buffer", desc, binding + i - 1, 0, buffers[i], buffers[i]:GetSize())
				last[i] = buffers[i]
			end
		end
	end
end

function hit.GetSceneGLSL(name, tlas_binding)
	return "#extension GL_EXT_ray_query : require\nlayout(set = 0, binding = " .. tlas_binding .. ") uniform accelerationStructureEXT " .. name .. ";\n"
end

function hit.GetQueryGLSL()
	return [[
		#ifdef DEVICE_CLUSTER_ACCELERATION_STRUCTURE
		#extension GL_EXT_ray_query : enable
		#extension GL_NV_cluster_acceleration_structure : require
		uint scene_cluster_base(int id) {
			return id == gl_ClusterIDNoneNV ? 0u : uint(id);
		}
		#define scene_query_primitive(q, committed) (uint(rayQueryGetIntersectionPrimitiveIndexEXT(q, committed)) + scene_cluster_base(rayQueryGetIntersectionClusterIdNV(q, committed)))
		#define scene_shader_primitive() (uint(gl_PrimitiveID) + scene_cluster_base(gl_ClusterIDNV))
		#define scene_hit_object_primitive(h) (uint(SER_hitObjectGetPrimitiveIndex(h)) + scene_cluster_base(SER_hitObjectGetClusterId(h)))
		#else
		#define scene_query_primitive(q, committed) uint(rayQueryGetIntersectionPrimitiveIndexEXT(q, committed))
		#define scene_shader_primitive() uint(gl_PrimitiveID)
		#define scene_hit_object_primitive(h) uint(SER_hitObjectGetPrimitiveIndex(h))
		#endif
	]]
end

-- tessellated relief is rasterized at finer rates than it is traced, so a gbuffer point can lie just under the
-- traced patch: rays leaving it start from the top of the patch they are under instead of hitting it at once
function hit.GetEscapeGLSL(tlas_name)
	return string.format(
		[[
		#ifndef SCENE_ESCAPE_TESSELLATION
		#define SCENE_ESCAPE_TESSELLATION
		#ifdef DEVICE_CLUSTER_ACCELERATION_STRUCTURE
		#extension GL_EXT_ray_query : enable
		#extension GL_NV_cluster_acceleration_structure : require
		vec3 scene_escape_tessellation(vec3 origin, vec3 side, float reach) {
			rayQueryEXT query;
			rayQueryInitializeEXT(query, %s, gl_RayFlagsOpaqueEXT, 0x%02X, origin, 0.0, side, reach);
			while (rayQueryProceedEXT(query)) {}

			if (rayQueryGetIntersectionTypeEXT(query, true) == gl_RayQueryCommittedIntersectionNoneEXT || !rayQueryGetIntersectionFrontFaceEXT(query, true)) return origin;

			int cluster = rayQueryGetIntersectionClusterIdNV(query, true);
			bool approximate = cluster != gl_ClusterIDNoneNV && (uint(cluster) & 0x80000000u) != 0u;
			#ifdef SCENE_INSTANCE_DATA
			approximate = approximate || (scene_instance_flags(uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, true))) & %du) != 0u;
			#endif

			if (!approximate) return origin;

			return origin + side * (rayQueryGetIntersectionTEXT(query, true) + 0.0005);
		}
		#else
		vec3 scene_escape_tessellation(vec3 origin, vec3 side, float reach) {
			return origin;
		}
		#endif
		#endif
	]],
		tlas_name,
		instances.MASK_SOLID,
		instances.FLAG_APPROXIMATE
	)
end

function hit.GetEscapeStubGLSL()
	return [[
		#ifndef SCENE_ESCAPE_TESSELLATION
		#define SCENE_ESCAPE_TESSELLATION
		vec3 scene_escape_tessellation(vec3 origin, vec3 side, float reach) {
			return origin;
		}
		#endif
	]]
end

function hit.GetCoreGLSL()
	return [[
		#extension GL_EXT_buffer_reference : require
		#extension GL_EXT_shader_explicit_arithmetic_types_int64 : require
	]] .. hit.GetQueryGLSL() .. [[

		struct scene_mesh {
			uint64_t vertex_address;
			uint64_t index_address;
			uint64_t blas_address;
			uint64_t extras_address;
			uint triangle_count;
			uint vertex_stride;
			uint flags;
			uint pad;
		};

		struct scene_instance_data {
			uint mesh_row;
			uint material_row;
			uint flags;
			uint mask_lod;
			vec4 bounds;
			vec2 lod;
			float dynamic;
			float overlay;
			float weathering;
		};

		struct scene_tlas_instance {
			float m[12];
			uint custom_and_mask;
			uint flags;
			uint64_t blas;
		};

		layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer SceneVertexData { float v[]; };
		]] .. vertex_layout.BuildGlslAccessors("scene_vertex", "SceneVertexData") .. [[
		layout(buffer_reference, scalar, buffer_reference_align = 4) readonly buffer SceneIndexData { uint i[]; };

		#define SCENE_INSTANCE_DOUBLE_SIDED 1u
		#define SCENE_INSTANCE_ALPHA_TEST 2u

		struct scene_triangle {
			vec3 v0;
			vec3 e1;
			vec3 e2;
			vec3 normal;
			vec3 emissive;
			uint material;
		};

		struct scene_uv {
			vec2 uv0;
			vec2 uv1;
			vec2 uv2;
			vec3 blend;
		};

		uint scene_mesh_index(scene_mesh mesh, uint k) {
			if ((mesh.flags & 2u) == 0u) return k;

			SceneIndexData data = SceneIndexData(mesh.index_address);

			if ((mesh.flags & 1u) != 0u) return data.i[k];

			uint word = data.i[k >> 1u];
			return (k & 1u) != 0u ? word >> 16u : word & 0xFFFFu;
		}

		vec3 scene_hit_world(scene_tlas_instance t, SceneVertexData vertices, uint vertex) {
			vec3 p = scene_vertex_position(vertices, vertex);
			return vec3(
				dot(vec3(t.m[0], t.m[1], t.m[2]), p) + t.m[3],
				dot(vec3(t.m[4], t.m[5], t.m[6]), p) + t.m[7],
				dot(vec3(t.m[8], t.m[9], t.m[10]), p) + t.m[11]
			);
		}

	]]
end

function hit.GetGLSL(binding)
	return hit.GetCoreGLSL() .. (
			[[
		layout(scalar, set = 0, binding = %d) readonly buffer SceneMeshes {
			scene_mesh scene_meshes[];
		};

		layout(scalar, set = 0, binding = %d) readonly buffer SceneInstances {
			scene_instance_data scene_instances[];
		};

		layout(scalar, set = 0, binding = %d) readonly buffer SceneTLASInstances {
			scene_tlas_instance scene_tlas_instances[];
		};

		uint scene_instance_material(uint instance) {
			return scene_instances[instance].material_row;
		}

		#define SCENE_INSTANCE_DATA
		uint scene_instance_flags(uint instance) {
			return scene_instances[instance].flags;
		}

		bool scene_instance_alpha_tested(uint instance) {
			return (scene_instances[instance].flags & ]] .. instances.FLAG_ALPHA_TEST .. [[u) != 0u;
		}

		uint scene_hit_row(uint instance, inout uint primitive) {
			if ((primitive & 0x80000000u) != 0u) {
				primitive &= 0x7FFFFFFFu;
				return ]] .. meshes.TESSELLATION_ROW .. [[u;
			}

			return scene_instances[instance].mesh_row;
		}

		bool scene_hit_exists(uint instance, uint primitive) {
			if (instance >= uint(scene_instances.length()) || (scene_instances[instance].flags & ]] .. instances.FLAG_REMOVED .. [[u) != 0u) return false;

			if ((primitive & 0x80000000u) != 0u) return true;

			return primitive < scene_meshes[scene_instances[instance].mesh_row].triangle_count;
		}

		scene_triangle scene_hit_tri(uint instance, uint primitive) {
			scene_instance_data data = scene_instances[instance];
			uint triangle = primitive;
			scene_mesh mesh = scene_meshes[scene_hit_row(instance, triangle)];
			scene_tlas_instance t = scene_tlas_instances[instance];
			SceneVertexData vertices = SceneVertexData(mesh.vertex_address);
			vec3 p0 = scene_hit_world(t, vertices, scene_mesh_index(mesh, triangle * 3u));
			vec3 p1 = scene_hit_world(t, vertices, scene_mesh_index(mesh, triangle * 3u + 1u));
			vec3 p2 = scene_hit_world(t, vertices, scene_mesh_index(mesh, triangle * 3u + 2u));
			scene_triangle tri;
			tri.v0 = p0;
			tri.e1 = p1 - p0;
			tri.e2 = p2 - p0;
			tri.normal = normalize(cross(tri.e1, tri.e2));
			tri.emissive = vec3(0.0);
			tri.material = data.material_row;
			return tri;
		}

		float scene_hit_texture_lod(scene_triangle tri, scene_uv uv, ivec2 size, float width) {
			float area = 0.5 * length(cross(tri.e1, tri.e2));
			vec2 d1 = uv.uv1 - uv.uv0;
			vec2 d2 = uv.uv2 - uv.uv0;
			float uv_area = 0.5 * abs(d1.x * d2.y - d1.y * d2.x);
			float texels = uv_area * float(size.x) * float(size.y);

			if (area <= 1e-12 || texels <= 1e-9) return 0.0;

			return max(log2(width / sqrt(area / texels)), 0.0);
		}

		scene_uv scene_hit_uv(uint instance, uint primitive) {
			uint triangle = primitive;
			scene_mesh mesh = scene_meshes[scene_hit_row(instance, triangle)];
			SceneVertexData vertices = SceneVertexData(mesh.vertex_address);
			uint a = scene_mesh_index(mesh, triangle * 3u);
			uint b = scene_mesh_index(mesh, triangle * 3u + 1u);
			uint c = scene_mesh_index(mesh, triangle * 3u + 2u);
			scene_uv uv;
			uv.uv0 = scene_vertex_uv(vertices, a);
			uv.uv1 = scene_vertex_uv(vertices, b);
			uv.uv2 = scene_vertex_uv(vertices, c);
			SceneVertexData extras = SceneVertexData(mesh.extras_address);
			uv.blend = vec3(scene_vertex_texture_blend(extras, a), scene_vertex_texture_blend(extras, b), scene_vertex_texture_blend(extras, c));
			return uv;
		}

		vec3 scene_hit_smooth_normal(uint instance, uint primitive, vec2 barycentrics) {
			uint triangle = primitive;
			scene_mesh mesh = scene_meshes[scene_hit_row(instance, triangle)];
			SceneVertexData vertices = SceneVertexData(mesh.vertex_address);
			uint a = scene_mesh_index(mesh, triangle * 3u);
			uint b = scene_mesh_index(mesh, triangle * 3u + 1u);
			uint c = scene_mesh_index(mesh, triangle * 3u + 2u);
			vec3 n0 = scene_vertex_normal(vertices, a);
			vec3 n1 = scene_vertex_normal(vertices, b);
			vec3 n2 = scene_vertex_normal(vertices, c);
			vec3 local_normal = n0 * (1.0 - barycentrics.x - barycentrics.y) + n1 * barycentrics.x + n2 * barycentrics.y;

			if (dot(local_normal, local_normal) < 1e-8) return -scene_hit_tri(instance, primitive).normal;

			scene_tlas_instance t = scene_tlas_instances[instance];
			return normalize(vec3(
				dot(vec3(t.m[0], t.m[1], t.m[2]), local_normal),
				dot(vec3(t.m[4], t.m[5], t.m[6]), local_normal),
				dot(vec3(t.m[8], t.m[9], t.m[10]), local_normal)
			));
		}

		vec4 scene_hit_smooth_tangent(uint instance, uint primitive, vec2 barycentrics) {
			uint triangle = primitive;
			scene_mesh mesh = scene_meshes[scene_hit_row(instance, triangle)];
			SceneVertexData vertices = SceneVertexData(mesh.vertex_address);
			uint a = scene_mesh_index(mesh, triangle * 3u);
			uint b = scene_mesh_index(mesh, triangle * 3u + 1u);
			uint c = scene_mesh_index(mesh, triangle * 3u + 2u);
			vec4 tangent_a = scene_vertex_tangent(vertices, a);
			vec3 t0 = tangent_a.xyz;
			vec3 t1 = scene_vertex_tangent(vertices, b).xyz;
			vec3 t2 = scene_vertex_tangent(vertices, c).xyz;
			vec3 local_tangent = t0 * (1.0 - barycentrics.x - barycentrics.y) + t1 * barycentrics.x + t2 * barycentrics.y;
			scene_tlas_instance t = scene_tlas_instances[instance];
			return vec4(
				dot(vec3(t.m[0], t.m[1], t.m[2]), local_tangent),
				dot(vec3(t.m[4], t.m[5], t.m[6]), local_tangent),
				dot(vec3(t.m[8], t.m[9], t.m[10]), local_tangent),
				tangent_a.w < 0.0 ? -1.0 : 1.0
			);
		}
	]]
		):format(binding, binding + 1, binding + 2)
end

function hit.GetTraceGLSL(tlas_name, skip_mask)
	local solid = string.format("0x%02X", instances.MASK_SOLID)
	local skip = skip_mask and
		string.format(
			[[
				if ((scene_instances[hit.instance].mask_lod & 0x%02Xu) != 0u) {
					start = rayQueryGetIntersectionTEXT(query, true) + 0.002;
					continue;
				}
			]],
			skip_mask
		) or
		""
	return [[
		struct scene_trace_hit {
			vec3 position;
			vec3 normal;
			vec3 emissive;
			float distance;
			uint instance;
			uint primitive;
			bool front_face;
		};

		bool scene_trace(vec3 origin, vec3 dir, float t_min, float t_max, out scene_trace_hit hit) {
			float start = t_min;

			for (int attempt = 0; attempt < 8; attempt++) {
				rayQueryEXT query;
				rayQueryInitializeEXT(query, ]] .. tlas_name .. [[, gl_RayFlagsOpaqueEXT, ]] .. solid .. [[, origin, start, dir, t_max);

				while (rayQueryProceedEXT(query)) {}

				if (rayQueryGetIntersectionTypeEXT(query, true) == gl_RayQueryCommittedIntersectionNoneEXT) return false;

				hit.instance = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, true));
				]] .. skip .. [[
				hit.primitive = scene_query_primitive(query, true);
				scene_triangle tri = scene_hit_tri(hit.instance, hit.primitive);
				hit.distance = rayQueryGetIntersectionTEXT(query, true);
				hit.position = origin + dir * hit.distance;
				hit.emissive = tri.emissive;
				hit.normal = dot(tri.normal, dir) > 0.0 ? -tri.normal : tri.normal;
				// render meshes are wound clockwise seen from outside, so cross(e1, e2) points inward
				hit.front_face = dot(tri.normal, dir) > 0.0;
				return true;
			}

			return false;
		}

	]] .. hit.GetOccludedGLSL(tlas_name, skip_mask)
end

function hit.GetOccludedGLSL(tlas_name, skip_mask)
	local solid = string.format("0x%02X", instances.MASK_SOLID)
	local skip_occluded = skip_mask and
		string.format(
			[[
				uint instance = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, true));

				if ((scene_instances[instance].mask_lod & 0x%02Xu) != 0u) {
					start = rayQueryGetIntersectionTEXT(query, true) + 0.002;
					continue;
				}
			]],
			skip_mask
		) or
		""
	local occluded_flags = skip_mask and
		"gl_RayFlagsOpaqueEXT" or
		"gl_RayFlagsOpaqueEXT | gl_RayFlagsTerminateOnFirstHitEXT"
	return [[
		bool scene_occluded(vec3 origin, vec3 dir, float t_min, float t_max) {
			float start = t_min;

			for (int attempt = 0; attempt < 8; attempt++) {
				rayQueryEXT query;
				rayQueryInitializeEXT(query, ]] .. tlas_name .. [[, ]] .. occluded_flags .. [[, ]] .. solid .. [[, origin, start, dir, t_max);

				while (rayQueryProceedEXT(query)) {}

				if (rayQueryGetIntersectionTypeEXT(query, true) == gl_RayQueryCommittedIntersectionNoneEXT) return false;

				]] .. skip_occluded .. [[
				return true;
			}

			return false;
		}
	]]
end

function hit.GetStubTraceGLSL()
	return [[
		struct scene_trace_hit {
			vec3 position;
			vec3 normal;
			vec3 emissive;
			float distance;
			uint instance;
			uint primitive;
			bool front_face;
		};

		bool scene_trace(vec3 origin, vec3 dir, float t_min, float t_max, out scene_trace_hit hit) {
			return false;
		}
	]] .. hit.GetStubOccludedGLSL()
end

function hit.GetStubOccludedGLSL()
	return [[
		bool scene_occluded(vec3 origin, vec3 dir, float t_min, float t_max) {
			return false;
		}
	]]
end

function hit.IsSupported()
	return render.GetDevice().ray_query_supported
end

return hit
