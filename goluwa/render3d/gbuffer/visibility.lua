local ffi = require("ffi")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local gbuffer_layout = import("goluwa/render3d/gbuffer/layout.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local model_pipeline = import("goluwa/render3d/gbuffer/model_pipeline.lua")
local shader_features = import("goluwa/render3d/gbuffer/shader_features.lua")
local pipeline_manifest = import("goluwa/render/pipeline_manifest.lua")
local shader_text = import("goluwa/render/shader_text.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local pvars = import("goluwa/cli/pvars.lua")
local visibility = {}
visibility.enabled = gbuffer_layout.visibility
pvars.StartGroup("Rendering", "Visibility buffer", {store = false})
local density = pvars.Setup2{
	key = "r_visibility_buffer_density",
	default = 0.03,
	help = "triangles per pixel above which a group of plain scene meshes is drawn through the visibility buffer (triangles of its visible instances over the pixels of their bounding spheres), below it stays classic; each cluster of a cluster lod mesh is routed the same way by its own triangles",
}
pvars.EndGroup()

function visibility.GetDensity()
	return density:Get()
end

visibility.MAX_CONTEXTS = 1023
visibility.VERTEX_INDEX_BITS = 21
-- resolve variants are feature bit sets interned to a small index, see GetBitsIndex
visibility.VARIANTS = 64
visibility.KIND_MULTI_DRAW = 0
visibility.KIND_TESSELLATION = 1
visibility.KINDS = 2
visibility.MESH_SHAPES = 4
-- the draw variant slots of scene/draw.lua (interned shape, feature bits and surface program), two sets each
visibility.MESH_VARIANTS = 256
visibility.MESH_SETS = visibility.MESH_VARIANTS * 2
-- one set per tessellation feature group (scene/tessellation.lua)
visibility.TESSELLATION_SETS = 16
visibility.TESSELLATION_SET = visibility.MESH_SETS
visibility.MAX_SETS = visibility.MESH_SETS + visibility.TESSELLATION_SETS
visibility.RING = 4

do
	local index_of_bits = {}
	local bits_of_index = {}

	function visibility.GetBitsIndex(bits)
		local index = index_of_bits[bits]

		if index then return index end

		index = #bits_of_index
		assert(index < visibility.VARIANTS, "out of visibility resolve variants")
		bits_of_index[index + 1] = bits
		index_of_bits[bits] = index
		return index
	end

	function visibility.GetIndexBits(index)
		return bits_of_index[index + 1]
	end
end

visibility.CONTEXT_GLSL = [[
	struct VisibilityContext {
		uint64_t commands;
		uint64_t batches;
		uint64_t instances;
		uint64_t prev_instances;
		uint64_t draw_groups;
		uint64_t extra0;
		uint64_t extra1;
		uint64_t extra2;
		uint64_t extra3;
		float time;
		float prev_time;
		float detail_time;
		float prev_detail_time;
		float extra_float;
		uint variant;
		uint kind;
		uint extra_uint;
	};
]]
local Context = ffi.typeof([[struct {
	uint64_t commands;
	uint64_t batches;
	uint64_t instances;
	uint64_t prev_instances;
	uint64_t draw_groups;
	uint64_t extra0;
	uint64_t extra1;
	uint64_t extra2;
	uint64_t extra3;
	float time;
	float prev_time;
	float detail_time;
	float prev_detail_time;
	float extra_float;
	uint32_t variant;
	uint32_t kind;
	uint32_t extra_uint;
}]])
local ContextPtr = ffi.typeof("$ *", Context)
local CONTEXT_SIZE = ffi.sizeof(Context)
local buffer
local records
local set_contexts
local serial = -1
local count = 0
local used_variants = {}

local function get_buffer()
	if buffer then return buffer end

	buffer = render.CreateBuffer{
		byte_size = (
				CONTEXT_SIZE * visibility.MAX_CONTEXTS + visibility.MAX_SETS * 4
			) * visibility.RING,
		buffer_usage = {"storage_buffer", "shader_device_address"},
		memory_property = {"host_visible", "host_coherent"},
		label = "visibility contexts",
	}
	local mapped = buffer:Map()
	records = ffi.cast(ContextPtr, mapped)
	set_contexts = ffi.cast(
		"uint32_t *",
		ffi.cast("uint8_t *", mapped) + CONTEXT_SIZE * visibility.MAX_CONTEXTS * visibility.RING
	)
	return buffer
end

local function get_ring()
	return render.frame_serial % visibility.RING
end

function visibility.AddContext(
	pipeline,
	commands_address,
	set,
	kind,
	extra0,
	extra1,
	extra2,
	extra_float,
	extra3,
	extra_uint
)
	get_buffer()

	if serial ~= render.frame_serial then
		serial = render.frame_serial
		count = 0
		table.clear(used_variants)
		ffi.fill(set_contexts + get_ring() * visibility.MAX_SETS, visibility.MAX_SETS * 4)
	end

	if count >= visibility.MAX_CONTEXTS then
		error(
			"more than " .. visibility.MAX_CONTEXTS .. " visibility draw contexts in one frame",
			2
		)
	end

	local record = records[get_ring() * visibility.MAX_CONTEXTS + count]
	record.commands = commands_address
	record.batches = pipeline.draw_batches_address
	record.instances = pipeline.draw_instances_address
	record.prev_instances = pipeline.draw_prev_instances_address
	record.draw_groups = pipeline.draw_groups_address or 0
	record.time = atmosphere.GetWindTime()
	record.prev_time = atmosphere.GetPreviousWindTime()
	record.detail_time = atmosphere.GetWindDetailTime()
	record.prev_detail_time = atmosphere.GetPreviousWindDetailTime()
	record.variant = visibility.GetBitsIndex(pipeline.visibility_bits)
	record.kind = kind or visibility.KIND_MULTI_DRAW
	record.extra0 = extra0 or 0
	record.extra1 = extra1 or 0
	record.extra2 = extra2 or 0
	record.extra_float = extra_float or 0
	record.extra3 = extra3 or 0
	record.extra_uint = extra_uint or 0
	used_variants[record.kind * visibility.VARIANTS + record.variant] = true
	count = count + 1

	if set then
		assert(set < visibility.MAX_SETS, "visibility set out of range")
		set_contexts[get_ring() * visibility.MAX_SETS + set] = count
	end

	pipeline.draw_context = count
	return count
end

function visibility.GetContextsAddress()
	return get_buffer():GetDeviceAddress() + get_ring() * visibility.MAX_CONTEXTS * CONTEXT_SIZE
end

function visibility.GetSetContextsAddress()
	return get_buffer():GetDeviceAddress() + CONTEXT_SIZE * visibility.MAX_CONTEXTS * visibility.RING + get_ring() * visibility.MAX_SETS * 4
end

do
	local STORAGE_FORMATS = {
		r8g8b8a8_unorm = "rgba8",
		r16g16b16a16_unorm = "rgba16",
		r16g16_unorm = "rg16",
		b10g11r11_ufloat_pack32 = "r11f_g11f_b10f",
		r16g16b16a16_sfloat = "rgba16f",
	}
	local QUADS_PER_GROUP = 16
	local ANIMATE_LOCAL_SIZE = 64
	local VARIANTS = visibility.VARIANTS
	local BINS = VARIANTS * 2 * visibility.KINDS
	local MATERIAL_BINS = 256
	local SCAN_THREADS = 1024
	local SCAN_COUNTERS = BINS * MATERIAL_BINS / SCAN_THREADS
	local SCAN_THREADS_PER_BIN = MATERIAL_BINS / SCAN_COUNTERS
	local OFFSET_BYTES = 36
	local HEADER_WORDS = BINS * MATERIAL_BINS * 2 + BINS * 5 + 4
	local HEADER_BYTES = HEADER_WORDS * 4
	local ARGS_OFFSET = (BINS * MATERIAL_BINS * 2 + BINS * 2) * 4
	local ANIMATE_ARGS_OFFSET = ARGS_OFFSET + BINS * 12
	local JOBS_HEADER = string.format(
		[[
		struct VisibilityJobs_t { uint counts[%d]; uint cursors[%d]; uint totals[%d]; uint bases[%d]; uint args[%d]; uint animate[4]; uint2 jobs[]; }; typealias VisibilityJobs = Ptr<VisibilityJobs_t>;
	]],
		BINS * MATERIAL_BINS,
		BINS * MATERIAL_BINS,
		BINS,
		BINS,
		BINS * 3
	)
	local kinds = {}

	local function build_job_glsl(kind)
		local info = kinds[kind]
		return string.format(
			[[
			struct VisibilityContexts_t { VisibilityContext c[]; }; typealias VisibilityContexts = Ptr<VisibilityContexts_t>;
			struct VisibilityOffsets_t { uint v[]; }; typealias VisibilityOffsets = Ptr<VisibilityOffsets_t>;

			uint4 visibility_job_id(uint2 job) {
				uint first = uint(firstbitlow(job.y));
				return visibility_ids[int2(job.x & 0xFFFFu, job.x >> 16u) * 2 + int2(first & 1u, first >> 1u)];
			}

			void visibility_prepare(uint4 id, uint vertex) {
				VisibilityContext context = VisibilityContexts(compute.contexts).c[(id.x & 1023u) - 1u];
				gbuffer_draw.batches = context.batches;
				gbuffer_draw.instances = context.instances;
				gbuffer_draw.prev_instances = context.prev_instances;
				gbuffer_draw.draw_groups = context.draw_groups;
				gbuffer_draw.time = context.time;
				gbuffer_draw.prev_time = context.prev_time;
				gbuffer_draw.detail_time = context.detail_time;
				gbuffer_draw.prev_detail_time = context.prev_detail_time;
				gbuffer_draw.context = int(id.x & 1023u);
				%s
				visibility_instance_index = int(id.y);
				visibility_draw_id = int(id.x >> 10u);
				%s
			}
		]],
			info.indexed and
				"visibility_vertex_index = int(uint(packUint2x32(id.zw) >> (vertex * 21u)) & 0x1FFFFFu);" or
				"visibility_vertex_index = int(id.z * 3u + vertex);",
			info.prepare or ""
		)
	end

	local camera
	local classify
	local bins
	local animate
	local resolves = {}
	local jobs
	local offsets
	local jobs_pixels = 0
	local jobs_address
	local offsets_address
	local RESOLVE_RING = 64
	local resolve_count = 0
	local classify_mode = 0
	local resolve_bin = 0

	local function strip_locations(code)
		return (
			code:gsub("layout%(location = %d+%) nointerpolation out ", "static "):gsub("layout%(location = %d+%) nointerpolation in ", "static ")
		)
	end

	local function build_vertex_glsl(vertex, defines, kind)
		local lines = {
			defines,
			visibility.CONTEXT_GLSL,
			kinds[kind].declarations or
			"",
			[[
			struct VisibilityDraw {
				uint64_t batches;
				uint64_t instances;
				uint64_t prev_instances;
				uint64_t draw_groups;
				float time;
				float prev_time;
				float detail_time;
				float prev_detail_time;
				int context;
			};
			static VisibilityDraw gbuffer_draw;
			static int visibility_vertex_index;
			static int visibility_instance_index;
			static int visibility_draw_id;
			static float4 visibility_clip;
			static float3 visibility_offset;
			static float3 visibility_previous_offset;
			]],
		}

		for _, output in ipairs(vertex.Outputs) do
			table.insert(
				lines,
				string.format(
					"static %s out_%s;\nstatic %s in_%s;",
					glsl_meta.slang_type(output[2]),
					output[1],
					glsl_meta.slang_type(output[2]),
					output[1]
				)
			)
		end

		local vertex_shader = shader_text.Replace(vertex.Shader, "void main()", "void main%(%)", "void visibility_vertex_main()")
		vertex_shader = shader_text.ReplaceWord(vertex_shader, "vertex_id", "visibility_vertex_index")
		vertex_shader = shader_text.ReplaceWord(vertex_shader, "instance_id", "visibility_instance_index")
		vertex_shader = shader_text.ReplaceWord(vertex_shader, "draw_id", "visibility_draw_id")
		vertex_shader = shader_text.ReplaceWord(vertex_shader, "clip_position", "visibility_clip")
		table.insert(lines, strip_locations(vertex.CustomDeclarations) .. "\n" .. vertex_shader)
		table.insert(lines, JOBS_HEADER .. build_job_glsl(kind))
		return table.concat(lines, "\n")
	end

	local function build_resolve_shader(bin)
		local kind = math.floor(bin / (VARIANTS * 2))
		local animated = math.floor(bin / VARIANTS) % 2 == 1
		local pass = kinds[kind].build(visibility.GetIndexBits(bin % VARIANTS))
		local vertex = pass.Vertex
		local fragment = pass.Fragment
		local record_glsl = model_pipeline.BuildPBRBatchRecordGlsl()
		local fragment_declarations, replaced = fragment.CustomDeclarations:gsub(record_glsl:gsub("%p", "%%%0"), "", 1)
		assert(
			replaced == 1,
			"the fragment declarations no longer contain the batch record glsl"
		)
		local lines = {
			-- compute stages sample the top mip, but this one has quad derivatives, so it takes the implicit level like a fragment shader
			"#undef sample_texture\n#define sample_texture(s, uv) (s).Sample(uv)\n#define sample_texture_bias(s, uv, bias) (s).SampleBias(uv, bias)",
			build_vertex_glsl(
				vertex,
				animated and
					kinds[kind].second_bin_defines or
					"#define VERTEX_ANIMATION_STATIC",
				kind
			),
			"static float4 visibility_frag_coord;\nstatic bool visibility_front_facing;\n#define PBR_BACK_FACE visibility_front_facing",
		}
		local vertex_fields = {"float4 clip;"}
		local store = {"\t\t\tv.clip = visibility_clip;"}
		local interpolate = {}

		for _, output in ipairs(vertex.Outputs) do
			local name, type = output[1], output[2]
			table.insert(vertex_fields, string.format("%s %s;", glsl_meta.slang_type(type), name))
			table.insert(store, string.format("\t\t\tv.%s = out_%s;", name, name))
			table.insert(
				interpolate,
				string.format("\tin_%s = v0.%s * b.x + v1.%s * b.y + v2.%s * b.z;", name, name, name, name)
			)
		end

		for _, name in ipairs({"batch", "instance", "triangle"}) do
			table.insert(vertex_fields, "uint " .. name .. ";")
			table.insert(store, string.format("\t\t\tv.%s = out_%s;", name, name))
			table.insert(interpolate, string.format("\tin_%s = v0.%s;", name, name))
		end

		table.insert(
			lines,
			"struct VisibilityVertex {\n" .. table.concat(vertex_fields, "\n") .. "\n};"
		)
		local stores = {}

		for i, target in ipairs(gbuffer_layout.targets) do
			table.insert(lines, string.format("static float4 out_%d = float4(0.0);", i - 1))

			for _, channel in ipairs(target.channels) do
				local name, swizzle = channel[1], channel[2]
				table.insert(
					lines,
					string.format(
						"void set_%s(%s val) { out_%d.%s = val; }",
						name,
						#swizzle == 1 and "float" or "float" .. #swizzle,
						i - 1,
						swizzle
					)
				)
			end

			table.insert(
				stores,
				string.format("\t\tvisibility_target_%d[pixel] = out_%d;", i - 1, i - 1)
			)
		end

		table.insert(lines, "void set_visibility(uint4 val) {}")
		table.insert(
			lines,
			"#undef model\n#undef terrain_model\n" .. strip_locations(fragment_declarations)
		)
		local fragment_shader = shader_text.Replace(fragment.Shader, "void main()", "void main%(%)", "void visibility_fragment_main()")
		fragment_shader = shader_text.ReplaceWord(fragment_shader, "frag_position", "visibility_frag_coord")
		fragment_shader = shader_text.ReplaceWord(fragment_shader, "front_facing", "visibility_front_facing")
		fragment_shader = shader_text.Replace(fragment_shader, "discard", "discard%s*;", "{}")
		fragment_shader = fragment_shader:gsub("#define LEAVE_AFTER_DISCARD", "")
		table.insert(lines, fragment_shader)

		if animated and kinds[kind].merge_second_bin then
			local stores_by_vertex = {}

			for k = 0, 2 do
				local lines_k = {}

				for _, line in ipairs(store) do
					table.insert(lines_k, (line:gsub("v%.", "v" .. k .. ".")))
				end

				table.insert(
					stores_by_vertex,
					string.format(
						"\t\t\t\tvisibility_prepare(id, %du);\n\t\t\t\tvisibility_vertex_main();\n%s",
						k,
						table.concat(lines_k, "\n")
					)
				)
			end

			table.insert(
				lines,
				string.format(
					[[
			float visibility_cross(float2 a, float2 b) {
				return a.x * b.y - a.y * b.x;
			}

			[DerivativeGroupQuad]
			void main() {
				uint quad = (workgroup_thread_id.y >> 1u) * 4u + (workgroup_thread_id.x >> 1u);
				uint lane = (workgroup_thread_id.x & 1u) | ((workgroup_thread_id.y & 1u) << 1u);
				uint job_index = workgroup_id.x * %du + quad;
				VisibilityJobs jobs = VisibilityJobs(compute.jobs);

				if (job_index >= jobs.totals[compute.bin]) return;

				uint2 job = jobs.jobs[jobs.bases[compute.bin] + job_index];
				int2 pixel = int2(job.x & 0xFFFFu, job.x >> 16u) * 2 + int2(lane & 1u, lane >> 1u);
				uint4 id = ((job.y >> lane) & 1u) != 0u ? visibility_ids[pixel] : visibility_job_id(job);
				VisibilityVertex v0;
				VisibilityVertex v1;
				VisibilityVertex v2;
%s
				float2 ndc = (float2(pixel) + 0.5) / gbuffer_data.render_size.xy * 2.0 - 1.0;
				float2 a0 = v0.clip.xy - ndc * v0.clip.w;
				float2 a1 = v1.clip.xy - ndc * v1.clip.w;
				float2 a2 = v2.clip.xy - ndc * v2.clip.w;
				float3 b = float3(visibility_cross(a1, a2), visibility_cross(a2, a0), visibility_cross(a0, a1));
				b /= b.x + b.y + b.z;
%s
				visibility_frag_coord = float4(float2(pixel) + 0.5, 0.0, 1.0);
				visibility_front_facing = dot(v0.clip.xyw, cross(v1.clip.xyw, v2.clip.xyw)) %s 0.0;
				]] .. (
							kinds[kind].before_fragment or
							""
						) .. [[
				visibility_fragment_main();

				if (((job.y >> lane) & 1u) != 0u) {
%s
				}
			}
		]],
					QUADS_PER_GROUP,
					table.concat(stores_by_vertex, "\n"),
					table.concat(interpolate, "\n"),
					camera.front_face == "counter_clockwise" and "<" or ">",
					table.concat(stores, "\n")
				)
			)
			return table.concat(lines, "\n")
		end

		table.insert(
			lines,
			string.format(
				[[
			groupshared VisibilityVertex visibility_vertices[%d];

			float visibility_cross(float2 a, float2 b) {
				return a.x * b.y - a.y * b.x;
			}

			[DerivativeGroupQuad]
			void main() {
				uint quad = (workgroup_thread_id.y >> 1u) * 4u + (workgroup_thread_id.x >> 1u);
				uint lane = (workgroup_thread_id.x & 1u) | ((workgroup_thread_id.y & 1u) << 1u);
				uint job_index = workgroup_id.x * %du + quad;
				VisibilityJobs jobs = VisibilityJobs(compute.jobs);
				bool job_active = job_index < jobs.totals[compute.bin];
				uint job_slot = jobs.bases[compute.bin] + job_index;
				uint2 job = job_active ? jobs.jobs[job_slot] : uint2(0u, 1u);
				int2 pixel = int2(job.x & 0xFFFFu, job.x >> 16u) * 2 + int2(lane & 1u, lane >> 1u);

				if (job_active) {
					visibility_prepare(visibility_job_id(job), min(lane, 2u));

					if (lane < 3u) {
						%s
						visibility_vertex_main();
						VisibilityVertex v;
%s
						visibility_vertices[quad * 3u + lane] = v;
					}
				}

				GroupMemoryBarrierWithGroupSync();

				if (!job_active) return;

				VisibilityVertex v0 = visibility_vertices[quad * 3u];
				VisibilityVertex v1 = visibility_vertices[quad * 3u + 1u];
				VisibilityVertex v2 = visibility_vertices[quad * 3u + 2u];
				float2 ndc = (float2(pixel) + 0.5) / gbuffer_data.render_size.xy * 2.0 - 1.0;
				float2 a0 = v0.clip.xy - ndc * v0.clip.w;
				float2 a1 = v1.clip.xy - ndc * v1.clip.w;
				float2 a2 = v2.clip.xy - ndc * v2.clip.w;
				float3 b = float3(visibility_cross(a1, a2), visibility_cross(a2, a0), visibility_cross(a0, a1));
				b /= b.x + b.y + b.z;
%s
				visibility_frag_coord = float4(float2(pixel) + 0.5, 0.0, 1.0);
				visibility_front_facing = dot(v0.clip.xyw, cross(v1.clip.xyw, v2.clip.xyw)) %s 0.0;
				]] .. (
						kinds[kind].before_fragment or
						""
					) .. [[
				visibility_fragment_main();

				if (((job.y >> lane) & 1u) != 0u) {
%s
				}
			}
		]],
				QUADS_PER_GROUP * 3,
				QUADS_PER_GROUP,
				animated and
					kind == visibility.KIND_MULTI_DRAW and
					string.format(
						[[
						uint offset = ((job_slot - jobs.bases[%d]) * 3u + lane) * 3u;
						VisibilityOffsets offsets = VisibilityOffsets(compute.offsets);
						float2 a = unpackHalf2x16ToFloat(offsets.v[offset]);
						float2 b = unpackHalf2x16ToFloat(offsets.v[offset + 1u]);
						float2 c = unpackHalf2x16ToFloat(offsets.v[offset + 2u]);
						visibility_offset = float3(a, b.x);
						visibility_previous_offset = float3(b.y, c);
						]],
						VARIANTS
					) or
					"",
				table.concat(store, "\n"),
				table.concat(interpolate, "\n"),
				camera.front_face == "counter_clockwise" and "<" or ">",
				table.concat(stores, "\n")
			)
		)
		return table.concat(lines, "\n")
	end

	visibility.BuildResolveShader = build_resolve_shader

	local function get_storage_images(targets)
		local images = {
			{
				Name = "visibility_ids",
				Format = "rgba32ui",
				Access = "readonly",
				Type = "uimage2D",
			},
		}

		for i = 1, targets do
			local format = gbuffer_layout.targets[i].format
			images[#images + 1] = {
				Name = "visibility_target_" .. (i - 1),
				Format = assert(STORAGE_FORMATS[format], "no storage format for gbuffer target " .. format),
				Access = "writeonly",
			}
		end

		return images
	end

	local function get_descriptor_count()
		return RESOLVE_RING * 3
	end

	local job_block = {
		{"jobs", "uint64_t"},
		{"contexts", "uint64_t"},
		{"offsets", "uint64_t"},
		{"bin", "int"},
		{"mode", "int"},
	}

	local function write_job_block(self, block)
		block.jobs = jobs_address
		block.contexts = visibility.GetContextsAddress()
		block.offsets = offsets_address
		block.bin = resolve_bin
		block.mode = classify_mode
	end

	local function get_job_pipelines()
		if classify then return classify, bins, animate end

		local second_bin_classify = {}
		local classify_declarations = {}

		for kind, info in pairs(kinds) do
			if info.classify then
				table.insert(
					second_bin_classify,
					string.format("if (context.kind == %du) {\n%s\n}", kind, info.classify)
				)
			end

			if info.classify_declarations then
				table.insert(classify_declarations, info.classify_declarations)
			end
		end

		second_bin_classify = table.concat(second_bin_classify, "\n")
		local merge_kinds = {"false"}

		for kind, info in pairs(kinds) do
			if info.merge_second_bin then
				table.insert(merge_kinds, string.format("context.kind == %du", kind))
			end
		end

		merge_kinds = table.concat(merge_kinds, " || ")
		classify = EasyPipelineCompute.New{
			Name = "visibility_classify",
			DescriptorSetCount = get_descriptor_count(),
			StorageImages = get_storage_images(0),
			Block = job_block,
			Write = write_job_block,
			Shader = JOBS_HEADER .. visibility.CONTEXT_GLSL .. model_pipeline.BuildPBRBatchRecordGlsl() .. table.concat(classify_declarations, "\n") .. string.format(
					[[
				struct VisibilityContexts_t { VisibilityContext c[]; }; typealias VisibilityContexts = Ptr<VisibilityContexts_t>;
				struct VisibilityDrawGroups_t { uint g[]; }; typealias VisibilityDrawGroups = Ptr<VisibilityDrawGroups_t>;

				void main() {
					int2 quad = int2(thread_id.xy);
					int2 size = image_size(visibility_ids);

					if (any((quad * 2 >= size))) return;

					uint4 ids[4];

					for (int i = 0; i < 4; i++) {
						int2 p = quad * 2 + int2(i & 1, i >> 1);
						ids[i] = all((p < size)) ? visibility_ids[p] : uint4(0u);
					}

					VisibilityJobs jobs = VisibilityJobs(compute.jobs);
					VisibilityContexts contexts = VisibilityContexts(compute.contexts);
					uint used = 0u;

					for (int i = 0; i < 4; i++) {
						if (ids[i].x == 0u || (used & (1u << i)) != 0u) continue;

						VisibilityContext context = contexts.c[(ids[i].x & 1023u) - 1u];
						uint material = ids[i].y >> 6u;
						bool animated = false;

						if (context.kind == 0u) {
							material = context.draw_groups != 0ul ? VisibilityDrawGroups(context.draw_groups).g[ids[i].x >> 10u] : ids[i].x >> 10u;
							PBRBatch_vertex_animation animation = PBRBatchData(context.batches).b[material].m_vertex_animation;
							animated = animation.MainBending > 0.0 || (animation.DetailBending != 0 && animation.BendSpeed > 0.0) || animation.PushBending > 0.0;
						}
						]] .. second_bin_classify .. [[

						bool merge = animated && (]] .. merge_kinds .. [[);
						uint mask = 0u;

						for (int j = i; j < 4; j++) {
							if (merge ? all((ids[j].xy == ids[i].xy)) : all((ids[j] == ids[i]))) mask |= 1u << j;
						}

						used |= mask;

						uint bin = ((context.kind * 2u + (animated ? 1u : 0u)) * %du + context.variant) * %du + ((material * 2654435761u) ^ ((ids[i].x & 1023u) * 40503u)) %% %du;

						if (compute.mode == 0) {
							atomic_add(jobs.counts[bin], 1u);
						} else {
							uint index = atomic_add(jobs.cursors[bin], 1u);
							jobs.jobs[index] = uint2(uint(quad.x) | (uint(quad.y) << 16u), mask);
						}
					}
				}
			]],
					VARIANTS,
					MATERIAL_BINS,
					MATERIAL_BINS
				),
		}
		bins = EasyPipelineCompute.New{
			Name = "visibility_bins",
			LocalSize = {x = SCAN_THREADS, y = 1, z = 1},
			Block = job_block,
			Write = write_job_block,
			Shader = JOBS_HEADER .. string.format(
					[[
				groupshared uint partial[%d];

				uint scan_start(uint thread) {
					return thread == 0u ? 0u : partial[thread - 1u];
				}

				void main() {
					VisibilityJobs jobs = VisibilityJobs(compute.jobs);
					uint thread = workgroup_thread_id.x;
					uint first = thread * %du;
					uint sum = 0u;

					for (uint i = 0u; i < %du; i++) {
						sum += jobs.counts[first + i];
					}

					partial[thread] = sum;
					GroupMemoryBarrierWithGroupSync();

					for (uint offset = 1u; offset < %du; offset <<= 1u) {
						uint value = thread >= offset ? partial[thread - offset] : 0u;
						GroupMemoryBarrierWithGroupSync();
						partial[thread] += value;
						GroupMemoryBarrierWithGroupSync();
					}

					uint base = scan_start(thread);

					for (uint i = 0u; i < %du; i++) {
						jobs.cursors[first + i] = base;
						base += jobs.counts[first + i];
					}

					if (thread %% %du == 0u) {
						uint bin = thread / %du;
						uint start = scan_start(thread);
						uint total = partial[thread + %du] - start;
						jobs.totals[bin] = total;
						jobs.bases[bin] = start;
						jobs.args[bin * 3u] = (total + %du) / %du;
						jobs.args[bin * 3u + 1u] = 1u;
						jobs.args[bin * 3u + 2u] = 1u;
					}

					if (thread == 0u) {
						uint animated = scan_start(%du) - scan_start(%du);
						jobs.animate[0] = (animated * 3u + %du) / %du;
						jobs.animate[1] = 1u;
						jobs.animate[2] = 1u;
						jobs.animate[3] = animated;
					}
				}
			]],
					SCAN_THREADS,
					SCAN_COUNTERS,
					SCAN_COUNTERS,
					SCAN_THREADS,
					SCAN_COUNTERS,
					SCAN_THREADS_PER_BIN,
					SCAN_THREADS_PER_BIN,
					SCAN_THREADS_PER_BIN - 1,
					QUADS_PER_GROUP - 1,
					QUADS_PER_GROUP,
					VARIANTS * 2 * SCAN_THREADS_PER_BIN,
					VARIANTS * SCAN_THREADS_PER_BIN,
					ANIMATE_LOCAL_SIZE - 1,
					ANIMATE_LOCAL_SIZE
				),
		}
		animate = EasyPipelineCompute.New{
			Name = "visibility_animate",
			DescriptorSetCount = get_descriptor_count(),
			LocalSize = {x = ANIMATE_LOCAL_SIZE, y = 1, z = 1},
			StorageImages = get_storage_images(0),
			UniformBuffers = {camera.block},
			Block = job_block,
			Write = write_job_block,
			Shader = build_vertex_glsl(
					kinds[visibility.KIND_MULTI_DRAW].build(0).Vertex,
					"#define VERTEX_ANIMATION_RECORD visibility_offset\n#define VERTEX_ANIMATION_PREVIOUS_RECORD visibility_previous_offset",
					visibility.KIND_MULTI_DRAW
				) .. string.format(
					[[
				void main() {
					uint job_index = thread_id.x / 3u;
					uint vertex = thread_id.x %% 3u;
					VisibilityJobs jobs = VisibilityJobs(compute.jobs);

					if (job_index >= jobs.animate[3]) return;

					visibility_offset = float3(0.0);
					visibility_previous_offset = float3(0.0);
					visibility_prepare(visibility_job_id(jobs.jobs[jobs.bases[%d] + job_index]), vertex);
					visibility_vertex_main();
					uint offset = (job_index * 3u + vertex) * 3u;
					VisibilityOffsets offsets = VisibilityOffsets(compute.offsets);
					offsets.v[offset] = packHalf2x16(visibility_offset.xy);
					offsets.v[offset + 1u] = packHalf2x16(float2(visibility_offset.z, visibility_previous_offset.x));
					offsets.v[offset + 2u] = packHalf2x16(visibility_previous_offset.yz);
				}
			]],
					VARIANTS
				),
		}
		return classify, bins, animate
	end

	local KIND_NAMES = {
		[visibility.KIND_MULTI_DRAW] = "multi_draw",
		[visibility.KIND_TESSELLATION] = "tessellation",
	}

	local function get_resolve_name(bin)
		local kind = math.floor(bin / (VARIANTS * 2))
		local features = shader_features.GetName(visibility.GetIndexBits(bin % VARIANTS))
		local animated = math.floor(bin / VARIANTS) % 2 == 1
		return string.format(
			"visibility_resolve[%s%s%s]",
			KIND_NAMES[kind],
			features ~= "" and "," .. features or "",
			animated and ",animated" or ""
		)
	end

	local function get_resolve_pipeline(bin)
		if resolves[bin] then return resolves[bin] end

		local name = get_resolve_name(bin)
		pipeline_manifest.SetRecipe(
			name,
			{
				kind = "visibility_resolve",
				resolve_kind = math.floor(bin / (VARIANTS * 2)),
				features = shader_features.GetName(visibility.GetIndexBits(bin % VARIANTS)),
				animated = math.floor(bin / VARIANTS) % 2 == 1,
			}
		)
		resolves[bin] = EasyPipelineCompute.New{
			Name = name,
			DescriptorSetCount = get_descriptor_count(),
			StorageImages = get_storage_images(#gbuffer_layout.targets),
			UniformBuffers = {camera.block},
			Block = job_block,
			Write = write_job_block,
			Shader = build_resolve_shader(bin),
		}
		return resolves[bin]
	end

	pipeline_registry.RegisterRecipeKind("visibility_resolve", function(recipe)
		local bits = shader_features.GetBits(recipe.features)
		local info = kinds[recipe.resolve_kind]

		if not bits or not info or recipe.animated and not info.second_bin_defines then
			return nil
		end

		local bin = recipe.resolve_kind * VARIANTS * 2 + (
				recipe.animated and
				VARIANTS or
				0
			) + visibility.GetBitsIndex(bits)
		return function()
			return get_resolve_pipeline(bin)
		end, false
	end)

	function visibility.IsResolveReady(kind, bits)
		bits = visibility.GetBitsIndex(bits)

		for bin = kind * VARIANTS * 2 + bits, kind * VARIANTS * 2 + (kinds[kind].second_bin_defines and VARIANTS or 0) + bits, VARIANTS do
			local pipeline = resolves[bin] or render3d.BuildInShare(get_resolve_pipeline, bin)

			if not pipeline or not render3d.IsPipelineReady(pipeline) then return false end
		end

		return true
	end

	function visibility.SetCamera(block, front_face)
		camera = {block = block, front_face = front_face}
	end

	function visibility.SetKind(kind, info)
		kinds[kind] = info
	end

	local function barrier(cmd, buffer, src_stage, dst_stage, src_access, dst_access)
		cmd:PipelineBarrier{
			srcStage = src_stage,
			dstStage = dst_stage,
			bufferBarriers = {
				{
					buffer = buffer,
					size = buffer.size,
					srcAccessMask = src_access,
					dstAccessMask = dst_access,
				},
			},
		}
	end

	function visibility.Resolve(cmd, framebuffer)
		if serial ~= render.frame_serial or count == 0 then return end

		local classify, bins, animate = get_job_pipelines()
		local ids = framebuffer:GetAttachment(gbuffer_layout.attachment_index.visibility)
		local width, height = ids:GetWidth(), ids:GetHeight()

		if not jobs or jobs_pixels < width * height then
			if jobs then
				jobs:Remove()
				offsets:Remove()
			end

			jobs_pixels = width * height
			jobs = render.CreateBuffer{
				byte_size = HEADER_BYTES + 8 * jobs_pixels,
				buffer_usage = {"storage_buffer", "shader_device_address", "indirect_buffer", "transfer_dst"},
				memory_property = {"device_local"},
				label = "visibility jobs",
			}
			offsets = render.CreateBuffer{
				byte_size = OFFSET_BYTES * jobs_pixels,
				buffer_usage = {"storage_buffer", "shader_device_address"},
				memory_property = {"device_local"},
				label = "visibility animation offsets",
			}
			jobs_address = jobs:GetDeviceAddress()
			offsets_address = offsets:GetDeviceAddress()
		end

		local slot = (resolve_count % RESOLVE_RING) * 3 + 1
		resolve_count = resolve_count + 1
		gpu_timing.BeginScope(cmd, "visibility_classify")
		barrier(cmd, jobs, "compute", "transfer", "shader_read", "transfer_write")
		cmd:FillBuffer(jobs, 0, HEADER_BYTES, 0)
		barrier(cmd, jobs, "transfer", "compute", "transfer_write", "shader_read")
		classify:BindStorageImage(cmd, slot, "visibility_ids", ids)
		classify_mode = 0
		classify:DispatchForSize(cmd, math.ceil(width / 2), math.ceil(height / 2), 1, slot)
		barrier(cmd, jobs, "compute", "compute", "shader_write", "shader_read")
		bins:Dispatch(cmd, 1, 1, 1)
		barrier(cmd, jobs, "compute", "compute", "shader_write", "shader_read")
		classify_mode = 1
		classify:DispatchForSize(cmd, math.ceil(width / 2), math.ceil(height / 2), 1, slot)
		barrier(
			cmd,
			jobs,
			"compute",
			{"compute", "draw_indirect"},
			"shader_write",
			{"shader_read", "indirect_command_read"}
		)
		gpu_timing.EndScope(cmd, "visibility_classify")
		gpu_timing.BeginScope(cmd, "visibility_animate")
		animate:BindStorageImage(cmd, slot + 1, "visibility_ids", ids)
		animate:DispatchIndirect(cmd, jobs, ANIMATE_ARGS_OFFSET, slot + 1)
		barrier(cmd, offsets, "compute", "compute", "shader_write", "shader_read")
		gpu_timing.EndScope(cmd, "visibility_animate")
		gpu_timing.BeginScope(cmd, "visibility_resolve")

		for key in pairs(used_variants) do
			local kind, index = math.floor(key / VARIANTS), key % VARIANTS

			for bin = kind * VARIANTS * 2 + index, kind * VARIANTS * 2 + (kinds[kind].second_bin_defines and VARIANTS or 0) + index, VARIANTS do
				local resolve = get_resolve_pipeline(bin)
				resolve:BindStorageImage(cmd, slot + 2, "visibility_ids", ids)

				for i = 1, #gbuffer_layout.targets do
					resolve:BindStorageImage(cmd, slot + 2, "visibility_target_" .. (i - 1), framebuffer:GetAttachment(i))
				end

				resolve_bin = bin
				resolve:DispatchIndirect(cmd, jobs, ARGS_OFFSET + bin * 12, slot + 2)
			end
		end

		for i = 1, #gbuffer_layout.targets do
			render.TransitionResourceFrom(
				framebuffer:GetAttachment(i),
				"shader_read_only_optimal",
				{
					cmd = cmd,
					srcStage = "compute",
					srcAccess = "shader_write",
					dstStage = "all_commands",
					dstAccess = "shader_read",
				}
			)
		end

		gpu_timing.EndScope(cmd, "visibility_resolve")
	end
end

return visibility
