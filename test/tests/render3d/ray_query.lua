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
			#extension GL_EXT_ray_query : require
			layout(set = 0, binding = 0) readonly buffer Rays { uint rays[]; };
			layout(set = 0, binding = 1) buffer Results { uint results[]; };
			layout(set = 0, binding = 2) uniform accelerationStructureEXT scene;
		]],
		Shader = [[
			void main() {
				uint i = gl_GlobalInvocationID.x;
				uint b = i * ]] .. RAY_WORDS .. [[u;
				vec3 origin = uintBitsToFloat(uvec3(rays[b], rays[b + 1u], rays[b + 2u]));
				vec3 dir = uintBitsToFloat(uvec3(rays[b + 4u], rays[b + 5u], rays[b + 6u]));
				bool confirm = rays[b + 10u] != 0u;
				rayQueryEXT query;
				rayQueryInitializeEXT(query, scene, rays[b + 8u], rays[b + 9u], origin, uintBitsToFloat(rays[b + 3u]), dir, uintBitsToFloat(rays[b + 7u]));

				while (rayQueryProceedEXT(query)) {
					if (confirm) rayQueryConfirmIntersectionEXT(query);
				}

				uint r = i * ]] .. RESULT_WORDS .. [[u;

				if (rayQueryGetIntersectionTypeEXT(query, true) == gl_RayQueryCommittedIntersectionNoneEXT) {
					results[r] = 0u;
					return;
				}

				results[r] = 1u;
				results[r + 1u] = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, true));
				results[r + 2u] = uint(rayQueryGetIntersectionPrimitiveIndexEXT(query, true));
				results[r + 3u] = floatBitsToUint(rayQueryGetIntersectionTEXT(query, true));
				results[r + 4u] = rayQueryGetIntersectionFrontFaceEXT(query, true) ? 1u : 0u;
				vec2 barycentrics = rayQueryGetIntersectionBarycentricsEXT(query, true);
				results[r + 5u] = floatBitsToUint(barycentrics.x);
				results[r + 6u] = floatBitsToUint(barycentrics.y);
				mat4x3 to_world = rayQueryGetIntersectionObjectToWorldEXT(query, true);
				results[r + 7u] = floatBitsToUint(to_world[0].x);
				results[r + 8u] = floatBitsToUint(to_world[0].y);
				results[r + 9u] = floatBitsToUint(to_world[0].z);
				results[r + 10u] = floatBitsToUint(to_world[3].x);
				results[r + 11u] = floatBitsToUint(to_world[3].y);
				results[r + 12u] = floatBitsToUint(to_world[3].z);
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
	tlas_table:Get()[turned].sbrtAndFlags = accel.INSTANCE_FORCE_OPAQUE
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
