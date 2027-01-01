local T = import("test/environment.lua")
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local shapes = import("goluwa/render3d/model/shapes.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local accel = import("goluwa/render3d/scene/accel.lua")
local RAY_WORDS = 12
local RESULT_WORDS = 16
local FLAGS = {
	none = 0,
	opaque = 1,
	terminate = 4,
	cull_back = 16,
	cull_front = 32,
}

local function trace(tlas, cmd, rays)
	local count = #rays
	local ray_buffer = render.CreateBuffer{
		byte_size = count * RAY_WORDS * 4,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = "ray_query_test_rays",
	}
	local result_buffer = render.CreateBuffer{
		byte_size = count * RESULT_WORDS * 4,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = "ray_query_test_results",
	}
	local words = ffi.cast("uint32_t*", ray_buffer:Map())
	local floats = ffi.cast("float*", words)

	for i, ray in ipairs(rays) do
		local at = (i - 1) * RAY_WORDS
		floats[at], floats[at + 1], floats[at + 2] = ray.origin[1], ray.origin[2], ray.origin[3]
		floats[at + 3] = ray.tmin or 0
		floats[at + 4], floats[at + 5], floats[at + 6] = ray.dir[1], ray.dir[2], ray.dir[3]
		floats[at + 7] = ray.tmax or 100
		words[at + 8] = ray.flags
		words[at + 9] = ray.mask or 0xFF
		words[at + 10] = ray.confirm and 1 or 0
	end

	local pipeline = EasyPipelineCompute.New{
		Name = "ray_query_test_trace",
		DescriptorSetCount = 1,
		LocalSize = {x = 1, y = 1, z = 1},
		StorageBuffers = {{binding_index = 0}, {binding_index = 1}},
		DescriptorSets = {
			{type = "acceleration_structure_khr", binding_index = 2, stageFlags = "compute"},
		},
		CustomDeclarations = [[
			[vk::binding(0, 0)] StructuredBuffer<uint, Std430DataLayout> rays;
			[vk::binding(1, 0)] RWStructuredBuffer<uint, Std430DataLayout> results;
			[vk::binding(2, 0)] RaytracingAccelerationStructure scene;
		]],
		Shader = [[
			void main() {
				uint i = thread_id.x;
				uint b = i * ]] .. RAY_WORDS .. [[u;
				float3 origin = asfloat(uint3(rays[b], rays[b + 1u], rays[b + 2u]));
				float3 dir = asfloat(uint3(rays[b + 4u], rays[b + 5u], rays[b + 6u]));
				bool confirm = rays[b + 10u] != 0u;
				RayQuery<RAY_FLAG_NONE> query;
				query.TraceRayInline(scene, rays[b + 8u], rays[b + 9u], ray_desc(origin, asfloat(rays[b + 3u]), dir, asfloat(rays[b + 7u])));

				while (query.Proceed()) {
					if (confirm) query.CommitNonOpaqueTriangleHit();
				}

				uint r = i * ]] .. RESULT_WORDS .. [[u;

				if (query.CommittedStatus() == COMMITTED_NOTHING) {
					results[r] = 0u;
					return;
				}

				results[r] = 1u;
				results[r + 1u] = uint(int(query.CommittedInstanceID()));
				results[r + 2u] = uint(int(query.CommittedPrimitiveIndex()));
				results[r + 3u] = asuint(query.CommittedRayT());
				results[r + 4u] = query.CommittedTriangleFrontFace() ? 1u : 0u;
				float2 barycentrics = query.CommittedTriangleBarycentrics();
				results[r + 5u] = asuint(barycentrics.x);
				results[r + 6u] = asuint(barycentrics.y);
				float4x3 to_world = query.CommittedObjectToWorld4x3();
				results[r + 7u] = asuint(to_world[0].x);
				results[r + 8u] = asuint(to_world[0].y);
				results[r + 9u] = asuint(to_world[0].z);
				results[r + 10u] = asuint(to_world[3].x);
				results[r + 11u] = asuint(to_world[3].y);
				results[r + 12u] = asuint(to_world[3].z);
			}
		]],
	}
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 0, 0, ray_buffer, ray_buffer:GetSize())
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 1, 0, result_buffer, result_buffer:GetSize())
	pipeline:UpdateDescriptorSet("acceleration_structure_khr", 1, 2, 0, tlas)
	cmd:PipelineBarrier{
		srcStage = {"acceleration_structure_build_khr", "host"},
		dstStage = "compute",
		memoryBarrier = true,
	}
	pipeline.pipeline:Dispatch(cmd, count, 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
	return function()
		local out = ffi.cast("uint32_t*", result_buffer:Map())
		local out_floats = ffi.cast("float*", out)
		local results = {}

		for i = 1, count do
			local r = (i - 1) * RESULT_WORDS
			results[i] = {
				hit = out[r] == 1,
				instance = out[r + 1],
				primitive = out[r + 2],
				t = out_floats[r + 3],
				front = out[r + 4] == 1,
				barycentrics = {out_floats[r + 5], out_floats[r + 6]},
				column0 = {out_floats[r + 7], out_floats[r + 8], out_floats[r + 9]},
				column3 = {out_floats[r + 10], out_floats[r + 11], out_floats[r + 12]},
			}
		end

		ray_buffer:Remove()
		result_buffer:Remove()
		return results
	end
end

local function near(a, b)
	return math.abs(a - b) < 0.001
end

T.Test3D("Graphics render3d ray queries follow the vulkan rules for faces, flags, candidates and transforms", function()
	if not render.GetDevice().ray_query_supported then return end

	local cube = Polygon3D.New()
	shapes.BuildCube(cube, 1)
	cube:BuildBoundingBox()
	cube:Upload()
	local row = meshes.Get(cube.mesh)
	local solid = instances.Add(row, 0, Matrix44():Translate(0, 0, -4), instances.MASK_SOLID, 0)
	local see_through = instances.Add(
		row,
		0,
		Matrix44():Translate(0, 0, -10),
		instances.MASK_SOLID,
		instances.FLAG_NO_OPAQUE
	)
	-- turned a quarter about y, twice as wide and three times as tall: x' = 2z, y' = 3y, z' = -2x
	local turned_matrix = Matrix44()
	turned_matrix.m00, turned_matrix.m10, turned_matrix.m20, turned_matrix.m30 = 0, 0, 2, 10
	turned_matrix.m01, turned_matrix.m11, turned_matrix.m21, turned_matrix.m31 = 0, 3, 0, 0
	turned_matrix.m02, turned_matrix.m12, turned_matrix.m22, turned_matrix.m32 = -2, 0, 0, -4
	local turned = instances.Add(row, 0, turned_matrix, instances.MASK_GLASS, 0)
	local tlas_table = instances.GetTables()
	tlas_table:Get()[turned].flags = bit.rshift(accel.INSTANCE_FORCE_OPAQUE, 24)
	tlas_table:Touch(turned)
	local rays = {
		{origin = {0.3, 0.2, 0}, dir = {0, 0, -1}, flags = FLAGS.opaque},
		{
			origin = {0.3, 0.2, 0},
			dir = {0, 0, -1},
			flags = FLAGS.opaque,
			mask = instances.MASK_SEE_THROUGH,
		},
		{origin = {0.3, 0.2, -7}, dir = {0, 0, -1}, flags = FLAGS.none, confirm = true},
		{origin = {0.3, 0.2, -7}, dir = {0, 0, -1}, flags = FLAGS.none},
		{
			origin = {0.3, 0.2, -4},
			dir = {0, 0, -1},
			flags = FLAGS.opaque,
			mask = instances.MASK_SOLID,
		},
		{
			origin = {10.3, 0.2, 0},
			dir = {0, 0, -1},
			flags = FLAGS.opaque + FLAGS.cull_back,
		},
		{
			origin = {10.3, 0.2, 0},
			dir = {0, 0, -1},
			flags = FLAGS.opaque + FLAGS.cull_front,
		},
		{origin = {0.3, 0.2, 0}, dir = {0, 0, -1}, flags = FLAGS.opaque, tmin = 5.5},
		{origin = {10.3, 5, -4.2}, dir = {0, -1, 0}, flags = FLAGS.none},
		{
			origin = {0.3, 0.2, 0},
			dir = {0, 0, -1},
			flags = FLAGS.opaque + FLAGS.terminate,
			mask = instances.MASK_SOLID,
		},
		{origin = {0.3, 0.2, 0}, dir = {0, 0, -1}, flags = FLAGS.opaque, tmax = 2.5},
	}
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local read = trace(instances.Build(cmd), cmd, rays)
	cmd:End()
	render.SubmitAndWait(cmd)
	cmd:Remove()
	local r = read()
	T(r[1].hit)["=="](true)
	T(r[1].instance)["=="](solid)
	T(near(r[1].t, 3))["=="](true)
	T(r[1].front)["=="](false)
	T(r[1].primitive < 12)["=="](true)
	T(r[1].barycentrics[1] >= 0 and r[1].barycentrics[2] >= 0)["=="](true)
	T(r[1].barycentrics[1] + r[1].barycentrics[2] <= 1.0001)["=="](true)
	T(near(r[1].column3[3], -4))["=="](true)
	T(r[2].hit)["=="](false)
	T(r[3].hit)["=="](true)
	T(r[3].instance)["=="](see_through)
	T(near(r[3].t, 2))["=="](true)
	T(r[3].front)["=="](false)
	T(r[4].hit)["=="](false)
	T(r[5].hit)["=="](true)
	T(r[5].instance)["=="](solid)
	T(near(r[5].t, 1))["=="](true)
	T(r[5].front)["=="](true)
	T(r[6].hit)["=="](true)
	T(r[6].instance)["=="](turned)
	T(near(r[6].t, 6))["=="](true)
	T(r[6].front)["=="](true)
	T(r[7].hit)["=="](true)
	T(near(r[7].t, 2))["=="](true)
	T(r[7].front)["=="](false)
	T(near(r[7].column0[1], 0) and near(r[7].column0[3], -2))["=="](true)
	T(near(r[7].column3[1], 10) and near(r[7].column3[3], -4))["=="](true)
	T(r[8].hit)["=="](true)
	T(r[8].instance)["=="](see_through)
	T(near(r[8].t, 9))["=="](true)
	T(r[9].hit)["=="](true)
	T(r[9].instance)["=="](turned)
	T(near(r[9].t, 2))["=="](true)
	T(r[10].hit)["=="](true)
	T(r[10].instance == solid or r[10].instance == see_through)["=="](true)
	T(r[11].hit)["=="](false)
	instances.Remove(solid)
	instances.Remove(see_through)
	instances.Remove(turned)
end)

-- meshes of a few sizes, one a flat grid where most boxes are equal, many instances of them and some that are not there
T.Test3D("Graphics render3d emulated ray queries find the closest triangle before and after a refit", function()
	if not render.GetDevice().ray_query_emulated then
		return T.Unavailable("ray queries are not emulated")
	end

	local Random = import("goluwa/math/random.lua")
	local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
	local offset = vertex_layout.Get("position").offset
	local STRIDE = 32
	local GRID = 32
	local INSTANCES = 60
	local rng = Random.New(4)
	local buffers = {}

	local function between(a, b)
		return rng:Range(a, b)
	end

	local function create_buffer(size)
		local buffer = render.CreateBuffer{
			byte_size = size,
			buffer_usage = {"storage_buffer", "shader_device_address"},
			memory_property = {"host_visible", "host_coherent"},
			label = "ray_query_test_mesh",
		}
		buffers[#buffers + 1] = buffer
		return buffer
	end

	local function create_mesh(positions, indices)
		local vertex_buffer = create_buffer(#positions * STRIDE + offset)
		local index_buffer = indices and create_buffer(math.ceil(#indices / 2) * 4)

		if indices then
			local words = ffi.cast("uint16_t*", index_buffer:Map())

			for i, index in ipairs(indices) do
				words[i - 1] = index
			end
		end

		local mesh = {
			positions = positions,
			indices = indices,
			record = {
				vertex_address = vertex_buffer:GetDeviceAddress(),
				vertex_stride = STRIDE,
				index_address = index_buffer and index_buffer:GetDeviceAddress() or 0,
				index_is_32 = false,
				triangle_count = #(indices or positions) / 3,
			},
		}

		function mesh.Write()
			for i, p in ipairs(mesh.positions) do
				local at = ffi.cast("float*", ffi.cast("uint8_t*", vertex_buffer:Map()) + (i - 1) * STRIDE + offset)
				at[0], at[1], at[2] = p[1], p[2], p[3]
			end
		end

		mesh.Write()
		return mesh
	end

	local test_meshes = {}

	for _, count in ipairs{1, 2, 3, 9, 300} do
		local positions = {}

		for _ = 1, count do
			local x, y, z = between(-1, 1), between(-1, 1), between(-1, 1)

			for _ = 1, 3 do
				positions[#positions + 1] = {x + between(-0.4, 0.4), y + between(-0.4, 0.4), z + between(-0.4, 0.4)}
			end
		end

		test_meshes[#test_meshes + 1] = create_mesh(positions)
	end

	do
		local positions, indices = {}, {}

		for y = 0, GRID do
			for x = 0, GRID do
				positions[#positions + 1] = {x / GRID * 2 - 1, 0, y / GRID * 2 - 1}
			end
		end

		for y = 0, GRID - 1 do
			for x = 0, GRID - 1 do
				local a = y * (GRID + 1) + x
				local b, c, d = a + 1, a + GRID + 1, a + GRID + 2

				for _, index in ipairs{a, b, c, b, d, c} do
					indices[#indices + 1] = index
				end
			end
		end

		test_meshes[#test_meshes + 1] = create_mesh(positions, indices)
	end

	local placed = {}

	for i = 1, INSTANCES do
		placed[i] = {
			mesh = test_meshes[i % #test_meshes + 1],
			at = {between(-6, 6), between(-6, 6), between(-6, 6)},
			scale = between(0.5, 2),
			mask = i % 11 == 0 and 0 or 0xFF,
			missing = i % 13 == 0,
		}
	end

	local rays = {}

	for i = 1, 400 do
		local target = placed[i % INSTANCES + 1].at
		local origin = {between(-9, 9), between(-9, 9), between(-9, 9)}
		local dir = {
			target[1] + between(-0.5, 0.5) - origin[1],
			target[2] + between(-0.5, 0.5) - origin[2],
			target[3] + between(-0.5, 0.5) - origin[3],
		}
		local length = math.sqrt(dir[1] ^ 2 + dir[2] ^ 2 + dir[3] ^ 2)
		rays[i] = {
			origin = origin,
			dir = {dir[1] / length, dir[2] / length, dir[3] / length},
			flags = FLAGS.opaque,
		}
	end

	local function hit_triangle(ray, v0, v1, v2, scale, at)
		local ox, oy, oz = ray.origin[1], ray.origin[2], ray.origin[3]
		local dx, dy, dz = ray.dir[1], ray.dir[2], ray.dir[3]
		local ax, ay, az = v0[1] * scale + at[1], v0[2] * scale + at[2], v0[3] * scale + at[3]
		local e1x, e1y, e1z = (v1[1] - v0[1]) * scale, (v1[2] - v0[2]) * scale, (v1[3] - v0[3]) * scale
		local e2x, e2y, e2z = (v2[1] - v0[1]) * scale, (v2[2] - v0[2]) * scale, (v2[3] - v0[3]) * scale
		local hx, hy, hz = dy * e2z - dz * e2y, dz * e2x - dx * e2z, dx * e2y - dy * e2x
		local det = e1x * hx + e1y * hy + e1z * hz
		local sx, sy, sz = ox - ax, oy - ay, oz - az
		local u = (sx * hx + sy * hy + sz * hz) / det
		local qx, qy, qz = sy * e1z - sz * e1y, sz * e1x - sx * e1z, sx * e1y - sy * e1x
		local v = (dx * qx + dy * qy + dz * qz) / det
		local t = (e2x * qx + e2y * qy + e2z * qz) / det

		if u >= 0 and v >= 0 and u + v <= 1 and t > 0 then return t end

		return math.huge
	end

	local function check()
		local instance_buffer = create_buffer(INSTANCES * accel.INSTANCE_BYTE_SIZE)
		local cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin()
		local records = {}

		for i, mesh in ipairs(test_meshes) do
			records[i] = mesh.record
		end

		accel.BuildBLASes(cmd, records, #records)

		for i, instance in ipairs(placed) do
			local row = ffi.cast(
				"uint32_t*",
				ffi.cast("uint8_t*", instance_buffer:Map()) + (i - 1) * accel.INSTANCE_BYTE_SIZE
			)
			local m = ffi.cast("float*", row)

			for k = 0, 11 do
				m[k] = k % 5 == 0 and instance.scale or 0
			end

			m[3], m[7], m[11] = instance.at[1], instance.at[2], instance.at[3]
			row[12] = bit.bor(i, bit.lshift(instance.mask, 24))
			row[13] = accel.INSTANCE_FACING_CULL_DISABLE
			ffi.cast("uint64_t*", row + 14)[0] = instance.missing and 0 or instance.mesh.record.address
		end

		local read = trace(accel.BuildTLAS(cmd, instance_buffer, INSTANCES), cmd, rays)
		cmd:End()
		render.SubmitAndWait(cmd)
		cmd:Remove()
		local hits, wrong = 0, 0

		for i, result in ipairs(read()) do
			local closest = math.huge

			for _, instance in ipairs(placed) do
				if instance.mask ~= 0 and not instance.missing then
					local positions, indices = instance.mesh.positions, instance.mesh.indices

					for k = 1, #(indices or positions), 3 do
						local a, b, c = k, k + 1, k + 2

						if indices then
							a, b, c = indices[a] + 1, indices[b] + 1, indices[c] + 1
						end

						closest = math.min(
							closest,
							hit_triangle(rays[i], positions[a], positions[b], positions[c], instance.scale, instance.at)
						)
					end
				end
			end

			if result.hit then hits = hits + 1 end

			if result.hit ~= (closest < 100) or result.hit and not near(result.t, closest) then
				wrong = wrong + 1
			end
		end

		T(hits)[">"](50)
		T(wrong)["=="](0)
		return hits
	end

	check()
	local addresses = {}

	for i, mesh in ipairs(test_meshes) do
		addresses[i] = mesh.record.address

		for _, p in ipairs(mesh.positions) do
			p[1], p[2], p[3] = p[1] * 1.5 + p[2] * 0.5, p[2] + math.sin(p[1] * 4) * 0.5, p[3] * 0.7 + 0.3
		end

		mesh.Write()
	end

	check()

	for i, mesh in ipairs(test_meshes) do
		T(mesh.record.address == addresses[i])["=="](true)
		accel.ReleaseBLAS(mesh.record)
	end

	for _, buffer in ipairs(buffers) do
		buffer:Remove()
	end
end)
