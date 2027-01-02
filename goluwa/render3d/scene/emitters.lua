local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Material = import("goluwa/render3d/material/material.lua")
local bridge = import("goluwa/render3d/scene/bridge.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local materials = import("goluwa/render3d/scene/materials.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local hit = import("goluwa/render3d/scene/hit.lua")
local store = import("goluwa/render3d/scene/store.lua")
local ray_materials = import("goluwa/render3d/scene/ray_materials.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local pvars = import("goluwa/cli/pvars.lua")
local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
local emitters = {}
pvars.StartGroup("Lighting", "Emitters", {store = false, prefix = "gi_"})
local enabled = pvars.Setup2{
	key = "gi_emitters",
	default = true,
	help = "emissive surfaces light the gi (surfaces, fog and particles) through emitter samples, off is for telling whether they cause noise",
}
local additive = pvars.Setup2{
	key = "gi_additive_emitters",
	default = false,
	help = "additive materials light the gi like emissive surfaces do",
}
pvars.EndGroup()
emitters.DOUBLE_SIDED = 0x80000000
local HEADER_WORDS = 8
local EMITTER_WORDS = 8
local NODE_WORDS = 28
local LOCAL_SIZE = 256
-- more than the tree can have
local LEVELS = 32
local BINDING_MATERIALS = 6
local BINDING_NODES = 7
local list = {count = 0, version = -1}
local Source = ffi.typeof([[struct {
	uint32_t first;
	uint32_t instance;
	uint32_t triangle_count;
	uint32_t flags;
}]])
local SourceArray = ffi.typeof("$[?]", Source)
local sources_buffer
local words_buffer
local built_frame = -1

local function morton_key(x, y, z)
	local key = 0

	for bit_index = 9, 0, -1 do
		local cell_x = math.floor(x * 1023) / 2 ^ bit_index % 2 >= 1 and 1 or 0
		local cell_y = math.floor(y * 1023) / 2 ^ bit_index % 2 >= 1 and 1 or 0
		local cell_z = math.floor(z * 1023) / 2 ^ bit_index % 2 >= 1 and 1 or 0
		key = key * 8 + cell_x * 4 + cell_y * 2 + cell_z
	end

	return key
end

local function sort_by_key(a, b)
	return a.key < b.key
end

function emitters.Get(include_additive)
	if
		list.version == bridge.emitter_version and
		list.generation == Material.emission_generation and
		list.additive == include_additive
	then
		return list
	end

	local sources = {}
	local count = 0
	local total = 0
	local instance_span = 0
	local untraced = false

	for visual in pairs(bridge.GetEmissiveVisuals()) do
		if visual.Visible then
			for _, item in ipairs(visual.scene_instances) do
				local material = item.material
				local traced = instances.IsTraced(item.id)
				untraced = untraced or not traced
				local r, g, b = materials.GetEmissive(material)
				local luminance = item.level == 0 and 0.2126 * r + 0.7152 * g + 0.0722 * b or 0
				local additive = material:GetAdditive() and
					not material:GetAlbedoAlphaIsEmissive()
					and
					material:GetEmissiveTexture() == nil

				if
					traced and
					luminance > 0 and
					material:GetEmitsLight() and
					(
						include_additive or
						not additive
					)
				then
					count = count + 1
					local box = visual.scene_aabb
					sources[count] = {
						center_x = box and (box.min_x + box.max_x) / 2 or 0,
						center_y = box and (box.min_y + box.max_y) / 2 or 0,
						center_z = box and (box.min_z + box.max_z) / 2 or 0,
						instance = item.id,
						triangle_count = meshes.GetRecord(item.mesh_row).triangle_count,
						flags = material:GetDoubleSided() and emitters.DOUBLE_SIDED or 0,
						luminance = luminance,
					}
					instance_span = math.max(instance_span, item.id + 1)
				end
			end
		end
	end

	-- the light tree is ordered by emitter, the emitters by where they are: an emitter's triangles stay together in one run of leaves, so a sign or a screen is a few nodes of its own that a receiver far enough away takes as one source
	local lo_x, lo_y, lo_z, hi_x, hi_y, hi_z = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

	for i = 1, count do
		local source = sources[i]
		lo_x, lo_y, lo_z = math.min(lo_x, source.center_x),
		math.min(lo_y, source.center_y),
		math.min(lo_z, source.center_z)
		hi_x, hi_y, hi_z = math.max(hi_x, source.center_x),
		math.max(hi_y, source.center_y),
		math.max(hi_z, source.center_z)
	end

	for i = 1, count do
		local source = sources[i]
		source.key = morton_key(
			(source.center_x - lo_x) / math.max(hi_x - lo_x, 1e-6),
			(source.center_y - lo_y) / math.max(hi_y - lo_y, 1e-6),
			(source.center_z - lo_z) / math.max(hi_z - lo_z, 1e-6)
		)
	end

	table.sort(sources, sort_by_key)

	for i = 1, count do
		sources[i].first = total
		total = total + sources[i].triangle_count
	end

	list.source_count = count
	list.count = total
	list.instance_span = instance_span
	list.additive = include_additive
	list.version = not untraced and bridge.emitter_version or nil
	list.generation = Material.emission_generation
	list.sources_version = (list.sources_version or 0) + 1
	list.sources = sources
	return list
end

do
	local pipelines
	local constants = {
		source_count = 0,
		triangle_count = 0,
		leaf_count = 0,
		node_base = 0,
		key_base = 0,
		instance_base = 0,
		instance_span = 0,
		dirty_base = 0,
		rebuild = 0,
		level = 0,
		sort_k = 0,
		sort_j = 0,
		source_bits = 1,
	}
	local bound = {}
	local uploaded_version = -1
	local sorted_version = -1
	local sorted_buffer

	local function create_pipelines()
		local slots = math.max(render.GetSwapchainImageCount() or 1, 1)
		local declarations = hit.GetGLSL(0) .. [[
			#define EMITTER_HEADER ]] .. HEADER_WORDS .. [[u
			#define EMITTER_WORDS ]] .. EMITTER_WORDS .. [[u
			#define EMITTER_NODE_WORDS ]] .. NODE_WORDS .. [[u
			#define EMITTER_DOUBLE_SIDED 0x80000000u
			#define EMITTER_PI 3.14159265359
			#define EMITTER_LEVELS ]] .. LEVELS .. [[u

			struct emitter_source {
				uint first;
				uint instance;
				uint triangle_count;
				uint flags;
			};

			[vk::binding(4, 0)] StructuredBuffer<emitter_source, ScalarDataLayout> sources;
			[vk::binding(5, 0)] RWStructuredBuffer<uint, ScalarDataLayout> words;
			// the same buffer four words at a time: a node is seven loads or stores instead of twenty eight
			[vk::binding(]] .. BINDING_NODES .. [[, 0)] RWStructuredBuffer<uint4, ScalarDataLayout> node_vectors;

			uint ordered_bits(float f) {
				uint bits = asuint(f);
				return (bits & 0x80000000u) != 0u ? ~bits : bits | 0x80000000u;
			}

			float ordered_float(uint key) {
				return asfloat((key & 0x80000000u) != 0u ? key & 0x7FFFFFFFu : ~key);
			}
		]]
		local helpers = [[
			uint bounds_base() {
				return uint(compute.key_base) + 2u * uint(compute.leaf_count);
			}

			uint source_bounds_base(uint s) {
				return bounds_base() + 6u + 6u * s;
			}

			uint source_of(uint t) {
				uint lo = 0u;
				uint hi = uint(compute.source_count) - 1u;

				while (lo < hi) {
					uint mid = (lo + hi + 1u) >> 1u;

					if (sources[mid].first <= t) {
						lo = mid;
					} else {
						hi = mid - 1u;
					}
				}

				return lo;
			}

			scene_triangle triangle_of(uint t, out uint s) {
				s = source_of(t);
				return scene_hit_tri(sources[s].instance, t - sources[s].first);
			}

			uint node_at(uint node) {
				return uint(compute.node_base) / 4u + node * (EMITTER_NODE_WORDS / 4u);
			}

			void write_node(uint node, float3 lo, float3 hi, float power, float3 axis, float cos_o, uint triangle, float power_change, float3 color_power, float3 facing_power, float3 spread_diagonal, float3 spread_off, float3 axis_power) {
				uint at = node_at(node);
				node_vectors[at] = asuint(float4(lo, power));
				node_vectors[at + 1u] = asuint(float4(hi, cos_o));
				node_vectors[at + 2u] = uint4(asuint(axis), triangle);
				node_vectors[at + 3u] = asuint(float4(power_change, color_power));
				node_vectors[at + 4u] = asuint(float4(facing_power, spread_diagonal.x));
				node_vectors[at + 5u] = asuint(float4(spread_diagonal.yz, spread_off.xy));
				node_vectors[at + 6u] = asuint(float4(spread_off.z, axis_power));
			}

			// the nodes of each level whose children changed: four words a level, the size of its dispatch and how many nodes it has listed, then a mark per node that it is listed already, then the lists, each where its level's nodes would lie
			uint level_dispatch(uint level) {
				return uint(compute.dirty_base) + 4u * level;
			}

			uint node_mark(uint node) {
				return uint(compute.dirty_base) + 4u * EMITTER_LEVELS + node;
			}

			uint listed_node(uint i) {
				return node_mark(uint(compute.leaf_count)) + i;
			}

			void list_node(uint node) {
				if (node == 0u || atomic_or(words[node_mark(node)], 1u) != 0u) return;

				uint level = firstbithigh(node);
				uint slot = atomic_add(words[level_dispatch(level) + 3u], 1u);
				words[listed_node((1u << level) + slot)] = node;

				if (slot % ]] .. LOCAL_SIZE .. [[u == 0u) atomic_max(words[level_dispatch(level)], slot / ]] .. LOCAL_SIZE .. [[u + 1u);
			}

			uint morton_bits(uint v) {
				v = (v * 0x00010001u) & 0xFF0000FFu;
				v = (v * 0x00000101u) & 0x0F00F00Fu;
				v = (v * 0x00000011u) & 0xC30C30C3u;
				v = (v * 0x00000005u) & 0x49249249u;
				return v;
			}
		]]

		local function create(name, shader, material_glsl)
			local storage_buffers = {
				{binding_index = 0},
				{binding_index = 1},
				{binding_index = 2},
				{binding_index = 4},
				{binding_index = 5},
				{binding_index = BINDING_NODES},
			}

			if material_glsl then
				storage_buffers[#storage_buffers + 1] = {binding_index = BINDING_MATERIALS}
			end

			return EasyPipelineCompute.New{
				Name = name,
				DescriptorSetCount = slots,
				LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
				StorageBuffers = storage_buffers,
				Block = {
					{"source_count", "int"},
					{"triangle_count", "int"},
					{"leaf_count", "int"},
					{"node_base", "int"},
					{"key_base", "int"},
					{"instance_base", "int"},
					{"instance_span", "int"},
					{"dirty_base", "int"},
					{"rebuild", "int"},
					{"level", "int"},
					{"sort_k", "int"},
					{"sort_j", "int"},
					{"source_bits", "int"},
				},
				Write = function(self, block)
					for key, value in pairs(constants) do
						block[key] = value
					end

					return block
				end,
				CustomDeclarations = declarations .. (material_glsl or ""),
				Shader = helpers .. shader,
			}
		end

		pipelines = {
			bounds = create(
				"scene_emitter_bounds",
				[[
				void main() {
					if (thread_id.x != 0u) return;

					uint at = bounds_base();

					for (uint i = 0u; i < 3u; i++) {
						words[at + i] = 0xFFFFFFFFu;
						words[at + 3u + i] = 0u;
					}
				}
			]]
			),
			centroids = create(
				"scene_emitter_centroids",
				[[
				void main() {
					uint t = thread_id.x;

					if (t >= uint(compute.triangle_count)) return;

					uint s;
					scene_triangle tri = triangle_of(t, s);
					float3 center = tri.v0 + (tri.e1 + tri.e2) / 3.0;
					uint at = bounds_base();

					for (uint i = 0u; i < 3u; i++) {
						atomic_min(words[at + i], ordered_bits(center[i]));
						atomic_max(words[at + 3u + i], ordered_bits(center[i]));
						atomic_min(words[source_bounds_base(s) + i], ordered_bits(center[i]));
						atomic_max(words[source_bounds_base(s) + 3u + i], ordered_bits(center[i]));
					}
				}
			]]
			),
			keys = create(
				"scene_emitter_keys",
				[[
				void main() {
					uint j = thread_id.x;

					if (j >= uint(compute.leaf_count)) return;

					uint key = 0xFFFFFFFFu;

					if (j < uint(compute.triangle_count)) {
						uint s;
						scene_triangle tri = triangle_of(j, s);
						uint at = source_bounds_base(s);
						float3 lo = float3(ordered_float(words[at]), ordered_float(words[at + 1u]), ordered_float(words[at + 2u]));
						float3 hi = float3(ordered_float(words[at + 3u]), ordered_float(words[at + 4u]), ordered_float(words[at + 5u]));
						uint3 cell = uint3(clamp((tri.v0 + (tri.e1 + tri.e2) / 3.0 - lo) / max(hi - lo, float3(1e-6)), 0.0, 1.0) * 1023.0);
						// the source's place in the order high (the sources come sorted by where they are), where in the source low
						uint within = morton_bits(cell.x) << 2u | morton_bits(cell.y) << 1u | morton_bits(cell.z);
						uint low_bits = 32u - uint(compute.source_bits);
						key = (s << low_bits) | (within >> (30u - min(low_bits, 30u)));
					}

					words[uint(compute.key_base) + 2u * j] = key;
					words[uint(compute.key_base) + 2u * j + 1u] = j;
				}
			]]
			),
			sort = create(
				"scene_emitter_sort",
				[[
				void main() {
					uint i = thread_id.x;
					uint l = i ^ uint(compute.sort_j);

					if (i >= uint(compute.leaf_count) || l <= i) return;

					uint a = uint(compute.key_base) + 2u * i;
					uint b = uint(compute.key_base) + 2u * l;
					uint key_a = words[a];
					uint key_b = words[b];

					if ((key_a > key_b) == ((i & uint(compute.sort_k)) == 0u)) {
						uint index_a = words[a + 1u];
						words[a] = key_b;
						words[a + 1u] = words[b + 1u];
						words[b] = key_a;
						words[b + 1u] = index_a;
					}
				}
			]]
			),
			instances = create(
				"scene_emitter_instances",
				[[
				void main() {
					uint s = thread_id.x;

					if (s >= uint(compute.source_count)) return;

					words[uint(compute.instance_base) + sources[s].instance] = sources[s].first + 1u;

					for (uint i = 0u; i < 3u; i++) {
						words[source_bounds_base(s) + i] = 0xFFFFFFFFu;
						words[source_bounds_base(s) + 3u + i] = 0u;
					}
				}
			]]
			),
			reset = create(
				"scene_emitter_reset",
				[[
				void main() {
					if (thread_id.x >= EMITTER_LEVELS) return;

					uint at = level_dispatch(thread_id.x);
					words[at] = 0u;
					words[at + 1u] = 1u;
					words[at + 2u] = 1u;
					words[at + 3u] = 0u;
				}
			]]
			),
			leaves = create(
				"scene_emitter_leaves",
				[[
				void main() {
					uint j = thread_id.x;

					if (j == 0u) {
						words[1] = uint(compute.triangle_count);
						words[2] = uint(compute.leaf_count);
						words[3] = uint(compute.node_base);
						words[4] = uint(compute.instance_base);
						words[5] = uint(compute.instance_span);
					}

					if (j >= uint(compute.leaf_count)) return;

					uint t = words[uint(compute.key_base) + 2u * j + 1u];
					uint node = uint(compute.leaf_count) + j;

					if (t >= uint(compute.triangle_count)) {
						if (compute.rebuild == 0) return;

						list_node(node >> 1u);
						write_node(node, float3(0.0), float3(0.0), 0.0, float3(0.0, 0.0, 1.0), 1.0, 0u, 0.0, float3(0.0), float3(0.0), float3(0.0), float3(0.0), float3(0.0));
						return;
					}

					uint s;
					scene_triangle tri = triangle_of(t, s);
					emitter_source source = sources[s];
					float power = 0.0;
					float3 color_power = float3(0.0);

					if ((scene_instance_flags(source.instance) & 16u) == 0u) {
						color_power = 0.5 * length(cross(tri.e1, tri.e2)) * emitter_triangle_emission(tri, source.instance, t - source.first);
						power = luminance(color_power);

						if (!(power > 0.0) || isinf(power)) {
							power = 0.0;
							color_power = float3(0.0);
						}
					}

					uint at = EMITTER_HEADER / 4u + t * (EMITTER_WORDS / 4u);
					uint4 last_record = node_vectors[at];
					float4 last_middle = asfloat(node_vectors[at + 1u]);
					// how far the triangle moved and how much its power changed since the last build, read from what that build left here: a fresh or reordered list reads as a change once
					float3 middle = tri.v0 + (tri.e1 + tri.e2) / 3.0;
					float moved = length(middle - last_middle.xyz);
					float power_change = power - asfloat(last_record.w);

					if (isnan(power_change) || isinf(power_change)) power_change = power;
					float3 a = tri.v0 + tri.e1;
					float3 b = tri.v0 + tri.e2;
					float3 lo = min(tri.v0, min(a, b));
					float3 hi = max(tri.v0, max(a, b));
					uint node_start = node_at(node);

					// most leaves stay as they were built, and so does every node above them
					if (
						compute.rebuild == 0 && moved == 0.0 && last_middle.w == 0.0 &&
						all(node_vectors[node_start] == asuint(float4(lo, power))) &&
						all(node_vectors[node_start + 1u] == asuint(float4(hi, dot(-tri.normal, tri.v0)))) &&
						all(node_vectors[node_start + 3u] == asuint(float4(power_change, color_power)))
					) return;

					list_node(node >> 1u);
					node_vectors[at] = uint4(source.instance, (t - source.first) | source.flags, node, asuint(power));
					node_vectors[at + 1u] = asuint(float4(middle, moved < 1e30 ? moved : 1e30));
					// cross(e1, e2) points into the mesh, the light leaves the other side; a leaf keeps its plane offset where nodes keep the cone angle
					write_node(node, lo, hi, power, -tri.normal, dot(-tri.normal, tri.v0), t | (source.flags & EMITTER_DOUBLE_SIDED), power_change, color_power, power > 0.0 && (source.flags & EMITTER_DOUBLE_SIDED) == 0u ? -tri.normal * power : float3(0.0), power > 0.0 ? tri.normal * tri.normal * power : float3(0.0), power > 0.0 ? tri.normal.xxy * tri.normal.yzz * power : float3(0.0), power > 0.0 ? abs(tri.normal) * power : float3(0.0));
				}
			]],
				ray_materials.GetMaterialDeclarationsGLSL(BINDING_MATERIALS) .. glsl_common.GetLuminanceGLSL() .. render3d.GetEmissiveGLSL() .. ray_materials.GetMaterialGLSL() .. [[
					// the floor keeps a triangle pickable when the one mip read misses its lit texels
					float3 emitter_triangle_emission(scene_triangle tri, uint instance, uint primitive) {
						ray_material material = ray_materials[tri.material];
						float3 albedo = ray_material_albedo(material, tri.v0 + (tri.e1 + tri.e2) / 3.0);

						if (!ray_material_emission_textured(material)) return ray_material_emission(tri, albedo);

						scene_uv uv = scene_hit_uv(instance, primitive);
						float2 size = float2(texture_size(TEXTURE(ray_material_emission_texture(material)), 0));
						float2 a = (uv.uv1 - uv.uv0) * size;
						float2 b = (uv.uv2 - uv.uv0) * size;
						float texels = sqrt(abs(a.x * b.y - a.y * b.x) * 0.5);
						float3 own = ray_material_texel_emission(material, albedo, TEXTURE(ray_material_emission_texture(material)).SampleLevel((uv.uv0 + uv.uv1 + uv.uv2) / 3.0, log2(max(texels, 1.0))));
						float3 mean = ray_material_texel_emission(material, albedo, texture_average(ray_material_emission_texture(material)));
						return luminance(own) >= 0.01 * luminance(mean) ? own : 0.01 * mean;
					}
				]]
			),
			level = create(
				"scene_emitter_level",
				[[
				void main() {
					if (thread_id.x >= words[level_dispatch(uint(compute.level)) + 3u]) return;

					uint node = words[listed_node((1u << uint(compute.level)) + thread_id.x)];
					words[node_mark(node)] = 0u;
					list_node(node >> 1u);
					uint at_a = node_at(node * 2u);
					uint at_b = node_at(node * 2u + 1u);
					float4 lo_power_a = asfloat(node_vectors[at_a]);
					float4 lo_power_b = asfloat(node_vectors[at_b]);
					float4 hi_cos_a = asfloat(node_vectors[at_a + 1u]);
					float4 hi_cos_b = asfloat(node_vectors[at_b + 1u]);
					uint4 axis_triangle_a = node_vectors[at_a + 2u];
					uint4 axis_triangle_b = node_vectors[at_b + 2u];
					float4 sum_3 = asfloat(node_vectors[at_a + 3u]) + asfloat(node_vectors[at_b + 3u]);
					float4 sum_4 = asfloat(node_vectors[at_a + 4u]) + asfloat(node_vectors[at_b + 4u]);
					float4 sum_5 = asfloat(node_vectors[at_a + 5u]) + asfloat(node_vectors[at_b + 5u]);
					float4 sum_6 = asfloat(node_vectors[at_a + 6u]) + asfloat(node_vectors[at_b + 6u]);
					float3 lo_a = lo_power_a.xyz;
					float3 lo_b = lo_power_b.xyz;
					float3 hi_a = hi_cos_a.xyz;
					float3 hi_b = hi_cos_b.xyz;
					float3 axis_a = asfloat(axis_triangle_a.xyz);
					float3 axis_b = asfloat(axis_triangle_b.xyz);
					float power_a = lo_power_a.w;
					float power_b = lo_power_b.w;
					float cos_a = hi_cos_a.w;
					float cos_b = hi_cos_b.w;
					float power_change = sum_3.x;
					float3 color_power = sum_3.yzw;
					float3 facing_power = sum_4.xyz;
					float3 spread_diagonal = float3(sum_4.w, sum_5.xy);
					float3 spread_off = float3(sum_5.zw, sum_6.x);
					float3 axis_power = sum_6.yzw;
					float total = 0.0;

					if (node * 2u >= uint(compute.leaf_count)) {
						cos_a = (axis_triangle_a.w & EMITTER_DOUBLE_SIDED) != 0u ? -1.0 : 1.0;
						cos_b = (axis_triangle_b.w & EMITTER_DOUBLE_SIDED) != 0u ? -1.0 : 1.0;
					}

					if (!(power_b > 0.0)) {
						total = power_a;
						write_node(node, lo_a, hi_a, power_a, axis_a, cos_a, 0u, power_change, color_power, facing_power, spread_diagonal, spread_off, axis_power);
					} else if (!(power_a > 0.0)) {
						total = power_b;
						write_node(node, lo_b, hi_b, power_b, axis_b, cos_b, 0u, power_change, color_power, facing_power, spread_diagonal, spread_off, axis_power);
					} else {
						float theta_a = acos(clamp(cos_a, -1.0, 1.0));
						float theta_b = acos(clamp(cos_b, -1.0, 1.0));

						if (theta_b > theta_a) {
							float3 axis = axis_a;
							axis_a = axis_b;
							axis_b = axis;
							float theta = theta_a;
							theta_a = theta_b;
							theta_b = theta;
						}

						float theta_d = acos(clamp(dot(axis_a, axis_b), -1.0, 1.0));
						float3 axis = axis_a;
						float theta_o = theta_a;

						if (min(theta_d + theta_b, EMITTER_PI) > theta_a + 1e-5) {
							theta_o = 0.5 * (theta_a + theta_d + theta_b);
							float3 k = cross(axis_a, axis_b);
							float k_length = length(k);

							if (theta_o >= EMITTER_PI || k_length < 1e-6) {
								theta_o = EMITTER_PI;
							} else {
								float rotate = theta_o - theta_a;
								axis = normalize(axis_a * cos(rotate) + cross(k / k_length, axis_a) * sin(rotate));
							}
						}

						total = power_a + power_b;
						write_node(node, min(lo_a, lo_b), max(hi_a, hi_b), total, axis, cos(theta_o), 0u, power_change, color_power, facing_power, spread_diagonal, spread_off, axis_power);
					}

					if (node == 1u) words[0] = asuint(total);
				}
			]]
			),
		}
	end

	local function bind(pipeline, slot, buffers)
		bound[pipeline] = bound[pipeline] or {}
		local last = bound[pipeline][slot]

		if not last then
			last = {}
			bound[pipeline][slot] = last
		end

		hit.Bind(pipeline, slot, 0)

		if last[1] ~= buffers[1] then
			pipeline:UpdateDescriptorSet("storage_buffer", slot, 4, 0, buffers[1], buffers[1]:GetSize())
			last[1] = buffers[1]
		end

		if last[2] ~= buffers[2] then
			pipeline:UpdateDescriptorSet("storage_buffer", slot, 5, 0, buffers[2], buffers[2]:GetSize())
			pipeline:UpdateDescriptorSet("storage_buffer", slot, BINDING_NODES, 0, buffers[2], buffers[2]:GetSize())
			last[2] = buffers[2]
		end

		if pipeline == pipelines.leaves then
			local materials = ray_materials.WriteMaterialBuffer(pipeline)

			if last[3] ~= materials then
				pipeline:UpdateDescriptorSet("storage_buffer", slot, BINDING_MATERIALS, 0, materials, materials:GetSize())
				last[3] = materials
			end
		end
	end

	local function dispatch(cmd, slot, buffers, name, threads)
		local pipeline = pipelines[name]
		bind(pipeline, slot, buffers)
		pipeline:UploadConstants()
		pipeline.pipeline:Dispatch(cmd, math.ceil(threads / LOCAL_SIZE), 1, 1, slot, pipeline.dynamic_offsets)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	end

	local function dispatch_level(cmd, slot, buffers, level)
		local pipeline = pipelines.level
		constants.level = level
		bind(pipeline, slot, buffers)
		pipeline:UploadConstants()
		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = {"compute", "draw_indirect"},
			memoryBarrier = true,
		}
		pipeline.pipeline:DispatchIndirect(
			cmd,
			words_buffer,
			(constants.dirty_base + 4 * level) * 4,
			slot,
			pipeline.dynamic_offsets
		)
	end

	function emitters.Build(cmd, include_additive)
		local frame = system.GetFrameNumber()
		local emitter_list = emitters.Get(include_additive)

		if built_frame == frame or emitter_list.count == 0 then
			return emitters.GetBuffer()
		end

		built_frame = frame

		if not pipelines then create_pipelines() end

		local count = emitter_list.count
		local leaf_count = 2

		while leaf_count < count do
			leaf_count = leaf_count * 2
		end

		local node_base = HEADER_WORDS + count * EMITTER_WORDS
		local key_base = node_base + 2 * leaf_count * NODE_WORDS
		local instance_base = key_base + 2 * leaf_count + 6 + 6 * emitter_list.source_count
		local dirty_base = instance_base + emitter_list.instance_span
		local needed = (dirty_base + 4 * LEVELS + 2 * leaf_count) * 4

		if not words_buffer or words_buffer:GetSize() < needed then
			if words_buffer then words_buffer:Remove() end

			words_buffer = render.CreateBuffer{
				byte_size = math.ceil(needed * 1.5),
				buffer_usage = {"storage_buffer", "indirect_buffer", "transfer_src", "transfer_dst"},
				memory_property = {"device_local"},
				label = "scene_emitters",
			}
		end

		if uploaded_version ~= emitter_list.sources_version then
			local sources = emitter_list.sources
			local data = SourceArray(math.max(emitter_list.source_count, 1))

			for i = 1, emitter_list.source_count do
				local source = sources[i]
				data[i - 1].first = source.first
				data[i - 1].instance = source.instance
				data[i - 1].triangle_count = source.triangle_count
				data[i - 1].flags = source.flags
			end

			if sources_buffer then sources_buffer:Remove() end

			sources_buffer = render.CreateBuffer{
				byte_size = ffi.sizeof(data),
				buffer_usage = {"storage_buffer"},
				memory_property = {"host_visible", "host_coherent"},
				label = "emitter_sources",
				data = data,
			}
			uploaded_version = emitter_list.sources_version
		end

		constants.source_count = emitter_list.source_count
		constants.source_bits = math.max(math.ceil(math.log(math.max(emitter_list.source_count, 2)) / math.log(2)), 1)
		constants.triangle_count = count
		constants.leaf_count = leaf_count
		constants.node_base = node_base
		constants.key_base = key_base
		constants.instance_base = instance_base
		constants.instance_span = emitter_list.instance_span
		constants.dirty_base = dirty_base
		constants.rebuild = 0
		local slot = (
				(
					render.GetCurrentFrame() or
					1
				) - 1
			) % math.max(render.GetSwapchainImageCount() or 1, 1) + 1
		local buffers = {sources_buffer, words_buffer}
		render.PushCommandBuffer(cmd)
		cmd:PipelineBarrier{
			srcStage = {
				"host",
				"transfer",
				"compute",
				"draw_indirect",
				"acceleration_structure_build_khr",
				"ray_tracing_shader_khr",
			},
			dstStage = "compute",
			memoryBarrier = true,
		}

		if sorted_version ~= emitter_list.sources_version or sorted_buffer ~= words_buffer then
			sorted_version = emitter_list.sources_version
			sorted_buffer = words_buffer
			constants.rebuild = 1
			cmd:FillBuffer(words_buffer, instance_base * 4, needed - instance_base * 4, 0)
			cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
			dispatch(cmd, slot, buffers, "instances", emitter_list.source_count)
			dispatch(cmd, slot, buffers, "bounds", 1)
			dispatch(cmd, slot, buffers, "centroids", count)
			dispatch(cmd, slot, buffers, "keys", leaf_count)
			local k = 2

			while k <= leaf_count do
				local j = k / 2

				while j >= 1 do
					constants.sort_k = k
					constants.sort_j = j
					dispatch(cmd, slot, buffers, "sort", leaf_count)
					j = j / 2
				end

				k = k * 2
			end
		end

		dispatch(cmd, slot, buffers, "reset", LEVELS)
		dispatch(cmd, slot, buffers, "leaves", leaf_count)

		for level = math.floor(math.log(leaf_count) / math.log(2) + 0.5) - 1, 0, -1 do
			dispatch_level(cmd, slot, buffers, level)
		end

		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = {"compute", "ray_tracing_shader_khr"},
			memoryBarrier = true,
		}
		render.PopCommandBuffer()
		return words_buffer
	end

	function emitters.GetBuffer()
		if not words_buffer then
			words_buffer = render.CreateBuffer{
				byte_size = 4096,
				buffer_usage = {"storage_buffer", "transfer_src", "transfer_dst"},
				memory_property = {"device_local"},
				label = "scene_emitters",
			}
		end

		return words_buffer
	end
end

function emitters.GetActive()
	return emitters.Get(additive:Get())
end

function emitters.GetActiveCount()
	return enabled:Get() and emitters.GetActive().count or 0
end

function emitters.BuildActive(cmd)
	return emitters.Build(cmd, additive:Get())
end

function emitters.GetDeclarationGLSL(binding)
	return (
		[[

		[vk::binding(%d, 0)] StructuredBuffer<uint4, Std430DataLayout> emitter_vectors;
	]]
	):format(binding)
end

function emitters.GetGLSL()
	return glsl_common.GetHashGLSL() .. [[
		#define EMITTER_HEADER ]] .. HEADER_WORDS .. [[u
		#define EMITTER_WORDS ]] .. EMITTER_WORDS .. [[u
		#define EMITTER_NODE_WORDS ]] .. NODE_WORDS .. [[u
		#ifndef EMITTER_CANDIDATES
		#define EMITTER_CANDIDATES 4
		#endif
		#define EMITTER_CLUSTER 16
		#define EMITTER_SMALL_SEEN 0.5
		#define EMITTER_DOUBLE_SIDED 0x80000000u

		float4 emitter_random(uint index, uint frame, uint candidate) {
			return float4((pcg4d(uint4(index, candidate, 0x9E3779B9u, 0x85EBCA6Bu)) + frame * uint4(0xdb4f0b91u, 0xbbe05633u, 0xa0f2ec75u, 0x89e18285u)) >> 8u) / 16777216.0;
		}

		// the buffer is read four words at a time: a node's box, power, cone and triangle are three loads
		uint emitter_word(uint i) {
			return emitter_vectors[i >> 2u][i & 3u];
		}

		static uint4 emitter_header_cache = uint4(0u);

		// x the total power's bits, y the triangle count, z the leaf count, w the first node's word
		uint4 emitter_header() {
			if (emitter_header_cache.w == 0u) emitter_header_cache = emitter_vectors[0];

			return emitter_header_cache;
		}

		uint emitter_node_at(uint node) {
			return emitter_header().w / 4u + node * (EMITTER_NODE_WORDS / 4u);
		}

		// x the instance, y the triangle and its flags, z the leaf, w the power's bits
		uint4 emitter_record(int e) {
			return emitter_vectors[EMITTER_HEADER / 4u + uint(e) * (EMITTER_WORDS / 4u)];
		}

		uint emitter_instance(int e) {
			return emitter_record(e).x;
		}

		uint emitter_triangle(int e) {
			return emitter_record(e).y;
		}

		float emitter_power(int e) {
			return asfloat(emitter_record(e).w);
		}

		float3 emitter_centroid(int e) {
			return asfloat(emitter_vectors[EMITTER_HEADER / 4u + uint(e) * (EMITTER_WORDS / 4u) + 1u].xyz);
		}

		// how far e moved since the last frame
		float emitter_moved(int e) {
			return asfloat(emitter_vectors[EMITTER_HEADER / 4u + uint(e) * (EMITTER_WORDS / 4u) + 1u].w);
		}

		// how much a node's power changed since the last frame, relatively, its emitters' changes summed with their signs
		float emitter_node_change(uint node) {
			uint at = emitter_node_at(node);
			float power = asfloat(emitter_vectors[at].w);
			float change = asfloat(emitter_vectors[at + 3u].x);
			return change == 0.0 ? 0.0 : abs(change) / max(max(power, power - change), 1e-30);
		}

		bool emitter_node_small(uint node, float3 x) {
			uint at = emitter_node_at(node);
			float3 lo = asfloat(emitter_vectors[at].xyz);
			float3 hi = asfloat(emitter_vectors[at + 1u].xyz);
			return length(hi - lo) <= EMITTER_SMALL_SEEN * distance((lo + hi) * 0.5, x);
		}

		// how much the light that e and the emitters around it give at x changed since the last frame, relatively: the highest node above e's leaf that is still small seen from x gives x light in proportion to its power, and it sums its emitters' changes with their signs
		float emitter_power_change(int e, float3 x) {
			uint node = emitter_record(e).z;

			while (node > 1u) {
				if (!emitter_node_small(node >> 1u, x)) break;

				node >>= 1u;
			}

			return emitter_node_change(node);
		}

		float emitter_luminance(int e, scene_triangle tri) {
			return emitter_power(e) / (0.5 * length(cross(tri.e1, tri.e2)));
		}

		float3 emitter_point(scene_triangle tri, float2 u) {
			if (u.x + u.y > 1.0) u = 1.0 - u;

			return tri.v0 + tri.e1 * u.x + tri.e2 * u.y;
		}

		float emitter_target(int e, float2 u, float3 origin, float3 normal, float radius) {
			uint triangle = emitter_triangle(e);
			scene_triangle tri = scene_hit_tri(emitter_instance(e), triangle & ~EMITTER_DOUBLE_SIDED);
			float3 to_point = emitter_point(tri, u) - origin;
			float dist2 = dot(to_point, to_point);
			float facing = dot(tri.normal, to_point) * rsqrt(dist2);

			if ((triangle & EMITTER_DOUBLE_SIDED) != 0u) facing = abs(facing);

			float receiving = all(normal == float3(0.0)) ? 1.0 : max(dot(normal, to_point) * rsqrt(dist2), 0.0);
			return max(facing, 0.0) * receiving / max(dist2, radius * radius);
		}

		float emitter_cos_sub(float sin_a, float cos_a, float sin_b, float cos_b) {
			return cos_a > cos_b ? 1.0 : cos_a * cos_b + sin_a * sin_b;
		}

		float emitter_sin_sub(float sin_a, float cos_a, float sin_b, float cos_b) {
			return cos_a > cos_b ? 0.0 : sin_a * cos_b - cos_a * sin_b;
		}

		// x weighs a node by the distance to its box, y by the distance to its centre: the box overrates a big node that holds the receiver but whose emitters are far (it starves a small light beside the receiver), the centre underrates one whose near corner touches the receiver
		float2 emitter_node_importance(uint node, float3 origin, float3 normal, float radius) {
			uint at = emitter_node_at(node);
			float4 lo_power = asfloat(emitter_vectors[at]);
			float power = lo_power.w;

			if (!(power > 0.0)) return float2(0.0);

			float4 hi_cos = asfloat(emitter_vectors[at + 1u]);
			uint4 axis_triangle = emitter_vectors[at + 2u];
			float3 lo = lo_power.xyz;
			float3 hi = hi_cos.xyz;
			float cos_o = hi_cos.w;
			float3 axis = asfloat(axis_triangle.xyz);

			if (any(normal != float3(0.0)) && dot(normal, (lo + hi) * 0.5 - origin) + dot(abs(normal), (hi - lo) * 0.5) <= 0.0) return float2(0.0);

			if (node >= emitter_header().z) {
				bool double_sided = (axis_triangle.w & EMITTER_DOUBLE_SIDED) != 0u;

				if (!double_sided && dot(axis, origin) <= cos_o) return float2(0.0);

				cos_o = double_sided ? -1.0 : 1.0;
			}
			float3 to_origin = origin - (lo + hi) * 0.5;
			float r2 = dot(hi - lo, hi - lo) * 0.25;
			float d2 = dot(to_origin, to_origin);
			float3 wi = d2 > 0.0 ? to_origin * rsqrt(d2) : float3(0.0, 1.0, 0.0);
			float cos_b = d2 > r2 ? sqrt(1.0 - r2 / d2) : -1.0;
			float sin_b = sqrt(max(1.0 - cos_b * cos_b, 0.0));
			float cos_w = dot(axis, wi);
			float sin_w = sqrt(max(1.0 - cos_w * cos_w, 0.0));
			float sin_o = sqrt(max(1.0 - cos_o * cos_o, 0.0));
			float cos_x = emitter_cos_sub(sin_w, cos_w, sin_o, cos_o);
			float sin_x = emitter_sin_sub(sin_w, cos_w, sin_o, cos_o);
			float cos_p = emitter_cos_sub(sin_x, cos_x, sin_b, cos_b);

			if (cos_p <= 0.0) return float2(0.0);

			float3 outside = max(max(lo - origin, origin - hi), float3(0.0));
			float2 importance = power * cos_p / float2(max(dot(outside, outside), radius * radius), max(d2, max(r2, radius * radius)));

			if (any(normal != float3(0.0))) {
				float cos_i = -dot(normal, wi);
				float cos_pi = emitter_cos_sub(sqrt(max(1.0 - cos_i * cos_i, 0.0)), cos_i, sin_b, cos_b);

				if (cos_pi <= 0.0) return float2(0.0);

				importance *= cos_pi;
			}

			return importance;
		}

		// walks by one of the two weighings and returns the average of both paths' probabilities, so neither can leave an emitter all but unpicked. with clusters the walk stops at the first node down to the groups of leaves that is small seen from origin and gives it in cluster (its emitters light origin much like one source), else cluster is 0
		int emitter_tree_walk(float u, uint seed, bool by_centre, float3 origin, float3 normal, float radius, bool clusters, out float pdf, out uint cluster) {
			uint leaf_count = emitter_header().z;
			uint span = min(uint(EMITTER_CLUSTER), leaf_count);
			uint node = 1u;
			float2 path = float2(1.0);
			pdf = 0.0;
			cluster = 0u;

			while (true) {
				if (clusters && emitter_node_small(node, origin)) {
					cluster = node;
					pdf = 0.5 * (path.x + path.y);
					return -1;
				}

				if (node >= leaf_count / span) break;

				// rescaling u at every level runs out of bits a few unlikely branches down, so each level adds fresh ones
				seed = seed * 747796405u + 2891336453u;
				u = frac(u + float((seed ^ (seed >> 16u)) >> 8u) / 16777216.0);
				float2 a = emitter_node_importance(node * 2u, origin, normal, radius);
				float2 b = emitter_node_importance(node * 2u + 1u, origin, normal, radius);

				if (!(a.x + b.x > 0.0)) return -1;

				float2 p = a / (a + b);
				float q = by_centre ? p.y : p.x;

				if (u < q) {
					u /= q;
					path *= p;
					node = node * 2u;
				} else {
					u = (u - q) / (1.0 - q);
					path *= 1.0 - p;
					node = node * 2u + 1u;
				}

				u = min(u, 0.99999994);
			}

			uint first = node * span;
			float2 total = float2(0.0);
			uint leaf = first;
			float2 chosen = float2(0.0);
			seed = seed * 747796405u + 2891336453u;
			float pick = frac(u + float((seed ^ (seed >> 16u)) >> 8u) / 16777216.0);

			// one pass that keeps each leaf with its share of the weight so far
			for (uint i = 0u; i < span; i++) {
				float2 importance = emitter_node_importance(first + i, origin, normal, radius);

				if (!(importance.x > 0.0)) continue;

				total += importance;
				float share = by_centre ? importance.y / total.y : importance.x / total.x;

				if (pick < share) {
					leaf = first + i;
					chosen = importance;
					pick /= share;
				} else {
					pick = (pick - share) / (1.0 - share);
				}
			}

			if (!(total.x > 0.0)) return -1;

			path *= chosen / total;
			pdf = 0.5 * (path.x + path.y);
			return int(emitter_vectors[emitter_node_at(leaf) + 2u].w & ~EMITTER_DOUBLE_SIDED);
		}

		int emitter_tree_pick(float u, uint seed, bool by_centre, float3 origin, float3 normal, float radius, out float pdf) {
			uint cluster;
			return emitter_tree_walk(u, seed, by_centre, origin, normal, radius, false, pdf, cluster);
		}

		// the cluster emitter_tree_walk would stop at above e at x, or 0: the first node from the root down to e's group of leaves that is small seen from x
		uint emitter_cluster(int e, float3 x) {
			uint span = min(uint(EMITTER_CLUSTER), emitter_header().z);
			uint found = 0u;

			for (uint node = emitter_record(e).z / span; node >= 1u; node >>= 1u) {
				if (emitter_node_small(node, x)) found = node;
			}

			return found;
		}

		bool emitter_is_cluster(uint node, float3 x) {
			if (!emitter_node_small(node, x)) return false;

			for (node >>= 1u; node >= 1u; node >>= 1u) {
				if (emitter_node_small(node, x)) return false;
			}

			return true;
		}

		// a point on one of node's emitters, the emitter picked by power and the point evenly over it: u picks the branch at every level down from node and what is left of it the place on the triangle
		float3 emitter_cluster_point(uint node, float2 u) {
			uint leaf_count = emitter_header().z;

			while (node < leaf_count) {
				float a = asfloat(emitter_vectors[emitter_node_at(node * 2u)].w);
				float b = asfloat(emitter_vectors[emitter_node_at(node * 2u + 1u)].w);
				float q = a / max(a + b, 1e-30);

				if (u.x < q) {
					u.x /= q;
					node = node * 2u;
				} else {
					u.x = (u.x - q) / max(1.0 - q, 1e-30);
					node = node * 2u + 1u;
				}

				u.x = min(u.x, 0.99999994);
			}

			int e = int(emitter_vectors[emitter_node_at(node) + 2u].w & ~EMITTER_DOUBLE_SIDED);
			return emitter_point(scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED), u);
		}

		// the light a node's emitters together send to x: each emitter's power by how much it faces x, max(n.w, 0) = (|n.w| + n.w) / 2, with the sum of |n.w| bounded twice from above, by sqrt(power * w.M.w) from the power weighed second moment of where they face and by the power weighed sums of |n| per axis taken along |w|, the lower of the two (exact for a flat panel and a box along the axes, a little over for a round bulb), and the sum of n.w from their power weighed mean direction. the falloff is taken from a point drawn by power, so it averages over the cluster as its emitters' light falls off, where its middle alone underrates a cluster spread along the way to x. the shadow ray ends on the side of the node toward x, not on that point or in its middle, which may be inside what the light is
		float3 emitter_node_light(uint node, float2 u, float3 x, float radius, out float3 L, out float dist, out float3 shadow_target) {
			uint at = emitter_node_at(node);
			float power = asfloat(emitter_vectors[at].w);
			float3 color_power = asfloat(emitter_vectors[at + 3u].yzw);
			float4 facing_spread = asfloat(emitter_vectors[at + 4u]);
			float3 facing_power = facing_spread.xyz;
			// the shadow ray goes to a point on one of the node's emitters: a point of the node's box may lie outside the room its emitters line the walls of
			shadow_target = emitter_cluster_point(node, u);
			float3 to_point = shadow_target - x;
			float dist2 = dot(to_point, to_point);
			dist = sqrt(dist2);
			L = to_point / max(dist, 1e-6);

			if (!(power > 0.0)) return float3(0.0);

			float4 spread_words = asfloat(emitter_vectors[at + 5u]);
			float4 off_axis = asfloat(emitter_vectors[at + 6u]);
			float3 diagonal = float3(facing_spread.w, spread_words.xy);
			float3 off = float3(spread_words.zw, off_axis.x);
			float3 w = -L;
			float3 axis_power = off_axis.yzw;
			float spread = dot(diagonal, w * w) + 2.0 * dot(off, w.xxy * w.yzz);
			float facing = clamp(0.5 * (min(sqrt(max(power * spread, 0.0)), dot(axis_power, abs(w))) + dot(facing_power, w)) / power, 0.0, 1.0);
			return color_power * facing / max(dist2, radius * radius);
		}

		// the emitter a traced triangle is, or -1
		int emitter_of(uint instance, uint primitive) {
			uint2 instances = emitter_vectors[1].xy;

			if (instance >= instances.y || (primitive & 0x80000000u) != 0u) return -1;

			uint first = emitter_word(instances.x + instance);
			return first == 0u ? -1 : int(first - 1u + primitive);
		}

		// the pdf emitter_tree_pick gives e, by its walk read from the leaf up
		float emitter_tree_pdf(int e, float3 origin, float3 normal, float radius) {
			uint span = min(uint(EMITTER_CLUSTER), emitter_header().z);
			uint leaf = emitter_record(e).z;
			uint node = leaf / span;
			float2 chosen = emitter_node_importance(leaf, origin, normal, radius);

			if (!(chosen.x > 0.0)) return 0.0;

			float2 total = float2(0.0);

			for (uint i = 0u; i < span; i++) {
				float2 importance = emitter_node_importance(node * span + i, origin, normal, radius);

				if (importance.x > 0.0) total += importance;
			}

			float2 path = chosen / total;

			for (; node > 1u; node >>= 1u) {
				float2 a = emitter_node_importance(node, origin, normal, radius);
				path *= a / (a + emitter_node_importance(node ^ 1u, origin, normal, radius));
			}

			return 0.5 * (path.x + path.y);
		}

		// about what every emitter together sends to origin, from a few levels down the light tree where the boxes start to fit the emitters
		float emitter_bound(float3 origin, float3 normal, float radius) {
			uint first = min(16u, emitter_header().z);
			float sum = 0.0;

			for (uint node = first; node < first * 2u; node++) {
				sum += emitter_node_importance(node, origin, normal, radius).x;
			}

			return sum;
		}

		bool emitter_candidates(uint index, uint frame, float3 origin, float3 normal, float radius, out int triangles[EMITTER_CANDIDATES], out float weights[EMITTER_CANDIDATES]) {
			bool found = false;

			for (int k = 0; k < EMITTER_CANDIDATES; k++) {
				float4 u = emitter_random(index, frame, uint(k));
				uint4 seed = pcg4d(uint4(index, uint(k), frame, 0x27d4eb2du));
				float pdf;
				// the pdf is the mean of both walks: pairs take one each, a candidate left without a pair takes either at random
				int e = emitter_tree_pick(u.x, seed.x, k == (EMITTER_CANDIDATES & ~1) ? (seed.y & 1u) != 0u : (k & 1) != 0, origin, normal, radius, pdf);
				triangles[k] = max(e, 0);
				weights[k] = 0.0;

				if (e < 0 || !(pdf > 0.0)) continue;

				weights[k] = emitter_target(e, u.yz, origin, normal, radius) * emitter_power(e) / pdf;
				found = found || weights[k] > 0.0;
			}

			return found;
		}

		float emitter_pick(uint index, uint frame, float3 origin, float3 normal, float radius, out int emitter) {
			int triangles[EMITTER_CANDIDATES];
			float weights[EMITTER_CANDIDATES];
			emitter = 0;

			if (!emitter_candidates(index, frame, origin, normal, radius, triangles, weights)) return 0.0;

			float sum = 0.0;

			for (int k = 0; k < EMITTER_CANDIDATES; k++) {
				sum += weights[k];
			}

			if (!(sum > 0.0)) return 0.0;

			float pick = emitter_random(index, frame, 0x5bd1e995u).x * sum;
			int chosen = EMITTER_CANDIDATES - 1;
			float running = 0.0;

			for (int k = 0; k < EMITTER_CANDIDATES; k++) {
				running += weights[k];

				if (pick < running) {
					chosen = k;
					break;
				}
			}

			emitter = int(uint(triangles[chosen]) | (uint(chosen) << 26u));
			return sum / float(EMITTER_CANDIDATES);
		}

		float3 emitter_candidate_point(uint index, uint frame, int emitter) {
			int e = int(uint(emitter) & 0x03FFFFFFu);
			return emitter_point(scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED), emitter_random(index, frame, uint(emitter) >> 26u).yz);
		}

		float emitter_pick_sample(uint index, uint frame, float3 origin, float3 normal, float radius, out int emitter, out float3 point) {
			float weight = emitter_pick(index, frame, origin, normal, radius, emitter);
			point = weight > 0.0 ? emitter_candidate_point(index, frame, emitter) : origin;
			return weight;
		}
	]]
end

function emitters.GetLightGLSL()
	return [[

		float3 emitter_light(int emitter, float3 point, float3 origin, float3 normal, float weight, out float3 dir, out float dist) {
			float3 to_point = point - origin;
			dist = length(to_point);
			dir = to_point / max(dist, 1e-6);

			if (!(weight > 0.0)) return float3(0.0);

			int e = int(uint(emitter) & 0x03FFFFFFu);
			scene_triangle tri = scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED);
			ray_material material = ray_materials[tri.material];
			float receiving = all(normal == float3(0.0)) ? 1.0 : max(dot(normal, dir), 1e-3);
			return ray_hit_emission(tri, ray_material_albedo(material, point), point, emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED, dir) / (emitter_luminance(e, tri) * receiving) * weight;
		}

		float3 emitter_sample_light(uint index, uint frame, float3 origin, float3 normal, float radius, out float3 dir, out float dist) {
			int emitter;
			float3 point;
			float weight = emitter_pick_sample(index, frame, origin, normal, radius, emitter, point);
			return emitter_light(emitter, point, origin, normal, weight, dir, dist);
		}
	]]
end

function emitters.ReadBackHeader()
	local data = store.Download(words_buffer, HEADER_WORDS * 4)
	return ffi.cast("float*", data)[0], ffi.cast("uint32_t*", data)[1]
end

return emitters
