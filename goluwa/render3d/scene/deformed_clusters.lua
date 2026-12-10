local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local pvars = import("goluwa/cli/pvars.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local cluster_rt = import("goluwa/render3d/scene/cluster_rt.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local vk = vulkan.vk
local deformed_clusters = {}
pvars.StartGroup("Rendering", "Ray traced scene", {store = false})
local enabled = pvars.Setup2{
	key = "r_rt_deform_clusters",
	default = false,
	help = "deformed copies are rebuilt every frame as cluster acceleration structures, with their arguments written on the gpu, so the cpu cost does not grow with the number of copies. off, or without VK_NV_cluster_acceleration_structure, every copy is a bottom level structure refit from the cpu",
}
pvars.EndGroup()
local LOCAL_SIZE = 64
local ROW = 65535
-- frames in flight still trace the bottom levels and clusters of earlier frames, so each frame builds into its own slot
local RING = 3
local BUILD_PREFER_FAST_TRACE = 4
local BUILD_ALLOW_CLUSTER_OPACITY_MICROMAPS = 0x1000
local uint32_ptr = ffi.typeof("uint32_t *")
local uint8_ptr = ffi.typeof("uint8_t *")
local TemplateArgs = ffi.typeof(
	"struct { $ cluster; uint64_t instantiation_bounding_box_limit; }",
	cluster_rt.TriangleClusterArgs
)
local TemplateArgsPtr = ffi.typeof("$ *", TemplateArgs)
local TEMPLATE_ARGS_BYTES = ffi.sizeof(TemplateArgs)
local INSTANTIATE_ARGS_BYTES = 32
local BUILD_INPUT = {
	"storage_buffer",
	"shader_device_address",
	"acceleration_structure_build_input_read_only_khr",
}

function deformed_clusters.IsEnabled()
	return enabled:Get() and render.GetDevice().cluster_acceleration_structure_supported
end

local function create_buffer(byte_size, usage, label, memory_property)
	return render.CreateBuffer{
		byte_size = math.max(byte_size, 16),
		buffer_usage = usage,
		memory_property = memory_property or {"device_local"},
		label = label,
	}
end

local fetch = {source = 0, destination = 0, count = 0, wide = 0}
local fetch_pipeline
local fetch_pipeline_entry = pipeline_registry.Register{
	Name = "deformed_clusters_indices",
	Group = "scene",
	Create = function()
		return EasyPipelineCompute.New{
			Name = "deformed_clusters_indices",
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			Block = {
				{"source", "uint64_t"},
				{"destination", "uint64_t"},
				{"count", "int"},
				{"wide", "int"},
			},
			Write = function(self, block)
				block.source = fetch.source
				block.destination = fetch.destination
				block.count = fetch.count
				block.wide = fetch.wide
				return block
			end,
			Shader = [[
			struct FetchSource_t { uint i[]; }; typealias FetchSource = Ptr<FetchSource_t>;
			struct FetchDestination_t { uint i[]; }; typealias FetchDestination = Ptr<FetchDestination_t>;

			void main() {
				uint k = workgroup_id.y * ]] .. ROW * LOCAL_SIZE .. [[u + thread_id.x;

				if (k >= uint(compute.count)) return;

				FetchSource source = FetchSource(compute.source);
				uint index;

				if (compute.wide != 0) {
					index = source.i[k];
				} else {
					uint word = source.i[k >> 1u];
					index = (k & 1u) != 0u ? word >> 16u : word & 0xFFFFu;
				}

				FetchDestination(compute.destination).i[k] = index;
			}
		]],
		}
	end,
}

local function get_fetch_pipeline()
	fetch_pipeline = fetch_pipeline or fetch_pipeline_entry:Create()
	return fetch_pipeline
end

local function get_blas_size(cluster_count)
	local commands = cluster_rt.NewCommands(cluster_rt.OP_BUILD_CLUSTERS_BOTTOM_LEVEL, 1, cluster_rt.MODE_EXPLICIT_DESTINATIONS)
	local bottom = cluster_rt.BottomLevelInput()
	bottom[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_CLUSTERS_BOTTOM_LEVEL_INPUT_NV
	bottom[0].maxTotalClusterCount = cluster_count
	bottom[0].maxClusterCountPerAccelerationStructure = cluster_count
	commands[0].input.opInput.pClustersBottomLevel = bottom
	return (cluster_rt.GetBuildSizes(commands[0].input))
end

-- clusters are runs of consecutive triangles so that a hit's cluster id (its first triangle) plus its primitive is the mesh triangle
local function clusterize(mesh, indices)
	local props = cluster_rt.GetProperties()
	local max_vertices = math.min(props.maxVerticesPerCluster, 256)
	local max_triangles = math.min(props.maxTrianglesPerCluster, 511)
	local triangles = mesh.triangle_count
	local entries = ffi.new("uint32_t[?]", triangles * 4)
	local remap = ffi.new("uint32_t[?]", triangles * 3)
	local local_indices = ffi.new("uint8_t[?]", triangles * 3)
	local stamps = ffi.new("int32_t[?]", mesh.vertex_count)
	local slots = ffi.new("uint8_t[?]", mesh.vertex_count)
	local count, vertex_total, first, vertex_count, stamp = 0, 0, 0, 0, 1
	local max_cluster_vertices, max_cluster_triangles = 0, 0

	for t = 0, triangles do
		local new = 0

		if t < triangles then
			for k = 0, 2 do
				if stamps[indices[t * 3 + k]] ~= stamp then new = new + 1 end
			end
		end

		local run = t - first

		if
			run > 0 and
			(
				t == triangles or
				vertex_count + new > max_vertices or
				run >= max_triangles
			)
		then
			entries[count * 4] = first
			entries[count * 4 + 1] = run
			entries[count * 4 + 2] = vertex_count
			entries[count * 4 + 3] = vertex_total
			vertex_total = vertex_total + vertex_count
			max_cluster_vertices = math.max(max_cluster_vertices, vertex_count)
			max_cluster_triangles = math.max(max_cluster_triangles, run)
			count = count + 1
			first, vertex_count = t, 0
			stamp = stamp + 1
		end

		if t < triangles then
			for k = 0, 2 do
				local index = indices[t * 3 + k]

				if stamps[index] ~= stamp then
					stamps[index] = stamp
					slots[index] = vertex_count
					remap[vertex_total + vertex_count] = index
					vertex_count = vertex_count + 1
				end

				local_indices[t * 3 + k] = slots[index]
			end
		end
	end

	local remap_offset = count * 16
	local triangle_ids_offset = remap_offset + vertex_total * 4
	local indices_offset = triangle_ids_offset + triangles * 4
	local buffer = create_buffer(
		indices_offset + triangles * 3,
		{
			"storage_buffer",
			"shader_device_address",
			"acceleration_structure_build_input_read_only_khr",
		},
		"deformed_clusters_mesh",
		{"host_visible", "host_coherent"}
	)
	local mapped = ffi.cast(uint8_ptr, buffer:Map())
	ffi.copy(mapped, entries, count * 16)
	ffi.copy(mapped + remap_offset, remap, vertex_total * 4)
	local triangle_ids = ffi.cast(uint32_ptr, mapped + triangle_ids_offset)

	for i = 0, triangles - 1 do
		triangle_ids[i] = i
	end

	ffi.copy(mapped + indices_offset, local_indices, triangles * 3)
	local address = buffer:GetDeviceAddress()
	local alignment = props.clusterBottomLevelByteAlignment
	return {
		count = count,
		vertex_total = vertex_total,
		triangle_count = triangles,
		max_cluster_vertices = max_cluster_vertices,
		max_cluster_triangles = max_cluster_triangles,
		entries = entries,
		buffer = buffer,
		clusters_address = address,
		remap_address = address + remap_offset,
		triangle_ids_address = address + triangle_ids_offset,
		indices_address = address + indices_offset,
		blas_stride = math.ceil(get_blas_size(count) / alignment) * alignment,
		source_address = mesh.vertex_address,
		templates = {},
	}
end

local by_mesh = setmetatable({}, {__mode = "k"})

-- nil until the mesh's indices have come back from the gpu, once every frame in flight has finished
function deformed_clusters.Get(mesh, cmd)
	local state = by_mesh[mesh]

	if state and state.count then return state end

	if not state then
		local count = mesh.triangle_count * 3

		if mesh.index_address == 0 then
			local indices = ffi.new("uint32_t[?]", count)

			for i = 0, count - 1 do
				indices[i] = i
			end

			state = clusterize(mesh, indices)
			by_mesh[mesh] = state
			return state
		end

		local destination = create_buffer(
			count * 4,
			{"storage_buffer", "shader_device_address"},
			"deformed_clusters_fetch",
			{"host_visible", "host_coherent", "host_cached"}
		)
		local groups = math.ceil(count / LOCAL_SIZE)
		fetch.source = mesh.index_address
		fetch.destination = destination:GetDeviceAddress()
		fetch.count = count
		fetch.wide = mesh.index_is_32 and 1 or 0
		cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
		get_fetch_pipeline():Dispatch(cmd, math.min(groups, ROW), math.ceil(groups / ROW), 1, 1)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
		by_mesh[mesh] = {fetch = destination, serial = render.frame_serial}
		return nil
	end

	if render.frame_serial - state.serial <= render.GetSwapchainImageCount() then
		return nil
	end

	local fetched = state.fetch
	state = clusterize(mesh, ffi.cast(uint32_ptr, fetched:Map()))
	fetched:Remove()
	by_mesh[mesh] = state
	return state
end

function deformed_clusters.NewRecord(clusters)
	local positions = create_buffer(
		clusters.vertex_total * 12,
		{
			"storage_buffer",
			"shader_device_address",
			"acceleration_structure_build_input_read_only_khr",
		},
		"vegetation bend cluster positions"
	)
	local alignment = cluster_rt.GetProperties().clusterBottomLevelByteAlignment
	local blas = create_buffer(
		clusters.blas_stride * RING + alignment,
		{"acceleration_structure_storage_khr", "shader_device_address"},
		"vegetation bend cluster blas"
	)
	local address = blas:GetDeviceAddress()
	return {
		positions = positions,
		positions_address = positions:GetDeviceAddress(),
		blas = blas,
		blas_address = address + (alignment - address % alignment) % alignment,
	}
end

-- the slot rows the gpu reads hold each copy's first bottom level; a frame builds and traces the one at this ring index
function deformed_clusters.GetRing()
	return (render.frame_serial or 0) % RING
end

function deformed_clusters.ReleaseRecord(record)
	record.positions:Remove()
	record.blas:Remove()
end

function deformed_clusters.GetOMMAddress(omm)
	return omm and tonumber(omm.micromap.buffer:GetDeviceAddress()) or 0
end

local pending_templates = {}
local gather = {source = 0, remap = 0, destination = 0, count = 0}
local gather_pipeline
local gather_pipeline_entry = pipeline_registry.Register{
	Name = "deformed_clusters_rest_positions",
	Group = "scene",
	Create = function()
		return EasyPipelineCompute.New{
			Name = "deformed_clusters_rest_positions",
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			Block = {
				{"source", "uint64_t"},
				{"remap", "uint64_t"},
				{"destination", "uint64_t"},
				{"count", "int"},
			},
			Write = function(self, block)
				block.source = gather.source
				block.remap = gather.remap
				block.destination = gather.destination
				block.count = gather.count
				return block
			end,
			Shader = [[
			struct GatherSource_t { float v[]; }; typealias GatherSource = Ptr<GatherSource_t>;
			struct GatherRemap_t { uint r[]; }; typealias GatherRemap = Ptr<GatherRemap_t>;
			struct GatherDestination_t { float v[]; }; typealias GatherDestination = Ptr<GatherDestination_t>;

			]] .. vertex_layout.BuildGlslAccessors("gather_source", "GatherSource") .. [[

			void main() {
				uint i = workgroup_id.y * ]] .. ROW * LOCAL_SIZE .. [[u + thread_id.x;

				if (i >= uint(compute.count)) return;

				float3 position = gather_source_position(GatherSource(compute.source), GatherRemap(compute.remap).r[i]);
				GatherDestination destination = GatherDestination(compute.destination);
				destination.v[i * 3u] = position.x;
				destination.v[i * 3u + 1u] = position.y;
				destination.v[i * 3u + 2u] = position.z;
			}
		]],
		}
	end,
}

local function get_gather_pipeline()
	gather_pipeline = gather_pipeline or gather_pipeline_entry:Create()
	return gather_pipeline
end

local function new_triangle_input(max_triangles, max_vertices, total_triangles, total_vertices)
	local input = cluster_rt.TriangleInput()
	input[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_TRIANGLE_CLUSTER_INPUT_NV
	input[0].vertexFormat = cluster_rt.FORMAT_R32G32B32_SFLOAT
	input[0].maxGeometryIndexValue = 0
	input[0].maxClusterUniqueGeometryCount = 1
	input[0].maxClusterTriangleCount = max_triangles
	input[0].maxClusterVertexCount = max_vertices
	input[0].maxTotalTriangleCount = total_triangles
	input[0].maxTotalVertexCount = total_vertices
	input[0].minPositionTruncateBitCount = 0
	return input
end

-- a mesh's clusters built once from its resting positions; every frame instantiates them with each copy's bent positions. a micromap is part of a template, so a mesh has a set per micromap
function deformed_clusters.AcquireTemplates(clusters, omm_address)
	local set = clusters.templates[omm_address]

	if set then
		set.refs = set.refs + 1
		return set
	end

	local count = clusters.count
	local args_buffer = create_buffer(
		count * TEMPLATE_ARGS_BYTES + 16,
		BUILD_INPUT,
		"deformed_clusters_template_args",
		{"host_visible", "host_coherent"}
	)
	local mapped = ffi.cast(uint8_ptr, args_buffer:Map())
	local args = ffi.cast(TemplateArgsPtr, mapped)
	local entries = clusters.entries
	local positions = create_buffer(clusters.vertex_total * 12, BUILD_INPUT, "deformed_clusters_template_positions")
	local positions_address = positions:GetDeviceAddress()
	local omm_type = omm_address ~= 0 and cluster_rt.INDEX_FORMAT_32BIT * 268435456 or 0

	for i = 0, count - 1 do
		local first = entries[i * 4]
		local arg = args[i].cluster
		arg.cluster_id = first
		arg.cluster_flags = 0
		arg.counts = entries[i * 4 + 1] + entries[i * 4 + 2] * 512 + cluster_rt.INDEX_FORMAT_8BIT * 16777216 + omm_type
		arg.geometry = 0
		arg.index_stride = 1
		arg.vertex_stride = 12
		arg.geometry_stride = 0
		arg.micromap_index_stride = omm_address ~= 0 and 4 or 0
		arg.index_buffer = clusters.indices_address + first * 3
		arg.vertex_buffer = positions_address + entries[i * 4 + 3] * 12
		arg.geometry_buffer = 0
		arg.micromap_array = omm_address
		arg.micromap_index_buffer = omm_address ~= 0 and clusters.triangle_ids_address + first * 4 or 0
		args[i].instantiation_bounding_box_limit = 0
	end

	ffi.cast(uint32_ptr, mapped + count * TEMPLATE_ARGS_BYTES)[0] = count
	local commands = cluster_rt.NewCommands(cluster_rt.OP_BUILD_TRIANGLE_CLUSTER_TEMPLATE, count)
	commands[0].input.flags = BUILD_PREFER_FAST_TRACE + BUILD_ALLOW_CLUSTER_OPACITY_MICROMAPS
	local triangle_input = new_triangle_input(
		clusters.max_cluster_triangles,
		clusters.max_cluster_vertices,
		clusters.triangle_count,
		clusters.vertex_total
	)
	commands[0].input.opInput.pTriangleClusters = triangle_input
	local size, scratch_size = cluster_rt.GetBuildSizes(commands[0].input)
	local addresses = create_buffer(count * 8, BUILD_INPUT, "deformed_clusters_template_addresses")
	set = {
		refs = 1,
		clusters = clusters,
		omm_address = omm_address,
		args = args_buffer,
		positions = positions,
		storage = create_buffer(
			size,
			{"acceleration_structure_storage_khr", "shader_device_address"},
			"deformed_clusters_templates"
		),
		addresses = addresses,
		addresses_address = addresses:GetDeviceAddress(),
		commands = commands,
		triangle_input = triangle_input,
		scratch_size = scratch_size,
	}
	clusters.templates[omm_address] = set
	pending_templates[#pending_templates + 1] = set
	return set
end

function deformed_clusters.ReleaseTemplates(set)
	set.refs = set.refs - 1

	if set.refs > 0 then return end

	set.clusters.templates[set.omm_address] = nil
	set.args:Remove()
	set.positions:Remove()
	set.storage:Remove()
	set.addresses:Remove()
end

local state = {
	cluster_capacity = 0,
	copy_capacity = 0,
	triangle_capacity = 0,
	vertex_capacity = 0,
	per_blas_capacity = 0,
	max_cluster_triangles = 0,
	max_cluster_vertices = 0,
}
local frame = {
	jobs_buffer = nil,
	job_base = 0,
	job_count = 0,
	pools = 0,
	slots = 0,
	cluster_total = 0,
	copy_total = 0,
}

local function power_of_two(value, minimum)
	return math.max(minimum, 2 ^ math.ceil(math.log(math.max(value, 1)) / math.log(2)))
end

local function ensure_capacity(
	cluster_total,
	copy_total,
	triangle_total,
	vertex_total,
	per_blas,
	max_triangles,
	max_vertices
)
	if
		cluster_total <= state.cluster_capacity and
		copy_total <= state.copy_capacity and
		triangle_total <= state.triangle_capacity and
		vertex_total <= state.vertex_capacity and
		per_blas <= state.per_blas_capacity and
		max_triangles <= state.max_cluster_triangles and
		max_vertices <= state.max_cluster_vertices
	then
		return
	end

	state.cluster_capacity = math.max(state.cluster_capacity, power_of_two(cluster_total, 1024))
	state.copy_capacity = math.max(state.copy_capacity, power_of_two(copy_total, 64))
	state.triangle_capacity = math.max(state.triangle_capacity, power_of_two(triangle_total, 65536))
	state.vertex_capacity = math.max(state.vertex_capacity, power_of_two(vertex_total, 65536))
	state.per_blas_capacity = math.max(state.per_blas_capacity, power_of_two(per_blas, 64))
	state.max_cluster_triangles = math.max(state.max_cluster_triangles, max_triangles)
	state.max_cluster_vertices = math.max(state.max_cluster_vertices, max_vertices)

	for _, key in ipairs{"args", "clas_addresses", "infos", "destinations", "counts", "scratch"} do
		if state[key] then state[key]:Remove() end
	end

	for _, clas in ipairs(state.clas or {}) do
		clas:Remove()
	end

	local clas_commands = cluster_rt.NewCommands(cluster_rt.OP_INSTANTIATE_TRIANGLE_CLUSTER, state.cluster_capacity)
	clas_commands[0].input.flags = BUILD_PREFER_FAST_TRACE + BUILD_ALLOW_CLUSTER_OPACITY_MICROMAPS
	local triangle_input = new_triangle_input(
		state.max_cluster_triangles,
		state.max_cluster_vertices,
		state.triangle_capacity,
		state.vertex_capacity
	)
	clas_commands[0].input.opInput.pTriangleClusters = triangle_input
	local clas_size, clas_scratch = cluster_rt.GetBuildSizes(clas_commands[0].input)
	local blas_commands = cluster_rt.NewCommands(
		cluster_rt.OP_BUILD_CLUSTERS_BOTTOM_LEVEL,
		state.copy_capacity,
		cluster_rt.MODE_EXPLICIT_DESTINATIONS
	)
	local bottom = cluster_rt.BottomLevelInput()
	bottom[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_CLUSTERS_BOTTOM_LEVEL_INPUT_NV
	bottom[0].maxTotalClusterCount = state.cluster_capacity
	bottom[0].maxClusterCountPerAccelerationStructure = state.per_blas_capacity
	blas_commands[0].input.opInput.pClustersBottomLevel = bottom
	local _, blas_scratch = cluster_rt.GetBuildSizes(blas_commands[0].input)
	local addressed = {"storage_buffer", "shader_device_address"}
	local build_input = BUILD_INPUT
	state.args = create_buffer(state.cluster_capacity * INSTANTIATE_ARGS_BYTES, build_input, "deformed_clusters_args")
	state.clas_addresses = create_buffer(state.cluster_capacity * 8, build_input, "deformed_clusters_clas_addresses")
	state.infos = create_buffer(
		state.copy_capacity * cluster_rt.BLAS_INFO_BYTES,
		build_input,
		"deformed_clusters_blas_infos"
	)
	state.destinations = create_buffer(state.copy_capacity * 8, build_input, "deformed_clusters_blas_destinations")
	state.counts = create_buffer(16, build_input, "deformed_clusters_counts")
	state.clas = {}

	for i = 1, RING do
		state.clas[i] = create_buffer(
			clas_size,
			{"acceleration_structure_storage_khr", "shader_device_address"},
			"deformed_clusters_clas"
		)
	end

	state.scratch = create_buffer(math.max(clas_scratch, blas_scratch), addressed, "deformed_clusters_scratch")
	state.clas_commands = clas_commands
	state.triangle_input = triangle_input
	state.blas_commands = blas_commands
	state.bottom = bottom
end

local args_pipeline

local function get_args_pipeline(pool_glsl)
	args_pipeline = args_pipeline or
		EasyPipelineCompute.New{
			Name = "deformed_clusters_args",
			DescriptorSetCount = 1,
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			DescriptorSets = {
				{
					type = "storage_buffer",
					binding_index = 0,
					stageFlags = "compute",
					set_index = 0,
					args = function()
						return {frame.jobs_buffer, frame.jobs_buffer.size}
					end,
				},
			},
			Block = {
				{"pools", "uint64_t"},
				{"slots", "uint64_t"},
				{"args", "uint64_t"},
				{"clas_addresses", "uint64_t"},
				{"infos", "uint64_t"},
				{"destinations", "uint64_t"},
				{"counts", "uint64_t"},
				{"job_base", "int"},
				{"job_count", "int"},
				{"cluster_total", "int"},
				{"copy_total", "int"},
				{"ring", "int"},
			},
			Write = function(self, block)
				block.pools = frame.pools
				block.slots = frame.slots
				block.args = state.args:GetDeviceAddress()
				block.clas_addresses = state.clas_addresses:GetDeviceAddress()
				block.infos = state.infos:GetDeviceAddress()
				block.destinations = state.destinations:GetDeviceAddress()
				block.counts = state.counts:GetDeviceAddress()
				block.job_base = frame.job_base
				block.job_count = frame.job_count
				block.cluster_total = frame.cluster_total
				block.copy_total = frame.copy_total
				block.ring = deformed_clusters.GetRing()
				return block
			end,
			Shader = [[
				]] .. pool_glsl .. [[
				struct cluster_instantiate_args {
					uint cluster_id_offset;
					uint geometry_index_offset;
					uint64_t template_address;
					uint64_t vertex_buffer;
					uint64_t vertex_stride;
				};
				struct BendPools_t { bend_pool p[]; }; typealias BendPools = Ptr<BendPools_t>;
				struct BendSlots_t { bend_slot s[]; }; typealias BendSlots = Ptr<BendSlots_t>;
				struct ClusterTable_t { uint4 c[]; }; typealias ClusterTable = Ptr<ClusterTable_t>;
				struct TemplateArray_t { uint64_t a[]; }; typealias TemplateArray = Ptr<TemplateArray_t>;
				struct ArgsArray_t { cluster_instantiate_args a[]; }; typealias ArgsArray = Ptr<ArgsArray_t>;
				struct InfoArray_t { uint4 i[]; }; typealias InfoArray = Ptr<InfoArray_t>;
				struct AddressArray_t { uint64_t a[]; }; typealias AddressArray = Ptr<AddressArray_t>;
				struct CountArray_t { uint c[]; }; typealias CountArray = Ptr<CountArray_t>;
				struct BendJob {
					uint pool;
					uint group_start;
					uint cluster_start;
					uint copy_start;
				};
				[vk::binding(0, 0)] StructuredBuffer<BendJob, ScalarDataLayout> jobs;

				void main() {
					uint t = workgroup_id.y * ]] .. ROW * LOCAL_SIZE .. [[u + thread_id.x;

					if (t == 0u) {
						CountArray counts = CountArray(compute.counts);
						counts.c[0] = uint(compute.cluster_total);
						counts.c[1] = uint(compute.copy_total);
					}

					if (t >= uint(compute.cluster_total)) return;

					uint low = 0u;
					uint high = uint(compute.job_count);

					while (high - low > 1u) {
						uint middle = (low + high) / 2u;

						if (jobs[uint(compute.job_base) + middle].cluster_start <= t) low = middle; else high = middle;
					}

					BendJob job = jobs[uint(compute.job_base) + low];
					bend_pool pool = BendPools(compute.pools).p[job.pool];
					uint run = t - job.cluster_start;
					uint copy = run / pool.cluster_count;
					uint cluster = run - copy * pool.cluster_count;
					bend_slot slot = BendSlots(compute.slots).s[pool.first_slot + copy];
					uint vertex_base = ClusterTable(packUint2x32(pool.clusters)).c[cluster].w;
					cluster_instantiate_args a;
					a.cluster_id_offset = 0u;
					a.geometry_index_offset = 0u;
					a.template_address = TemplateArray(packUint2x32(pool.templates)).a[cluster];
					a.vertex_buffer = slot.positions + uint64_t(vertex_base * 12u);
					a.vertex_stride = 12ul;
					ArgsArray(compute.args).a[t] = a;

					if (cluster == 0u) {
						uint b = job.copy_start + copy;
						InfoArray(compute.infos).i[b] = uint4(pool.cluster_count, 8u, unpackUint2x32(compute.clas_addresses + uint64_t(t * 8u)));
						AddressArray(compute.destinations).a[b] = slot.blas + uint64_t(compute.ring) * uint64_t(pool.blas_stride);
					}
				}
			]],
		}
	return args_pipeline
end

local function set_strided(array, address, stride, count)
	array.deviceAddress = address
	array.stride = stride
	array.size = stride * count
end

function deformed_clusters.Build(
	cmd,
	pool_glsl,
	jobs_buffer,
	job_base,
	job_count,
	pools_address,
	slots_address,
	cluster_total,
	copy_total,
	triangle_total,
	vertex_total,
	per_blas,
	max_triangles,
	max_vertices
)
	ensure_capacity(
		cluster_total,
		copy_total,
		triangle_total,
		vertex_total,
		per_blas,
		max_triangles,
		max_vertices
	)
	frame.jobs_buffer = jobs_buffer
	frame.job_base = job_base
	frame.job_count = job_count
	frame.pools = pools_address
	frame.slots = slots_address
	frame.cluster_total = cluster_total
	frame.copy_total = copy_total
	local build = render.GetDevice():GetExtension("vkCmdBuildClusterAccelerationStructureIndirectNV")
	gpu_timing.BeginScope(cmd, "deformed_clusters")

	if pending_templates[1] then
		cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}

		for _, set in ipairs(pending_templates) do
			if set.refs > 0 then
				local count = set.clusters.vertex_total
				local groups = math.ceil(count / LOCAL_SIZE)
				gather.source = set.clusters.source_address
				gather.remap = set.clusters.remap_address
				gather.destination = set.positions:GetDeviceAddress()
				gather.count = count
				get_gather_pipeline():Dispatch(cmd, math.min(groups, ROW), math.ceil(groups / ROW), 1, 1)
			end
		end

		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = "acceleration_structure_build_khr",
			memoryBarrier = true,
		}

		for _, set in ipairs(pending_templates) do
			if set.refs > 0 then
				if not state.template_scratch or state.template_scratch:GetSize() < set.scratch_size then
					if state.template_scratch then state.template_scratch:Remove() end

					state.template_scratch = create_buffer(
						set.scratch_size,
						{"storage_buffer", "shader_device_address"},
						"deformed_clusters_template_scratch"
					)
				end

				local commands = set.commands
				local args = set.args:GetDeviceAddress()
				commands[0].input.opInput.pTriangleClusters = set.triangle_input
				commands[0].dstImplicitData = set.storage:GetDeviceAddress()
				commands[0].scratchData = state.template_scratch:GetDeviceAddress()
				set_strided(commands[0].dstAddressesArray, set.addresses_address, 8, set.clusters.count)
				set_strided(commands[0].srcInfosArray, args, TEMPLATE_ARGS_BYTES, set.clusters.count)
				commands[0].srcInfosCount = args + set.clusters.count * TEMPLATE_ARGS_BYTES
				build(cmd.ptr[0], commands)
				cmd:PipelineBarrier{
					srcStage = "acceleration_structure_build_khr",
					dstStage = "acceleration_structure_build_khr",
					memoryBarrier = true,
				}
			end

			set.commands = nil
			set.triangle_input = nil
		end

		pending_templates = {}
		cmd:PipelineBarrier{
			srcStage = "acceleration_structure_build_khr",
			dstStage = {"compute", "acceleration_structure_build_khr"},
			memoryBarrier = true,
		}
	end

	local groups = math.ceil(cluster_total / LOCAL_SIZE)
	get_args_pipeline(pool_glsl):Dispatch(cmd, math.min(groups, ROW), math.ceil(groups / ROW), 1, 1)
	cmd:PipelineBarrier{
		srcStage = "compute",
		dstStage = "acceleration_structure_build_khr",
		memoryBarrier = true,
	}
	local scratch = state.scratch:GetDeviceAddress()
	local counts = state.counts:GetDeviceAddress()
	local commands = state.clas_commands
	commands[0].input.opInput.pTriangleClusters = state.triangle_input
	commands[0].dstImplicitData = state.clas[deformed_clusters.GetRing() + 1]:GetDeviceAddress()
	commands[0].scratchData = scratch
	set_strided(
		commands[0].dstAddressesArray,
		state.clas_addresses:GetDeviceAddress(),
		8,
		state.cluster_capacity
	)
	set_strided(
		commands[0].srcInfosArray,
		state.args:GetDeviceAddress(),
		INSTANTIATE_ARGS_BYTES,
		state.cluster_capacity
	)
	commands[0].srcInfosCount = counts
	build(cmd.ptr[0], commands)
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = "acceleration_structure_build_khr",
		memoryBarrier = true,
	}
	commands = state.blas_commands
	commands[0].input.opInput.pClustersBottomLevel = state.bottom
	commands[0].dstImplicitData = 0
	commands[0].scratchData = scratch
	set_strided(commands[0].dstAddressesArray, state.destinations:GetDeviceAddress(), 8, state.copy_capacity)
	set_strided(
		commands[0].srcInfosArray,
		state.infos:GetDeviceAddress(),
		cluster_rt.BLAS_INFO_BYTES,
		state.copy_capacity
	)
	commands[0].srcInfosCount = counts + 4
	build(cmd.ptr[0], commands)
	gpu_timing.EndScope(cmd, "deformed_clusters")
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = {"acceleration_structure_build_khr", "compute", "fragment"},
		memoryBarrier = true,
	}
end

return deformed_clusters
