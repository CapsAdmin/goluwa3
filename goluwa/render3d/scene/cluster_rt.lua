local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pvars = import("goluwa/cli/pvars.lua")
local cluster_lod = import("goluwa/render3d/model/cluster_lod/cluster_lod.lua")
local format = import("goluwa/render3d/model/cluster_lod/format.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local index_pool = import("goluwa/render3d/model/index_pool.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local deformation, atmosphere, deformed_copies
local vk = vulkan.vk
local cluster_rt = {}
local OP_BUILD_CLUSTERS_BOTTOM_LEVEL = 1
local OP_BUILD_TRIANGLE_CLUSTER = 2
local MODE_IMPLICIT = 0
local FORMAT_R32G32B32_SFLOAT = 106
local INDEX_FORMAT_8BIT = 1
local BUILD_PREFER_FAST_TRACE = 4
local BUILD_ALLOW_CLUSTER_OPACITY_MICROMAPS = 0x1000
local OMM_INDEX_32BIT = 268435456 * 4
cluster_rt.OP_BUILD_CLUSTERS_BOTTOM_LEVEL = OP_BUILD_CLUSTERS_BOTTOM_LEVEL
cluster_rt.OP_BUILD_TRIANGLE_CLUSTER = OP_BUILD_TRIANGLE_CLUSTER
cluster_rt.OP_BUILD_TRIANGLE_CLUSTER_TEMPLATE = 3
cluster_rt.OP_INSTANTIATE_TRIANGLE_CLUSTER = 4
cluster_rt.MODE_IMPLICIT = MODE_IMPLICIT
cluster_rt.MODE_EXPLICIT_DESTINATIONS = 1
cluster_rt.FORMAT_R32G32B32_SFLOAT = FORMAT_R32G32B32_SFLOAT
cluster_rt.INDEX_FORMAT_8BIT = INDEX_FORMAT_8BIT
cluster_rt.INDEX_FORMAT_32BIT = 4
local NO_JOB = 0xFFFFFFFF
local RING = 3
local BLAS_INFO_BYTES = 16
cluster_rt.BLAS_INFO_BYTES = BLAS_INFO_BYTES
local TriangleClusterArgs = ffi.typeof([[struct {
	uint32_t cluster_id;
	uint32_t cluster_flags;
	uint32_t counts;
	uint32_t geometry;
	uint16_t index_stride;
	uint16_t vertex_stride;
	uint16_t geometry_stride;
	uint16_t micromap_index_stride;
	uint64_t index_buffer;
	uint64_t vertex_buffer;
	uint64_t geometry_buffer;
	uint64_t micromap_array;
	uint64_t micromap_index_buffer;
}]])
assert(ffi.sizeof(TriangleClusterArgs) == 64)
local TriangleClusterArgsPointer = ffi.typeof("$ *", TriangleClusterArgs)
cluster_rt.TriangleClusterArgs = TriangleClusterArgs
cluster_rt.TRIANGLE_CLUSTER_ARGS_BYTES = 64
cluster_rt.TRIANGLE_CLUSTER_ARGS_GLSL = [[
	struct cluster_triangle_args {
		uint cluster_id;
		uint cluster_flags;
		uint counts;
		uint geometry;
		uint index_and_vertex_stride;
		uint geometry_and_micromap_index_stride;
		uint64_t index_buffer;
		uint64_t vertex_buffer;
		uint64_t geometry_buffer;
		uint64_t micromap_array;
		uint64_t micromap_index_buffer;
	};
]]
local JobType = ffi.typeof([[struct {
	uint32_t instance;
	uint32_t record_base;
	uint32_t record_count;
	uint32_t pair_base;
	uint64_t sub_ranges;
	uint64_t clas_addresses;
	uint32_t ref_base;
	uint32_t bend_pool;
	uint64_t args;
	uint64_t templates;
	uint64_t vertex_ids;
	uint64_t positions;
	uint64_t source;
}]])
local JOB_GLSL = [[
	struct cluster_job {
		uint instance;
		uint record_base;
		uint record_count;
		uint pair_base;
		uint64_t sub_ranges;
		uint64_t clas_addresses;
		uint ref_base;
		uint bend_pool;
		uint64_t args;
		uint64_t templates;
		uint64_t vertex_ids;
		uint64_t positions;
		uint64_t source;
	};
]]
local TemplateArgs = ffi.typeof(
	"struct { $ cluster; uint64_t instantiation_bounding_box_limit; }",
	TriangleClusterArgs
)
local TemplateArgsPointer = ffi.typeof("$ *", TemplateArgs)
local INSTANTIATE_ARGS_BYTES = 32
local BENT_ITEM_BYTES = 16
local BEND_LOCAL_SIZE = 64
local ROW = 65535
local JobPointer = ffi.typeof("$ *", JobType)
local BLASInfo = ffi.typeof("struct { uint32_t count; uint32_t stride; uint64_t address; }")
assert(ffi.sizeof(BLASInfo) == BLAS_INFO_BYTES)
local BLASInfoPointer = ffi.typeof("$ *", BLASInfo)
local SizesInfo = ffi.typeof("$[1]", vk.VkAccelerationStructureBuildSizesInfoKHR)
local TriangleInput = ffi.typeof("$[1]", vk.VkClusterAccelerationStructureTriangleClusterInputNV)
local BottomLevelInput = ffi.typeof("$[1]", vk.VkClusterAccelerationStructureClustersBottomLevelInputNV)
local CommandsInfo = ffi.typeof("$[1]", vk.VkClusterAccelerationStructureCommandsInfoNV)
cluster_rt.TriangleInput = TriangleInput
cluster_rt.BottomLevelInput = BottomLevelInput

local function invalidate_scene()
	import("goluwa/entities/components/visual.lua").Library.InvalidateSceneAcceleration()
end

pvars.StartGroup("Rendering", "Ray tracing", {store = false})
local enabled = pvars.Setup2{
	key = "r_rt_clusters",
	default = true,
	callback = invalidate_scene,
	help = "trace cluster lod models through cluster acceleration structures, one bottom level structure per instance built every frame from a cut picked on the gpu, instead of the fixed cuts",
}
local bend_cuts = pvars.Setup2{
	key = "r_rt_bend_cuts",
	default = false,
	callback = invalidate_scene,
	help = "cluster lod models the wind bends trace the raster's cut too: an instance near enough for its bending to show bends only the clusters of its cut each frame and builds them from templates, further ones trace their resting clusters. off, they trace whole meshes with bent copies",
}
pvars.EndGroup()

function cluster_rt.IsEnabled()
	return enabled:Get() and render.GetDevice().cluster_acceleration_structure_supported
end

function cluster_rt.CanBend()
	return cluster_rt.IsEnabled() and bend_cuts:Get()
end

local properties

function cluster_rt.GetProperties()
	properties = properties or
		render.GetPhysicalDevice():GetClusterAccelerationStructureProperties()
	return properties
end

local function create_buffer(byte_size, usage, label, host)
	return render.CreateBuffer{
		byte_size = math.max(byte_size, 16),
		buffer_usage = usage,
		memory_property = host and {"host_visible", "host_coherent"} or {"device_local"},
		label = label,
	}
end

function cluster_rt.GetBuildSizes(input)
	local sizes = SizesInfo()
	sizes[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_BUILD_SIZES_INFO_KHR
	local device = render.GetDevice()
	device:GetExtension("vkGetClusterAccelerationStructureBuildSizesNV")(device.ptr[0], input, sizes)
	return tonumber(sizes[0].accelerationStructureSize),
	tonumber(sizes[0].buildScratchSize)
end

function cluster_rt.NewCommands(op, count, mode)
	local commands = CommandsInfo()
	commands[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_COMMANDS_INFO_NV
	local input = commands[0].input
	input.sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_INPUT_INFO_NV
	input.maxAccelerationStructureCount = count
	input.flags = BUILD_PREFER_FAST_TRACE
	input.opType = op
	input.opMode = mode or MODE_IMPLICIT
	return commands
end

local scratch

local function ensure_scratch(size)
	if scratch and scratch:GetSize() >= size then return scratch end

	if scratch then
		render.GetDevice():WaitIdle()
		scratch:Remove()
	end

	scratch = create_buffer(size, {"shader_device_address", "storage_buffer"}, "cluster_rt_scratch")
	return scratch
end

local hierarchies = setmetatable({}, {__mode = "k"})
local pending_builds = {}
local retired = {}

local function retire(list)
	retired[#retired + 1] = {frame = system.GetFrameNumber(), buffers = list}
end

local function collect_retired()
	local frame = system.GetFrameNumber()
	local keep = {}

	for _, item in ipairs(retired) do
		if frame - item.frame > RING + 1 then
			for _, buffer in ipairs(item.buffers) do
				buffer:Remove()
			end
		else
			keep[#keep + 1] = item
		end
	end

	retired = keep
end

local function bake(polygon3d, state, records, indices, pool_first)
	local packed = polygon3d.packed
	local vertices = packed.vertices
	local props = cluster_rt.GetProperties()
	local max_vertices = math.min(props.maxVerticesPerCluster, 256)
	local max_triangles = math.min(props.maxTrianglesPerCluster, 511)
	local sub_ranges = ffi.new("uint32_t[?]", state.count * 2)
	local reference_capacity = 0

	for c = 0, state.count - 1 do
		reference_capacity = reference_capacity + records[c].index_count
	end

	local sub_vertices = ffi.new("uint32_t[?]", reference_capacity)
	local local_indices = ffi.new("uint8_t[?]", reference_capacity)
	-- each cluster triangle's triangle in the mesh, for its opacity micromap entry; a simplified one has none
	local triangle_ids = ffi.new("uint32_t[?]", reference_capacity / 3)
	local original = {}
	local source_indices = packed.indices

	for t = 0, packed.index_count / 3 - 1 do
		local a, b, c = source_indices[t * 3], source_indices[t * 3 + 1], source_indices[t * 3 + 2]
		local lo, hi = math.min(a, b, c), math.max(a, b, c)
		original[(lo * 262144 + (a + b + c - lo - hi)) * 262144 + hi] = t
	end

	local slot_stamps = ffi.new("int32_t[?]", packed.vertex_count)
	local slot_indices = ffi.new("uint8_t[?]", packed.vertex_count)
	local sub_cluster_ids, sub_triangle_counts, sub_vertex_counts = {}, {}, {}
	local sub_count, position_total, index_total = 0, 0, 0
	local max_cluster_vertices, max_cluster_triangles = 0, 0
	local stamp = 0

	for c = 0, state.count - 1 do
		local record = records[c]
		local first_index = record.first_index
		local triangles = record.index_count / 3
		sub_ranges[c * 2] = sub_count
		local first_triangle, vertex_count = 0, 0
		stamp = stamp + 1

		for t = 0, triangles do
			local at = first_index + t * 3
			local new = 0

			if t < triangles then
				for k = 0, 2 do
					if slot_stamps[indices[at + k]] ~= stamp then new = new + 1 end
				end
			end

			local count = t - first_triangle

			if
				count > 0 and
				(
					t == triangles or
					vertex_count + new > max_vertices or
					count >= max_triangles
				)
			then
				sub_count = sub_count + 1
				sub_cluster_ids[sub_count] = (pool_first + first_index) / 3 + first_triangle
				sub_triangle_counts[sub_count] = count
				sub_vertex_counts[sub_count] = vertex_count
				position_total = position_total + vertex_count
				index_total = index_total + count * 3
				max_cluster_vertices = math.max(max_cluster_vertices, vertex_count)
				max_cluster_triangles = math.max(max_cluster_triangles, count)
				first_triangle, vertex_count = t, 0
				stamp = stamp + 1
			end

			if t < triangles then
				local index_at = index_total + (t - first_triangle) * 3
				local a, b, c = indices[at], indices[at + 1], indices[at + 2]
				local lo, hi = math.min(a, b, c), math.max(a, b, c)
				triangle_ids[index_at / 3] = original[(lo * 262144 + (a + b + c - lo - hi)) * 262144 + hi] or 0xFFFFFFFD

				for k = 0, 2 do
					local index = indices[at + k]

					if slot_stamps[index] ~= stamp then
						slot_stamps[index] = stamp
						slot_indices[index] = vertex_count
						sub_vertices[position_total + vertex_count] = index
						vertex_count = vertex_count + 1
					end

					local_indices[index_at + k] = slot_indices[index]
				end
			end
		end

		sub_ranges[c * 2 + 1] = sub_count - sub_ranges[c * 2]
	end

	local positions_offset = 0
	local indices_offset = math.ceil(position_total * 12 / 16) * 16
	local args_offset = math.ceil((indices_offset + index_total) / 64) * 64
	local count_offset = args_offset + sub_count * 64
	local ranges_offset = count_offset + 16
	local vertex_ids_offset = ranges_offset + state.count * 8
	local triangle_ids_offset = vertex_ids_offset + position_total * 4
	local input = create_buffer(
		triangle_ids_offset + index_total / 3 * 4,
		{
			"shader_device_address",
			"storage_buffer",
			"acceleration_structure_build_input_read_only_khr",
		},
		"cluster_rt_input",
		true
	)
	local mapped = ffi.cast("uint8_t *", input:Map())
	local positions = ffi.cast("float *", mapped + positions_offset)
	local args = ffi.cast(TriangleClusterArgsPointer, mapped + args_offset)
	local base = input:GetDeviceAddress()
	local position_at, index_at = 0, 0

	for i = 1, sub_count do
		local arg = args[i - 1]
		arg.cluster_id = sub_cluster_ids[i]
		arg.cluster_flags = 0
		arg.counts = sub_triangle_counts[i] + sub_vertex_counts[i] * 512 + INDEX_FORMAT_8BIT * 16777216
		arg.geometry = 0
		arg.index_stride = 1
		arg.vertex_stride = 12
		arg.geometry_stride = 0
		arg.micromap_index_stride = 0
		arg.index_buffer = base + indices_offset + index_at
		arg.vertex_buffer = base + positions_offset + position_at * 12
		arg.geometry_buffer = 0
		arg.micromap_array = 0
		arg.micromap_index_buffer = 0
		position_at = position_at + sub_vertex_counts[i]
		index_at = index_at + sub_triangle_counts[i] * 3
	end

	for i = 0, position_total - 1 do
		local position = vertices[sub_vertices[i]].position
		positions[i * 3] = position[0]
		positions[i * 3 + 1] = position[1]
		positions[i * 3 + 2] = position[2]
	end

	ffi.copy(mapped + indices_offset, local_indices, index_total)
	ffi.cast("uint32_t *", mapped + count_offset)[0] = sub_count
	ffi.copy(mapped + ranges_offset, sub_ranges, state.count * 8)
	ffi.copy(mapped + vertex_ids_offset, sub_vertices, position_total * 4)
	ffi.copy(mapped + triangle_ids_offset, triangle_ids, index_total / 3 * 4)
	local commands = cluster_rt.NewCommands(OP_BUILD_TRIANGLE_CLUSTER, sub_count)
	local triangle_input = TriangleInput()
	triangle_input[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_TRIANGLE_CLUSTER_INPUT_NV
	triangle_input[0].vertexFormat = FORMAT_R32G32B32_SFLOAT
	triangle_input[0].maxGeometryIndexValue = 0
	triangle_input[0].maxClusterUniqueGeometryCount = 1
	triangle_input[0].maxClusterTriangleCount = max_cluster_triangles
	triangle_input[0].maxClusterVertexCount = max_cluster_vertices
	triangle_input[0].maxTotalTriangleCount = index_total / 3
	triangle_input[0].maxTotalVertexCount = position_total
	triangle_input[0].minPositionTruncateBitCount = 0
	commands[0].input.opInput.pTriangleClusters = triangle_input
	local storage_size, scratch_size = cluster_rt.GetBuildSizes(commands[0].input)
	local storage = create_buffer(
		storage_size,
		{"acceleration_structure_storage_khr", "shader_device_address"},
		"cluster_rt_clas"
	)
	local addresses = create_buffer(
		sub_count * 8,
		{"shader_device_address", "storage_buffer", "transfer_src"},
		"cluster_rt_clas_addresses"
	)
	local template_buffers = {}
	local hierarchy = {
		template_buffers = template_buffers,
		sets = {},
		record_base = state.base,
		record_count = state.count,
		sub_count = sub_count,
		input = input,
		storage = storage,
		addresses = addresses,
		sub_ranges_address = base + ranges_offset,
		clas_addresses_address = addresses:GetDeviceAddress(),
		built = false,
		commands = commands,
		triangle_input = triangle_input,
		scratch_size = scratch_size,
		args_address = base + args_offset,
		count_address = base + count_offset,
		vertex_ids_address = base + vertex_ids_offset,
		triangle_ids_address = base + triangle_ids_offset,
		indices_address = base + indices_offset,
		positions_address = base + positions_offset,
		mapped_args = args,
		max_cluster_triangles = max_cluster_triangles,
		max_cluster_vertices = max_cluster_vertices,
		position_total = position_total,
		triangle_total = index_total / 3,
		guard = ffi.gc(ffi.new("char[1]"), function()
			retire({input, storage, addresses})

			if template_buffers[1] then retire(template_buffers) end
		end),
	}
	hierarchies[polygon3d] = hierarchy
	pending_builds[#pending_builds + 1] = hierarchy
end

cluster_lod.listeners[#cluster_lod.listeners + 1] = function(polygon3d, state, records, indices, pool_first)
	if not cluster_rt.IsEnabled() or not polygon3d or not polygon3d.packed then
		return
	end

	bake(polygon3d, state, records, indices, pool_first)
end

local function build_pending(cmd)
	if not pending_builds[1] then return end

	local cmd_build = render.GetDevice():GetExtension("vkCmdBuildClusterAccelerationStructureIndirectNV")

	for _, hierarchy in ipairs(pending_builds) do
		local buffer = ensure_scratch(hierarchy.scratch_size)
		local commands = hierarchy.commands
		commands[0].input.opInput.pTriangleClusters = hierarchy.triangle_input
		commands[0].dstImplicitData = hierarchy.storage:GetDeviceAddress()
		commands[0].scratchData = buffer:GetDeviceAddress()
		commands[0].dstAddressesArray.deviceAddress = hierarchy.clas_addresses_address
		commands[0].dstAddressesArray.stride = 8
		commands[0].dstAddressesArray.size = hierarchy.sub_count * 8
		commands[0].srcInfosArray.deviceAddress = hierarchy.args_address
		commands[0].srcInfosArray.stride = 64
		commands[0].srcInfosArray.size = hierarchy.sub_count * 64
		commands[0].srcInfosCount = hierarchy.count_address
		cmd:PipelineBarrier{
			srcStage = {"acceleration_structure_build_khr", "compute"},
			dstStage = "acceleration_structure_build_khr",
			memoryBarrier = true,
		}
		cmd_build(cmd.ptr[0], commands)
		hierarchy.built = true
		hierarchy.commands = nil
	end

	pending_builds = {}
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = {"compute", "acceleration_structure_build_khr"},
		memoryBarrier = true,
	}
end

-- a cluster's args with an opacity micromap: its triangles' entries in the mesh's micromap, simplified ones unknown so the alpha test decides
local function fill_args(hierarchy, destination, i, omm)
	ffi.copy(destination, hierarchy.mapped_args[i], ffi.sizeof(TriangleClusterArgs))

	if omm ~= 0 then
		local first_triangle = tonumber(destination.index_buffer - hierarchy.indices_address) / 3
		destination.counts = destination.counts + OMM_INDEX_32BIT
		destination.micromap_index_stride = 4
		destination.micromap_array = omm
		destination.micromap_index_buffer = hierarchy.triangle_ids_address + first_triangle * 4
	end
end

local function new_triangle_input(hierarchy)
	local triangle_input = TriangleInput()
	triangle_input[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_TRIANGLE_CLUSTER_INPUT_NV
	triangle_input[0].vertexFormat = FORMAT_R32G32B32_SFLOAT
	triangle_input[0].maxGeometryIndexValue = 0
	triangle_input[0].maxClusterUniqueGeometryCount = 1
	triangle_input[0].maxClusterTriangleCount = hierarchy.max_cluster_triangles
	triangle_input[0].maxClusterVertexCount = hierarchy.max_cluster_vertices
	triangle_input[0].maxTotalTriangleCount = hierarchy.triangle_total
	triangle_input[0].maxTotalVertexCount = hierarchy.position_total
	triangle_input[0].minPositionTruncateBitCount = 0
	return triangle_input
end

local pending_templates = {}

-- built once per micromap: the resting clusters (op build), or templates a bent instance instantiates each frame (op template)
local function acquire_built(hierarchy, omm, op)
	local key = (
			op == cluster_rt.OP_BUILD_TRIANGLE_CLUSTER_TEMPLATE and
			"templates" or
			"clas"
		) .. omm
	local built = hierarchy.sets[key]

	if built then return built end

	local count = hierarchy.sub_count
	local templates = op == cluster_rt.OP_BUILD_TRIANGLE_CLUSTER_TEMPLATE
	local stride = templates and ffi.sizeof(TemplateArgs) or ffi.sizeof(TriangleClusterArgs)
	local args = create_buffer(
		count * stride + 16,
		{
			"shader_device_address",
			"storage_buffer",
			"acceleration_structure_build_input_read_only_khr",
		},
		"cluster_rt_set_args",
		true
	)
	local mapped = ffi.cast("uint8_t *", args:Map())

	for i = 0, count - 1 do
		if templates then
			local arg = ffi.cast(TemplateArgsPointer, mapped)[i]
			fill_args(hierarchy, arg.cluster, i, omm)
			arg.instantiation_bounding_box_limit = 0
		else
			fill_args(hierarchy, ffi.cast(TriangleClusterArgsPointer, mapped)[i], i, omm)
		end
	end

	ffi.cast("uint32_t *", mapped + count * stride)[0] = count
	local commands = cluster_rt.NewCommands(op, count)
	commands[0].input.flags = BUILD_PREFER_FAST_TRACE + BUILD_ALLOW_CLUSTER_OPACITY_MICROMAPS
	local triangle_input = new_triangle_input(hierarchy)
	commands[0].input.opInput.pTriangleClusters = triangle_input
	local size, scratch_size = cluster_rt.GetBuildSizes(commands[0].input)
	local storage = create_buffer(
		size,
		{"acceleration_structure_storage_khr", "shader_device_address"},
		"cluster_rt_set"
	)
	local addresses = create_buffer(
		count * 8,
		{"shader_device_address", "storage_buffer"},
		"cluster_rt_set_addresses"
	)
	local buffers = hierarchy.template_buffers
	buffers[#buffers + 1] = args
	buffers[#buffers + 1] = storage
	buffers[#buffers + 1] = addresses
	built = {address = addresses:GetDeviceAddress(), built = false}
	hierarchy.sets[key] = built
	pending_templates[#pending_templates + 1] = {
		set = built,
		count = count,
		stride = stride,
		commands = commands,
		triangle_input = triangle_input,
		scratch_size = scratch_size,
		storage = storage,
		args_address = args:GetDeviceAddress(),
	}
	return built
end

local function build_pending_templates(cmd)
	if not pending_templates[1] then return false end

	local cmd_build = render.GetDevice():GetExtension("vkCmdBuildClusterAccelerationStructureIndirectNV")

	for _, pending in ipairs(pending_templates) do
		local commands = pending.commands
		commands[0].input.opInput.pTriangleClusters = pending.triangle_input
		commands[0].dstImplicitData = pending.storage:GetDeviceAddress()
		commands[0].scratchData = ensure_scratch(pending.scratch_size):GetDeviceAddress()
		commands[0].dstAddressesArray.deviceAddress = pending.set.address
		commands[0].dstAddressesArray.stride = 8
		commands[0].dstAddressesArray.size = pending.count * 8
		commands[0].srcInfosArray.deviceAddress = pending.args_address
		commands[0].srcInfosArray.stride = pending.stride
		commands[0].srcInfosArray.size = pending.count * pending.stride
		commands[0].srcInfosCount = pending.args_address + pending.count * pending.stride
		cmd:PipelineBarrier{
			srcStage = {"acceleration_structure_build_khr", "compute", "host"},
			dstStage = "acceleration_structure_build_khr",
			memoryBarrier = true,
		}
		cmd_build(cmd.ptr[0], commands)
		pending.set.built = true
	end

	pending_templates = {}
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = {"compute", "acceleration_structure_build_khr"},
		memoryBarrier = true,
	}
	return true
end

local rows = {}
local bends = {}
local trace_rows = {}
local micromaps = {}
local row_serial = 0

-- bend is nil for a mesh the wind does not move, else {pool = its bend pool id, source = its vertex buffer address};
-- trace_row is the mesh row the instance traces, whose opacity micromap its clusters take
function cluster_rt.SetInstance(id, polygon3d, bend, trace_row)
	local previous = bends[id]
	local previous_pool, previous_source = previous and previous.pool, previous and previous.source

	if
		rows[id] ~= polygon3d or
		trace_rows[id] ~= trace_row or
		previous_pool ~= (
			bend and
			bend.pool
		)
		or
		previous_source ~= (
			bend and
			bend.source
		)
	then
		rows[id] = polygon3d
		bends[id] = bend
		trace_rows[id] = trace_row
		row_serial = row_serial + 1
	end
end

function cluster_rt.ClearInstance(id)
	if rows[id] then
		rows[id] = nil
		bends[id] = nil
		trace_rows[id] = nil
		micromaps[id] = nil
		row_serial = row_serial + 1
	end
end

local function get_micromap(id)
	local record = trace_rows[id] and meshes.GetRecord(trace_rows[id])
	local omm = record and record.omm
	return omm and omm.micromap and tonumber(omm.micromap.buffer:GetDeviceAddress()) or 0
end

-- a micromap is built a few frames after its row appears and rebuilt when its texture streams in
local function check_micromaps()
	for id in pairs(rows) do
		local address = get_micromap(id)

		if micromaps[id] ~= address then
			micromaps[id] = address
			row_serial = row_serial + 1
		end
	end
end

function cluster_rt.IsReady(polygon3d)
	return hierarchies[polygon3d] ~= nil
end

local state = {
	built_serial = -1,
	job_count = 0,
	pair_count = 0,
	ref_count = 0,
	max_refs = 0,
	job_capacity = 0,
	ref_capacity = 0,
	instance_capacity = 0,
	slots = {},
	ready = false,
}
local compute_block = {
	{"job_count", "int"},
	{"pair_count", "int"},
	{"jobs", "uint64_t"},
	{"clusters", "uint64_t"},
	{"tlas", "uint64_t"},
	{"refs", "uint64_t"},
	{"infos", "uint64_t"},
	{"pools", "uint64_t"},
	{"bent_items", "uint64_t"},
	{"counters", "uint64_t"},
	{"bend_pixel_scale", "float"},
	{"bend_max_distance", "float"},
	unpack(cluster_lod.VIEW_BLOCK),
}
local select_pipeline

local function get_select_pipeline()
	if select_pipeline then return select_pipeline end

	deformed_copies = deformed_copies or import("goluwa/render3d/scene/deformed_copies.lua")
	select_pipeline = EasyPipelineCompute.New{
		Name = "cluster_rt_select",
		LocalSize = {x = 64, y = 1, z = 1},
		Block = compute_block,
		Write = function(self, block)
			cluster_lod.WriteView(block)
			block.job_count = state.job_count
			block.pair_count = state.pair_count
			block.jobs = state.jobs_address
			block.clusters = cluster_lod.GetTable():GetAddress()
			block.tlas = import("goluwa/render3d/scene/instances.lua").GetTables():GetAddress()
			block.refs = state.refs_address
			block.infos = state.infos_address
			block.pools = deformed_copies.GetPoolsAddress()
			block.bent_items = state.bent_items and state.bent_items:GetDeviceAddress() or 0
			block.counters = state.bent_counters and state.bent_counters:GetDeviceAddress() or 0
			block.bend_pixel_scale = (deformed_copies.GetAssignConstants())
			block.bend_max_distance = deformed_copies.GetMaxDistance()
			return block
		end,
		Shader = [[
			#extension GL_EXT_shader_explicit_arithmetic_types_int64 : require
			]] .. format.CLUSTER_GLSL .. JOB_GLSL .. cluster_rt.TRIANGLE_CLUSTER_ARGS_GLSL .. deformed_copies.POOL_GLSL .. [[
			layout(buffer_reference, scalar) readonly buffer StaticArgs { cluster_triangle_args a[]; };
			layout(buffer_reference, scalar) readonly buffer BendPools { bend_pool p[]; };
			layout(buffer_reference, scalar) writeonly buffer BentItems { uvec4 i[]; };
			layout(buffer_reference, scalar) buffer Counters { uint c[]; };

			struct tlas_instance {
				float m[12];
				uint custom_and_mask;
				uint flags;
				uint64_t blas;
			};

			layout(buffer_reference, scalar) readonly buffer JobArray { cluster_job j[]; };
			layout(buffer_reference, scalar) readonly buffer ClusterArray { cluster_record c[]; };
			layout(buffer_reference, scalar) readonly buffer TLASArray { tlas_instance t[]; };
			layout(buffer_reference, scalar) readonly buffer RangeArray { uvec2 r[]; };
			layout(buffer_reference, scalar) readonly buffer AddressArray { uint64_t a[]; };
			layout(buffer_reference, scalar) buffer RefArray { uint64_t a[]; };
			layout(buffer_reference, scalar) buffer InfoArray { uvec4 i[]; };

			vec3 transform_point(float m[12], vec3 p) {
				return vec3(
					dot(vec3(m[0], m[1], m[2]), p) + m[3],
					dot(vec3(m[4], m[5], m[6]), p) + m[7],
					dot(vec3(m[8], m[9], m[10]), p) + m[11]
				);
			}

			]] .. cluster_lod.GetViewGLSL("compute") .. [[

			void main() {
				uint g = gl_GlobalInvocationID.x;

				if (g >= uint(compute.pair_count)) return;

				JobArray jobs = JobArray(compute.jobs);
				uint lo = 0u;
				uint hi = uint(compute.job_count) - 1u;

				while (lo < hi) {
					uint mid = (lo + hi + 1u) >> 1;

					if (jobs.j[mid].pair_base <= g) lo = mid; else hi = mid - 1u;
				}

				cluster_job job = jobs.j[lo];
				uint r = g - job.pair_base;

				if (r >= job.record_count) return;

				cluster_record c = ClusterArray(compute.clusters).c[job.record_base + r];
				tlas_instance t = TLASArray(compute.tlas).t[job.instance];
				float scale = max(length(vec3(t.m[0], t.m[4], t.m[8])), max(length(vec3(t.m[1], t.m[5], t.m[9])), length(vec3(t.m[2], t.m[6], t.m[10]))));

				if (!cluster_lod_fine_enough(c.error * scale, transform_point(t.m, c.lod.xyz), c.lod.w * scale)) return;
				if (c.parent_error < 1e29 && cluster_lod_fine_enough(c.parent_error * scale, transform_point(t.m, c.parent.xyz), c.parent.w * scale)) return;

				uvec2 range = RangeArray(job.sub_ranges).r[r];
				uint at = atomicAdd(InfoArray(compute.infos).i[lo].x, range.y);

				// near enough for its bending to show: its clusters are bent and built this frame, the scatter pass fills these refs
				if (job.bend_pool != 0u) {
					float reach = min(BendPools(compute.pools).p[job.bend_pool].motion * compute.bend_pixel_scale, compute.bend_max_distance);

					if (reach > 0.0 && distance(compute.cluster_camera, vec3(t.m[3], t.m[7], t.m[11])) <= reach) {
						StaticArgs args = StaticArgs(job.args);
						uint vertices = 0u;

						for (uint s = 0u; s < range.y; s++) {
							vertices += (args.a[range.x + s].counts >> 9u) & 511u;
						}

						Counters counters = Counters(compute.counters);
						uint item = atomicAdd(counters.c[0], range.y);
						uint offset = atomicAdd(counters.c[1], vertices);
						BentItems items = BentItems(compute.bent_items);

						for (uint s = 0u; s < range.y; s++) {
							items.i[item + s] = uvec4(lo, range.x + s, job.ref_base + at + s, offset);
							offset += (args.a[range.x + s].counts >> 9u) & 511u;
						}

						return;
					}
				}

				AddressArray clas = AddressArray(job.clas_addresses);
				RefArray refs = RefArray(compute.refs);

				for (uint s = 0u; s < range.y; s++) {
					refs.a[job.ref_base + at + s] = clas.a[range.x + s];
				}
			}
		]],
	}
	return select_pipeline
end

local bend_pipeline, scatter_pipeline

local function get_bend_pipeline()
	if bend_pipeline then return bend_pipeline end

	deformation = deformation or import("goluwa/render3d/animation/deformation.lua")
	atmosphere = atmosphere or import("goluwa/render3d/sky/atmosphere.lua")
	bend_pipeline = EasyPipelineCompute.New{
		Name = "cluster_rt_bend",
		LocalSize = {x = BEND_LOCAL_SIZE, y = 1, z = 1},
		Block = {
			{"jobs", "uint64_t"},
			{"tlas", "uint64_t"},
			{"pools", "uint64_t"},
			{"bent_items", "uint64_t"},
			{"counters", "uint64_t"},
			{"bent_positions", "uint64_t"},
			{"bent_args", "uint64_t"},
			{"camera_position", "vec4"},
			{"pixel_scale", "float"},
			{"time", "float"},
			{"prev_time", "float"},
			{"detail_time", "float"},
			{"prev_detail_time", "float"},
		},
		Write = function(self, block)
			local position, pixel_scale = deformation.GetView()
			block.jobs = state.jobs_address
			block.tlas = import("goluwa/render3d/scene/instances.lua").GetTables():GetAddress()
			block.pools = deformed_copies.GetPoolsAddress()
			block.bent_items = state.bent_items:GetDeviceAddress()
			block.counters = state.bent_counters:GetDeviceAddress()
			block.bent_positions = state.bent_positions:GetDeviceAddress()
			block.bent_args = state.bent_args:GetDeviceAddress()
			block.camera_position[0] = position.x
			block.camera_position[1] = position.y
			block.camera_position[2] = position.z
			block.pixel_scale = pixel_scale
			block.time = atmosphere.GetWindTime()
			block.prev_time = atmosphere.GetPreviousWindTime()
			block.detail_time = atmosphere.GetWindDetailTime()
			block.prev_detail_time = atmosphere.GetPreviousWindDetailTime()
			return block
		end,
		Shader = [[
			#extension GL_EXT_shader_explicit_arithmetic_types_int64 : require
			]] .. JOB_GLSL .. cluster_rt.TRIANGLE_CLUSTER_ARGS_GLSL .. deformed_copies.POOL_GLSL .. [[
			struct tlas_instance {
				float m[12];
				uint custom_and_mask;
				uint flags;
				uint64_t blas;
			};
			struct cluster_instantiate_args {
				uint cluster_id_offset;
				uint geometry_index_offset;
				uint64_t template_address;
				uint64_t vertex_buffer;
				uint64_t vertex_stride;
			};

			layout(buffer_reference, scalar) readonly buffer JobArray { cluster_job j[]; };
			layout(buffer_reference, scalar) readonly buffer TLASArray { tlas_instance t[]; };
			layout(buffer_reference, scalar) readonly buffer BendPools { bend_pool p[]; };
			layout(buffer_reference, scalar) readonly buffer BentItems { uvec4 i[]; };
			layout(buffer_reference, scalar) readonly buffer Counters { uint c[]; };
			layout(buffer_reference, scalar) readonly buffer StaticArgs { cluster_triangle_args a[]; };
			layout(buffer_reference, scalar) readonly buffer TemplateArray { uint64_t a[]; };
			layout(buffer_reference, scalar) readonly buffer VertexIds { uint v[]; };
			layout(buffer_reference, scalar) writeonly buffer BentPositions { float v[]; };
			layout(buffer_reference, scalar) writeonly buffer InstantiateArgs { cluster_instantiate_args a[]; };
			layout(buffer_reference, scalar) readonly buffer BendSource { float v[]; };

			]] .. vertex_layout.BuildGlslAccessors("bend_source", "BendSource") .. [[

			bend_pool_animation vertex_animation;
			mat4 bend_world;

			]] .. deformation.BuildGlsl("bend_world", "compute.camera_position.xyz", "compute.pixel_scale") .. [[

			void main() {
				uint g = gl_WorkGroupID.y * ]] .. ROW .. [[u + gl_WorkGroupID.x;

				if (g >= Counters(compute.counters).c[0]) return;

				uvec4 item = BentItems(compute.bent_items).i[g];
				cluster_job job = JobArray(compute.jobs).j[item.x];
				cluster_triangle_args arg = StaticArgs(job.args).a[item.y];
				uint count = (arg.counts >> 9u) & 511u;
				uint first = uint((arg.vertex_buffer - job.positions) / 12ul);

				if (gl_LocalInvocationID.x == 0u) {
					cluster_instantiate_args a;
					a.cluster_id_offset = 0u;
					a.geometry_index_offset = 0u;
					a.template_address = TemplateArray(job.templates).a[item.y];
					a.vertex_buffer = compute.bent_positions + uint64_t(item.w) * 12ul;
					a.vertex_stride = 12ul;
					InstantiateArgs(compute.bent_args).a[g] = a;
				}

				vertex_animation = BendPools(compute.pools).p[job.bend_pool].animation;
				vertex_animation.Time = compute.time;
				vertex_animation.PrevTime = compute.prev_time;
				vertex_animation.DetailTime = compute.detail_time;
				vertex_animation.PrevDetailTime = compute.prev_detail_time;
				tlas_instance t = TLASArray(compute.tlas).t[job.instance];
				bend_world = mat4(
					vec4(t.m[0], t.m[4], t.m[8], 0.0),
					vec4(t.m[1], t.m[5], t.m[9], 0.0),
					vec4(t.m[2], t.m[6], t.m[10], 0.0),
					vec4(t.m[3], t.m[7], t.m[11], 1.0)
				);
				mat3 to_local = inverse(mat3(bend_world));
				BendSource source = BendSource(job.source);
				VertexIds ids = VertexIds(job.vertex_ids);
				BentPositions positions = BentPositions(compute.bent_positions);

				for (uint v = gl_LocalInvocationID.x; v < count; v += ]] .. BEND_LOCAL_SIZE .. [[u) {
					uint vertex = ids.v[first + v];
					vec3 position = bend_source_position(source, vertex);
					position += to_local * deform(position, bend_source_normal(source, vertex), vertex, bend_world, false).offset;
					uint at = (item.w + v) * 3u;
					positions.v[at] = position.x;
					positions.v[at + 1u] = position.y;
					positions.v[at + 2u] = position.z;
				}
			}
		]],
	}
	return bend_pipeline
end

local function get_scatter_pipeline()
	if scatter_pipeline then return scatter_pipeline end

	scatter_pipeline = EasyPipelineCompute.New{
		Name = "cluster_rt_bent_refs",
		LocalSize = {x = 64, y = 1, z = 1},
		Block = {
			{"bent_items", "uint64_t"},
			{"counters", "uint64_t"},
			{"bent_clas", "uint64_t"},
			{"refs", "uint64_t"},
		},
		Write = function(self, block)
			block.bent_items = state.bent_items:GetDeviceAddress()
			block.counters = state.bent_counters:GetDeviceAddress()
			block.bent_clas = state.bent_clas_addresses:GetDeviceAddress()
			block.refs = state.refs_address
			return block
		end,
		Shader = [[
			#extension GL_EXT_shader_explicit_arithmetic_types_int64 : require
			layout(buffer_reference, scalar) readonly buffer BentItems { uvec4 i[]; };
			layout(buffer_reference, scalar) readonly buffer Counters { uint c[]; };
			layout(buffer_reference, scalar) readonly buffer AddressArray { uint64_t a[]; };
			layout(buffer_reference, scalar) writeonly buffer RefArray { uint64_t a[]; };

			void main() {
				uint g = gl_GlobalInvocationID.x;

				if (g >= Counters(compute.counters).c[0]) return;

				RefArray(compute.refs).a[BentItems(compute.bent_items).i[g].z] = AddressArray(compute.bent_clas).a[g];
			}
		]],
	}
	return scatter_pipeline
end

local function power_of_two(value, minimum)
	return math.max(minimum, 2 ^ math.ceil(math.log(math.max(value, 1)) / math.log(2)))
end

local function ensure_capacity(job_count, ref_count, max_refs, instance_capacity)
	local grow_jobs = job_count > state.job_capacity
	local grow_refs = ref_count > state.ref_capacity or max_refs > state.max_refs
	local grow_instances = instance_capacity > state.instance_capacity

	if not (grow_jobs or grow_refs or grow_instances) then return end

	render.GetDevice():WaitIdle()
	state.job_capacity = math.max(state.job_capacity, power_of_two(job_count, 64))
	state.ref_capacity = math.max(state.ref_capacity, power_of_two(ref_count, 1024))
	state.max_refs = math.max(state.max_refs, power_of_two(max_refs, 256))
	state.instance_capacity = math.max(state.instance_capacity, power_of_two(instance_capacity, 1024))

	for _, key in ipairs{"jobs_buffer", "refs_buffer", "infos_buffer", "job_of_buffer"} do
		if state[key] then state[key]:Remove() end
	end

	for _, slot in ipairs(state.slots) do
		slot.storage:Remove()
		slot.addresses:Remove()
	end

	state.jobs_buffer = create_buffer(
		state.job_capacity * ffi.sizeof(JobType),
		{"shader_device_address", "storage_buffer", "transfer_dst"},
		"cluster_rt_jobs"
	)
	state.refs_buffer = create_buffer(
		state.ref_capacity * 8,
		{
			"shader_device_address",
			"storage_buffer",
			"acceleration_structure_build_input_read_only_khr",
		},
		"cluster_rt_refs"
	)
	state.infos_buffer = create_buffer(
		state.job_capacity * BLAS_INFO_BYTES + 16,
		{
			"shader_device_address",
			"storage_buffer",
			"transfer_dst",
			"acceleration_structure_build_input_read_only_khr",
			"transfer_src",
		},
		"cluster_rt_infos"
	)
	state.job_of_buffer = create_buffer(
		state.instance_capacity * 4,
		{"shader_device_address", "storage_buffer", "transfer_dst"},
		"cluster_rt_job_of"
	)
	state.jobs_address = state.jobs_buffer:GetDeviceAddress()
	state.refs_address = state.refs_buffer:GetDeviceAddress()
	state.infos_address = state.infos_buffer:GetDeviceAddress()
	state.job_count_address = state.infos_address + state.job_capacity * BLAS_INFO_BYTES
	state.jobs_cpu = ffi.new("uint8_t[?]", state.job_capacity * ffi.sizeof(JobType))
	state.infos_cpu = ffi.new("uint8_t[?]", state.job_capacity * BLAS_INFO_BYTES + 16)
	state.job_of_cpu = ffi.new("uint32_t[?]", state.instance_capacity)
	state.job_of_dirty = true
	local commands = cluster_rt.NewCommands(OP_BUILD_CLUSTERS_BOTTOM_LEVEL, state.job_capacity)
	local bottom = BottomLevelInput()
	bottom[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_CLUSTERS_BOTTOM_LEVEL_INPUT_NV
	bottom[0].maxTotalClusterCount = state.ref_capacity
	bottom[0].maxClusterCountPerAccelerationStructure = state.max_refs
	commands[0].input.opInput.pClustersBottomLevel = bottom
	local storage_size, scratch_size = cluster_rt.GetBuildSizes(commands[0].input)
	state.blas_commands = commands
	state.blas_bottom = bottom
	state.blas_scratch_size = scratch_size
	state.slots = {}

	for i = 1, RING do
		state.slots[i] = {
			storage = create_buffer(
				storage_size,
				{"acceleration_structure_storage_khr", "shader_device_address"},
				"cluster_rt_blas"
			),
			addresses = create_buffer(
				state.job_capacity * 8,
				{"shader_device_address", "storage_buffer", "transfer_src"},
				"cluster_rt_blas_addresses"
			),
		}
	end
end

-- every cluster of every bending job could be in its cut, so the bent buffers hold that many and the gpu never runs out
local function ensure_bent_capacity(items, vertices, triangles, max_triangles, max_vertices)
	if items == 0 then return end

	if
		items <= (
			state.bent_capacity or
			0
		)
		and
		vertices <= state.bent_vertex_capacity and
		triangles <= state.bent_triangle_capacity and
		max_triangles <= state.bent_max_triangles and
		max_vertices <= state.bent_max_vertices
	then
		return
	end

	render.GetDevice():WaitIdle()
	state.bent_capacity = math.max(state.bent_capacity or 0, power_of_two(items, 256))
	state.bent_vertex_capacity = math.max(state.bent_vertex_capacity or 0, power_of_two(vertices, 4096))
	state.bent_triangle_capacity = math.max(state.bent_triangle_capacity or 0, power_of_two(triangles, 4096))
	state.bent_max_triangles = math.max(state.bent_max_triangles or 0, max_triangles)
	state.bent_max_vertices = math.max(state.bent_max_vertices or 0, max_vertices)

	for _, key in ipairs{
		"bent_items",
		"bent_positions",
		"bent_args",
		"bent_clas_addresses",
		"bent_counters",
	} do
		if state[key] then state[key]:Remove() end
	end

	for _, buffer in ipairs(state.bent_clas or {}) do
		buffer:Remove()
	end

	local addressed = {
		"shader_device_address",
		"storage_buffer",
		"acceleration_structure_build_input_read_only_khr",
	}
	state.bent_items = create_buffer(state.bent_capacity * BENT_ITEM_BYTES, addressed, "cluster_rt_bent_items")
	state.bent_positions = create_buffer(state.bent_vertex_capacity * 12, addressed, "cluster_rt_bent_positions")
	state.bent_args = create_buffer(state.bent_capacity * INSTANTIATE_ARGS_BYTES, addressed, "cluster_rt_bent_args")
	state.bent_clas_addresses = create_buffer(state.bent_capacity * 8, addressed, "cluster_rt_bent_clas_addresses")
	state.bent_counters = create_buffer(
		16,
		{
			"shader_device_address",
			"storage_buffer",
			"transfer_dst",
			"acceleration_structure_build_input_read_only_khr",
		},
		"cluster_rt_bent_counters"
	)
	local commands = cluster_rt.NewCommands(cluster_rt.OP_INSTANTIATE_TRIANGLE_CLUSTER, state.bent_capacity)
	commands[0].input.flags = BUILD_PREFER_FAST_TRACE + BUILD_ALLOW_CLUSTER_OPACITY_MICROMAPS
	local triangle_input = TriangleInput()
	triangle_input[0].sType = vk.VkStructureType.VK_STRUCTURE_TYPE_CLUSTER_ACCELERATION_STRUCTURE_TRIANGLE_CLUSTER_INPUT_NV
	triangle_input[0].vertexFormat = FORMAT_R32G32B32_SFLOAT
	triangle_input[0].maxGeometryIndexValue = 0
	triangle_input[0].maxClusterUniqueGeometryCount = 1
	triangle_input[0].maxClusterTriangleCount = state.bent_max_triangles
	triangle_input[0].maxClusterVertexCount = state.bent_max_vertices
	triangle_input[0].maxTotalTriangleCount = state.bent_triangle_capacity
	triangle_input[0].maxTotalVertexCount = state.bent_vertex_capacity
	triangle_input[0].minPositionTruncateBitCount = 0
	commands[0].input.opInput.pTriangleClusters = triangle_input
	local size, scratch_size = cluster_rt.GetBuildSizes(commands[0].input)
	state.bent_commands = commands
	state.bent_triangle_input = triangle_input
	state.bent_scratch_size = scratch_size
	state.bent_clas = {}

	for i = 1, RING do
		state.bent_clas[i] = create_buffer(
			size,
			{"acceleration_structure_storage_khr", "shader_device_address"},
			"cluster_rt_bent_clas"
		)
	end
end

local function build_jobs()
	local instances = import("goluwa/render3d/scene/instances.lua")
	local tlas_table = instances.GetTables()

	if
		state.built_serial == row_serial and
		state.instance_capacity >= tlas_table.capacity
	then
		return
	end

	local list = {}
	local pairs_total, refs_total, max_refs = 0, 0, 0
	local bent_items, bent_vertices, bent_triangles = 0, 0, 0
	local max_triangles, max_vertices = 0, 0

	for id, polygon3d in pairs(rows) do
		local hierarchy = hierarchies[polygon3d]

		if hierarchy and hierarchy.built then
			local bend = bends[id]
			list[#list + 1] = {id = id, hierarchy = hierarchy, bend = bend}
			pairs_total = pairs_total + hierarchy.record_count
			refs_total = refs_total + hierarchy.sub_count
			max_refs = math.max(max_refs, hierarchy.sub_count)

			if bend then
				bent_items = bent_items + hierarchy.sub_count
				bent_vertices = bent_vertices + hierarchy.position_total
				bent_triangles = bent_triangles + hierarchy.triangle_total
				max_triangles = math.max(max_triangles, hierarchy.max_cluster_triangles)
				max_vertices = math.max(max_vertices, hierarchy.max_cluster_vertices)
			end
		end
	end

	ensure_capacity(#list, refs_total, max_refs, tlas_table.capacity)
	ensure_bent_capacity(bent_items, bent_vertices, bent_triangles, max_triangles, max_vertices)
	state.has_bent = bent_items > 0

	table.sort(list, function(a, b)
		return a.id < b.id
	end)

	local jobs = ffi.cast(JobPointer, state.jobs_cpu)
	local infos = ffi.cast(BLASInfoPointer, state.infos_cpu)
	ffi.fill(state.job_of_cpu, state.instance_capacity * 4, 0xFF)
	local pair_base, ref_base = 0, 0
	state.job_ids = {}

	for i, item in ipairs(list) do
		state.job_ids[i] = item.id
		local job = jobs[i - 1]
		local hierarchy = item.hierarchy
		job.instance = item.id
		job.record_base = hierarchy.record_base
		job.record_count = hierarchy.record_count
		job.pair_base = pair_base
		job.sub_ranges = hierarchy.sub_ranges_address
		job.clas_addresses = hierarchy.clas_addresses_address
		job.ref_base = ref_base
		local omm = micromaps[item.id] or 0

		if omm ~= 0 then
			local set = acquire_built(hierarchy, omm, OP_BUILD_TRIANGLE_CLUSTER)

			if set.built then job.clas_addresses = set.address end
		end

		job.bend_pool = item.bend and item.bend.pool or 0
		job.args = hierarchy.args_address
		job.templates = item.bend and
			acquire_built(hierarchy, omm, cluster_rt.OP_BUILD_TRIANGLE_CLUSTER_TEMPLATE).address or
			0
		job.vertex_ids = hierarchy.vertex_ids_address
		job.positions = hierarchy.positions_address
		job.source = item.bend and item.bend.source or 0
		infos[i - 1].count = 0
		infos[i - 1].stride = 8
		infos[i - 1].address = state.refs_address + ref_base * 8
		state.job_of_cpu[item.id] = i - 1
		pair_base = pair_base + hierarchy.record_count
		ref_base = ref_base + hierarchy.sub_count
	end

	ffi.cast("uint32_t *", state.infos_cpu + state.job_capacity * BLAS_INFO_BYTES)[0] = #list
	state.job_count = #list
	state.pair_count = pairs_total
	state.built_serial = row_serial
	state.job_of_dirty = true
end

local function upload(cmd, buffer, source, bytes, destination)
	local data = ffi.cast("uint8_t *", source)
	destination = destination or 0

	for offset = 0, bytes - 1, 65536 do
		cmd:UpdateBuffer(buffer, destination + offset, math.min(65536, bytes - offset), data + offset)
	end
end

function cluster_rt.Build(cmd)
	state.ready = false
	collect_retired()

	if not cluster_rt.IsEnabled() then return end

	build_pending(cmd)
	meshes.SetClusterIndexAddress(index_pool.GetBuffer():GetDeviceAddress())

	if not next(rows) then return end

	check_micromaps()
	build_jobs()

	if state.job_count == 0 then return end

	-- jobs made before a set was built point at the plain one
	if build_pending_templates(cmd) then row_serial = row_serial + 1 end

	local slot = state.slots[system.GetFrameNumber() % RING + 1]
	cmd:PipelineBarrier{
		srcStage = "all_commands",
		dstStage = "transfer",
		memoryBarrier = true,
	}
	upload(cmd, state.jobs_buffer, state.jobs_cpu, state.job_count * ffi.sizeof(JobType))
	upload(cmd, state.infos_buffer, state.infos_cpu, state.job_count * BLAS_INFO_BYTES)
	upload(
		cmd,
		state.infos_buffer,
		state.infos_cpu + state.job_capacity * BLAS_INFO_BYTES,
		4,
		state.job_capacity * BLAS_INFO_BYTES
	)

	if state.job_of_dirty then
		upload(cmd, state.job_of_buffer, state.job_of_cpu, state.instance_capacity * 4)
		state.job_of_dirty = false
	end

	if state.has_bent then cmd:FillBuffer(state.bent_counters, 0, 16, 0) end

	cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
	get_select_pipeline():Dispatch(cmd, math.ceil(state.pair_count / 64), 1, 1, 1)

	if state.has_bent then
		local cmd_build = render.GetDevice():GetExtension("vkCmdBuildClusterAccelerationStructureIndirectNV")
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
		local groups = state.bent_capacity
		get_bend_pipeline():Dispatch(cmd, math.min(groups, ROW), math.ceil(groups / ROW), 1, 1)
		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = "acceleration_structure_build_khr",
			memoryBarrier = true,
		}
		local bent = state.bent_commands
		bent[0].input.opInput.pTriangleClusters = state.bent_triangle_input
		bent[0].dstImplicitData = state.bent_clas[system.GetFrameNumber() % RING + 1]:GetDeviceAddress()
		bent[0].scratchData = ensure_scratch(math.max(state.bent_scratch_size, state.blas_scratch_size)):GetDeviceAddress()
		bent[0].dstAddressesArray.deviceAddress = state.bent_clas_addresses:GetDeviceAddress()
		bent[0].dstAddressesArray.stride = 8
		bent[0].dstAddressesArray.size = state.bent_capacity * 8
		bent[0].srcInfosArray.deviceAddress = state.bent_args:GetDeviceAddress()
		bent[0].srcInfosArray.stride = INSTANTIATE_ARGS_BYTES
		bent[0].srcInfosArray.size = state.bent_capacity * INSTANTIATE_ARGS_BYTES
		bent[0].srcInfosCount = state.bent_counters:GetDeviceAddress()
		cmd_build(cmd.ptr[0], bent)
		cmd:PipelineBarrier{
			srcStage = "acceleration_structure_build_khr",
			dstStage = "compute",
			memoryBarrier = true,
		}
		get_scatter_pipeline():Dispatch(cmd, math.ceil(state.bent_capacity / 64), 1, 1, 1)
	end

	-- the bottom level build reuses the scratch the instantiation just wrote
	cmd:PipelineBarrier{
		srcStage = {"compute", "acceleration_structure_build_khr"},
		dstStage = "acceleration_structure_build_khr",
		memoryBarrier = true,
	}
	local commands = state.blas_commands
	commands[0].input.opInput.pClustersBottomLevel = state.blas_bottom
	commands[0].dstImplicitData = slot.storage:GetDeviceAddress()
	commands[0].scratchData = ensure_scratch(math.max(state.blas_scratch_size, state.bent_scratch_size or 0)):GetDeviceAddress()
	commands[0].dstAddressesArray.deviceAddress = slot.addresses:GetDeviceAddress()
	commands[0].dstAddressesArray.stride = 8
	commands[0].dstAddressesArray.size = state.job_capacity * 8
	commands[0].srcInfosArray.deviceAddress = state.infos_address
	commands[0].srcInfosArray.stride = BLAS_INFO_BYTES
	commands[0].srcInfosArray.size = state.job_capacity * BLAS_INFO_BYTES
	commands[0].srcInfosCount = state.job_count_address
	render.GetDevice():GetExtension("vkCmdBuildClusterAccelerationStructureIndirectNV")(cmd.ptr[0], commands)
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = {"compute", "acceleration_structure_build_khr"},
		memoryBarrier = true,
	}
	state.blas_addresses_address = slot.addresses:GetDeviceAddress()
	state.last_slot = slot
	state.ready = true
end

function cluster_rt.GetTLASOverride()
	if not state.ready then return 0, 0, 0 end

	return state.job_of_buffer:GetDeviceAddress(),
	state.blas_addresses_address,
	state.instance_capacity
end

function cluster_rt.ReadSelectedCounts()
	local counts = {}

	if not state.ready then return counts end

	local bytes = state.job_count * BLAS_INFO_BYTES
	local staging = create_buffer(bytes, {"transfer_dst"}, "cluster_rt_readback", true)
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local region = ffi.new(ffi.typeof("$[1]", vk.VkBufferCopy))
	region[0].size = bytes
	cmd:CopyBuffer(state.infos_buffer, staging, region, 1)
	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
	local infos = ffi.cast(BLASInfoPointer, staging:Map())

	for i, id in ipairs(state.job_ids) do
		counts[id] = infos[i - 1].count
	end

	staging:Remove()
	return counts
end

function cluster_rt.GetStats()
	local hierarchy_count, clas_count = 0, 0

	for _, hierarchy in pairs(hierarchies) do
		hierarchy_count = hierarchy_count + 1
		clas_count = clas_count + hierarchy.sub_count
	end

	return {
		hierarchies = hierarchy_count,
		clas = clas_count,
		instances = state.job_count,
		refs = state.ref_capacity,
	}
end

return cluster_rt
