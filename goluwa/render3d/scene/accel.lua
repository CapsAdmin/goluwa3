local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local AccelerationStructure = import("goluwa/render/vulkan/internal/acceleration_structure.lua")
local QueryPool = import("goluwa/render/vulkan/internal/query_pool.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local POSITION_FIELD = vertex_layout.Get("position")
local pvars = import("goluwa/cli/pvars.lua")
local checkpoints = import("goluwa/render/vulkan/internal/checkpoints.lua")
local ray_query_emulation = import("goluwa/render/vulkan/internal/ray_query_emulation.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local accel = {}
pvars.StartGroup("Rendering", "Ray tracing", {store = false})
local compaction = pvars.Setup2{
	key = "r_rt_blas_compaction",
	default = true,
	help = "static bottom level structures are rebuilt into their compacted size once the gpu has built them, smaller structures are cheaper to traverse",
}
pvars.EndGroup()
local vk = vulkan.vk
local VkRangeInfoArray = ffi.typeof("$[?]", vk.VkAccelerationStructureBuildRangeInfoKHR)
local VkRangePointerArray = ffi.typeof("const $*[?]", vk.VkAccelerationStructureBuildRangeInfoKHR)
local VkGeometryArray = ffi.typeof("$[?]", vk.VkAccelerationStructureGeometryKHR)
local VkBuildInfoArray = ffi.typeof("$[?]", vk.VkAccelerationStructureBuildGeometryInfoKHR)
local VkOpacityMicromapArray = ffi.typeof("$[?]", vk.VkAccelerationStructureTrianglesOpacityMicromapEXT)
local VkAccelerationStructureArray = ffi.typeof("$[?]", vk.VkAccelerationStructureKHR)
local VkCopyInfo = ffi.typeof("$[1]", vk.VkCopyAccelerationStructureInfoKHR)
local COPY_MODE_COMPACT = 1
local QUERY_RESULT_64 = 1
local VK_GEOMETRY_TYPE_TRIANGLES = 0
local VK_GEOMETRY_TYPE_INSTANCES = 2
local VK_INDEX_TYPE_UINT16 = 0
local VK_INDEX_TYPE_UINT32 = 1
local VK_INDEX_TYPE_NONE = 1000165000
local BUILD_ALLOW_UPDATE = 1
local BUILD_ALLOW_COMPACTION = 2
local BUILD_PREFER_FAST_TRACE = 4
local BUILD_MODE_UPDATE = 1
local BLAS_ALIGN = 256
local BLAS_POOL_BYTES = 64 * 1024 * 1024
local SCRATCH_BUDGET = 256 * 1024 * 1024
accel.INSTANCE_BYTE_SIZE = ffi.sizeof(vk.VkAccelerationStructureInstanceKHR)
accel.INSTANCE_FACING_CULL_DISABLE = 0x01000000
accel.INSTANCE_FORCE_OPAQUE = 0x04000000
local pools = {}
local pending_free = {}
local compact_batches = {}
local query_pools = {}
local QUERY_CAPACITY = 1024
local tlas_slots = {}
local current_slot
local placeholder
local scratch
local scratch_address
local scratch_alignment

local function range_class(n)
	if n <= 16 then return n end

	local step = 1

	while step * 16 <= n do
		step = step * 2
	end

	return math.ceil(n / step) * step
end

local function pool_alloc(size)
	local units = range_class(math.ceil(size / BLAS_ALIGN))

	for _, pool in ipairs(pools) do
		local list = pool.free[units]

		if list and list[1] then
			local offset = list[#list]
			list[#list] = nil
			return pool, offset, units
		end

		if pool.top + units <= pool.capacity then
			local offset = pool.top
			pool.top = pool.top + units
			return pool, offset, units
		end
	end

	local capacity = math.max(math.ceil(BLAS_POOL_BYTES / BLAS_ALIGN), units)
	local pool = {
		buffer = render.CreateBuffer{
			byte_size = capacity * BLAS_ALIGN,
			buffer_usage = render.GetDevice().ray_query_emulated and
				{"storage_buffer", "shader_device_address"} or
				{"acceleration_structure_storage_khr", "shader_device_address"},
			memory_property = {"device_local"},
			label = "scene_blas_pool",
		},
		capacity = capacity,
		top = units,
		free = {},
	}
	pools[#pools + 1] = pool
	return pool, 0, units
end

function accel.ReleaseBLAS(record)
	if not record.blas then return end

	pending_free[#pending_free + 1] = {
		frame = system.GetFrameNumber(),
		pool = record.pool,
		offset = record.offset,
		units = record.units,
		blas = record.blas,
	}

	if record.compact then
		record.compact.frame = system.GetFrameNumber()
		pending_free[#pending_free + 1] = record.compact
		record.compact = nil
	end

	record.blas = nil
	record.pool = nil
	record.address = 0
end

function accel.Update()
	local frame = system.GetFrameNumber()
	local delay = render.GetSwapchainImageCount() + 1
	local keep = {}

	for _, item in ipairs(pending_free) do
		if item.frame <= frame - delay then
			local free = item.pool.free
			free[item.units] = free[item.units] or {}
			table.insert(free[item.units], item.offset)
			item.blas:Remove()
		else
			keep[#keep + 1] = item
		end
	end

	pending_free = keep
end

local function ensure_scratch(size)
	if scratch and scratch:GetSize() >= size then return end

	if scratch then
		scratch:Remove()
		render.GetDevice():WaitIdle()
	end

	scratch = render.CreateBuffer{
		byte_size = math.max(size, 1024 * 1024),
		buffer_usage = {"shader_device_address", "storage_buffer"},
		memory_property = {"device_local"},
		label = "scene_blas_scratch",
	}
	scratch_address = scratch:GetDeviceAddress()
end

local function barrier_between_builds(cmd)
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = "acceleration_structure_build_khr",
		bufferBarriers = {
			{
				buffer = scratch,
				srcAccessMask = "acceleration_structure_write_khr",
				dstAccessMask = "acceleration_structure_write_khr",
			},
		},
	}
end

-- deformed meshes (skinned copies, wind bent copies) refit together once their positions are written
local refits, refit_count = {}, 0

function accel.QueueRefit(record)
	refit_count = refit_count + 1
	refits[refit_count] = record
end

function accel.FlushRefits(cmd)
	if refit_count == 0 then return end

	accel.BuildBLASes(cmd, refits, refit_count)

	for i = 1, refit_count do
		refits[i] = nil
	end

	refit_count = 0
end

local function remove_nothing() end

do
	local LOCAL_SIZE = 256
	local INDEX_KINDS = {
		[true] = ray_query_emulation.INDEX_UINT32,
		[false] = ray_query_emulation.INDEX_UINT16,
	}
	local emulated_blas = {Remove = remove_nothing}
	local pipeline
	local current

	local function get_pipeline()
		if pipeline then return pipeline end

		pipeline = EasyPipelineCompute.New{
			Name = "scene_blas_emulated_build",
			DescriptorSetCount = 1,
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			Block = {
				{"blas", "uint64_t"},
				{"vertices", "uint64_t"},
				{"indices", "uint64_t"},
				{"stride", "int"},
				{"index_kind", "int"},
				{"triangle_count", "int"},
				{"leaf_count", "int"},
			},
			Write = function(self, block)
				block.blas = current.address
				block.vertices = current.vertex_address + POSITION_FIELD.offset
				block.indices = current.index_address
				block.stride = current.vertex_stride
				block.index_kind = current.index_address ~= 0 and
					INDEX_KINDS[not not current.index_is_32] or
					ray_query_emulation.INDEX_NONE
				block.triangle_count = current.triangle_count
				block.leaf_count = ray_query_emulation.GetLeafCount(current.triangle_count)
				return block
			end,
			CustomDeclarations = ray_query_emulation.TRIANGLE_GLSL .. [[
				struct rq_blas_out_t {
					uint64_t vertices;
					uint64_t indices;
					uint stride;
					uint index_kind;
					uint triangle_count;
					uint leaf_count;
					float nodes[];
				}; typealias rq_blas_out = Ptr<rq_blas_out_t>;

				void rq_store_node(rq_blas_out blas, uint node, float3 lo, float3 hi) {
					uint at = node * 6u;
					blas.nodes[at] = lo.x;
					blas.nodes[at + 1u] = lo.y;
					blas.nodes[at + 2u] = lo.z;
					blas.nodes[at + 3u] = hi.x;
					blas.nodes[at + 4u] = hi.y;
					blas.nodes[at + 5u] = hi.z;
				}
			]],
			Shader = [[
				void main() {
					rq_blas_out blas = rq_blas_out(compute.blas);
					uint lane = workgroup_thread_id.x;
					uint leaves = uint(compute.leaf_count);
					uint first_leaf = leaves - 1u;
					uint stride = uint(compute.stride);
					uint index_kind = uint(compute.index_kind);
					uint triangle_count = uint(compute.triangle_count);

					if (lane == 0u) {
						blas.vertices = compute.vertices;
						blas.indices = compute.indices;
						blas.stride = stride;
						blas.index_kind = index_kind;
						blas.triangle_count = triangle_count;
						blas.leaf_count = leaves;
					}

					for (uint leaf = lane; leaf < leaves; leaf += ]] .. LOCAL_SIZE .. [[u) {
						float3 lo = float3(1e30);
						float3 hi = float3(-1e30);

						for (uint k = 0u; k < ]] .. ray_query_emulation.LEAF_TRIANGLES .. [[u; k++) {
							uint primitive = leaf * ]] .. ray_query_emulation.LEAF_TRIANGLES .. [[u + k;

							if (primitive >= triangle_count) break;

							float3 v0, v1, v2;
							rq_triangle_vertices(compute.vertices, compute.indices, stride, index_kind, primitive, v0, v1, v2);
							lo = min(lo, min(v0, min(v1, v2)));
							hi = max(hi, max(v0, max(v1, v2)));
						}

						rq_store_node(blas, first_leaf + leaf, lo, hi);
					}

					for (uint count = leaves >> 1u; count > 0u; count >>= 1u) {
						DeviceMemoryBarrier();
						GroupMemoryBarrierWithGroupSync();

						for (uint j = lane; j < count; j += ]] .. LOCAL_SIZE .. [[u) {
							uint node = count - 1u + j;
							uint left = (node * 2u + 1u) * 6u;
							uint right = left + 6u;
							float3 lo = min(
								float3(blas.nodes[left], blas.nodes[left + 1u], blas.nodes[left + 2u]),
								float3(blas.nodes[right], blas.nodes[right + 1u], blas.nodes[right + 2u])
							);
							float3 hi = max(
								float3(blas.nodes[left + 3u], blas.nodes[left + 4u], blas.nodes[left + 5u]),
								float3(blas.nodes[right + 3u], blas.nodes[right + 4u], blas.nodes[right + 5u])
							);
							rq_store_node(blas, node, lo, hi);
						}
					}
				}
			]],
		}
		return pipeline
	end

	function accel.BuildEmulatedBLASes(cmd, jobs, count)
		local compute = get_pipeline()
		cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}

		for i = 1, count do
			local job = jobs[i]

			if job.blas == nil then
				local pool, offset, units = pool_alloc(ray_query_emulation.GetBLASSize(job.triangle_count))
				job.pool = pool
				job.offset = offset
				job.units = units
				job.blas = emulated_blas
				job.address = pool.buffer:GetDeviceAddress() + offset * BLAS_ALIGN
			end

			current = job
			compute:Dispatch(cmd, 1, 1, 1, 1)
		end

		current = nil
		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = {"compute", "fragment", "vertex"},
			memoryBarrier = true,
		}
	end
end

do
	local GEOMETRY_SIZE = ffi.sizeof(vk.VkAccelerationStructureGeometryKHR)
	local MICROMAP_INFO_SIZE = ffi.sizeof(vk.VkAccelerationStructureTrianglesOpacityMicromapEXT)
	local BUILD_INFO_SIZE = ffi.sizeof(vk.VkAccelerationStructureBuildGeometryInfoKHR)
	local RANGE_SIZE = ffi.sizeof(vk.VkAccelerationStructureBuildRangeInfoKHR)
	local capacity = 0
	local geometries, micromap_infos, infos, ranges, range_pointers
	-- every step into a struct makes an object, and every skinned mesh is refit every frame
	local geometry_at, triangles_at, vertex_data_at, index_data_at, info_at, scratch_data_at, range_at
	local scratch_sizes = {}

	local function reserve(count)
		capacity = math.max(count, capacity * 2)
		geometries = VkGeometryArray(capacity)
		micromap_infos = VkOpacityMicromapArray(capacity)
		infos = VkBuildInfoArray(capacity)
		ranges = VkRangeInfoArray(capacity)
		range_pointers = VkRangePointerArray(capacity)
		geometry_at, triangles_at, vertex_data_at, index_data_at = {}, {}, {}, {}
		info_at, scratch_data_at, range_at = {}, {}, {}

		for i = 1, capacity do
			local geometry = geometries[i - 1]
			local triangles = geometry.geometry.triangles
			geometry_at[i] = geometry
			triangles_at[i] = triangles
			vertex_data_at[i] = triangles.vertexData
			index_data_at[i] = triangles.indexData
			info_at[i] = infos[i - 1]
			scratch_data_at[i] = infos[i - 1].scratchData
			range_at[i] = ranges[i - 1]
			range_pointers[i - 1] = ranges + (i - 1)
		end
	end

	function accel.BuildBLASes(cmd, jobs, count)
		if render.GetDevice().ray_query_emulated then
			return accel.BuildEmulatedBLASes(cmd, jobs, count)
		end

		local device = render.GetDevice()
		scratch_alignment = scratch_alignment or
			math.max(
				tonumber(device.physical_device:GetAccelerationStructureProperties().minAccelerationStructureScratchOffsetAlignment),
				1
			)

		if count > capacity then
			reserve(count)
		else
			ffi.fill(geometries, GEOMETRY_SIZE * count)
			ffi.fill(micromap_infos, MICROMAP_INFO_SIZE * count)
			ffi.fill(infos, BUILD_INFO_SIZE * count)
			ffi.fill(ranges, RANGE_SIZE * count)
		end

		local position_format = vk.e.VkFormat(POSITION_FIELD.format)
		local total = 0
		local largest = 0
		local compact_this_batch = compaction:Get()
		local compact_jobs = {}

		for i = 1, count do
			local job = jobs[i]
			local geometry = geometry_at[i]
			geometry.sType = vk.VkStructureType.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR
			geometry.geometryType = VK_GEOMETRY_TYPE_TRIANGLES
			local triangles = triangles_at[i]
			triangles.sType = vk.VkStructureType.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_TRIANGLES_DATA_KHR
			triangles.vertexFormat = position_format
			vertex_data_at[i].deviceAddress = job.vertex_address + POSITION_FIELD.offset
			triangles.vertexStride = job.vertex_stride
			triangles.maxVertex = job.vertex_count - 1
			triangles.pNext = nil

			if job.omm and job.omm.micromap then
				local info = micromap_infos[i - 1]
				info.sType = vk.VkStructureType.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_TRIANGLES_OPACITY_MICROMAP_EXT
				info.pNext = nil
				info.indexType = VK_INDEX_TYPE_NONE
				info.indexStride = 0
				info.baseTriangle = 0
				info.usageCountsCount = 1
				info.pUsageCounts = job.omm.usage
				info.ppUsageCounts = nil
				info.micromap = job.omm.micromap.ptr[0]
				triangles.pNext = info
				job.omm.attached = true
			end

			if job.index_address ~= 0 then
				triangles.indexType = job.index_is_32 and VK_INDEX_TYPE_UINT32 or VK_INDEX_TYPE_UINT16
				index_data_at[i].deviceAddress = job.index_address
			else
				triangles.indexType = VK_INDEX_TYPE_NONE
			end

			local flags = job.allow_update and
				BUILD_PREFER_FAST_TRACE + BUILD_ALLOW_UPDATE or
				BUILD_PREFER_FAST_TRACE
			local compact = not job.allow_update and
				compact_this_batch and
				job.blas == nil and
				#compact_jobs < QUERY_CAPACITY

			if compact then flags = flags + BUILD_ALLOW_COMPACTION end

			local update = job.blas ~= nil
			local scratch_size

			if compact then compact_jobs[#compact_jobs + 1] = job end

			if update then
				scratch_size = job.scratch_size
			else
				local storage_size, build_scratch, update_scratch = AccelerationStructure.QueryBuildSize(
					device,
					{
						type = "bottom_level_khr",
						flags = flags,
						geometryCount = 1,
						pGeometries = geometry,
						maxPrimitiveCount = job.triangle_count,
					}
				)
				scratch_size = job.allow_update and math.max(build_scratch, update_scratch) or build_scratch
				job.scratch_size = scratch_size
				local pool, offset, units = pool_alloc(storage_size)
				job.pool = pool
				job.offset = offset
				job.units = units
				job.blas = AccelerationStructure.New(
					device,
					"bottom_level_khr",
					pool.buffer,
					offset * BLAS_ALIGN,
					units * BLAS_ALIGN
				)
				job.address = job.blas:Data()
			end

			scratch_size = math.ceil(scratch_size / scratch_alignment) * scratch_alignment
			scratch_sizes[i] = scratch_size
			total = total + scratch_size
			largest = math.max(largest, scratch_size)
			local info = info_at[i]
			local handle = job.blas.ptr[0]
			info.sType = 1000150000
			info.type = 1
			info.flags = flags
			info.mode = update and BUILD_MODE_UPDATE or 0

			if update then info.srcAccelerationStructure = handle end

			info.dstAccelerationStructure = handle
			info.geometryCount = 1
			info.pGeometries = geometry
			range_at[i].primitiveCount = job.triangle_count
		end

		ensure_scratch(math.max(math.min(SCRATCH_BUDGET, total), largest))
		local capacity = scratch:GetSize()
		local cmd_build = device:GetExtension("vkCmdBuildAccelerationStructuresKHR")
		cmd:PipelineBarrier{
			srcStage = "all_commands",
			dstStage = "acceleration_structure_build_khr",
			memoryBarrier = true,
		}
		local first = 0

		while first < count do
			local used = 0
			local n = 0

			while first + n < count do
				local size = scratch_sizes[first + n + 1]

				if used + size > capacity and n > 0 then break end

				scratch_data_at[first + n + 1].deviceAddress = scratch_address + used
				used = used + size
				n = n + 1
			end

			if checkpoints.enabled then checkpoints.Set(cmd, "build blas") end

			cmd_build(cmd.ptr[0], n, infos + first, range_pointers + first)
			first = first + n

			if first < count then barrier_between_builds(cmd) end
		end

		cmd:PipelineBarrier{
			srcStage = "acceleration_structure_build_khr",
			dstStage = {
				"acceleration_structure_build_khr",
				"ray_tracing_shader_khr",
				"compute",
				"fragment",
			},
			memoryBarrier = true,
		}

		if compact_jobs[1] then
			local n = #compact_jobs
			local query_pool = table.remove(query_pools) or
				QueryPool.New(device, "acceleration_structure_compacted_size_khr", QUERY_CAPACITY)
			local handles = VkAccelerationStructureArray(n)
			local blases = {}

			for i = 1, n do
				handles[i - 1] = compact_jobs[i].blas.ptr[0]
				blases[i] = compact_jobs[i].blas
			end

			query_pool:Reset(cmd, 0, n)
			device:GetExtension("vkCmdWriteAccelerationStructuresPropertiesKHR")(
				cmd.ptr[0],
				n,
				handles,
				vk.e.VkQueryType("acceleration_structure_compacted_size_khr"),
				query_pool.ptr[0],
				0
			)
			compact_batches[#compact_batches + 1] = {
				pool = query_pool,
				jobs = compact_jobs,
				blases = blases,
				count = n,
				frame = system.GetFrameNumber(),
			}
		end
	end
end

local swapped = {}
local copying = {}

function accel.CompactBLASes(cmd)
	local count = 0
	local frame = system.GetFrameNumber()
	local delay = render.GetSwapchainImageCount() + 1

	for i = #copying, 1, -1 do
		local item = copying[i]
		local record = item.record

		if record.compact ~= item.compact then
			table.remove(copying, i)
		elseif item.frame <= frame - delay then
			table.remove(copying, i)
			pending_free[#pending_free + 1] = {
				frame = frame,
				pool = record.pool,
				offset = record.offset,
				units = record.units,
				blas = record.blas,
			}
			record.blas = item.compact.blas
			record.pool = item.compact.pool
			record.offset = item.compact.offset
			record.units = item.compact.units
			record.address = record.blas:Data()
			record.compact = nil
			count = count + 1
			swapped[count] = record
		end
	end

	if not compact_batches[1] then return swapped, count end

	local device = render.GetDevice()
	local copy_as = device:GetExtension("vkCmdCopyAccelerationStructureKHR")
	local info = VkCopyInfo()
	info[0].sType = 1000150010
	info[0].mode = COPY_MODE_COMPACT
	local keep = {}
	local copied = false

	for _, batch in ipairs(compact_batches) do
		-- a recycled pool still reads as available with the previous batch's sizes until the gpu has run this batch's reset
		local sizes = batch.frame <= frame - delay and
			batch.pool:GetResults(0, batch.count, 8 * batch.count, QUERY_RESULT_64)

		if sizes then
			for i = 1, batch.count do
				local record = batch.jobs[i]

				if record.blas == batch.blases[i] then
					local size = tonumber(sizes[i - 1])

					if range_class(math.ceil(size / BLAS_ALIGN)) < record.units then
						local pool, offset, units = pool_alloc(size)
						local blas = AccelerationStructure.New(
							device,
							"bottom_level_khr",
							pool.buffer,
							offset * BLAS_ALIGN,
							units * BLAS_ALIGN
						)
						info[0].src = record.blas.ptr[0]
						info[0].dst = blas.ptr[0]
						copy_as(cmd.ptr[0], info[0])
						record.compact = {pool = pool, offset = offset, units = units, blas = blas}
						copying[#copying + 1] = {record = record, compact = record.compact, frame = frame}
						copied = true
					end
				end
			end

			query_pools[#query_pools + 1] = batch.pool
		else
			keep[#keep + 1] = batch
		end
	end

	compact_batches = keep

	if copied then
		cmd:PipelineBarrier{
			srcStage = "acceleration_structure_build_khr",
			dstStage = {
				"acceleration_structure_build_khr",
				"ray_tracing_shader_khr",
				"compute",
				"fragment",
			},
			memoryBarrier = true,
		}
	end

	return swapped, count
end

local function create_emulated_tlas_slot(capacity)
	local slot = {capacity = capacity}
	slot.order_offset, slot.node_offset, slot.size = ray_query_emulation.GetTLASLayout(capacity)
	slot.buffer = render.CreateBuffer{
		byte_size = slot.size,
		buffer_usage = {"storage_buffer", "shader_device_address"},
		memory_property = {"device_local"},
		label = "scene_tlas_emulated",
	}
	slot.tlas = {buffer = slot.buffer, Remove = remove_nothing}
	slot.last_used = -math.huge
	return slot
end

local build_emulated_tlas

do
	local LOCAL_SIZE = 64
	local SCAN_SIZE = 1024
	local BUCKETS = 2 ^ (3 * ray_query_emulation.MORTON_BITS)
	local BUCKET_BASE = 8
	local current = {}
	local pipelines = {}
	local scratch
	local DECLARATIONS = ray_query_emulation.STRUCTS_GLSL .. [[
		#define RQ_NONE 0xFFFFFFFFu
		#define RQ_BUCKETS ]] .. BUCKETS .. [[u
		#define RQ_BUCKET_BASE ]] .. BUCKET_BASE .. [[u
		#define RQ_KEY_BASE (RQ_BUCKET_BASE + RQ_BUCKETS)
		#define RQ_LEAF_INSTANCES ]] .. ray_query_emulation.LEAF_INSTANCES .. [[u

		struct rq_source_instance {
			float m[12];
			uint custom_and_mask;
			uint flags;
			uint64_t blas;
		};

		struct rq_source_rows_t { rq_source_instance rows[]; }; typealias rq_source_rows = Ptr<rq_source_rows_t>;
		struct rq_tlas_out_t {
			uint64_t self;
			uint count;
			uint live;
			uint leaf_count;
			uint order_offset;
			uint node_offset;
			uint pad;
			rq_instance instances[];
		}; typealias rq_tlas_out = Ptr<rq_tlas_out_t>;
		struct rq_uints_out_t { uint v[]; }; typealias rq_uints_out = Ptr<rq_uints_out_t>;
		struct rq_floats_out_t { float v[]; }; typealias rq_floats_out = Ptr<rq_floats_out_t>;

		uint rq_order_float(float f) {
			uint bits = asuint(f);
			return (bits & 0x80000000u) != 0u ? ~bits : bits | 0x80000000u;
		}

		float rq_unorder_float(uint u) {
			return asfloat((u & 0x80000000u) != 0u ? u & 0x7FFFFFFFu : ~u);
		}
	]]
	local BLOCK = {
		{"source", "uint64_t"},
		{"tlas", "uint64_t"},
		{"scratch", "uint64_t"},
		{"count", "int"},
		{"order_offset", "int"},
		{"node_offset", "int"},
	}

	local function write(self, block)
		block.source = current.source
		block.tlas = current.tlas
		block.scratch = current.scratch
		block.count = current.count
		block.order_offset = current.order_offset
		block.node_offset = current.node_offset
		return block
	end

	local SHADERS = {
		rows = {
			local_size = LOCAL_SIZE,
			shader = [[
				void main() {
					uint i = thread_id.x;
					rq_tlas_out tlas = rq_tlas_out(compute.tlas);

					if (i == 0u) {
						tlas.self = compute.tlas;
						tlas.count = uint(compute.count);
						tlas.order_offset = uint(compute.order_offset);
						tlas.node_offset = uint(compute.node_offset);
						tlas.pad = 0u;
					}

					if (i >= uint(compute.count)) return;

					rq_source_instance source = rq_source_rows(compute.source).rows[i];
					rq_instance row;
					row.m = source.m;
					row.custom_and_mask = source.custom_and_mask;
					row.flags = source.flags;
					row.blas = source.blas;
					float3 lo = float3(1.0);
					float3 hi = float3(-1.0);

					if (source.blas != 0ul && (source.custom_and_mask >> 24u) != 0u) {
						rq_blas_ref blas = rq_blas_ref(source.blas);
						lo = float3(blas.nodes[0], blas.nodes[1], blas.nodes[2]);
						hi = float3(blas.nodes[3], blas.nodes[4], blas.nodes[5]);
					}

					float m[12] = source.m;
					float3x3 basis = float3x3(m[0], m[4], m[8], m[1], m[5], m[9], m[2], m[6], m[10]);
					float3 translation = float3(m[3], m[7], m[11]);

					if (lo.x > hi.x) {
						row.custom_and_mask &= 0xFFFFFFu;
						row.inverse = float[12](0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
						row.box_min = float3(1.0);
						row.box_max = float3(-1.0);
					} else {
						float3 center = mul(((lo + hi) * 0.5), basis) + translation;
						float3 extent = (hi - lo) * 0.5;
						extent = abs(basis[0]) * extent.x + abs(basis[1]) * extent.y + abs(basis[2]) * extent.z;
						extent += (abs(center) + extent) * 1e-6 + 1e-6;
						row.box_min = center - extent;
						row.box_max = center + extent;
						float3x3 inv = matrix_inverse(basis);
						float3 inv_translation = -(mul(translation, inv));
						row.inverse = float[12](
							inv[0][0], inv[1][0], inv[2][0], inv_translation.x,
							inv[0][1], inv[1][1], inv[2][1], inv_translation.y,
							inv[0][2], inv[1][2], inv[2][2], inv_translation.z
						);
						rq_uints_out bounds = rq_uints_out(compute.scratch);
						atomic_min(bounds.v[0], rq_order_float(center.x));
						atomic_min(bounds.v[1], rq_order_float(center.y));
						atomic_min(bounds.v[2], rq_order_float(center.z));
						atomic_max(bounds.v[3], rq_order_float(center.x));
						atomic_max(bounds.v[4], rq_order_float(center.y));
						atomic_max(bounds.v[5], rq_order_float(center.z));
					}

					tlas.instances[i] = row;
				}
			]],
		},
		keys = {
			local_size = LOCAL_SIZE,
			shader = [[
				uint rq_spread(uint x) {
					uint r = 0u;

					for (uint k = 0u; k < ]] .. ray_query_emulation.MORTON_BITS .. [[u; k++) {
						r |= ((x >> k) & 1u) << (3u * k);
					}

					return r;
				}

				void main() {
					uint i = thread_id.x;

					if (i >= uint(compute.count)) return;

					rq_tlas_out tlas = rq_tlas_out(compute.tlas);
					rq_uints_out scratch = rq_uints_out(compute.scratch);

					if ((tlas.instances[i].custom_and_mask >> 24u) == 0u) {
						scratch.v[RQ_KEY_BASE + i] = RQ_NONE;
						return;
					}

					float3 lo = float3(rq_unorder_float(scratch.v[0]), rq_unorder_float(scratch.v[1]), rq_unorder_float(scratch.v[2]));
					float3 hi = float3(rq_unorder_float(scratch.v[3]), rq_unorder_float(scratch.v[4]), rq_unorder_float(scratch.v[5]));
					float3 center = (tlas.instances[i].box_min + tlas.instances[i].box_max) * 0.5;
					float cells = float(1u << ]] .. ray_query_emulation.MORTON_BITS .. [[u);
					uint3 cell = uint3(clamp((center - lo) / max(hi - lo, float3(1e-20)) * cells, float3(0.0), float3(cells - 1.0)));
					uint key = rq_spread(cell.x) | (rq_spread(cell.y) << 1u) | (rq_spread(cell.z) << 2u);
					scratch.v[RQ_KEY_BASE + i] = key;
					atomic_add(scratch.v[RQ_BUCKET_BASE + key], 1u);
				}
			]],
		},
		scan = {
			local_size = SCAN_SIZE,
			shader = [[
				groupshared uint rq_sums[]] .. SCAN_SIZE .. [[];

				void main() {
					uint lane = workgroup_thread_id.x;
					uint per_lane = RQ_BUCKETS / ]] .. SCAN_SIZE .. [[u;
					rq_uints_out scratch = rq_uints_out(compute.scratch);
					uint sum = 0u;

					for (uint k = 0u; k < per_lane; k++) {
						sum += scratch.v[RQ_BUCKET_BASE + lane * per_lane + k];
					}

					rq_sums[lane] = sum;
					GroupMemoryBarrierWithGroupSync();

					for (uint stride = 1u; stride < ]] .. SCAN_SIZE .. [[u; stride <<= 1u) {
						uint add = lane >= stride ? rq_sums[lane - stride] : 0u;
						GroupMemoryBarrierWithGroupSync();
						rq_sums[lane] += add;
						GroupMemoryBarrierWithGroupSync();
					}

					uint offset = rq_sums[lane] - sum;

					for (uint k = 0u; k < per_lane; k++) {
						uint at = RQ_BUCKET_BASE + lane * per_lane + k;
						uint count = scratch.v[at];
						scratch.v[at] = offset;
						offset += count;
					}

					if (lane == ]] .. SCAN_SIZE - 1 .. [[u) {
						rq_tlas_out tlas = rq_tlas_out(compute.tlas);
						uint live = rq_sums[lane];
						uint leaves = 1u;

						while (leaves * RQ_LEAF_INSTANCES < live) leaves <<= 1u;

						tlas.live = live;
						tlas.leaf_count = leaves;
					}
				}
			]],
		},
		scatter = {
			local_size = LOCAL_SIZE,
			shader = [[
				void main() {
					uint i = thread_id.x;

					if (i >= uint(compute.count)) return;

					rq_uints_out scratch = rq_uints_out(compute.scratch);
					uint key = scratch.v[RQ_KEY_BASE + i];

					if (key == RQ_NONE) return;

					uint slot = atomic_add(scratch.v[RQ_BUCKET_BASE + key], 1u);
					rq_uints_out(compute.tlas + uint64_t(compute.order_offset)).v[slot] = i;
				}
			]],
		},
		tree = {
			local_size = 256,
			shader = [[
				void rq_store_node(rq_floats_out nodes, uint node, float3 lo, float3 hi) {
					uint at = node * 6u;
					nodes.v[at] = lo.x;
					nodes.v[at + 1u] = lo.y;
					nodes.v[at + 2u] = lo.z;
					nodes.v[at + 3u] = hi.x;
					nodes.v[at + 4u] = hi.y;
					nodes.v[at + 5u] = hi.z;
				}

				void main() {
					uint lane = workgroup_thread_id.x;
					rq_tlas_out tlas = rq_tlas_out(compute.tlas);
					rq_uints_out order = rq_uints_out(compute.tlas + uint64_t(compute.order_offset));
					rq_floats_out nodes = rq_floats_out(compute.tlas + uint64_t(compute.node_offset));
					uint live = tlas.live;
					uint leaves = tlas.leaf_count;
					uint first_leaf = leaves - 1u;

					for (uint leaf = lane; leaf < leaves; leaf += 256u) {
						float3 lo = float3(1e30);
						float3 hi = float3(-1e30);
						uint end = min(live, (leaf + 1u) * RQ_LEAF_INSTANCES);

						for (uint item = leaf * RQ_LEAF_INSTANCES; item < end; item++) {
							uint index = order.v[item];
							lo = min(lo, tlas.instances[index].box_min);
							hi = max(hi, tlas.instances[index].box_max);
						}

						rq_store_node(nodes, first_leaf + leaf, lo, hi);
					}

					for (uint count = leaves >> 1u; count > 0u; count >>= 1u) {
						DeviceMemoryBarrier();
						GroupMemoryBarrierWithGroupSync();

						for (uint j = lane; j < count; j += 256u) {
							uint node = count - 1u + j;
							uint left = (node * 2u + 1u) * 6u;
							uint right = left + 6u;
							float3 lo = min(float3(nodes.v[left], nodes.v[left + 1u], nodes.v[left + 2u]), float3(nodes.v[right], nodes.v[right + 1u], nodes.v[right + 2u]));
							float3 hi = max(float3(nodes.v[left + 3u], nodes.v[left + 4u], nodes.v[left + 5u]), float3(nodes.v[right + 3u], nodes.v[right + 4u], nodes.v[right + 5u]));
							rq_store_node(nodes, node, lo, hi);
						}
					}
				}
			]],
		},
	}

	local function get_pipeline(name)
		if pipelines[name] then return pipelines[name] end

		local info = SHADERS[name]
		pipelines[name] = EasyPipelineCompute.New{
			Name = "scene_tlas_emulated_" .. name,
			DescriptorSetCount = 1,
			LocalSize = {x = info.local_size, y = 1, z = 1},
			Block = BLOCK,
			Write = write,
			CustomDeclarations = DECLARATIONS,
			Shader = info.shader,
		}
		return pipelines[name]
	end

	local function between_passes(cmd)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	end

	function build_emulated_tlas(cmd, slot, instance_buffer, count)
		local scratch_size = (BUCKET_BASE + BUCKETS + slot.capacity) * 4

		if not scratch or scratch:GetSize() < scratch_size then
			if scratch then
				render.GetDevice():WaitIdle()
				scratch:Remove()
			end

			scratch = render.CreateBuffer{
				byte_size = scratch_size,
				buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
				memory_property = {"device_local"},
				label = "scene_tlas_emulated_scratch",
			}
		end

		current.source = instance_buffer and instance_buffer:GetDeviceAddress() or 0
		current.tlas = slot.buffer:GetDeviceAddress()
		current.scratch = scratch:GetDeviceAddress()
		current.count = count
		current.order_offset = slot.order_offset
		current.node_offset = slot.node_offset
		local groups = math.max(math.ceil(count / LOCAL_SIZE), 1)
		cmd:PipelineBarrier{
			srcStage = {"host", "compute", "transfer", "fragment"},
			dstStage = {"compute", "transfer"},
			memoryBarrier = true,
		}
		cmd:FillBuffer(scratch, 0, 12, 0xFFFFFFFF)
		cmd:FillBuffer(scratch, 12, 12, 0)
		cmd:FillBuffer(scratch, BUCKET_BASE * 4, BUCKETS * 4, 0)
		cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
		get_pipeline("rows"):Dispatch(cmd, groups, 1, 1, 1)
		between_passes(cmd)
		get_pipeline("keys"):Dispatch(cmd, groups, 1, 1, 1)
		between_passes(cmd)
		get_pipeline("scan"):Dispatch(cmd, 1, 1, 1, 1)
		between_passes(cmd)
		get_pipeline("scatter"):Dispatch(cmd, groups, 1, 1, 1)
		between_passes(cmd)
		get_pipeline("tree"):Dispatch(cmd, 1, 1, 1, 1)
		cmd:PipelineBarrier{
			srcStage = "compute",
			dstStage = {"compute", "fragment", "vertex"},
			memoryBarrier = true,
		}
	end
end

local function create_tlas_slot(capacity)
	if render.GetDevice().ray_query_emulated then
		return create_emulated_tlas_slot(capacity)
	end

	local slot = {capacity = capacity}
	slot.geometry = ffi.new(vk.VkAccelerationStructureGeometryKHR)
	slot.geometry.sType = vk.VkStructureType.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_KHR
	slot.geometry.geometryType = VK_GEOMETRY_TYPE_INSTANCES
	local instances = slot.geometry.geometry.instances
	instances.sType = vk.VkStructureType.VK_STRUCTURE_TYPE_ACCELERATION_STRUCTURE_GEOMETRY_INSTANCES_DATA_KHR
	local storage_size, scratch_size = AccelerationStructure.QueryBuildSize(
		render.GetDevice(),
		{
			type = "top_level_khr",
			flags = BUILD_PREFER_FAST_TRACE,
			geometryCount = 1,
			pGeometries = slot.geometry,
			maxPrimitiveCount = capacity,
		}
	)
	slot.buffer = render.CreateBuffer{
		byte_size = storage_size,
		buffer_usage = {"acceleration_structure_storage_khr", "shader_device_address"},
		memory_property = {"device_local"},
		label = "scene_tlas",
	}
	slot.tlas = AccelerationStructure.New(render.GetDevice(), "top_level_khr", slot.buffer)
	slot.tlas:EnsureScratch(scratch_size)
	slot.last_used = -math.huge
	return slot
end

local function remove_tlas_slot(slot)
	slot.tlas:Remove()
	slot.buffer:Remove()
end

local function get_free_tlas_slot(frame, count)
	local delay = render.GetSwapchainImageCount() + 1

	for i = 1, #tlas_slots + 1 do
		local slot = tlas_slots[i]

		if not slot or (slot ~= current_slot and slot.last_used <= frame - delay) then
			if slot and (slot.capacity < count or slot.capacity > math.max(count, 1024) * 2) then
				remove_tlas_slot(slot)
				slot = nil
			end

			if not slot then
				slot = create_tlas_slot(math.max(math.ceil(count * 1.25 / 1024) * 1024, 1024))
				tlas_slots[i] = slot
			end

			return slot
		end
	end
end

do
	local VkBufferCopyArray = ffi.typeof("$[?]", vk.VkBufferCopy)
	local regions = VkBufferCopyArray(16)
	local region_capacity = 16
	local compact
	local compact_rows = 0

	function accel.CompactInstances(cmd, buffer, spans, span_count, rows)
		if rows > compact_rows or compact_rows > math.max(rows, 1024) * 2 then
			if compact then compact:Remove() end

			compact_rows = math.max(math.ceil(rows * 1.25 / 1024) * 1024, 1024)
			compact = render.CreateBuffer{
				byte_size = compact_rows * accel.INSTANCE_BYTE_SIZE,
				buffer_usage = {
					"transfer_dst",
					"shader_device_address",
					"acceleration_structure_build_input_read_only_khr",
				},
				memory_property = {"device_local"},
				label = "scene_tlas_compact",
			}
		end

		if span_count > region_capacity then
			region_capacity = span_count * 2
			regions = VkBufferCopyArray(region_capacity)
		end

		local offset = 0

		for i = 0, span_count - 1 do
			local size = spans[i * 2 + 2] * accel.INSTANCE_BYTE_SIZE
			regions[i].srcOffset = spans[i * 2 + 1] * accel.INSTANCE_BYTE_SIZE
			regions[i].dstOffset = offset
			regions[i].size = size
			offset = offset + size
		end

		cmd:PipelineBarrier{
			srcStage = {"compute", "transfer", "acceleration_structure_build_khr"},
			dstStage = "transfer",
			memoryBarrier = true,
		}
		cmd:CopyBuffer(buffer, compact, regions, span_count)
		return compact
	end
end

function accel.BuildTLAS(cmd, instance_buffer, count)
	local frame = system.GetFrameNumber()
	local slot = get_free_tlas_slot(frame, count)

	if render.GetDevice().ray_query_emulated then
		build_emulated_tlas(cmd, slot, instance_buffer, count)
		slot.last_used = frame
		current_slot = slot
		return slot.tlas
	end

	slot.geometry.geometry.instances.data.deviceAddress = instance_buffer:GetDeviceAddress()
	local ranges = VkRangeInfoArray(1)
	ranges[0].primitiveCount = count
	cmd:PipelineBarrier{
		srcStage = {"host", "compute", "transfer"},
		dstStage = "acceleration_structure_build_khr",
		memoryBarrier = true,
	}

	if checkpoints.enabled then checkpoints.Set(cmd, "build tlas") end

	slot.tlas:Build(cmd, 1, slot.geometry, ranges, BUILD_PREFER_FAST_TRACE)
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = {"ray_tracing_shader_khr", "compute", "fragment"},
		bufferBarriers = {
			{
				buffer = slot.buffer,
				srcAccessMask = "acceleration_structure_write_khr",
				dstAccessMask = "acceleration_structure_read_khr",
			},
		},
	}
	slot.last_used = frame
	current_slot = slot
	return slot.tlas
end

function accel.MarkTLASUsed()
	if current_slot then current_slot.last_used = system.GetFrameNumber() end
end

function accel.GetPlaceholderTLAS(cmd)
	if placeholder then return placeholder.tlas end

	local slot = create_tlas_slot(1)

	if render.GetDevice().ray_query_emulated then
		build_emulated_tlas(cmd, slot, nil, 0)
		placeholder = slot
		return slot.tlas
	end

	local ranges = VkRangeInfoArray(1)
	ranges[0].primitiveCount = 0
	slot.tlas:Build(cmd, 1, slot.geometry, ranges, BUILD_PREFER_FAST_TRACE)
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = {"ray_tracing_shader_khr", "compute", "fragment"},
		bufferBarriers = {
			{
				buffer = slot.buffer,
				srcAccessMask = "acceleration_structure_write_khr",
				dstAccessMask = "acceleration_structure_read_khr",
			},
		},
	}
	placeholder = slot
	return slot.tlas
end

return accel
