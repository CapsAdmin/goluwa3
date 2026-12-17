local T = import("test/environment.lua")
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local shape_meshes = import("goluwa/render3d/model/shapes.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local store = import("goluwa/render3d/scene/store.lua")
local vk = import("goluwa/bindings/vk.lua")
local rt = import("goluwa/render3d/scene/rt.lua")
local Entity = import("goluwa/entities/entity.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local system = import("goluwa/system.lua")
local pvars = import("goluwa/cli/pvars.lua")
local RESULT_COUNT = 8

local function trace(tlas, cmd, results, origin)
	origin = origin or {0, 0, 0}
	local pipeline = EasyPipelineCompute.New{
		Name = "scene_store_test_trace",
		DescriptorSetCount = 1,
		LocalSize = {x = 1, y = 1, z = 1},
		StorageBuffers = {{binding_index = 0}},
		DescriptorSets = {
			{type = "acceleration_structure_khr", binding_index = 1, stageFlags = "compute"},
		},
		CustomDeclarations = [[
			[vk::binding(0, 0)] RWStructuredBuffer<uint, Std430DataLayout> results;
			[vk::binding(1, 0)] RaytracingAccelerationStructure scene;
		]],
		Shader = ([[
			void trace(int slot, float3 dir) {
				RayQuery<RAY_FLAG_NONE> query;
				query.TraceRayInline(scene, RAY_FLAG_FORCE_OPAQUE, 0xFF, ray_desc(float3(%f, %f, %f), 0.0, dir, 100.0));
				while (query.Proceed()) {}

				if (query.CommittedStatus() == COMMITTED_NOTHING) {
					results[slot * 4] = 0u;
					return;
				}

				results[slot * 4] = 1u;
				results[slot * 4 + 1] = uint(int(query.CommittedInstanceID()));
				results[slot * 4 + 2] = uint(int(query.CommittedPrimitiveIndex()));
				results[slot * 4 + 3] = asuint(query.CommittedRayT());
			}

			void main() {
				trace(0, float3(0.0, 0.0, -1.0));
				trace(1, float3(0.0, 1.0, 0.0));
			}
		]]):format(origin[1], origin[2], origin[3]),
	}
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 0, 0, results, results:GetSize())
	pipeline:UpdateDescriptorSet("acceleration_structure_khr", 1, 1, 0, tlas)
	cmd:PipelineBarrier{
		srcStage = "acceleration_structure_build_khr",
		dstStage = "compute",
		memoryBarrier = true,
	}
	pipeline.pipeline:Dispatch(cmd, 1, 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
end

T.Test3D("Graphics render3d scene store traces an instance of a mesh through its own blas", function()
	if not render.GetDevice().ray_query_supported then return end

	local cube = Polygon3D.New()
	shape_meshes.BuildCube(cube, 1)
	cube:BuildBoundingBox()
	cube:Upload()
	local row = meshes.Get(cube.mesh)
	T(row ~= nil)["=="](true)
	T(meshes.Get(cube.mesh))["=="](row)
	local matrix = Matrix44()
	matrix:Translate(0, 0, -4)
	local first = instances.Add(row, 0, matrix, instances.MASK_SOLID, 0)
	local second = instances.Add(row, 0, Matrix44():Translate(0, 0, -20), instances.MASK_SOLID, 0)
	local results = render.CreateBuffer{
		byte_size = RESULT_COUNT * 4,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = "scene_store_test_results",
	}
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local tlas = instances.Build(cmd)
	trace(tlas, cmd, results)
	cmd:End()
	render.SubmitAndWait(cmd)
	local out = ffi.cast("uint32_t*", results:Map())
	local t = ffi.new("uint32_t[1]", out[3])
	T(out[0])["=="](1)
	T(out[1])["=="](first)
	T(out[2] < 12)["=="](true)
	local distance = ffi.cast("float*", t)[0]
	T(distance > 2.9 and distance < 4.1)["=="](true)
	T(out[4])["=="](0)
	instances.Remove(first)
	instances.Remove(second)
	results:Remove()
end)

T.Test3D("Graphics render3d scene store keeps rows the gpu wrote when a staged table grows", function()
	local readback = render.CreateBuffer{
		byte_size = 16,
		buffer_usage = {"transfer_dst"},
		memory_property = {"host_visible", "host_coherent"},
		label = "scene_store_test_grow",
	}
	local out = ffi.cast("uint32_t*", readback:Map())

	local function grow_and_read(inside_frame)
		local rows = store.CreateTable{name = "grow_test", ctype = "uint32_t", capacity = 4, staged = true}
		rows:Alloc()
		rows:Alloc()
		rows:Get()[0] = 11
		local cmd = render.GetCommandPool():AllocateCommandBuffer()
		cmd:Begin()
		store.FlushStaged(cmd)
		cmd:FillBuffer(rows:GetBuffer(), 4, 4, 22)

		if inside_frame then
			render.PushCommandBuffer(cmd)
			rows:Reserve(64)
			render.PopCommandBuffer()
		else
			cmd:End()
			render.SubmitAndWait(cmd)
			rows:Reserve(64)
			cmd = render.GetCommandPool():AllocateCommandBuffer()
			cmd:Begin()
		end

		store.FlushStaged(cmd)
		cmd:CopyBuffer(
			rows:GetBuffer(),
			readback,
			ffi.new(ffi.typeof("$[1]", vk.VkBufferCopy), {{srcOffset = 0, dstOffset = 0, size = 16}}),
			1
		)
		cmd:PipelineBarrier{srcStage = "transfer", dstStage = "host", memoryBarrier = true}
		cmd:End()
		render.SubmitAndWait(cmd)
		T(out[0])["=="](11)
		T(out[1])["=="](22)
		T(out[2])["=="](0)
		T(out[3])["=="](0)
	end

	grow_and_read(true)
	grow_and_read(false)
	readback:Remove()
end)

T.Test3D("Graphics render3d scene store keeps the free rows of a producer's range together", function()
	if not render.GetDevice().ray_query_supported then return end

	local tlas_table = instances.GetTables()
	local first = instances.Add(0, 0, Matrix44(), instances.MASK_SOLID, 0)
	local base_count = tlas_table.count
	local spans = {}
	local range = instances.AllocRange(10000)
	T(range)["=="](base_count)
	T(tlas_table.count)["=="](base_count + 10000)
	instances.FreeRange(range, 10000, true)
	T(tlas_table.count)["=="](base_count)
	range = instances.AllocRange(10000)
	local second = instances.Add(0, 0, Matrix44(), instances.MASK_SOLID, 0)
	T(second)["=="](base_count + 10000)
	instances.FreeRange(range, 10000, true)
	T(tlas_table.count)["=="](base_count + 10001)
	local rows, span_count = tlas_table:GetSpans(spans)
	T(span_count)["=="](2)
	T(rows)["=="](base_count + 1)
	T(spans[1])["=="](0)
	T(spans[2])["=="](base_count)
	T(spans[3])["=="](base_count + 10000)
	T(spans[4])["=="](1)
	local small = instances.AllocRange(3000)
	T(small)["=="](base_count)
	local other = instances.AllocRange(3000)
	T(other)["=="](base_count + 3000)
	instances.FreeRange(other, 3000, true)
	instances.FreeRange(small, 3000, true)
	rows, span_count = tlas_table:GetSpans(spans)
	T(span_count)["=="](2)
	T(rows)["=="](base_count + 1)
	instances.Remove(first)
	instances.Remove(second)
end)

T.Test3D("Graphics render3d scene store traces a structure built around a hole in the rows", function()
	if not render.GetDevice().ray_query_supported then return end

	local cube = Polygon3D.New()
	shape_meshes.BuildCube(cube, 1)
	cube:BuildBoundingBox()
	cube:Upload()
	local row = meshes.Get(cube.mesh)
	local first = instances.Add(row, 0, Matrix44():Translate(0, 0, -4), instances.MASK_SOLID, 0)
	local range = instances.AllocRange(8000)
	local second = instances.Add(row, 0, Matrix44():Translate(0, 6, 0), instances.MASK_SOLID, 0)
	instances.FreeRange(range, 8000, true)
	T(second - first > 8000)["=="](true)
	local results = render.CreateBuffer{
		byte_size = RESULT_COUNT * 4,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = "scene_store_test_results",
	}
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local tlas = instances.Build(cmd)
	trace(tlas, cmd, results)
	cmd:End()
	render.SubmitAndWait(cmd)
	local out = ffi.cast("uint32_t*", results:Map())
	T(out[0])["=="](1)
	T(out[1])["=="](first)
	T(out[4])["=="](1)
	T(out[5])["=="](second)
	instances.Remove(first)
	instances.Remove(second)
	results:Remove()
end)

local function read_results(draw, tlas_getter, origin)
	local results = render.CreateBuffer{
		byte_size = RESULT_COUNT * 4,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = "scene_store_test_results",
	}
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	trace(tlas_getter(cmd), cmd, results, origin)
	cmd:End()
	render.SubmitAndWait(cmd)
	local out = ffi.cast("uint32_t*", results:Map())
	local copy = {out[0], out[1], out[2], out[3], out[4]}
	results:Remove()
	return copy
end

T.Test3D("Graphics render3d scene store traces what a stream draws only in the frames it is appended", function(draw)
	if not render.GetDevice().acceleration_structure_supported then return end

	local event = import("goluwa/event.lua")
	local scene_draw = import("goluwa/render3d/scene/draw.lua")
	local cube = Polygon3D.New()
	shape_meshes.BuildCube(cube, 1)
	cube:BuildBoundingBox()
	cube:Upload()
	local mesh_row = meshes.Get(cube.mesh)
	meshes.EnsureRaster(mesh_row)
	local stream = scene_draw.CreateStream{
		parts = {
			{
				mesh = cube.mesh,
				material = Material.New(),
				polygon3d = cube,
				mesh_row = mesh_row,
			},
		},
		bounds = {0, 0, 0, 0.9},
		room = 4,
		shadow_room = 4,
		traced = true,
	}
	local producer = EasyPipelineCompute.New{
		Name = "scene_store_test_stream_producer",
		DescriptorSetCount = 1,
		LocalSize = {x = 1, y = 1, z = 1},
		Block = {{"streams", "uint64_t"}, {"stream", "int"}},
		Write = function(self, block)
			block.streams = self.streams
			block.stream = self.stream
			return block
		end,
		CustomDeclarations = [[
		]] .. scene_draw.STREAM_GLSL,
		Shader = [[
			void main() {
				float4x4 world = float4x4(float4(1.0, 0.0, 0.0, 0.0), float4(0.0, 1.0, 0.0, 0.0), float4(0.0, 0.0, 1.0, 0.0), float4(0.0, 0.0, 0.0, 1.0));
				world[3] = float4(0.0, 0.0, -4.0, 1.0);
				scene_stream_append(compute.streams, uint(compute.stream), 0u, world);
				scene_stream_append(compute.streams, uint(compute.stream), 1u, world);
			}
		]],
	}

	event.AddListener("PreSceneBuild", "scene_store_test_stream", function(cmd)
		producer.streams = scene_draw.BeginStreams(cmd)
		producer.stream = stream.index
		producer:Dispatch(cmd, 1, 1, 1, 1)
		scene_draw.EndStreams(cmd)
	end)

	for _ = 1, 4 do
		draw()
	end

	local hit = read_results(draw, rt.GetTLAS)
	T(hit[1])["=="](1)
	T(hit[2] >= stream.rows and hit[2] < stream.rows + stream.row_count)["=="](true)
	event.RemoveListener("PreSceneBuild", "scene_store_test_stream")
	draw()
	T(read_results(draw, rt.GetTLAS)[1])["=="](0)
	scene_draw.RemoveStream(stream)
	draw()
end)

T.Test3D("Graphics render3d scene store follows a visual that moves, hides and is removed", function(draw)
	if not render.GetDevice().ray_query_supported then return end

	local cube = Polygon3D.New()
	shape_meshes.BuildCube(cube, 1)
	cube:BuildBoundingBox()
	cube:Upload()
	local entity = Entity.New{Name = "scene_store_cube"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -4))
	local visual = entity:AddComponent("visual")
	local primitive = Entity.New{Name = "scene_store_cube_primitive", Parent = entity}
	primitive:AddComponent("transform")
	local visual_primitive = primitive:AddComponent("visual_primitive")
	visual_primitive:SetPolygon3D(cube)
	visual_primitive:SetMaterial(Material.New{ColorMultiplier = Color(1, 0, 0, 1)})
	visual:BuildAABB()
	draw()
	draw()
	local hit = read_results(draw, rt.GetTLAS)
	T(hit[1])["=="](1)
	entity.transform:SetPosition(Vec3(0, 0, -40))
	draw()
	draw()
	local moved = read_results(draw, rt.GetTLAS)
	T(moved[1])["=="](1)
	T(ffi.cast("float*", ffi.new("uint32_t[1]", moved[4]))[0] > 30)["=="](true)
	visual:SetVisible(false)
	draw()
	draw()
	T(read_results(draw, rt.GetTLAS)[1])["=="](0)
	visual:SetVisible(true)
	draw()
	draw()
	T(read_results(draw, rt.GetTLAS)[1])["=="](1)
	entity:Remove()
	draw()
	draw()
	T(read_results(draw, rt.GetTLAS)[1])["=="](0)
end)

T.Test3D("Graphics render3d scene store shows rays the level of detail of the distance", function(draw)
	if not render.GetDevice().ray_query_supported then return end

	local render3d = import("goluwa/render3d/render3d.lua")
	render3d.GetCamera():SetPosition(Vec3(0, 0, 0))
	local fine = Polygon3D.New()
	shape_meshes.BuildCube(fine, 2)
	fine:BuildBoundingBox()
	fine:Upload()
	local coarse = Polygon3D.New()
	shape_meshes.BuildCube(coarse, 4)
	coarse:BuildBoundingBox()
	coarse:Upload()
	coarse:SetLODLevel(1)
	coarse:SetLODDistance(2)
	local entity = Entity.New{Name = "scene_store_lod"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -5))
	local visual = entity:AddComponent("visual")
	local material = Material.New{ColorMultiplier = Color(1, 0, 0, 1)}

	for i, polygon in ipairs{fine, coarse} do
		local primitive = Entity.New{Name = "scene_store_lod_primitive" .. i, Parent = entity}
		primitive:AddComponent("transform")
		primitive:AddComponent("visual_primitive"):SetPolygon3D(polygon)
		primitive.visual_primitive:SetMaterial(material)
	end

	visual:BuildAABB()
	draw()
	draw()
	local near = read_results(draw, rt.GetTLAS)
	T(near[1])["=="](1)
	local near_distance = ffi.cast("float*", ffi.new("uint32_t[1]", near[4]))[0]
	T(near_distance > 2.5 and near_distance < 3.5)["=="](true)
	entity.transform:SetPosition(Vec3(0, 0, -40))
	draw()
	draw()
	local far = read_results(draw, rt.GetTLAS)
	T(far[1])["=="](1)
	local far_distance = ffi.cast("float*", ffi.new("uint32_t[1]", far[4]))[0]
	T(far_distance > 35.5 and far_distance < 36.5)["=="](true)
	entity:Remove()
	fine:Remove()
	coarse:Remove()
end)

T.Test3D("Graphics render3d scene store shows rays a coarser level for what the camera did not see", function(draw)
	if not render.GetDevice().ray_query_supported then return end

	local render3d = import("goluwa/render3d/render3d.lua")
	local camera = render3d.GetCamera()
	camera:SetPosition(Vec3(0, 0, 0))
	camera:SetRotation(QuatDeg3(0, 180, 0))
	local fine = Polygon3D.New()
	shape_meshes.BuildCube(fine, 2)
	fine:BuildBoundingBox()
	fine:Upload()
	local coarse = Polygon3D.New()
	shape_meshes.BuildCube(coarse, 4)
	coarse:BuildBoundingBox()
	coarse:Upload()
	coarse:SetLODLevel(1)
	coarse:SetLODDistance(2)
	local entity = Entity.New{Name = "scene_store_unseen"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -5))
	local visual = entity:AddComponent("visual")
	local material = Material.New{ColorMultiplier = Color(1, 0, 0, 1)}

	for i, polygon in ipairs{fine, coarse} do
		local primitive = Entity.New{Name = "scene_store_unseen_primitive" .. i, Parent = entity}
		primitive:AddComponent("transform")
		primitive:AddComponent("visual_primitive"):SetPolygon3D(polygon)
		primitive.visual_primitive:SetMaterial(material)
	end

	visual:BuildAABB()

	local function hit_distance()
		draw()
		draw()
		draw()
		return ffi.cast("float*", ffi.new("uint32_t[1]", read_results(draw, rt.GetTLAS)[4]))[0]
	end

	local seen_distance = hit_distance()
	pvars.SetSession("r_rt_culled_lod_scale", 1000)
	local unseen_distance = hit_distance()
	pvars.SetSession("r_rt_culled_lod_scale", 1)
	camera:SetRotation(QuatDeg3(0, 0, 0))
	local facing_distance = hit_distance()
	pvars.SetSession("r_rt_culled_lod_scale", 1000)
	local facing_scaled_distance = hit_distance()
	pvars.SetSession("r_rt_culled_lod_scale", 1)
	T(seen_distance > 2.5 and seen_distance < 3.5)["=="](true)
	T(unseen_distance > 0.5 and unseen_distance < 1.5)["=="](true)
	T(facing_distance > 2.5 and facing_distance < 3.5)["=="](true)
	T(facing_scaled_distance > 2.5 and facing_scaled_distance < 3.5)["=="](true)
	entity:Remove()
	fine:Remove()
	coarse:Remove()
end)

T.Test3D("Graphics render3d scene store follows a skinned mesh in the ray traced scene", function(draw)
	if not render.GetDevice().ray_query_supported then return end

	local Skeleton = import("goluwa/render3d/animation/skeleton.lua")
	local bind_local = ffi.new("float[14]", {0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1})
	local inverse_bind = ffi.new(
		"float[24]",
		{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1, 0, -1, 0, 0, 1, 0}
	)
	local skeleton = Skeleton.New{
		BoneNames = {"root", "arm"},
		Parents = {-1, 0},
		BindLocal = bind_local,
		InverseBind = inverse_bind,
	}
	skeleton:AddClip{
		Name = "swing",
		Duration = 1,
		Loop = true,
		Sample = function(clip, cycle, params, out)
			ffi.copy(out, bind_local, 14 * 4)
			local half = cycle * math.pi / 4
			out[12] = math.sin(half)
			out[13] = math.cos(half)
		end,
	}
	local poly = Polygon3D.New()
	shape_meshes.BuildCube(poly, 0.5, 1.0)
	poly:Upload()
	local count = poly.mesh.vertex_buffer:GetVertexCount()
	poly.Skin = {
		BoneIndices = ffi.new("uint8_t[?]", count * 4),
		BoneWeights = ffi.new("float[?]", count * 4),
	}

	for i = 0, count - 1 do
		poly.Skin.BoneIndices[i * 4] = 1
		poly.Skin.BoneWeights[i * 4] = 1
	end

	local entity = Entity.New{Name = "scene_store_skinned"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -4))
	local visual = entity:AddComponent("visual")
	local primitive_entity = Entity.New{Name = "scene_store_skinned_primitive", Parent = entity}
	primitive_entity:AddComponent("transform")
	local primitive = primitive_entity:AddComponent("visual_primitive")
	primitive:SetPolygon3D(poly)
	primitive:SetMaterial(Material.New{ColorMultiplier = Color(1, 0, 0, 1)})
	visual.Skeleton = skeleton
	local animator = entity:AddComponent("animator")
	animator:Bind(skeleton)
	animator:SetSequence("swing")
	animator:SetPlaying(false)
	animator:SetTime(0)
	animator:Animate(0)
	visual:BuildAABB()
	local origin = {-0.45, -0.45, 0}
	draw()
	draw()
	T(read_results(draw, rt.GetTLAS, origin)[1])["=="](1)
	animator:SetTime(0.5)
	animator:Animate(0)
	draw()
	draw()
	T(read_results(draw, rt.GetTLAS, origin)[1])["=="](0)
	animator:Unbind()
	entity:Remove()
end)

T.Test3D("Graphics render3d scene store keeps moving instances out of the gi rays until they settle", function(draw)
	if not render.GetDevice().ray_query_supported then return end

	local function gi_bits(visual)
		local id = visual.scene_instances[1].id
		return bit.band(instances.GetDataTable():Get()[id].mask_lod, instances.MASK_GI_BITS)
	end

	local function settle()
		system.SetFrameNumber(system.GetFrameNumber() + 40)
		draw()
		draw()
	end

	local static = shapes.Box{Name = "scene_store_gi_static", Position = Vec3(0, 0, -4), Collision = false}
	local mover = shapes.Box{
		Name = "scene_store_gi_mover",
		Position = Vec3(3, 0, -4),
		RigidBody = {MotionType = "kinematic"},
	}
	local gear = Entity.New{Name = "scene_store_gi_gear"}
	gear.weapon_holder = true
	gear:AddComponent("transform")
	gear.transform:SetPosition(Vec3(-3, 0, -4))
	gear:AddComponent("visual")
	local gear_primitive = Entity.New{Name = "scene_store_gi_gear_primitive", Parent = gear}
	gear_primitive:AddComponent("transform")
	local cube = Polygon3D.New()
	shape_meshes.BuildCube(cube, 1)
	cube:BuildBoundingBox()
	cube:Upload()
	gear_primitive:AddComponent("visual_primitive"):SetPolygon3D(cube)
	gear.visual:BuildAABB()
	draw()
	draw()
	T(gi_bits(static.visual))["=="](instances.MASK_GI_BITS)
	T(gi_bits(mover.visual))["=="](0)
	T(gi_bits(gear.visual))["=="](0)
	settle()
	T(gi_bits(static.visual))["=="](instances.MASK_GI_BITS)
	T(gi_bits(mover.visual))["=="](instances.MASK_GI_BITS)
	T(gi_bits(gear.visual))["=="](0)
	mover.transform:SetPosition(Vec3(3, 1, -4))
	draw()
	draw()
	T(gi_bits(mover.visual))["=="](0)
	settle()
	T(gi_bits(mover.visual))["=="](instances.MASK_GI_BITS)
	static:Remove()
	mover:Remove()
	gear:Remove()
	cube:Remove()
end)

T.Test3D("Graphics render3d scene store stills the motion of a body frozen mid throw", function(draw)
	local function moving(visual)
		local id = visual.scene_instances[1].id
		local prev = instances.GetRasterTable():Get()[id].prev
		local m = visual.Owner.transform:GetWorldMatrix()
		local now = {
			m.m00,
			m.m10,
			m.m20,
			m.m30,
			m.m01,
			m.m11,
			m.m21,
			m.m31,
			m.m02,
			m.m12,
			m.m22,
			m.m32,
		}
		local most = 0

		for i = 1, 12 do
			most = math.max(most, math.abs(prev[i - 1] - now[i]))
		end

		return most
	end

	local thrown = shapes.Box{
		Name = "scene_store_thrown",
		Position = Vec3(0, 0, -4),
		RigidBody = {MotionType = "kinematic"},
	}
	draw()

	for i = 1, 4 do
		thrown.transform:SetPosition(Vec3(i, 0, -4))
		draw()
	end

	T(moving(thrown.visual))[">"](0.5)
	thrown.transform:SetPosition(Vec3(5, 0, -4))
	thrown.rigid_body:SetMotionType("static")

	for _ = 1, 4 do
		draw()
	end

	T(moving(thrown.visual))["<"](0.0001)
	thrown:Remove()
end)

T.Test3D("Graphics render3d scene store bends a plant in the ray traced scene the way the wind bends it", function(draw)
	if not render.GetDevice().ray_query_supported then return end

	local pvars = import("goluwa/cli/pvars.lua")
	local atmosphere = import("goluwa/render3d/sky/atmosphere.lua")
	local wind = atmosphere.GetWind():Copy()
	local time_scale = atmosphere.GetWindTimeScale()
	local still_pixels = pvars.Get("r_wind_still_pixels")
	local pole = Polygon3D.New()
	shape_meshes.BuildCube(pole, 1)
	pole:SetBendHeight(0.5)
	pole:BuildBoundingBox()
	pole:Upload()
	local entity = Entity.New{Name = "scene_store_bending"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -4))
	local visual = entity:AddComponent("visual")
	local primitive = Entity.New{Name = "scene_store_bending_primitive", Parent = entity}
	primitive:AddComponent("transform")
	local visual_primitive = primitive:AddComponent("visual_primitive")
	visual_primitive:SetPolygon3D(pole)
	visual_primitive:SetMaterial(Material.New{ColorMultiplier = Color(0, 1, 0, 1), Bending = 1})
	visual:BuildAABB()
	atmosphere.SetWindTimeScale(0)
	atmosphere.SetWind(Vec3(0, 0, -40))
	pvars.SetSession("r_wind_still_pixels", 0)

	local function distance_at_top(bend)
		pvars.SetSession("r_rt_deform", bend)

		for _ = 1, 8 do
			draw()
		end

		local hit = read_results(draw, rt.GetTLAS, {0, 0.9, 0})
		T(hit[1])["=="](1)
		return ffi.cast("float*", ffi.new("uint32_t[1]", hit[4]))[0]
	end

	local rest = distance_at_top(false)
	local bent = distance_at_top(true)
	pvars.SetSession("r_rt_deform", true)
	pvars.SetSession("r_wind_still_pixels", still_pixels)
	atmosphere.SetWind(wind)
	atmosphere.SetWindTimeScale(time_scale)
	entity:Remove()
	T(math.abs(rest - 3) < 0.01)["=="](true)
	T(bent - rest > 0.2)["=="](true)
end)
