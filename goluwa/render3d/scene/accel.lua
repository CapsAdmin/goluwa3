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

local get_emulated_scratch

do
	local MIN_SIZE = 1024 * 1024
	local buffer
	local retired = {}

	-- a buffer that is too small can still be used by frames in flight or by what is being recorded
	function get_emulated_scratch(size)
		local frame = system.GetFrameNumber()
		local delay = render.GetSwapchainImageCount() + 1

		for i = #retired, 1, -1 do
			if retired[i].frame <= frame - delay then
				retired[i].buffer:Remove()
				table.remove(retired, i)
			end
		end

		if buffer and buffer:GetSize() >= size then return buffer end

		if buffer then retired[#retired + 1] = {buffer = buffer, frame = frame} end

		buffer = render.CreateBuffer{
			byte_size = math.max(size, MIN_SIZE),
			buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
			memory_property = {"device_local"},
			label = "scene_emulated_build_scratch",
		}
		return buffer
	end
end

do
	-- the trees of several meshes are built at once as long as their scratch memory fits in this
	local EMULATED_SCRATCH_BUDGET = 64 * 1024 * 1024
	local INDEX_KINDS = {
		[true] = ray_query_emulation.INDEX_UINT32,
		[false] = ray_query_emulation.INDEX_UINT16,
	}
	local emulated_blas = {Remove = remove_nothing}
	local pipelines = {}
	local current
	local current_scratch
	local DECLARATIONS = ray_query_emulation.STRUCTS_GLSL .. ray_query_emulation.TRIANGLE_GLSL .. [[
		// stores the triangle in the tree and returns its box
		void rq_put_triangle(uint row, uint primitive, out float3 lo, out float3 hi) {
			float3 v0, v1, v2;
			rq_triangle_vertices(compute.vertices, compute.indices, uint(compute.stride), uint(compute.index_kind), primitive, v0, v1, v2);
			uint64_t address = compute.blas + uint64_t(row) * 16ul;
			rq_store_row(address, uint4(asuint(v0), primitive));
			rq_store_row(address + 16ul, uint4(asuint(v1), 0u));
			rq_store_row(address + 32ul, uint4(asuint(v2), 0u));
			lo = min(float3(1e30), min(v0, min(v1, v2)));
			hi = max(float3(-1e30), max(v0, max(v1, v2)));
		}

		void rq_put_bounds(float3 lo, float3 hi) {
			rq_blas_ref blas = rq_blas_ref(compute.blas);

			for (uint a = 0u; a < 3u; a++) {
				blas.box[a] = lo[a];
				blas.box[a + 3u] = hi[a];
			}
		}

		void rq_store_source() {
			rq_blas_ref blas = rq_blas_ref(compute.blas);
			blas.vertices = compute.vertices;
			blas.indices = compute.indices;
			blas.stride = uint(compute.stride);
			blas.index_kind = uint(compute.index_kind);
			blas.triangle_count = uint(compute.triangle_count);
		}
	]]
	local SHADERS = {
		build = {
			declarations = [[
				uint rq_get_leaf(uint i, out float3 lo, out float3 hi) {
					float3 v0, v1, v2;
					rq_triangle_vertices(compute.vertices, compute.indices, uint(compute.stride), uint(compute.index_kind), i, v0, v1, v2);
					lo = min(float3(1e30), min(v0, min(v1, v2)));
					hi = max(float3(-1e30), max(v0, max(v1, v2)));
					return lo.x <= hi.x ? 0xFFu : 0u;
				}

				float rq_get_weight(float3 lo, float3 hi) {
					return rq_get_area(lo, hi);
				}

				uint rq_put_leaf(uint i, uint position) {
					uint row = RQ_BLAS_NODES + (uint(compute.triangle_count) * 2u + 2u) / 3u * RQ_NODE_ROWS + position * 3u;
					float3 lo, hi;
					rq_put_triangle(row, i, lo, hi);
					return row;
				}
			]] .. ray_query_emulation.BUILD_GLSL,
			shader = [[
				void main() {
					rq_blas_ref blas = rq_blas_ref(compute.blas);
					uint lane = workgroup_thread_id.x;
					uint levels = rq_build_tree(
						lane,
						uint(compute.triangle_count),
						]] .. ray_query_emulation.BLAS_LEVELS .. [[u,
						]] .. ray_query_emulation.BLAS_STACK .. [[u,
						rq_words_ref(compute.scratch),
						compute.blas + ]] .. ray_query_emulation.BLAS_HEADER_BYTES .. [[ul,
						RQ_BLAS_NODES,
						rq_words_ref(compute.blas + 64ul)
					);

					if (lane == 0u) {
						rq_store_source();
						blas.level_count = levels;
					}
				}
			]],
		},
		-- the vertices moved: the boxes follow them, what is in which node stays
		refit = {
			declarations = ray_query_emulation.NODE_GLSL,
			shader = [[
				void main() {
					rq_blas_ref blas = rq_blas_ref(compute.blas);
					uint lane = workgroup_thread_id.x;

					for (int level = int(blas.level_count) - 1; level >= 0; level--) {
						uint first = level > 0 ? blas.levels[level - 1] : 0u;
						uint end = blas.levels[level];

						for (uint node = first + lane; node < end; node += ]] .. ray_query_emulation.BUILD_LANES .. [[u) {
							uint64_t address = compute.blas + uint64_t(RQ_BLAS_NODES + node * RQ_NODE_ROWS) * 16ul;
							uint4 references = rq_load_row(address);
							rq_children children;
							children.count = 4u;

							for (uint c = 0u; c < 4u; c++) {
								uint reference = references[c];
								children.references[c] = reference;
								children.masks[c] = 0u;

								if (reference == RQ_NONE) continue;

								if ((reference & RQ_LEAF) != 0u) {
									uint row = reference & ~RQ_LEAF;
									rq_put_triangle(row, rq_load_row(compute.blas + uint64_t(row) * 16ul).w, children.lows[c], children.highs[c]);
								} else {
									rq_children below;
									rq_load_node(compute.blas + uint64_t(reference) * 16ul, below);
									children.lows[c] = float3(1e30);
									children.highs[c] = float3(-1e30);

									for (uint b = 0u; b < below.count; b++) {
										children.lows[c] = min(children.lows[c], below.lows[b]);
										children.highs[c] = max(children.highs[c], below.highs[b]);
									}
								}

								children.masks[c] = children.lows[c].x <= children.highs[c].x ? 0xFFu : 0u;
							}

							float3 lo, hi;
							rq_store_node(address, children, lo, hi);

							if (node == 0u) rq_put_bounds(lo, hi);
						}

						DeviceMemoryBarrier();
						GroupMemoryBarrierWithGroupSync();
					}

					if (lane == 0u) rq_store_source();
				}
			]],
		},
	}

	local function get_pipeline(name)
		if pipelines[name] then return pipelines[name] end

		pipelines[name] = EasyPipelineCompute.New{
			Name = "scene_blas_emulated_" .. name,
			DescriptorSetCount = 1,
			LocalSize = {x = ray_query_emulation.BUILD_LANES, y = 1, z = 1},
			Block = {
				{"blas", "uint64_t"},
				{"vertices", "uint64_t"},
				{"indices", "uint64_t"},
				{"scratch", "uint64_t"},
				{"stride", "int"},
				{"index_kind", "int"},
				{"triangle_count", "int"},
			},
			Write = function(self, block)
				block.blas = current.address
				block.vertices = current.vertex_address + POSITION_FIELD.offset
				block.indices = current.index_address
				block.scratch = current_scratch
				block.stride = current.vertex_stride
				block.index_kind = current.index_address ~= 0 and
					INDEX_KINDS[not not current.index_is_32] or
					ray_query_emulation.INDEX_NONE
				block.triangle_count = current.triangle_count
				return block
			end,
			CustomDeclarations = DECLARATIONS .. SHADERS[name].declarations,
			Shader = SHADERS[name].shader,
		}
		return pipelines[name]
	end

	local function get_scratch_size(job)
		return math.ceil(ray_query_emulation.GetBuildScratchSize(job.triangle_count) / 256) * 256
	end

	function accel.BuildEmulatedBLASes(cmd, jobs, count)
		local largest, total = 0, 0

		for i = 1, count do
			if jobs[i].blas == nil then
				local size = get_scratch_size(jobs[i])
				largest = math.max(largest, size)
				total = total + size
			end
		end

		local scratch_size = math.max(math.min(total, EMULATED_SCRATCH_BUDGET), largest)
		local scratch = total > 0 and get_emulated_scratch(scratch_size):GetDeviceAddress() or 0
		local used = 0
		cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}

		for i = 1, count do
			local job = jobs[i]
			current = job

			if job.blas == nil then
				local pool, offset, units = pool_alloc(ray_query_emulation.GetBLASSize(job.triangle_count))
				job.pool = pool
				job.offset = offset
				job.units = units
				job.blas = emulated_blas
				job.address = pool.buffer:GetDeviceAddress() + offset * BLAS_ALIGN
				local size = get_scratch_size(job)

				if used + size > scratch_size then
					cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
					used = 0
				end

				current_scratch = scratch + used
				used = used + size
				get_pipeline("build"):Dispatch(cmd, 1, 1, 1, 1)
			else
				current_scratch = 0
				get_pipeline("refit"):Dispatch(cmd, 1, 1, 1, 1)
			end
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

-- how many leaves of a scene can come from opening the trees of its meshes
local EMULATED_OPENED_LEAVES = 8192

local function create_emulated_tlas_slot(capacity)
	local slot = {capacity = capacity, leaf_capacity = capacity + EMULATED_OPENED_LEAVES}
	slot.leaf_offset, slot.row_offset, slot.size = ray_query_emulation.GetTLASLayout(capacity, slot.leaf_capacity)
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
	-- scratch has the count of the live instances, how many more every round of opening added, and then, in no order, the
	-- row and the mask, the box and the node to start at of each
	local LIST_BASE = 64
	local LIST_WORDS = 8
	local OPEN_ROUNDS = 12
	local current = {round = 0, eye_x = 0, eye_y = 0, eye_z = 0}
	local pipelines = {}
	local DECLARATIONS = ray_query_emulation.STRUCTS_GLSL .. [[
		#define RQ_LIST_BASE ]] .. LIST_BASE .. [[u
		#define RQ_LIST_WORDS ]] .. LIST_WORDS .. [[u
		#define RQ_OPEN_ROUNDS ]] .. OPEN_ROUNDS .. [[


		struct rq_source_instance {
			float m[12];
			uint custom_and_mask;
			uint flags;
			uint64_t blas;
		};

		struct rq_source_rows_t { rq_source_instance rows[]; }; typealias rq_source_rows = Ptr<rq_source_rows_t>;

		float3x3 rq_get_basis(rq_source_instance source) {
			float m[12] = source.m;
			return float3x3(m[0], m[4], m[8], m[1], m[5], m[9], m[2], m[6], m[10]);
		}

		void rq_to_world(rq_source_instance source, inout float3 lo, inout float3 hi) {
			float3x3 basis = rq_get_basis(source);
			float3 center = mul(((lo + hi) * 0.5), basis) + float3(source.m[3], source.m[7], source.m[11]);
			float3 extent = (hi - lo) * 0.5;
			extent = abs(basis[0]) * extent.x + abs(basis[1]) * extent.y + abs(basis[2]) * extent.z;
			extent += (abs(center) + extent) * 1e-6 + 1e-6;
			lo = center - extent;
			hi = center + extent;
		}

		void rq_list(uint slot, uint index_and_mask, float3 lo, float3 hi, uint start) {
			rq_words_ref scratch = rq_words_ref(compute.scratch);
			uint at = RQ_LIST_BASE + slot * RQ_LIST_WORDS;
			scratch.v[at] = index_and_mask;

			for (uint a = 0u; a < 3u; a++) {
				scratch.v[at + 1u + a] = asuint(lo[a]);
				scratch.v[at + 4u + a] = asuint(hi[a]);
			}

			scratch.v[at + 7u] = start;
		}

		uint rq_get_listed(uint slot, out float3 lo, out float3 hi, out uint start) {
			rq_words_ref scratch = rq_words_ref(compute.scratch);
			uint at = RQ_LIST_BASE + slot * RQ_LIST_WORDS;
			lo = asfloat(uint3(scratch.v[at + 1u], scratch.v[at + 2u], scratch.v[at + 3u]));
			hi = asfloat(uint3(scratch.v[at + 4u], scratch.v[at + 5u], scratch.v[at + 6u]));
			start = scratch.v[at + 7u];
			return scratch.v[at];
		}

		uint rq_get_leaf_row(uint i) {
			return uint(compute.leaf_offset) / 16u + i * ]] .. ray_query_emulation.LEAF_BYTES / 16 .. [[u;
		}

		uint rq_count_listed(int rounds) {
			rq_words_ref scratch = rq_words_ref(compute.scratch);
			uint count = scratch.v[0];

			for (int i = 0; i < rounds; i++) count += scratch.v[1 + i];

			return min(count, uint(compute.leaf_capacity));
		}
	]]
	local BLOCK = {
		{"source", "uint64_t"},
		{"tlas", "uint64_t"},
		{"scratch", "uint64_t"},
		{"count", "int"},
		{"leaf_capacity", "int"},
		{"leaf_offset", "int"},
		{"row_offset", "int"},
		{"round", "int"},
		{"eye", "vec4"},
	}

	local function write(self, block)
		block.source = current.source
		block.tlas = current.tlas
		block.scratch = current.scratch
		block.count = current.count
		block.leaf_capacity = current.leaf_capacity
		block.leaf_offset = current.leaf_offset
		block.row_offset = current.row_offset
		block.round = current.round
		block.eye[0] = current.eye_x
		block.eye[1] = current.eye_y
		block.eye[2] = current.eye_z
		return block
	end

	local SHADERS = {
		rows = {
			local_size = LOCAL_SIZE,
			shader = [[
				void main() {
					uint i = thread_id.x;
					rq_tlas_ref tlas = rq_tlas_ref(compute.tlas);

					if (i == 0u) {
						tlas.self = compute.tlas;
						tlas.count = uint(compute.count);
						tlas.row_offset = uint(compute.row_offset);
					}

					if (i >= uint(compute.count)) return;

					rq_source_instance source = rq_source_rows(compute.source).rows[i];
					rq_instance_ref row = rq_instance_ref(compute.tlas + uint64_t(uint(compute.row_offset)) + uint64_t(i) * ]] .. ray_query_emulation.INSTANCE_BYTES .. [[ul);
					row.m = source.m;
					row.custom_and_mask = source.custom_and_mask;

					if (source.blas == 0ul || (source.custom_and_mask >> 24u) == 0u) return;

					rq_blas_ref blas = rq_blas_ref(source.blas);
					float3 lo = float3(blas.box[0], blas.box[1], blas.box[2]);
					float3 hi = float3(blas.box[3], blas.box[4], blas.box[5]);

					if (lo.x > hi.x) return;

					rq_to_world(source, lo, hi);
					uint slot = atomic_add(rq_words_ref(compute.scratch).v[0], 1u);
					rq_list(slot, i | (source.custom_and_mask & 0xFF000000u), lo, hi, RQ_BLAS_NODES);
				}
			]],
		},
		-- A mesh that is large for how far away it is, like all there is of a material in a map, is entered by every ray that
		-- passes by. This puts the children of its root in its place, a round per depth (Benthin et al. 2017, partial
		-- re-braiding). Where the eye is only decides what is worth it, hits are the same
		open = {
			local_size = LOCAL_SIZE,
			declarations = ray_query_emulation.NODE_GLSL,
			shader = [[
				void main() {
					uint i = thread_id.x;
					uint count = rq_count_listed(compute.round);

					if (i >= count) return;

					float3 lo, hi;
					uint start;
					uint index_and_mask = rq_get_listed(i, lo, hi, start);

					if ((start & RQ_LEAF) != 0u || lo.x > hi.x) return;

					float3 extent = hi - lo;
					float3 away = max(max(lo - compute.eye.xyz, compute.eye.xyz - hi), float3(0.0));
					float area = extent.x * extent.y + extent.y * extent.z + extent.z * extent.x;

					if (area <= (dot(away, away) + 64.0) * 0.5) return;

					rq_source_instance source = rq_source_rows(compute.source).rows[index_and_mask & 0xFFFFFFu];
					rq_children children;
					rq_load_node(source.blas + uint64_t(start) * 16ul, children);

					if (children.count == 0u) return;

					uint slot = count + atomic_add(rq_words_ref(compute.scratch).v[1 + compute.round], children.count - 1u);
					uint end = slot + children.count - 1u;

					if (end > uint(compute.leaf_capacity)) {
						for (; slot < uint(compute.leaf_capacity); slot++) rq_list(slot, 0u, float3(1e30), float3(-1e30), RQ_NONE);

						return;
					}

					for (uint c = 0u; c < children.count; c++) {
						rq_to_world(source, children.lows[c], children.highs[c]);
						rq_list(c == 0u ? i : slot + c - 1u, index_and_mask, children.lows[c], children.highs[c], children.references[c]);
					}
				}
			]],
		},
		leaves = {
			local_size = LOCAL_SIZE,
			shader = [[
				void main() {
					uint i = thread_id.x;

					if (i >= rq_count_listed(RQ_OPEN_ROUNDS)) return;

					float3 lo, hi;
					uint start;
					uint index = rq_get_listed(i, lo, hi, start) & 0xFFFFFFu;
					rq_source_instance source = rq_source_rows(compute.source).rows[index];
					float3x3 inv = matrix_inverse(rq_get_basis(source));
					float3 origin = -mul(float3(source.m[3], source.m[7], source.m[11]), inv);
					uint64_t address = compute.tlas + uint64_t(rq_get_leaf_row(i)) * 16ul;
					rq_store_row(address, asuint(float4(inv[0][0], inv[1][0], inv[2][0], origin.x)));
					rq_store_row(address + 16ul, asuint(float4(inv[0][1], inv[1][1], inv[2][1], origin.y)));
					rq_store_row(address + 32ul, asuint(float4(inv[0][2], inv[1][2], inv[2][2], origin.z)));
					rq_store_row(address + 48ul, uint4(uint(source.blas), uint(source.blas >> 32u), start, index | (source.flags & 0xFF000000u)));
				}
			]],
		},
		-- the leaves along a morton curve, sorted by 4 bits of the keys a round. A sky terrain can be kilometers wide, on an even
		-- grid all that is around the eye would be in a few cells, so the cells get larger with the distance to it
		keys = {
			local_size = LOCAL_SIZE,
			build = true,
			shader = [[
				void main() {
					uint i = thread_id.x;
					uint count = rq_count_listed(RQ_OPEN_ROUNDS);

					if (i >= count) return;

					rq_words_ref scratch = rq_get_build_scratch();
					float3 lo, hi;
					rq_get_leaf(i, lo, hi);
					float3 away = (lo + hi) * 0.5 - compute.eye.xyz;
					uint keys = count * RQ_CLUSTER_WORDS;
					scratch.v[keys + i] = lo.x <= hi.x ? rq_get_key(sign(away) * log2(1.0 + abs(away)) * 32.0 + 512.0) : 0x3FFFFFFFu;
					scratch.v[keys + count + i] = i;
				}
			]],
		},
		count_digits = {
			local_size = ray_query_emulation.BUILD_LANES,
			build = true,
			shader = [[
				void main() {
					uint lane = workgroup_thread_id.x;
					uint count = rq_count_listed(RQ_OPEN_ROUNDS);
					uint first = workgroup_id.x * RQ_CHUNK;

					if (first >= count) return;

					rq_words_ref scratch = rq_get_build_scratch();
					uint size = min(count - first, RQ_CHUNK);
					uint digits[16];
					rq_sort_digits(
						lane,
						min(size, lane * RQ_CHUNK_PER_LANE),
						min(size, (lane + 1u) * RQ_CHUNK_PER_LANE),
						count * RQ_CLUSTER_WORDS + uint(compute.round & 1) * count * 2u + first,
						uint(compute.round) * 4u,
						scratch,
						digits
					);

					if (lane < 16u) {
						uint end = lane < 15u ? rq_counts[(lane + 1u) * RQ_LANES] : size;
						scratch.v[rq_get_digits(count) + lane * rq_count_chunks(count) + workgroup_id.x] = end - rq_counts[lane * RQ_LANES];
					}
				}
			]],
		},
		sum_digits = {
			local_size = ray_query_emulation.BUILD_LANES,
			build = true,
			shader = [[
				void main() {
					uint lane = workgroup_thread_id.x;
					uint count = rq_count_listed(RQ_OPEN_ROUNDS);
					rq_words_ref scratch = rq_get_build_scratch();
					uint digits = rq_get_digits(count);
					uint amount = rq_count_chunks(count) * 16u;
					uint per_lane = (amount + RQ_LANES - 1u) / RQ_LANES;
					uint begin = min(amount, lane * per_lane);
					uint end = min(amount, begin + per_lane);
					uint sum = 0u;

					for (uint i = begin; i < end; i++) sum += scratch.v[digits + i];

					rq_sums[lane] = uint2(sum, 0u);
					uint offset = rq_scan_sums(lane).x;

					for (uint i = begin; i < end; i++) {
						uint own = scratch.v[digits + i];
						scratch.v[digits + i] = offset;
						offset += own;
					}
				}
			]],
		},
		move_keys = {
			local_size = ray_query_emulation.BUILD_LANES,
			build = true,
			shader = [[
				void main() {
					uint lane = workgroup_thread_id.x;
					uint count = rq_count_listed(RQ_OPEN_ROUNDS);
					uint first = workgroup_id.x * RQ_CHUNK;

					if (first >= count) return;

					rq_words_ref scratch = rq_get_build_scratch();
					uint size = min(count - first, RQ_CHUNK);
					uint begin = min(size, lane * RQ_CHUNK_PER_LANE);
					uint end = min(size, (lane + 1u) * RQ_CHUNK_PER_LANE);
					uint shift = uint(compute.round) * 4u;
					uint from = count * RQ_CLUSTER_WORDS + uint(compute.round & 1) * count * 2u;
					uint to = count * RQ_CLUSTER_WORDS + uint(~compute.round & 1) * count * 2u;
					uint chunks = rq_count_chunks(count);
					uint starts = rq_get_digits(count);
					uint digits[16];
					rq_sort_digits(lane, begin, end, from + first, shift, scratch, digits);

					for (uint i = first + begin; i < first + end; i++) {
						uint key = scratch.v[from + i];
						uint digit = (key >> shift) & 15u;
						uint slot = scratch.v[starts + digit * chunks + workgroup_id.x] + digits[digit] - rq_counts[digit * RQ_LANES];
						digits[digit]++;
						scratch.v[to + slot] = key;
						scratch.v[to + count + slot] = scratch.v[from + count + i];
					}
				}
			]],
		},
		chunks = {
			local_size = ray_query_emulation.BUILD_LANES,
			build = true,
			shader = [[
				void main() {
					uint lane = workgroup_thread_id.x;
					uint count = rq_count_listed(RQ_OPEN_ROUNDS);
					uint first = workgroup_id.x * RQ_CHUNK;

					if (first >= count) return;

					rq_words_ref scratch = rq_get_build_scratch();
					uint size = min(count - first, RQ_CHUNK);
					uint begin = min(size, lane * RQ_CHUNK_PER_LANE);
					uint end = min(size, (lane + 1u) * RQ_CHUNK_PER_LANE);
					uint indices = count * (RQ_CLUSTER_WORDS + 1u) + first;
					uint own = first * RQ_CLUSTER_WORDS;
					uint other = count * RQ_CLUSTER_WORDS + own;
					uint from = own;

					for (uint i = begin; i < end; i++) rq_store_cluster(scratch, own + i * RQ_CLUSTER_WORDS, scratch.v[indices + i]);

					rq_sync();
					uint pair_count = first;
					uint height = 0u;
					// leaves enough levels to pair up what is left of all chunks
					uint max_height = ]] .. ray_query_emulation.TLAS_LEVELS .. [[u - firstbithigh(rq_count_chunks(count) * RQ_CHUNK_LEFT - 1u) - 1u;
					rq_merge(lane, size, RQ_CHUNK_LEFT, max_height, height, scratch, from, other, rq_get_matches(count) + first, rq_get_pairs(count), pair_count);

					if (lane < size && from != own) {
						for (uint k = 0u; k < RQ_CLUSTER_WORDS; k++) scratch.v[own + lane * RQ_CLUSTER_WORDS + k] = scratch.v[from + lane * RQ_CLUSTER_WORDS + k];
					}

					if (lane == 0u) scratch.v[rq_get_matches(count) + first] = size;
				}
			]],
		},
		tree = {
			local_size = ray_query_emulation.BUILD_LANES,
			build = true,
			shader = [[
				void main() {
					uint lane = workgroup_thread_id.x;
					uint count = rq_count_listed(RQ_OPEN_ROUNDS);
					uint64_t nodes = compute.tlas + uint64_t(RQ_TLAS_NODES) * 16ul;

					if (lane == 0u) rq_tlas_ref(compute.tlas).live = count;

					if (count < 2u) {
						rq_store_small_tree(lane, count, nodes);
						return;
					}

					rq_words_ref scratch = rq_get_build_scratch();
					uint chunks = rq_count_chunks(count);
					uint per_lane = (chunks + RQ_LANES - 1u) / RQ_LANES;
					uint begin = min(chunks, lane * per_lane);
					uint end = min(chunks, begin + per_lane);
					uint matches = rq_get_matches(count);
					uint from = count * RQ_CLUSTER_WORDS;
					uint sum = 0u;

					for (uint i = begin; i < end; i++) sum += scratch.v[matches + i * RQ_CHUNK];

					if (lane == 0u) rq_height = 0u;

					rq_sums[lane] = uint2(sum, 0u);
					uint offset = rq_scan_sums(lane).x;
					uint n = rq_sums[RQ_LANES - 1u].x;

					for (uint i = begin; i < end; i++) {
						uint left = scratch.v[matches + i * RQ_CHUNK];

						for (uint c = 0u; c < left; c++) {
							uint source = (i * RQ_CHUNK + c) * RQ_CLUSTER_WORDS;

							for (uint k = 0u; k < RQ_CLUSTER_WORDS; k++) scratch.v[from + offset * RQ_CLUSTER_WORDS + k] = scratch.v[source + k];

							InterlockedMax(rq_height, scratch.v[source + 7u] >> 8u);
							offset++;
						}
					}

					rq_sync();
					uint height = rq_height;
					uint pair_count = count;
					uint root = scratch.v[from];
					GroupMemoryBarrierWithGroupSync();

					if (n > 1u) {
						rq_merge(lane, n, 1u, ]] .. ray_query_emulation.TLAS_LEVELS .. [[u, height, scratch, from, 0u, matches, rq_get_pairs(count), pair_count);
						root = pair_count - 1u;
					}

					rq_store_tree(lane, root, rq_get_pairs(count), ]] .. ray_query_emulation.TLAS_STACK .. [[u, scratch, nodes, RQ_TLAS_NODES, scratch, false);
				}
			]],
		},
	}
	local BUILD_DECLARATIONS = [[
		uint rq_get_leaf(uint i, out float3 lo, out float3 hi) {
			uint start;
			return rq_get_listed(i, lo, hi, start) >> 24u;
		}

		// most rays start near the eye, so how large a box looks from there says more than its surface
		float rq_get_weight(float3 lo, float3 hi) {
			float3 away = max(max(lo - compute.eye.xyz, compute.eye.xyz - hi), float3(0.0));
			return rq_get_area(lo, hi) / (dot(away, away) + 16.0);
		}

		uint rq_put_leaf(uint i, uint position) {
			return rq_get_leaf_row(i);
		}

		void rq_put_bounds(float3 lo, float3 hi) {}
	]] .. ray_query_emulation.BUILD_GLSL .. [[
		#define RQ_CHUNK ]] .. ray_query_emulation.BUILD_CHUNK .. [[u
		#define RQ_CHUNK_LEFT ]] .. ray_query_emulation.BUILD_CHUNK_LEFT .. [[u
		#define RQ_CHUNK_PER_LANE ]] .. ray_query_emulation.BUILD_CHUNK / ray_query_emulation.BUILD_LANES .. [[u

		rq_words_ref rq_get_build_scratch() {
			return rq_words_ref(compute.scratch + uint64_t(RQ_LIST_BASE + uint(compute.leaf_capacity) * RQ_LIST_WORDS) * 4ul);
		}

		uint rq_count_chunks(uint count) {
			return (count + RQ_CHUNK - 1u) / RQ_CHUNK;
		}

		// the scratch has room for two lists of clusters, the matches and the pairs. While sorting the keys and what they are of
		// are in the second list, and after both of their copies how many of every digit there are in each chunk
		uint rq_get_digits(uint count) {
			return count * (RQ_CLUSTER_WORDS + 4u);
		}

		uint rq_get_matches(uint count) {
			return count * RQ_CLUSTER_WORDS * 2u;
		}

		uint rq_get_pairs(uint count) {
			return rq_get_matches(count) + count;
		}
	]]

	local function get_pipeline(name)
		if pipelines[name] then return pipelines[name] end

		local info = SHADERS[name]
		pipelines[name] = EasyPipelineCompute.New{
			Name = "scene_tlas_emulated_" .. name,
			DescriptorSetCount = 1,
			LocalSize = {x = info.local_size, y = 1, z = 1},
			Block = BLOCK,
			Write = write,
			CustomDeclarations = DECLARATIONS .. (info.build and BUILD_DECLARATIONS or info.declarations or ""),
			Shader = info.shader,
		}
		return pipelines[name]
	end

	local function dispatch(cmd, name, groups)
		get_pipeline(name):Dispatch(cmd, groups, 1, 1, 1)
		cmd:PipelineBarrier{srcStage = "compute", dstStage = "compute", memoryBarrier = true}
	end

	function build_emulated_tlas(cmd, slot, instance_buffer, count, eye)
		local scratch = get_emulated_scratch(
			(
					LIST_BASE + slot.leaf_capacity * LIST_WORDS
				) * 4 + ray_query_emulation.GetBuildScratchSize(slot.leaf_capacity)
		)
		current.source = instance_buffer and instance_buffer:GetDeviceAddress() or 0
		current.tlas = slot.buffer:GetDeviceAddress()
		current.scratch = scratch:GetDeviceAddress()
		current.count = count
		current.leaf_capacity = slot.leaf_capacity
		current.leaf_offset = slot.leaf_offset
		current.row_offset = slot.row_offset
		cmd:PipelineBarrier{
			srcStage = {"host", "compute", "transfer", "fragment"},
			dstStage = {"compute", "transfer"},
			memoryBarrier = true,
		}
		cmd:FillBuffer(scratch, 0, LIST_BASE * 4, 0)
		cmd:PipelineBarrier{srcStage = "transfer", dstStage = "compute", memoryBarrier = true}
		local groups = math.ceil(slot.leaf_capacity / LOCAL_SIZE)
		local chunks = math.ceil(slot.leaf_capacity / ray_query_emulation.BUILD_CHUNK)
		dispatch(cmd, "rows", math.max(math.ceil(count / LOCAL_SIZE), 1))

		if eye then
			current.eye_x, current.eye_y, current.eye_z = eye.x, eye.y, eye.z

			for round = 0, OPEN_ROUNDS - 1 do
				current.round = round
				dispatch(cmd, "open", groups)
			end
		end

		get_pipeline("leaves"):Dispatch(cmd, groups, 1, 1, 1)
		dispatch(cmd, "keys", groups)

		for round = 0, 7 do
			current.round = round
			dispatch(cmd, "count_digits", chunks)
			dispatch(cmd, "sum_digits", 1)
			dispatch(cmd, "move_keys", chunks)
		end

		dispatch(cmd, "chunks", chunks)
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

-- meshes around the eye are taken apart where that saves emulated rays work
function accel.BuildTLAS(cmd, instance_buffer, count, eye)
	local frame = system.GetFrameNumber()
	local slot = get_free_tlas_slot(frame, count)

	if render.GetDevice().ray_query_emulated then
		build_emulated_tlas(cmd, slot, instance_buffer, count, eye)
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
