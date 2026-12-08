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
	help = "emissive surfaces light the gi (probes, fog and particles) through emitter samples, off is for telling whether they cause noise",
}
local additive = pvars.Setup2{
	key = "gi_additive_emitters",
	default = false,
	help = "additive materials light the gi like emissive surfaces do",
}
pvars.EndGroup()
emitters.DOUBLE_SIDED = 0x80000000
local HEADER_WORDS = 6
local EMITTER_WORDS = 8
local NODE_WORDS = 28
local LOCAL_SIZE = 256
local BINDING_MATERIALS = 6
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

			struct emitter_source {
				uint first;
				uint instance;
				uint triangle_count;
				uint flags;
			};

			layout(scalar, set = 0, binding = 4) readonly buffer EmitterSources { emitter_source sources[]; };
			layout(scalar, set = 0, binding = 5) buffer EmitterWords { uint words[]; };

			uint ordered_bits(float f) {
				uint bits = floatBitsToUint(f);
				return (bits & 0x80000000u) != 0u ? ~bits : bits | 0x80000000u;
			}

			float ordered_float(uint key) {
				return uintBitsToFloat((key & 0x80000000u) != 0u ? key & 0x7FFFFFFFu : ~key);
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
				return uint(compute.node_base) + node * EMITTER_NODE_WORDS;
			}

			void write_node(uint node, vec3 lo, vec3 hi, float power, vec3 axis, float cos_o, uint triangle, float power_change, vec3 color_power, vec3 facing_power, vec3 spread_diagonal, vec3 spread_off, vec3 axis_power) {
				uint at = node_at(node);
				words[at] = floatBitsToUint(lo.x);
				words[at + 1u] = floatBitsToUint(lo.y);
				words[at + 2u] = floatBitsToUint(lo.z);
				words[at + 3u] = floatBitsToUint(power);
				words[at + 4u] = floatBitsToUint(hi.x);
				words[at + 5u] = floatBitsToUint(hi.y);
				words[at + 6u] = floatBitsToUint(hi.z);
				words[at + 7u] = floatBitsToUint(cos_o);
				words[at + 8u] = floatBitsToUint(axis.x);
				words[at + 9u] = floatBitsToUint(axis.y);
				words[at + 10u] = floatBitsToUint(axis.z);
				words[at + 11u] = triangle;
				words[at + 12u] = floatBitsToUint(power_change);
				words[at + 13u] = floatBitsToUint(color_power.x);
				words[at + 14u] = floatBitsToUint(color_power.y);
				words[at + 15u] = floatBitsToUint(color_power.z);
				words[at + 16u] = floatBitsToUint(facing_power.x);
				words[at + 17u] = floatBitsToUint(facing_power.y);
				words[at + 18u] = floatBitsToUint(facing_power.z);
				words[at + 19u] = floatBitsToUint(spread_diagonal.x);
				words[at + 20u] = floatBitsToUint(spread_diagonal.y);
				words[at + 21u] = floatBitsToUint(spread_diagonal.z);
				words[at + 22u] = floatBitsToUint(spread_off.x);
				words[at + 23u] = floatBitsToUint(spread_off.y);
				words[at + 24u] = floatBitsToUint(spread_off.z);
				words[at + 25u] = floatBitsToUint(axis_power.x);
				words[at + 26u] = floatBitsToUint(axis_power.y);
				words[at + 27u] = floatBitsToUint(axis_power.z);
			}

			vec3 node_vec3(uint node, uint word) {
				uint at = node_at(node) + word;
				return vec3(uintBitsToFloat(words[at]), uintBitsToFloat(words[at + 1u]), uintBitsToFloat(words[at + 2u]));
			}

			void read_node(uint node, out vec3 lo, out vec3 hi, out float power, out vec3 axis, out float cos_o) {
				uint at = node_at(node);
				lo = vec3(uintBitsToFloat(words[at]), uintBitsToFloat(words[at + 1u]), uintBitsToFloat(words[at + 2u]));
				power = uintBitsToFloat(words[at + 3u]);
				hi = vec3(uintBitsToFloat(words[at + 4u]), uintBitsToFloat(words[at + 5u]), uintBitsToFloat(words[at + 6u]));
				cos_o = uintBitsToFloat(words[at + 7u]);
				axis = vec3(uintBitsToFloat(words[at + 8u]), uintBitsToFloat(words[at + 9u]), uintBitsToFloat(words[at + 10u]));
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
					if (gl_GlobalInvocationID.x != 0u) return;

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
					uint t = gl_GlobalInvocationID.x;

					if (t >= uint(compute.triangle_count)) return;

					uint s;
					scene_triangle tri = triangle_of(t, s);
					vec3 center = tri.v0 + (tri.e1 + tri.e2) / 3.0;
					uint at = bounds_base();

					for (uint i = 0u; i < 3u; i++) {
						atomicMin(words[at + i], ordered_bits(center[i]));
						atomicMax(words[at + 3u + i], ordered_bits(center[i]));
						atomicMin(words[source_bounds_base(s) + i], ordered_bits(center[i]));
						atomicMax(words[source_bounds_base(s) + 3u + i], ordered_bits(center[i]));
					}
				}
			]]
			),
			keys = create(
				"scene_emitter_keys",
				[[
				void main() {
					uint j = gl_GlobalInvocationID.x;

					if (j >= uint(compute.leaf_count)) return;

					uint key = 0xFFFFFFFFu;

					if (j < uint(compute.triangle_count)) {
						uint s;
						scene_triangle tri = triangle_of(j, s);
						uint at = source_bounds_base(s);
						vec3 lo = vec3(ordered_float(words[at]), ordered_float(words[at + 1u]), ordered_float(words[at + 2u]));
						vec3 hi = vec3(ordered_float(words[at + 3u]), ordered_float(words[at + 4u]), ordered_float(words[at + 5u]));
						uvec3 cell = uvec3(clamp((tri.v0 + (tri.e1 + tri.e2) / 3.0 - lo) / max(hi - lo, vec3(1e-6)), 0.0, 1.0) * 1023.0);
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
					uint i = gl_GlobalInvocationID.x;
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
					uint s = gl_GlobalInvocationID.x;

					if (s >= uint(compute.source_count)) return;

					words[uint(compute.instance_base) + sources[s].instance] = sources[s].first + 1u;

					for (uint i = 0u; i < 3u; i++) {
						words[source_bounds_base(s) + i] = 0xFFFFFFFFu;
						words[source_bounds_base(s) + 3u + i] = 0u;
					}
				}
			]]
			),
			leaves = create(
				"scene_emitter_leaves",
				[[
				void main() {
					uint j = gl_GlobalInvocationID.x;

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
						write_node(node, vec3(0.0), vec3(0.0), 0.0, vec3(0.0, 0.0, 1.0), 1.0, 0u, 0.0, vec3(0.0), vec3(0.0), vec3(0.0), vec3(0.0), vec3(0.0));
						return;
					}

					uint s;
					scene_triangle tri = triangle_of(t, s);
					emitter_source source = sources[s];
					float power = 0.0;
					vec3 color_power = vec3(0.0);

					if ((scene_instance_flags(source.instance) & 16u) == 0u) {
						color_power = 0.5 * length(cross(tri.e1, tri.e2)) * emitter_triangle_emission(tri, source.instance, t - source.first);
						power = luminance(color_power);

						if (!(power > 0.0) || isinf(power)) {
							power = 0.0;
							color_power = vec3(0.0);
						}
					}

					uint at = EMITTER_HEADER + t * EMITTER_WORDS;
					// how far the triangle moved and how much its power changed since the last build, read from what that build left here: a fresh or reordered list reads as a change once
					vec3 middle = tri.v0 + (tri.e1 + tri.e2) / 3.0;
					float moved = length(middle - vec3(uintBitsToFloat(words[at + 4u]), uintBitsToFloat(words[at + 5u]), uintBitsToFloat(words[at + 6u])));
					float power_change = power - uintBitsToFloat(words[at + 3u]);

					if (isnan(power_change) || isinf(power_change)) power_change = power;
					words[at] = source.instance;
					words[at + 1u] = (t - source.first) | source.flags;
					words[at + 2u] = node;
					words[at + 3u] = floatBitsToUint(power);
					words[at + 4u] = floatBitsToUint(middle.x);
					words[at + 5u] = floatBitsToUint(middle.y);
					words[at + 6u] = floatBitsToUint(middle.z);
					words[at + 7u] = floatBitsToUint(moved < 1e30 ? moved : 1e30);
					vec3 a = tri.v0 + tri.e1;
					vec3 b = tri.v0 + tri.e2;
					// cross(e1, e2) points into the mesh, the light leaves the other side; a leaf keeps its plane offset where nodes keep the cone angle
					write_node(node, min(tri.v0, min(a, b)), max(tri.v0, max(a, b)), power, -tri.normal, dot(-tri.normal, tri.v0), t | (source.flags & EMITTER_DOUBLE_SIDED), power_change, color_power, power > 0.0 && (source.flags & EMITTER_DOUBLE_SIDED) == 0u ? -tri.normal * power : vec3(0.0), power > 0.0 ? tri.normal * tri.normal * power : vec3(0.0), power > 0.0 ? tri.normal.xxy * tri.normal.yzz * power : vec3(0.0), power > 0.0 ? abs(tri.normal) * power : vec3(0.0));
				}
			]],
				ray_materials.GetMaterialDeclarationsGLSL(BINDING_MATERIALS) .. glsl_common.GetLuminanceGLSL() .. render3d.GetEmissiveGLSL() .. ray_materials.GetMaterialGLSL() .. [[
					// the floor keeps a triangle pickable when the one mip read misses its lit texels
					vec3 emitter_triangle_emission(scene_triangle tri, uint instance, uint primitive) {
						ray_material material = ray_materials[tri.material];
						vec3 albedo = ray_material_albedo(material, tri.v0 + (tri.e1 + tri.e2) / 3.0);

						if (!ray_material_emission_textured(material)) return ray_material_emission(tri, albedo);

						scene_uv uv = scene_hit_uv(instance, primitive);
						vec2 size = vec2(textureSize(TEXTURE(ray_material_emission_texture(material)), 0));
						vec2 a = (uv.uv1 - uv.uv0) * size;
						vec2 b = (uv.uv2 - uv.uv0) * size;
						float texels = sqrt(abs(a.x * b.y - a.y * b.x) * 0.5);
						vec3 own = ray_material_texel_emission(material, albedo, textureLod(TEXTURE(ray_material_emission_texture(material)), (uv.uv0 + uv.uv1 + uv.uv2) / 3.0, log2(max(texels, 1.0))));
						vec3 mean = ray_material_texel_emission(material, albedo, texture_average(ray_material_emission_texture(material)));
						return luminance(own) >= 0.01 * luminance(mean) ? own : 0.01 * mean;
					}
				]]
			),
			level = create(
				"scene_emitter_level",
				[[
				void main() {
					uint first = 1u << uint(compute.level);
					uint node = first + gl_GlobalInvocationID.x;

					if (node >= first * 2u) return;

					vec3 lo_a, hi_a, axis_a, lo_b, hi_b, axis_b;
					float power_a, cos_a, power_b, cos_b;
					read_node(node * 2u, lo_a, hi_a, power_a, axis_a, cos_a);
					read_node(node * 2u + 1u, lo_b, hi_b, power_b, axis_b, cos_b);
					float power_change = uintBitsToFloat(words[node_at(node * 2u) + 12u]) + uintBitsToFloat(words[node_at(node * 2u + 1u) + 12u]);
					vec3 color_power = node_vec3(node * 2u, 13u) + node_vec3(node * 2u + 1u, 13u);
					vec3 facing_power = node_vec3(node * 2u, 16u) + node_vec3(node * 2u + 1u, 16u);
					vec3 spread_diagonal = node_vec3(node * 2u, 19u) + node_vec3(node * 2u + 1u, 19u);
					vec3 spread_off = node_vec3(node * 2u, 22u) + node_vec3(node * 2u + 1u, 22u);
					vec3 axis_power = node_vec3(node * 2u, 25u) + node_vec3(node * 2u + 1u, 25u);

					if (node * 2u >= uint(compute.leaf_count)) {
						cos_a = (words[node_at(node * 2u) + 11u] & EMITTER_DOUBLE_SIDED) != 0u ? -1.0 : 1.0;
						cos_b = (words[node_at(node * 2u + 1u) + 11u] & EMITTER_DOUBLE_SIDED) != 0u ? -1.0 : 1.0;
					}

					if (!(power_b > 0.0)) {
						write_node(node, lo_a, hi_a, power_a, axis_a, cos_a, 0u, power_change, color_power, facing_power, spread_diagonal, spread_off, axis_power);
					} else if (!(power_a > 0.0)) {
						write_node(node, lo_b, hi_b, power_b, axis_b, cos_b, 0u, power_change, color_power, facing_power, spread_diagonal, spread_off, axis_power);
					} else {
						float theta_a = acos(clamp(cos_a, -1.0, 1.0));
						float theta_b = acos(clamp(cos_b, -1.0, 1.0));

						if (theta_b > theta_a) {
							vec3 axis = axis_a;
							axis_a = axis_b;
							axis_b = axis;
							float theta = theta_a;
							theta_a = theta_b;
							theta_b = theta;
						}

						float theta_d = acos(clamp(dot(axis_a, axis_b), -1.0, 1.0));
						vec3 axis = axis_a;
						float theta_o = theta_a;

						if (min(theta_d + theta_b, EMITTER_PI) > theta_a + 1e-5) {
							theta_o = 0.5 * (theta_a + theta_d + theta_b);
							vec3 k = cross(axis_a, axis_b);
							float k_length = length(k);

							if (theta_o >= EMITTER_PI || k_length < 1e-6) {
								theta_o = EMITTER_PI;
							} else {
								float rotate = theta_o - theta_a;
								axis = normalize(axis_a * cos(rotate) + cross(k / k_length, axis_a) * sin(rotate));
							}
						}

						write_node(node, min(lo_a, lo_b), max(hi_a, hi_b), power_a + power_b, axis, cos(theta_o), 0u, power_change, color_power, facing_power, spread_diagonal, spread_off, axis_power);
					}

					if (node == 1u) {
						float total = uintBitsToFloat(words[node_at(1u) + 3u]);
						words[0] = floatBitsToUint(total);
					}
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
		local needed = (instance_base + emitter_list.instance_span) * 4

		if not words_buffer or words_buffer:GetSize() < needed then
			if words_buffer then words_buffer:Remove() end

			words_buffer = render.CreateBuffer{
				byte_size = math.ceil(needed * 1.5),
				buffer_usage = {"storage_buffer", "transfer_src", "transfer_dst"},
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
				label = "radiance_cache_emitter_sources",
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
				"acceleration_structure_build_khr",
				"ray_tracing_shader_khr",
			},
			dstStage = "compute",
			memoryBarrier = true,
		}

		if sorted_version ~= emitter_list.sources_version or sorted_buffer ~= words_buffer then
			sorted_version = emitter_list.sources_version
			sorted_buffer = words_buffer
			cmd:FillBuffer(words_buffer, instance_base * 4, emitter_list.instance_span * 4, 0)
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

		dispatch(cmd, slot, buffers, "leaves", leaf_count)
		local level = math.floor(math.log(leaf_count) / math.log(2) + 0.5) - 1

		while level >= 0 do
			constants.level = level
			dispatch(cmd, slot, buffers, "level", 2 ^ level)
			level = level - 1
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

		layout(set = 0, binding = %d) readonly buffer SceneEmitters {
			uint emitter_words[];
		};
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

		vec4 emitter_random(uint index, uint frame, uint candidate) {
			return vec4((pcg4d(uvec4(index, candidate, 0x9E3779B9u, 0x85EBCA6Bu)) + frame * uvec4(0xdb4f0b91u, 0xbbe05633u, 0xa0f2ec75u, 0x89e18285u)) >> 8u) / 16777216.0;
		}

		uint emitter_instance(int e) {
			return emitter_words[EMITTER_HEADER + uint(e) * EMITTER_WORDS];
		}

		uint emitter_triangle(int e) {
			return emitter_words[EMITTER_HEADER + uint(e) * EMITTER_WORDS + 1u];
		}

		float emitter_power(int e) {
			return uintBitsToFloat(emitter_words[EMITTER_HEADER + uint(e) * EMITTER_WORDS + 3u]);
		}

		vec3 emitter_centroid(int e) {
			uint at = EMITTER_HEADER + uint(e) * EMITTER_WORDS;
			return vec3(uintBitsToFloat(emitter_words[at + 4u]), uintBitsToFloat(emitter_words[at + 5u]), uintBitsToFloat(emitter_words[at + 6u]));
		}

		// how far e moved since the last frame
		float emitter_moved(int e) {
			return uintBitsToFloat(emitter_words[EMITTER_HEADER + uint(e) * EMITTER_WORDS + 7u]);
		}

		// how much a node's power changed since the last frame, relatively, its emitters' changes summed with their signs
		float emitter_node_change(uint node) {
			uint at = emitter_words[3] + node * EMITTER_NODE_WORDS;
			float power = uintBitsToFloat(emitter_words[at + 3u]);
			float change = uintBitsToFloat(emitter_words[at + 12u]);
			return change == 0.0 ? 0.0 : abs(change) / max(max(power, power - change), 1e-30);
		}

		// how much the light that e and the emitters around it give at x changed since the last frame, relatively: the highest node above e's leaf that is still small seen from x gives x light in proportion to its power, and it sums its emitters' changes with their signs, so a screen whose picture moves across it or a bulb whose triangles turn reads as the little change of their whole light
		float emitter_power_change(int e, vec3 x) {
			uint node = emitter_words[EMITTER_HEADER + uint(e) * EMITTER_WORDS + 2u];

			while (node > 1u) {
				uint at = emitter_words[3] + (node >> 1u) * EMITTER_NODE_WORDS;
				vec3 lo = vec3(uintBitsToFloat(emitter_words[at]), uintBitsToFloat(emitter_words[at + 1u]), uintBitsToFloat(emitter_words[at + 2u]));
				vec3 hi = vec3(uintBitsToFloat(emitter_words[at + 4u]), uintBitsToFloat(emitter_words[at + 5u]), uintBitsToFloat(emitter_words[at + 6u]));

				if (length(hi - lo) > EMITTER_SMALL_SEEN * distance((lo + hi) * 0.5, x)) break;

				node >>= 1u;
			}

			return emitter_node_change(node);
		}

		float emitter_luminance(int e, scene_triangle tri) {
			return emitter_power(e) / (0.5 * length(cross(tri.e1, tri.e2)));
		}

		vec3 emitter_point(scene_triangle tri, vec2 u) {
			if (u.x + u.y > 1.0) u = 1.0 - u;

			return tri.v0 + tri.e1 * u.x + tri.e2 * u.y;
		}

		float emitter_target(int e, vec2 u, vec3 origin, vec3 normal, float radius) {
			uint triangle = emitter_triangle(e);
			scene_triangle tri = scene_hit_tri(emitter_instance(e), triangle & ~EMITTER_DOUBLE_SIDED);
			vec3 to_point = emitter_point(tri, u) - origin;
			float dist2 = dot(to_point, to_point);
			float facing = dot(tri.normal, to_point) * inversesqrt(dist2);

			if ((triangle & EMITTER_DOUBLE_SIDED) != 0u) facing = abs(facing);

			float receiving = normal == vec3(0.0) ? 1.0 : max(dot(normal, to_point) * inversesqrt(dist2), 0.0);
			return max(facing, 0.0) * receiving / max(dist2, radius * radius);
		}

		float emitter_cos_sub(float sin_a, float cos_a, float sin_b, float cos_b) {
			return cos_a > cos_b ? 1.0 : cos_a * cos_b + sin_a * sin_b;
		}

		float emitter_sin_sub(float sin_a, float cos_a, float sin_b, float cos_b) {
			return cos_a > cos_b ? 0.0 : sin_a * cos_b - cos_a * sin_b;
		}

		// x weighs a node by the distance to its box, y by the distance to its centre: the box overrates a big node that holds the receiver but whose emitters are far (it starves a small light beside the receiver), the centre underrates one whose near corner touches the receiver
		vec2 emitter_node_importance(uint node, vec3 origin, vec3 normal, float radius) {
			uint at = emitter_words[3] + node * EMITTER_NODE_WORDS;
			float power = uintBitsToFloat(emitter_words[at + 3u]);

			if (!(power > 0.0)) return vec2(0.0);

			vec3 lo = vec3(uintBitsToFloat(emitter_words[at]), uintBitsToFloat(emitter_words[at + 1u]), uintBitsToFloat(emitter_words[at + 2u]));
			vec3 hi = vec3(uintBitsToFloat(emitter_words[at + 4u]), uintBitsToFloat(emitter_words[at + 5u]), uintBitsToFloat(emitter_words[at + 6u]));
			float cos_o = uintBitsToFloat(emitter_words[at + 7u]);
			vec3 axis = vec3(uintBitsToFloat(emitter_words[at + 8u]), uintBitsToFloat(emitter_words[at + 9u]), uintBitsToFloat(emitter_words[at + 10u]));

			if (normal != vec3(0.0) && dot(normal, (lo + hi) * 0.5 - origin) + dot(abs(normal), (hi - lo) * 0.5) <= 0.0) return vec2(0.0);

			if (node >= emitter_words[2]) {
				bool double_sided = (emitter_words[at + 11u] & EMITTER_DOUBLE_SIDED) != 0u;

				if (!double_sided && dot(axis, origin) <= cos_o) return vec2(0.0);

				cos_o = double_sided ? -1.0 : 1.0;
			}
			vec3 to_origin = origin - (lo + hi) * 0.5;
			float r2 = dot(hi - lo, hi - lo) * 0.25;
			float d2 = dot(to_origin, to_origin);
			vec3 wi = d2 > 0.0 ? to_origin * inversesqrt(d2) : vec3(0.0, 1.0, 0.0);
			float cos_b = d2 > r2 ? sqrt(1.0 - r2 / d2) : -1.0;
			float sin_b = sqrt(max(1.0 - cos_b * cos_b, 0.0));
			float cos_w = dot(axis, wi);
			float sin_w = sqrt(max(1.0 - cos_w * cos_w, 0.0));
			float sin_o = sqrt(max(1.0 - cos_o * cos_o, 0.0));
			float cos_x = emitter_cos_sub(sin_w, cos_w, sin_o, cos_o);
			float sin_x = emitter_sin_sub(sin_w, cos_w, sin_o, cos_o);
			float cos_p = emitter_cos_sub(sin_x, cos_x, sin_b, cos_b);

			if (cos_p <= 0.0) return vec2(0.0);

			vec3 outside = max(max(lo - origin, origin - hi), vec3(0.0));
			vec2 importance = power * cos_p / vec2(max(dot(outside, outside), radius * radius), max(d2, max(r2, radius * radius)));

			if (normal != vec3(0.0)) {
				float cos_i = -dot(normal, wi);
				float cos_pi = emitter_cos_sub(sqrt(max(1.0 - cos_i * cos_i, 0.0)), cos_i, sin_b, cos_b);

				if (cos_pi <= 0.0) return vec2(0.0);

				importance *= cos_pi;
			}

			return importance;
		}

		bool emitter_node_small(uint node, vec3 x) {
			uint at = emitter_words[3] + node * EMITTER_NODE_WORDS;
			vec3 lo = vec3(uintBitsToFloat(emitter_words[at]), uintBitsToFloat(emitter_words[at + 1u]), uintBitsToFloat(emitter_words[at + 2u]));
			vec3 hi = vec3(uintBitsToFloat(emitter_words[at + 4u]), uintBitsToFloat(emitter_words[at + 5u]), uintBitsToFloat(emitter_words[at + 6u]));
			return length(hi - lo) <= EMITTER_SMALL_SEEN * distance((lo + hi) * 0.5, x);
		}

		// walks by one of the two weighings and returns the average of both paths' probabilities, so neither can leave an emitter all but unpicked. with clusters the walk stops at the first node down to the groups of leaves that is small seen from origin and gives it in cluster (its emitters light origin much like one source), else cluster is 0
		int emitter_tree_walk(float u, uint seed, bool by_centre, vec3 origin, vec3 normal, float radius, bool clusters, out float pdf, out uint cluster) {
			uint leaf_count = emitter_words[2];
			uint span = min(uint(EMITTER_CLUSTER), leaf_count);
			uint node = 1u;
			vec2 path = vec2(1.0);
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
				u = fract(u + float((seed ^ (seed >> 16u)) >> 8u) / 16777216.0);
				vec2 a = emitter_node_importance(node * 2u, origin, normal, radius);
				vec2 b = emitter_node_importance(node * 2u + 1u, origin, normal, radius);

				if (!(a.x + b.x > 0.0)) return -1;

				vec2 p = a / (a + b);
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
			vec2 total = vec2(0.0);
			uint leaf = first;
			vec2 chosen = vec2(0.0);
			seed = seed * 747796405u + 2891336453u;
			float pick = fract(u + float((seed ^ (seed >> 16u)) >> 8u) / 16777216.0);

			// one pass that keeps each leaf with its share of the weight so far
			for (uint i = 0u; i < span; i++) {
				vec2 importance = emitter_node_importance(first + i, origin, normal, radius);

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
			return int(emitter_words[emitter_words[3] + leaf * EMITTER_NODE_WORDS + 11u] & ~EMITTER_DOUBLE_SIDED);
		}

		int emitter_tree_pick(float u, uint seed, bool by_centre, vec3 origin, vec3 normal, float radius, out float pdf) {
			uint cluster;
			return emitter_tree_walk(u, seed, by_centre, origin, normal, radius, false, pdf, cluster);
		}

		// the cluster emitter_tree_walk would stop at above e at x, or 0: the first node from the root down to e's group of leaves that is small seen from x
		uint emitter_cluster(int e, vec3 x) {
			uint span = min(uint(EMITTER_CLUSTER), emitter_words[2]);
			uint found = 0u;

			for (uint node = emitter_words[EMITTER_HEADER + uint(e) * EMITTER_WORDS + 2u] / span; node >= 1u; node >>= 1u) {
				if (emitter_node_small(node, x)) found = node;
			}

			return found;
		}

		bool emitter_is_cluster(uint node, vec3 x) {
			if (!emitter_node_small(node, x)) return false;

			for (node >>= 1u; node >= 1u; node >>= 1u) {
				if (emitter_node_small(node, x)) return false;
			}

			return true;
		}

		// a point on one of node's emitters, the emitter picked by power and the point evenly over it: u picks the branch at every level down from node and what is left of it the place on the triangle
		vec3 emitter_cluster_point(uint node, vec2 u) {
			uint leaf_count = emitter_words[2];

			while (node < leaf_count) {
				float a = uintBitsToFloat(emitter_words[emitter_words[3] + node * 2u * EMITTER_NODE_WORDS + 3u]);
				float b = uintBitsToFloat(emitter_words[emitter_words[3] + (node * 2u + 1u) * EMITTER_NODE_WORDS + 3u]);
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

			int e = int(emitter_words[emitter_words[3] + node * EMITTER_NODE_WORDS + 11u] & ~EMITTER_DOUBLE_SIDED);
			return emitter_point(scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED), u);
		}

		// the light a node's emitters together send to x: each emitter's power by how much it faces x, max(n.w, 0) = (|n.w| + n.w) / 2, with the sum of |n.w| bounded twice from above, by sqrt(power * w.M.w) from the power weighed second moment of where they face and by the power weighed sums of |n| per axis taken along |w|, the lower of the two (exact for a flat panel and a box along the axes, a little over for a round bulb), and the sum of n.w from their power weighed mean direction. the falloff is taken from a point drawn by power, so it averages over the cluster as its emitters' light falls off, where its middle alone underrates a cluster spread along the way to x. the shadow ray ends on the side of the node toward x, not on that point or in its middle, which may be inside what the light is
		vec3 emitter_node_light(uint node, vec2 u, vec3 x, float radius, out vec3 L, out float dist, out vec3 shadow_target) {
			uint at = emitter_words[3] + node * EMITTER_NODE_WORDS;
			vec3 lo = vec3(uintBitsToFloat(emitter_words[at]), uintBitsToFloat(emitter_words[at + 1u]), uintBitsToFloat(emitter_words[at + 2u]));
			vec3 hi = vec3(uintBitsToFloat(emitter_words[at + 4u]), uintBitsToFloat(emitter_words[at + 5u]), uintBitsToFloat(emitter_words[at + 6u]));
			float power = uintBitsToFloat(emitter_words[at + 3u]);
			vec3 color_power = vec3(uintBitsToFloat(emitter_words[at + 13u]), uintBitsToFloat(emitter_words[at + 14u]), uintBitsToFloat(emitter_words[at + 15u]));
			vec3 facing_power = vec3(uintBitsToFloat(emitter_words[at + 16u]), uintBitsToFloat(emitter_words[at + 17u]), uintBitsToFloat(emitter_words[at + 18u]));
			vec3 to_point = emitter_cluster_point(node, u) - x;
			float dist2 = dot(to_point, to_point);
			dist = sqrt(dist2);
			L = to_point / max(dist, 1e-6);
			vec3 to_middle = (lo + hi) * 0.5 - x;
			shadow_target = (lo + hi) * 0.5 - normalize(to_middle) * min(length(hi - lo) * 0.5, length(to_middle) * 0.5);

			if (!(power > 0.0)) return vec3(0.0);

			vec3 diagonal = vec3(uintBitsToFloat(emitter_words[at + 19u]), uintBitsToFloat(emitter_words[at + 20u]), uintBitsToFloat(emitter_words[at + 21u]));
			vec3 off = vec3(uintBitsToFloat(emitter_words[at + 22u]), uintBitsToFloat(emitter_words[at + 23u]), uintBitsToFloat(emitter_words[at + 24u]));
			vec3 w = -L;
			vec3 axis_power = vec3(uintBitsToFloat(emitter_words[at + 25u]), uintBitsToFloat(emitter_words[at + 26u]), uintBitsToFloat(emitter_words[at + 27u]));
			float spread = dot(diagonal, w * w) + 2.0 * dot(off, w.xxy * w.yzz);
			float facing = clamp(0.5 * (min(sqrt(max(power * spread, 0.0)), dot(axis_power, abs(w))) + dot(facing_power, w)) / power, 0.0, 1.0);
			return color_power * facing / max(dist2, radius * radius);
		}

		// the emitter a traced triangle is, or -1
		int emitter_of(uint instance, uint primitive) {
			if (instance >= emitter_words[5] || (primitive & 0x80000000u) != 0u) return -1;

			uint first = emitter_words[emitter_words[4] + instance];
			return first == 0u ? -1 : int(first - 1u + primitive);
		}

		// the pdf emitter_tree_pick gives e, by its walk read from the leaf up
		float emitter_tree_pdf(int e, vec3 origin, vec3 normal, float radius) {
			uint span = min(uint(EMITTER_CLUSTER), emitter_words[2]);
			uint leaf = emitter_words[EMITTER_HEADER + uint(e) * EMITTER_WORDS + 2u];
			uint node = leaf / span;
			vec2 chosen = emitter_node_importance(leaf, origin, normal, radius);

			if (!(chosen.x > 0.0)) return 0.0;

			vec2 total = vec2(0.0);

			for (uint i = 0u; i < span; i++) {
				vec2 importance = emitter_node_importance(node * span + i, origin, normal, radius);

				if (importance.x > 0.0) total += importance;
			}

			vec2 path = chosen / total;

			for (; node > 1u; node >>= 1u) {
				vec2 a = emitter_node_importance(node, origin, normal, radius);
				path *= a / (a + emitter_node_importance(node ^ 1u, origin, normal, radius));
			}

			return 0.5 * (path.x + path.y);
		}

		// about what every emitter together sends to origin, from a few levels down the light tree where the boxes start to fit the emitters
		float emitter_bound(vec3 origin, vec3 normal, float radius) {
			uint first = min(16u, emitter_words[2]);
			float sum = 0.0;

			for (uint node = first; node < first * 2u; node++) {
				sum += emitter_node_importance(node, origin, normal, radius).x;
			}

			return sum;
		}

		bool emitter_candidates(uint index, uint frame, vec3 origin, vec3 normal, float radius, out int triangles[EMITTER_CANDIDATES], out float weights[EMITTER_CANDIDATES]) {
			bool found = false;

			for (int k = 0; k < EMITTER_CANDIDATES; k++) {
				vec4 u = emitter_random(index, frame, uint(k));
				uvec4 seed = pcg4d(uvec4(index, uint(k), frame, 0x27d4eb2du));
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

		float emitter_pick(uint index, uint frame, vec3 origin, vec3 normal, float radius, out int emitter) {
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

		vec3 emitter_candidate_point(uint index, uint frame, int emitter) {
			int e = int(uint(emitter) & 0x03FFFFFFu);
			return emitter_point(scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED), emitter_random(index, frame, uint(emitter) >> 26u).yz);
		}

		float emitter_pick_sample(uint index, uint frame, vec3 origin, vec3 normal, float radius, out int emitter, out vec3 point) {
			float weight = emitter_pick(index, frame, origin, normal, radius, emitter);
			point = weight > 0.0 ? emitter_candidate_point(index, frame, emitter) : origin;
			return weight;
		}
	]]
end

function emitters.GetLightGLSL()
	return [[

		vec3 emitter_light(int emitter, vec3 point, vec3 origin, vec3 normal, float weight, out vec3 dir, out float dist) {
			vec3 to_point = point - origin;
			dist = length(to_point);
			dir = to_point / max(dist, 1e-6);

			if (!(weight > 0.0)) return vec3(0.0);

			int e = int(uint(emitter) & 0x03FFFFFFu);
			scene_triangle tri = scene_hit_tri(emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED);
			ray_material material = ray_materials[tri.material];
			float receiving = normal == vec3(0.0) ? 1.0 : max(dot(normal, dir), 1e-3);
			return ray_hit_emission(tri, ray_material_albedo(material, point), point, emitter_instance(e), emitter_triangle(e) & ~EMITTER_DOUBLE_SIDED, dir) / (emitter_luminance(e, tri) * receiving) * weight;
		}

		vec3 emitter_sample_light(uint index, uint frame, vec3 origin, vec3 normal, float radius, out vec3 dir, out float dist) {
			int emitter;
			vec3 point;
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
