local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local pipeline_registry = import("goluwa/render/pipeline_registry.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local accel = import("goluwa/render3d/scene/accel.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local store = import("goluwa/render3d/scene/store.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
local vegetation_pushers = import("goluwa/render3d/scatter/vegetation_pushers.lua")
local deformation = import("goluwa/render3d/animation/deformation.lua")
local glsl_meta = import("goluwa/render/glsl_metadata.lua")
local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
local Buffer = import("goluwa/render/vulkan/internal/buffer.lua")
local objects = import("goluwa/objects/objects.lua")
local deformed_clusters = import("goluwa/render3d/scene/deformed_clusters.lua")
local deformed_copies = {}
pvars.StartGroup("Rendering", "Ray traced scene", {store = false})
local enabled = pvars.Setup2{
	key = "r_rt_deform",
	default = true,
	help = "what the wind deforms is deformed in the ray traced scene too, each instance near enough a copy of its mesh deformed by the same deform() as the raster and refit every frame. off, rays see it at rest and a deformed surface's own rays start inside or beside its resting shape, which shades it as occluded. skinned meshes are their own deformed copy and do not need this",
}
local max_distance = pvars.Setup2{
	key = "r_rt_deform_distance",
	default = 80,
	help = "the farthest, in meters, a mesh the wind moves gets a deformed copy in the ray traced scene. nearer it gets one while the wind moves it by at least r_wind_still_pixels on screen, where the raster stops bending it (a blade of grass only close by, a tree much farther), beyond that it is traced at rest",
}
local bend_triangles = pvars.Setup2{
	key = "r_rt_deform_triangles",
	default = 262144,
	integer = true,
	help = "triangles of deformed copies each mesh the wind moves may have in the ray traced scene (a small mesh gets more copies than a large one), given to its nearest instances within r_rt_deform_distance: when more ask than it has, its reach shrinks until no more do, and farther instances are traced at rest. copies are made as instances ask for them, and as many as asked are deformed and refit every frame",
}
pvars.EndGroup()
local MAX_JOBS = 4096
local RING = 4
local LOCAL_SIZE = 64
local ROW = 65535
local animation_fields = {}
local animation_glsl = {}

for i, field in ipairs(deformation.GetBlock()) do
	local name, kind = field[1], field[2]
	animation_fields[i] = kind == "vec3" and
		"float " .. name .. "[3];" or
		(
			kind == "int" and
			"int32_t " .. name .. ";" or
			"float " .. name .. ";"
		)
	animation_glsl[i] = glsl_meta.slang_type(kind) .. " " .. name .. ";"
end

local Animation = ffi.typeof("struct { " .. table.concat(animation_fields, " ") .. " }")
local ANIMATION_SIZE = ffi.sizeof(Animation)
local Pool = ffi.typeof(
	[[struct {
	uint32_t first_slot;
	uint32_t used;
	float motion;
	float reach;
	uint32_t vertex_count;
	uint32_t source[2];
	uint32_t remap[2];
	uint32_t clusters[2];
	uint32_t templates[2];
	uint32_t omm[2];
	uint32_t cluster_count;
	uint32_t blas_stride;
	$ animation;
}]],
	Animation
)
local BendSlot = ffi.typeof([[struct {
	float m[12];
	uint64_t blas;
	uint64_t positions;
}]])
local Job = ffi.typeof([[struct {
	uint32_t pool;
	uint32_t group_start;
	uint32_t cluster_start;
	uint32_t copy_start;
}]])
local JobPtr = ffi.typeof("$ *", Job)
local uint64_ptr = ffi.typeof("uint64_t *")
local BEND_POOL_GLSL = [[
	struct bend_pool_animation {
		]] .. table.concat(animation_glsl, "\n\t\t") .. [[
	};

	struct bend_pool {
		uint first_slot;
		uint used;
		float motion;
		float reach;
		uint vertex_count;
		uint2 source;
		uint2 remap;
		uint2 clusters;
		uint2 templates;
		uint2 omm;
		uint cluster_count;
		uint blas_stride;
		bend_pool_animation animation;
	};

	struct bend_slot {
		float m[12];
		uint64_t blas;
		uint64_t positions;
	};
]]
local jobs_buffer, job_data
local pipeline
local pools_table, slots_table
local job_base, job_count, group_count = 0, 0, 0

local function ensure_jobs_buffer()
	if jobs_buffer then return end

	jobs_buffer = render.CreateBuffer{
		byte_size = ffi.sizeof(Job) * MAX_JOBS * RING,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = "vegetation bend jobs",
	}
	job_data = ffi.cast(JobPtr, jobs_buffer:Map())
end

local deformed_copies_pipeline = pipeline_registry.Register{
	Name = "deformed_copies",
	Group = "scene",
	Create = function()
		ensure_jobs_buffer()
		return EasyPipelineCompute.New{
			Name = "deformed_copies",
			DescriptorSetCount = 1,
			LocalSize = {x = LOCAL_SIZE, y = 1, z = 1},
			DescriptorSets = {
				{
					type = "storage_buffer",
					binding_index = 0,
					stageFlags = "compute",
					set_index = 0,
					args = function()
						return {jobs_buffer, jobs_buffer.size}
					end,
				},
			},
			Block = {
				{"camera_position", "vec4"},
				{"pools", "uint64_t"},
				{"slots", "uint64_t"},
				{"pixel_scale", "float"},
				{"time", "float"},
				{"prev_time", "float"},
				{"detail_time", "float"},
				{"prev_detail_time", "float"},
				{"job_base", "int"},
				{"job_count", "int"},
				{"group_count", "int"},
			},
			Write = function(self, block)
				local position, pixel_scale = deformation.GetView()
				block.camera_position[0] = position.x
				block.camera_position[1] = position.y
				block.camera_position[2] = position.z
				block.pools = pools_table:GetAddress()
				block.slots = slots_table:GetAddress()
				block.pixel_scale = pixel_scale
				block.time = atmosphere.GetWindTime()
				block.prev_time = atmosphere.GetPreviousWindTime()
				block.detail_time = atmosphere.GetWindDetailTime()
				block.prev_detail_time = atmosphere.GetPreviousWindDetailTime()
				block.job_base = job_base
				block.job_count = job_count
				block.group_count = group_count
				return block
			end,
			Shader = [[
			struct BendSource_t { float v[]; }; typealias BendSource = Ptr<BendSource_t>;
			struct BendDestination_t { float v[]; }; typealias BendDestination = Ptr<BendDestination_t>;
			]] .. BEND_POOL_GLSL .. [[
			struct BendPools_t { bend_pool p[]; }; typealias BendPools = Ptr<BendPools_t>;
			struct BendSlots_t { bend_slot s[]; }; typealias BendSlots = Ptr<BendSlots_t>;
			struct BendRemap_t { uint r[]; }; typealias BendRemap = Ptr<BendRemap_t>;
			struct BendJob {
				uint pool;
				uint group_start;
				uint cluster_start;
				uint copy_start;
			};
			[vk::binding(0, 0)] StructuredBuffer<BendJob, ScalarDataLayout> jobs;

			]] .. vertex_layout.BuildGlslAccessors("bend_source", "BendSource") .. [[

			static bend_pool_animation vertex_animation;
			static float4x4 bend_world;

			]] .. deformation.BuildGlsl("bend_world", "compute.camera_position.xyz", "compute.pixel_scale") .. [[

			void main() {
				uint flat_group = workgroup_id.y * ]] .. ROW .. [[u + workgroup_id.x;

				if (flat_group >= uint(compute.group_count)) return;

				uint low = 0u;
				uint high = uint(compute.job_count);

				while (high - low > 1u) {
					uint middle = (low + high) / 2u;

					if (jobs[uint(compute.job_base) + middle].group_start <= flat_group) low = middle; else high = middle;
				}

				BendJob job = jobs[uint(compute.job_base) + low];
				bend_pool pool = BendPools(compute.pools).p[job.pool];
				uint groups_per_copy = (pool.vertex_count + ]] .. (
					LOCAL_SIZE - 1
				) .. [[u) / ]] .. LOCAL_SIZE .. [[u;
				uint copy_group = flat_group - job.group_start;
				uint copy = copy_group / groups_per_copy;
				uint i = (copy_group - copy * groups_per_copy) * ]] .. LOCAL_SIZE .. [[u + workgroup_thread_id.x;

				if (i >= pool.vertex_count) return;

				vertex_animation = pool.animation;
				vertex_animation.Time = compute.time;
				vertex_animation.PrevTime = compute.prev_time;
				vertex_animation.DetailTime = compute.detail_time;
				vertex_animation.PrevDetailTime = compute.prev_detail_time;
				bend_slot slot = BendSlots(compute.slots).s[pool.first_slot + copy];
				bend_world = float4x4(
					float4(slot.m[0], slot.m[4], slot.m[8], 0.0),
					float4(slot.m[1], slot.m[5], slot.m[9], 0.0),
					float4(slot.m[2], slot.m[6], slot.m[10], 0.0),
					float4(slot.m[3], slot.m[7], slot.m[11], 1.0)
				);
				BendSource source = BendSource(packUint2x32(pool.source));
				uint vertex = all(pool.remap == uint2(0u)) ? i : BendRemap(packUint2x32(pool.remap)).r[i];
				float3 position = bend_source_position(source, vertex);
				position += mul(deform(position, bend_source_normal(source, vertex), vertex, bend_world, false).offset, matrix_inverse(float3x3(bend_world)));
				BendDestination destination = BendDestination(slot.positions);
				destination.v[i * 3u] = position.x;
				destination.v[i * 3u + 1u] = position.y;
				destination.v[i * 3u + 2u] = position.z;
			}
		]],
		}
	end,
}

local function get_pipeline()
	if pipeline then return pipeline end

	pipeline = deformed_copies_pipeline:Create()
	return pipeline
end

function deformed_copies.IsEnabled()
	return enabled:Get()
end

function deformed_copies.NewRecord(mesh, omm)
	local positions = render.CreateBuffer{
		byte_size = mesh.vertex_count * 12,
		buffer_usage = {
			"storage_buffer",
			"shader_device_address",
			"acceleration_structure_build_input_read_only_khr",
		},
		memory_property = {"device_local"},
		label = "vegetation bend positions",
	}
	return {
		mesh = mesh,
		positions = positions,
		positions_address = positions:GetDeviceAddress(),
		blas_record = {
			vertex_address = tonumber(positions:GetDeviceAddress()),
			vertex_stride = 12,
			vertex_count = mesh.vertex_count,
			index_address = mesh.index_address,
			index_is_32 = mesh.index_is_32,
			triangle_count = mesh.triangle_count,
			allow_update = true,
			address = 0,
			omm = omm,
		},
	}
end

function deformed_copies.ReleaseRecord(record)
	if not record.blas_record then return deformed_clusters.ReleaseRecord(record) end

	accel.ReleaseBLAS(record.blas_record)
	record.positions:Remove()
end

function deformed_copies.GetAssignConstants()
	local _, pixel_scale = deformation.GetView()
	return pixel_scale / deformation.GetStillPixels(),
	enabled:Get() and max_distance:Get() or 0,
	vegetation_pushers.GetData()[0] > 0 and 1 or 0,
	deformed_clusters.GetRing()
end

local BufferCopy = ffi.typeof("$[1]", vulkan.vk.VkBufferCopy)
local READBACK_RING = 4
-- a pool asked for more copies than it has gives them to its nearest instances: its reach shrinks until no more ask
-- than it has, the rest are traced at rest. Copies given in the gpu's order instead go to other instances every
-- frame, which flickers between bent and resting in shadows and reflections. It grows back slowly once few ask, and
-- changes at most once a readback round trip, since the counts it acts on are that late
local REACH_SHRINK = 0.9
local REACH_GROW = 1.05
local REACH_SPARE = 0.6
local NO_REACH = 1e9
local counters_buffer, readback_buffer, readback
local readback_copy = BufferCopy()
local active = {}
local pools_by_id = {}
local live, live_count = {}, 0
local unfilled = false
local unclustered = {}
local pool_keys = {}

local function get_tables()
	if not pools_table then
		pools_table = store.CreateTable{name = "bend_pools", ctype = Pool, capacity = 256, staged = true}
		slots_table = store.CreateTable{name = "bend_slots", ctype = BendSlot, capacity = 256, staged = true}
		pools_table:Alloc()
	end

	return pools_table, slots_table
end

local function ensure_counters()
	local pools = get_tables()

	if counters_buffer and counters_buffer:GetSize() >= pools.capacity * 4 then
		return
	end

	if counters_buffer then
		counters_buffer:Remove()
		readback_buffer:Remove()
	end

	counters_buffer = render.CreateBuffer{
		byte_size = pools.capacity * 4,
		buffer_usage = {"storage_buffer", "transfer_dst", "transfer_src"},
		memory_property = {"device_local"},
		label = "deformed_copies_counters",
	}
	readback_buffer = render.CreateBuffer{
		byte_size = pools.capacity * 4 * READBACK_RING,
		buffer_usage = {"transfer_dst"},
		memory_property = {"host_visible", "host_coherent", "host_cached"},
		label = "deformed_copies_readback",
	}
	readback = ffi.cast("uint32_t *", readback_buffer:Map())
	ffi.fill(readback, pools.capacity * 4 * READBACK_RING)
end

function deformed_copies.GetBindings()
	local pools, slots = get_tables()
	ensure_counters()
	return pools:GetBuffer(),
	pools:GetSize(),
	slots:GetBuffer(),
	slots:GetSize(),
	counters_buffer,
	counters_buffer:GetSize()
end

function deformed_copies.GetAssignGLSL(pools_binding, slots_binding, counters_binding)
	return [[
]] .. BEND_POOL_GLSL .. [[

		[vk::binding(]] .. pools_binding .. [[, 0)] StructuredBuffer<bend_pool, ScalarDataLayout> bend_pools;
		[vk::binding(]] .. slots_binding .. [[, 0)] RWStructuredBuffer<bend_slot, ScalarDataLayout> bend_slots;
		[vk::binding(]] .. counters_binding .. [[, 0)] RWStructuredBuffer<uint, Std430DataLayout> bend_counters;

		uint64_t bend_assign(uint pool, float distance_to_camera, in float m[12], float pixel_scale, float max_range, bool pushing, uint ring) {
			if (pool == 0u) return 0ul;

			bend_pool_animation a = bend_pools[pool].animation;
			bool moves = a.MainBending > 0.0 || (a.DetailBending != 0 && a.BendSpeed > 0.0) || (a.PushBending > 0.0 && pushing) || a.SnowSag > 0.0;

			float range = moves ? min(min(max_range, bend_pools[pool].motion * pixel_scale), bend_pools[pool].reach) : 0.0;

			if (range <= 0.0 || distance_to_camera > range) return 0ul;

			uint k = atomic_add(bend_counters[pool], 1u);

			if (k >= bend_pools[pool].used) return 0ul;

			uint b = bend_pools[pool].first_slot + k;

			for (uint c = 0u; c < 12u; c++) {
				bend_slots[b].m[c] = m[c];
			}

			return bend_slots[b].blas + uint64_t(ring) * uint64_t(bend_pools[pool].blas_stride);
		}
	]]
end

function deformed_copies.GetPool(mesh_row, material, polygon, max_copies)
	local by_material = pool_keys[mesh_row]
	local by_polygon = by_material and by_material[material]
	local pool = by_polygon and by_polygon[polygon]

	if pool then return pool end

	local pools, slots = get_tables()
	local mesh = meshes.GetRecord(mesh_row)
	local copies = math.min(
		math.max(math.floor(bend_triangles:Get() / mesh.triangle_count), 1),
		max_copies or math.huge
	)
	pool = {
		id = pools:Alloc(),
		row = mesh_row,
		mesh = mesh,
		trace_row = mesh_row,
		material = material,
		polygon = polygon,
		copies = copies,
		first = slots:AllocRange(copies),
		records = {},
		used = 0,
		refs = 0,
	}
	-- a copy is built before any instance is assigned its slot, and a zero matrix bends it into NaN triangles that stay inactive through every later refit
	local slot_rows = slots:Get()

	for i = pool.first, pool.first + copies - 1 do
		ffi.fill(slot_rows[i].m, ffi.sizeof(slot_rows[i].m))
		slot_rows[i].m[0], slot_rows[i].m[5], slot_rows[i].m[10] = 1, 1, 1
	end

	slots:TouchRange(pool.first, copies)
	local row = pools:Get()[pool.id]
	row.first_slot = pool.first
	row.used = 0
	row.reach = NO_REACH
	pool.reach = NO_REACH
	pool.reach_frame = 0
	row.vertex_count = mesh.vertex_count
	pools:Touch(pool.id)
	pool_keys[mesh_row] = by_material or {}
	pool_keys[mesh_row][material] = by_polygon or {}
	pool_keys[mesh_row][material][polygon] = pool
	active[pool] = true
	pools_by_id[pool.id] = pool
	unfilled = true

	if deformed_clusters.IsEnabled() then unclustered[#unclustered + 1] = pool end

	return pool
end

-- the live pools, with what the gpu asked of each (wanted), how many copies it has (used of copies) and its reach
function deformed_copies.DebugPools()
	local out = {}

	for pool in pairs(active) do
		out[#out + 1] = pool
	end

	return out
end

function deformed_copies.RefPool(pool)
	pool.refs = pool.refs + 1
end

function deformed_copies.UnrefPool(pool)
	pool.refs = pool.refs - 1

	if pool.refs > 0 then return end

	for _, record in ipairs(pool.records) do
		deformed_copies.ReleaseRecord(record)
	end

	if pool.templates then deformed_clusters.ReleaseTemplates(pool.templates) end

	local pools, slots = get_tables()
	slots:FreeRange(pool.first, pool.copies)
	pools:Free(pool.id)
	pool_keys[pool.row][pool.material][pool.polygon] = nil
	active[pool] = nil
	pools_by_id[pool.id] = nil
end

-- the gpu writes the matrices of these rows, so a row is only uploaded again when one of its addresses changes
local function set_slot(slots, slot_rows, index, blas, positions)
	local slot = slot_rows[index]

	if slot.blas ~= blas or slot.positions ~= positions then
		slot.blas = blas
		slot.positions = positions
		slots:Touch(index)
	end
end

local filled_version, filled_serial, filled_objects = -1, -1, -1
local scratch_animation = Animation()
local records_clustered = false

function deformed_copies.Prepare(cmd)
	live_count = 0

	if not next(active) then return end

	ensure_counters()
	local pools, slots = get_tables()
	local pool_rows, slot_rows = pools:Get(), slots:Get()
	local version, serial = deformation.GetVersion(), Buffer.mesh_address_release_serial
	local refill = version ~= filled_version or serial ~= filled_serial

	if refill or unfilled or objects.version_counter ~= filled_objects then
		for pool in pairs(active) do
			if refill or pool.material_version ~= pool.material.property_version then
				pool.material_version = pool.material.property_version
				deformation.Fill(scratch_animation, pool.material, pool.polygon)
				local row = pool_rows[pool.id]
				ffi.copy(row.animation, scratch_animation, ANIMATION_SIZE)
				-- lying snow's sag does not animate, but the copy has to show it to rays (snow lies on the sagged crown)
				row.motion = deformation.GetMotion(scratch_animation) + scratch_animation.SnowSag * scratch_animation.PushRadius
				pools:Touch(pool.id)
			end
		end

		filled_version, filled_serial, filled_objects = version, serial, objects.version_counter
		unfilled = false
	end

	local clustered = deformed_clusters.IsEnabled()

	if clustered ~= records_clustered then
		for pool in pairs(active) do
			for _, record in ipairs(pool.records) do
				deformed_copies.ReleaseRecord(record)
			end

			pool.records = {}
			pool.used = 0
			pool_rows[pool.id].used = 0

			if pool.templates then
				deformed_clusters.ReleaseTemplates(pool.templates)
				pool.templates = nil
			end

			pools:Touch(pool.id)
		end

		records_clustered = clustered
	end

	if clustered then
		for i = #unclustered, 1, -1 do
			if not active[unclustered[i]] or deformed_clusters.Get(unclustered[i].mesh, cmd) then
				table.remove(unclustered, i)
			end
		end
	end

	local mesh_rows = meshes.GetTable():Get()
	local asked = readback + ((system.GetFrameNumber() + 1) % READBACK_RING) * pools.capacity

	for id = 1, pools.count - 1 do
		local pool = pools_by_id[id]

		if pool and (asked[id] > 0 or pool.used > 0 or pool.reach < NO_REACH) then
			local wanted = asked[id]
			pool.wanted = wanted
			-- the asked count arrives frames late, so a pool keeps spare copies for instances coming into range, never more than it has instances
			local limit = pool.part.produced_refs > 0 and
				pool.copies or
				math.min(pool.copies, pool.part.refs)
			local frame = system.GetFrameNumber()

			if frame - pool.reach_frame > READBACK_RING then
				if wanted > limit then
					-- instances stand about evenly over the ground, so their count goes with the reach squared
					local pixel_scale, distance = deformed_copies.GetAssignConstants()
					local reach = math.min(pool.reach, distance, pool_rows[id].motion * pixel_scale)
					pool.reach = reach * math.sqrt(limit / wanted) * REACH_SHRINK
					pool.reach_frame = frame
				elseif pool.reach < NO_REACH and wanted < limit * REACH_SPARE then
					pool.reach = pool.reach * REACH_GROW
					pool.reach_frame = frame

					if pool.reach >= max_distance:Get() then pool.reach = NO_REACH end
				end
			end

			local variant = pool.trace_row ~= pool.row and meshes.GetRecord(pool.trace_row)
			local omm = variant and variant.omm.micromap and variant.omm or nil
			local records = pool.records
			local row = pool_rows[id]

			if clustered then
				local clusters = deformed_clusters.Get(pool.mesh, cmd)
				pool.used = clusters and
					wanted > 0 and
					math.min(limit, wanted + 2 + math.floor(wanted / 4)) or
					0

				for k = #records + 1, pool.used do
					records[k] = deformed_clusters.NewRecord(clusters)
				end

				for k = 1, pool.used do
					set_slot(
						slots,
						slot_rows,
						pool.first + k - 1,
						records[k].blas_address,
						records[k].positions_address
					)
				end

				if clusters then
					pool.clusters = clusters
					pool.deform_vertex_count = clusters.vertex_total
					row.vertex_count = clusters.vertex_total
					row.cluster_count = clusters.count
					row.blas_stride = clusters.blas_stride
					ffi.cast(uint64_ptr, row.remap)[0] = clusters.remap_address
					ffi.cast(uint64_ptr, row.clusters)[0] = clusters.clusters_address
					local omm_address = deformed_clusters.GetOMMAddress(omm)

					if not pool.templates or pool.templates.omm_address ~= omm_address then
						if pool.templates then deformed_clusters.ReleaseTemplates(pool.templates) end

						pool.templates = deformed_clusters.AcquireTemplates(clusters, omm_address)
					end

					ffi.cast(uint64_ptr, row.templates)[0] = pool.templates.addresses_address
					ffi.cast(uint64_ptr, row.omm)[0] = omm_address
				end
			else
				pool.used = wanted > 0 and math.min(limit, wanted + 2 + math.floor(wanted / 4)) or 0

				for k = 1, #records do
					if records[k].blas_record.omm ~= omm then
						deformed_copies.ReleaseRecord(records[k])
						records[k] = deformed_copies.NewRecord(pool.mesh, omm)
					end
				end

				for k = #records + 1, pool.used do
					records[k] = deformed_copies.NewRecord(pool.mesh, omm)
				end

				for k = 1, pool.used do
					set_slot(
						slots,
						slot_rows,
						pool.first + k - 1,
						records[k].blas_record.address,
						records[k].positions_address
					)
				end

				pool.deform_vertex_count = pool.mesh.vertex_count
				row.vertex_count = pool.mesh.vertex_count
				row.blas_stride = 0
				ffi.cast(uint64_ptr, row.remap)[0] = 0
			end

			row.used = pool.used
			row.reach = pool.reach
			ffi.cast(uint64_ptr, row.source)[0] = mesh_rows[pool.row].vertex_address
			pools:Touch(id)

			if pool.used > 0 then
				live_count = live_count + 1
				live[live_count] = pool
			end
		end
	end

	cmd:FillBuffer(counters_buffer, 0, counters_buffer:GetSize(), 0)
	cmd:PipelineBarrier{
		srcStage = {"host", "transfer", "compute", "acceleration_structure_build_khr"},
		dstStage = "compute",
		memoryBarrier = true,
	}
end

function deformed_copies.Dispatch(cmd)
	if not next(active) then return end

	get_pipeline()
	local base = (system.GetFrameNumber() % RING) * MAX_JOBS
	assert(live_count <= MAX_JOBS, "more than " .. MAX_JOBS .. " deformed copy pools in use")
	local groups, clusters, copies, triangles, vertices = 0, 0, 0, 0, 0
	local per_blas, max_triangles, max_vertices = 0, 0, 0

	for i = 1, live_count do
		local pool = live[i]
		local job = job_data[base + i - 1]
		job.pool = pool.id
		job.group_start = groups
		job.cluster_start = clusters
		job.copy_start = copies
		groups = groups + pool.used * math.ceil(pool.deform_vertex_count / LOCAL_SIZE)
		copies = copies + pool.used

		if records_clustered then
			local mesh_clusters = pool.clusters
			clusters = clusters + pool.used * mesh_clusters.count
			triangles = triangles + pool.used * mesh_clusters.triangle_count
			vertices = vertices + pool.used * mesh_clusters.vertex_total
			per_blas = math.max(per_blas, mesh_clusters.count)
			max_triangles = math.max(max_triangles, mesh_clusters.max_cluster_triangles)
			max_vertices = math.max(max_vertices, mesh_clusters.max_cluster_vertices)
		else
			local records = pool.records

			for k = 1, pool.used do
				accel.QueueRefit(records[k].blas_record)
			end
		end

		live[i] = nil
	end

	if live_count > 0 then
		job_base, job_count, group_count = base, live_count, groups
		cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
		gpu_timing.BeginScope(cmd, "deformed_copies")
		pipeline:Dispatch(cmd, math.min(groups, ROW), math.ceil(groups / ROW), 1, 1)
		gpu_timing.EndScope(cmd, "deformed_copies")

		if records_clustered then
			deformed_clusters.Build(
				cmd,
				BEND_POOL_GLSL,
				jobs_buffer,
				base,
				live_count,
				pools_table:GetAddress(),
				slots_table:GetAddress(),
				clusters,
				copies,
				triangles,
				vertices,
				per_blas,
				max_triangles,
				max_vertices
			)
		end
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = "transfer", memoryBarrier = true}
	local frame = system.GetFrameNumber()
	local size = get_tables().capacity * 4
	readback_copy[0].srcOffset = 0
	readback_copy[0].dstOffset = (frame % READBACK_RING) * size
	readback_copy[0].size = size
	cmd:CopyBuffer(counters_buffer, readback_buffer, readback_copy, 1)
end

function deformed_copies.GetStats()
	local count, triangles, micromapped = 0, 0, 0

	for pool in pairs(active) do
		for k = 1, pool.used do
			count = count + 1
			triangles = triangles + pool.mesh.triangle_count

			if records_clustered then
				if pools_table:Get()[pool.id].omm[0] ~= 0 then micromapped = micromapped + 1 end
			elseif pool.records[k].blas_record.omm then
				micromapped = micromapped + 1
			end
		end
	end

	return count, triangles, micromapped
end

return deformed_copies
