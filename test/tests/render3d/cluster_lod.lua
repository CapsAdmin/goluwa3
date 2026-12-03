local T = import("test/environment.lua")
local EasyPipelineCompute = import("goluwa/render/easy_pipeline_compute.lua")
local cluster_rt = import("goluwa/render3d/scene/cluster_rt.lua")
local ffi = require("ffi")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local build = import("goluwa/render3d/model/cluster_lod/build.lua")
local format = import("goluwa/render3d/model/cluster_lod/format.lua")
local Record = ffi.typeof("$ *", format.ClusterRecord)
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local model_file = import("goluwa/render3d/model/file.lua")
local Material = import("goluwa/render3d/material/material.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local scene_draw = import("goluwa/render3d/scene/draw.lua")
local cluster_lod = import("goluwa/render3d/model/cluster_lod/cluster_lod.lua")
local threads = import("goluwa/bindings/threads.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local system = import("goluwa/system.lua")
local Entity = import("goluwa/entities/entity.lua")
local render = import("goluwa/render/render.lua")
local pvars = import("goluwa/cli/pvars.lua")
local vk = import("goluwa/bindings/vk.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local index_pool = import("goluwa/render3d/model/index_pool.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local event = import("goluwa/event.lua")
local PIXELS_PER_RADIAN = 1080 / (2 * math.tan(math.rad(60) / 2))

local function icosphere(subdivisions, bend)
	local t = (1 + math.sqrt(5)) / 2
	local px = {-1, 1, -1, 1, 0, 0, 0, 0, t, t, -t, -t}
	local py = {t, t, -t, -t, -1, 1, -1, 1, 0, 0, 0, 0}
	local pz = {0, 0, 0, 0, t, t, -t, -t, -1, 1, -1, 1}
	local faces = {
		0,
		11,
		5,
		0,
		5,
		1,
		0,
		1,
		7,
		0,
		7,
		10,
		0,
		10,
		11,
		1,
		5,
		9,
		5,
		11,
		4,
		11,
		10,
		2,
		10,
		7,
		6,
		7,
		1,
		8,
		3,
		9,
		4,
		3,
		4,
		2,
		3,
		2,
		6,
		3,
		6,
		8,
		3,
		8,
		9,
		4,
		9,
		5,
		2,
		4,
		11,
		6,
		2,
		10,
		8,
		6,
		7,
		9,
		8,
		1,
	}

	for i = 1, 12 do
		local l = math.sqrt(px[i] ^ 2 + py[i] ^ 2 + pz[i] ^ 2)
		px[i], py[i], pz[i] = px[i] / l, py[i] / l, pz[i] / l
	end

	for _ = 1, subdivisions do
		local cache, next_faces = {}, {}

		local function middle(a, b)
			local key = math.min(a, b) * 4194304 + math.max(a, b)

			if cache[key] then return cache[key] end

			local x, y, z = px[a + 1] + px[b + 1], py[a + 1] + py[b + 1], pz[a + 1] + pz[b + 1]
			local l = math.sqrt(x * x + y * y + z * z)
			px[#px + 1], py[#py + 1], pz[#pz + 1] = x / l, y / l, z / l
			cache[key] = #px - 1
			return #px - 1
		end

		for f = 1, #faces, 3 do
			local a, b, c = faces[f], faces[f + 1], faces[f + 2]
			local ab, bc, ca = middle(a, b), middle(b, c), middle(c, a)

			for _, v in ipairs{a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca} do
				next_faces[#next_faces + 1] = v
			end
		end

		faces = next_faces
	end

	local vertices = vertex_layout.ArrayType(#px)

	for i = 0, #px - 1 do
		local x, y, z = px[i + 1], py[i + 1], pz[i + 1]
		local r = 1 + 0.06 * math.sin(5 * x + 1) * math.cos(4 * y) * math.sin(6 * z)
		local v = vertices[i]
		v.position[0], v.position[1], v.position[2] = x * r, y * r, z * r
		v.normal[0], v.normal[1], v.normal[2] = x, y, z
		v.uv[0], v.uv[1] = x * 0.5 + 0.5, y * 0.5 + 0.5

		if bend then
			v.vertex_color[0], v.vertex_color[1], v.vertex_color[2], v.vertex_color[3] = 0.5, y * 0.5 + 0.5, 1 - math.abs(y), 1
			v.pivot[0], v.pivot[1], v.pivot[2], v.pivot[3] = x > 0 and 0.4 or -0.4, 0, 0, 1
		end
	end

	local indices = ffi.new("uint32_t[?]", #faces)

	for i = 1, #faces do
		indices[i - 1] = faces[i]
	end

	return vertices, #px, indices, #faces
end

local function card_field(count, bend)
	local vertices = vertex_layout.ArrayType(count * 4)
	local indices = ffi.new("uint32_t[?]", count * 6)

	local function noise(i, k)
		local x = math.sin(i * 12.9898 + k * 78.233) * 43758.5453
		return x - math.floor(x)
	end

	for i = 0, count - 1 do
		local cx, cy, cz = noise(i, 1) * 8 - 4, noise(i, 2) * 8, noise(i, 3) * 8 - 4
		local yaw, pitch = noise(i, 4) * math.pi * 2, (noise(i, 5) - 0.5) * 1.5
		local ux, uy, uz = math.cos(yaw), 0, math.sin(yaw)
		local vx, vy, vz = -math.sin(yaw) * math.sin(pitch),
		math.cos(pitch),
		math.cos(yaw) * math.sin(pitch)
		local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

		for k = 0, 3 do
			local su, sv = (k == 1 or k == 2) and 0.15 or -0.15, k >= 2 and 0.15 or -0.15
			local v = vertices[i * 4 + k]
			v.position[0], v.position[1], v.position[2] = cx + ux * su + vx * sv, cy + uy * su + vy * sv, cz + uz * su + vz * sv
			v.normal[0], v.normal[1], v.normal[2] = nx, ny, nz
			v.uv[0], v.uv[1] = su > 0 and 1 or 0, sv > 0 and 1 or 0

			if bend then
				v.vertex_color[0], v.vertex_color[1], v.vertex_color[2], v.vertex_color[3] = 0.5, 0.5, 0.5, 1
				v.pivot[0], v.pivot[1], v.pivot[2], v.pivot[3] = 0, 0, 0, 1
			end
		end

		for k, corner in ipairs{0, 1, 2, 0, 2, 3} do
			indices[i * 6 + k - 1] = i * 4 + corner
		end
	end

	return vertices, count * 4, indices, count * 6
end

local function run_build(subdivisions, bend)
	local vertices, vertex_count, indices, index_count = icosphere(subdivisions, bend)
	local meta, blob = build.Build{
		vertices = ffi.string(vertices, vertex_count * vertex_layout.Stride),
		vertex_count = vertex_count,
		indices = ffi.string(indices, index_count * 4),
		index_count = index_count,
		index_size = 4,
	}
	return meta,
	ffi.cast(Record, blob),
	ffi.cast("uint32_t *", blob + meta.cluster_count * format.RECORD_SIZE),
	vertex_count,
	index_count / 3,
	blob
end

local function select_cut(records, count, camera_x, threshold)
	local cut = {}

	for i = 0, count - 1 do
		local r = records[i]
		local dx = r.lod[0] - camera_x
		local d = math.max(math.sqrt(dx * dx + r.lod[1] ^ 2 + r.lod[2] ^ 2) - r.lod[3], 1e-9)
		local draw = r.error * PIXELS_PER_RADIAN / d <= threshold

		if draw and r.parent_error < format.NO_PARENT_ERROR then
			local px = r.parent[0] - camera_x
			local pd = math.max(math.sqrt(px * px + r.parent[1] ^ 2 + r.parent[2] ^ 2) - r.parent[3], 1e-9)
			draw = r.parent_error * PIXELS_PER_RADIAN / pd > threshold
		end

		if draw then cut[#cut + 1] = i end
	end

	return cut
end

local function open_edges(records, indices, cut, vertex_count)
	local counts, triangles = {}, 0

	for _, i in ipairs(cut) do
		local r = records[i]

		for t = 0, r.index_count / 3 - 1 do
			triangles = triangles + 1
			local a, b, c = indices[r.first_index + t * 3],
			indices[r.first_index + t * 3 + 1],
			indices[r.first_index + t * 3 + 2]

			for _, e in ipairs{{a, b}, {b, c}, {c, a}} do
				local key = math.min(e[1], e[2]) * vertex_count + math.max(e[1], e[2])
				counts[key] = (counts[key] or 0) + 1
			end
		end
	end

	local open = 0

	for _, n in pairs(counts) do
		if n ~= 2 then open = open + 1 end
	end

	return open, triangles
end

T.Test("cluster lod builds a hierarchy whose leaves are the whole mesh", function()
	local meta, records, indices, vertex_count, triangles, blob = run_build(4)
	local leaf_triangles, roots = 0, 0

	for i = 0, meta.cluster_count - 1 do
		local r = records[i]
		T(r.index_count > 0 and r.index_count <= 128 * 3)["=="](true)
		T(r.first_index + r.index_count <= meta.index_count)["=="](true)
		T(r.bounds[3] > 0)["=="](true)

		if r.parent_error >= format.NO_PARENT_ERROR then
			roots = roots + 1
		else
			T(r.parent_error > r.error)["=="](true)
		end
	end

	for i = 0, meta.index_count - 1 do
		T(indices[i] < vertex_count)["=="](true)
	end

	for _, i in ipairs(select_cut(records, meta.cluster_count, 1e9, 0)) do
		leaf_triangles = leaf_triangles + records[i].index_count / 3
	end

	T(roots >= 1)["=="](true)
	T(ffi.sizeof(blob) > 0)["=="](true)
	T(leaf_triangles)["=="](triangles)
	T(meta.levels > 3)["=="](true)
end)

T.Test("cluster lod cuts stay watertight and shrink with distance", function()
	local meta, records, indices, vertex_count, triangles, blob = run_build(5)
	local previous = math.huge

	for _, distance in ipairs{1.3, 2.5, 6, 20, 80} do
		local cut = select_cut(records, meta.cluster_count, distance, 1)
		local open, cut_triangles = open_edges(records, indices, cut, vertex_count)
		T(open)["=="](0)
		T(cut_triangles <= previous)["=="](true)
		previous = cut_triangles
	end

	T(previous < triangles / 20)["=="](true)
	local near = select_cut(records, meta.cluster_count, 1.3, 0.01)
	local _, near_triangles = open_edges(records, indices, near, vertex_count)
	T(near_triangles)["=="](triangles)
	T(ffi.sizeof(blob) > 0)["=="](true)
end)

T.Test3D("Graphics render3d cluster lod draws a cut of a large model that follows the camera", function(draw)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetNearZ(0.1)
	camera:SetFarZ(1000)
	camera:SetPosition(Vec3(0, 0, 0))
	camera:SetRotation(Quat():Identity())
	local vertices, vertex_count, indices, index_count = icosphere(6)
	local indices16 = ffi.new("uint16_t[?]", index_count)

	for i = 0, index_count - 1 do
		indices16[i] = indices[i]
	end

	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices16, index_count, true)
	local entity = Entity.New{Name = "cluster_lod_sphere"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -3))
	local visual = entity:AddComponent("visual")
	visual:SetUseOcclusionCulling(false)
	local primitive = Entity.New{Name = "cluster_lod_sphere_primitive", Parent = entity}
	primitive:AddComponent("transform")
	primitive:AddComponent("visual_primitive"):SetPolygon3D(polygon)
	primitive.visual_primitive:SetMaterial(Material.New())
	visual:BuildAABB()
	local started = system.GetTime()

	while not cluster_lod.GetState(polygon) do
		thread_pool.Update()
		draw()
		threads.sleep(5)
		T(system.GetTime() - started < 25)["=="](true)
	end

	for _ = 1, 4 do
		draw()
	end

	local full = index_count / 3
	local near = scene_draw.ReadBackCull(0)
	local stats = scene_draw.GetClusterStats()
	T(stats.rows)["=="](1)
	T(stats.pairs)["=="](cluster_lod.GetState(polygon).count)
	T(near.commands > 1)["=="](true)
	T(near.triangles <= full)["=="](true)
	T(near.triangles < full / 2)["=="](true)
	T(near.triangles > full / 100)["=="](true)
	entity.transform:SetPosition(Vec3(0, 0, -300))

	for _ = 1, 4 do
		draw()
	end

	local far = scene_draw.ReadBackCull(0)
	T(far.commands >= 1)["=="](true)
	T(far.triangles < near.triangles / 4)["=="](true)
	T(far.triangles >= 1)["=="](true)
	entity:Remove()
end)

local function read_traced_blas(ids)
	local tlas = instances.GetTables()
	local bytes = tlas.count * 64
	local destination = render.CreateBuffer{
		byte_size = bytes,
		buffer_usage = {"transfer_dst"},
		memory_property = {"host_visible", "host_coherent"},
		label = "cluster_lod_readback",
	}
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local region = ffi.new(ffi.typeof("$[1]", vk.VkBufferCopy))
	region[0].size = bytes
	cmd:CopyBuffer(tlas:GetBuffer(), destination, region, 1)
	cmd:End()
	render.SubmitAndWait(cmd)
	local words = ffi.cast("uint32_t *", destination:Map())
	local traced = {}

	for _, id in ipairs(ids) do
		traced[id] = tonumber(words[id * 16 + 14]) + tonumber(words[id * 16 + 15]) * 4294967296
	end

	destination:Remove()
	return traced
end

local function trace_hit_plane_distance()
	local hit = import("goluwa/render3d/scene/hit.lua")
	local results = render.CreateBuffer{
		byte_size = 16,
		buffer_usage = {"storage_buffer"},
		memory_property = {"host_visible", "host_coherent"},
		label = "cluster_lod_trace_results",
	}
	local descriptor_sets = {
		{type = "acceleration_structure_khr", binding_index = 1, stageFlags = "compute"},
	}

	for _, set in ipairs(hit.GetDescriptorSets(2, "compute")) do
		descriptor_sets[#descriptor_sets + 1] = set
	end

	local pipeline = EasyPipelineCompute.New{
		Name = "cluster_lod_test_trace",
		DescriptorSetCount = 1,
		LocalSize = {x = 1, y = 1, z = 1},
		StorageBuffers = {{binding_index = 0}},
		DescriptorSets = descriptor_sets,
		CustomDeclarations = [[
			#extension GL_EXT_ray_query : require
			layout(set = 0, binding = 0) buffer Results { float results[]; };
			layout(set = 0, binding = 1) uniform accelerationStructureEXT scene;
		]] .. hit.GetGLSL(2),
		Shader = [[
			void main() {
				rayQueryEXT query;
				vec3 dir = normalize(vec3(0.1, 0.05, -1.0));
				rayQueryInitializeEXT(query, scene, gl_RayFlagsOpaqueEXT, 0xFF, vec3(0.0), 0.0, dir, 100.0);
				while (rayQueryProceedEXT(query)) {}

				if (rayQueryGetIntersectionTypeEXT(query, true) == gl_RayQueryCommittedIntersectionNoneEXT) {
					results[0] = 0.0;
					return;
				}

				uint instance = uint(rayQueryGetIntersectionInstanceCustomIndexEXT(query, true));
				scene_triangle tri = scene_hit_tri(instance, scene_query_primitive(query, true));
				float t = rayQueryGetIntersectionTEXT(query, true);
				results[0] = 1.0;
				results[1] = abs(dot(dir * t - tri.v0, tri.normal));
				results[2] = t;
			}
		]],
	}
	pipeline:UpdateDescriptorSet("storage_buffer", 1, 0, 0, results, results:GetSize())
	pipeline:UpdateDescriptorSet("acceleration_structure_khr", 1, 1, 0, instances.tlas)
	hit.Bind(pipeline, 1, 2)
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	cmd:PipelineBarrier{srcStage = "all_commands", dstStage = "compute", memoryBarrier = true}
	pipeline.pipeline:Dispatch(cmd, 1, 1, 1, 1)
	cmd:PipelineBarrier{srcStage = "compute", dstStage = "host", memoryBarrier = true}
	cmd:End()
	render.SubmitAndWait(cmd)
	local out = ffi.cast("float *", results:Map())
	local hit_found, plane_distance, distance = out[0], out[1], out[2]
	results:Remove()
	pipeline:Remove()
	return hit_found == 1, plane_distance, distance
end

T.Test3DRayTracing("Graphics render3d cluster lod traces a coarser cut of a large model with distance", function(draw)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetNearZ(0.1)
	camera:SetFarZ(1000)
	camera:SetPosition(Vec3(0, 0, 0))
	camera:SetRotation(Quat():Identity())
	local vertices, vertex_count, indices, index_count = icosphere(6)
	local indices16 = ffi.new("uint16_t[?]", index_count)

	for i = 0, index_count - 1 do
		indices16[i] = indices[i]
	end

	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices16, index_count, true)
	local entity = Entity.New{Name = "cluster_lod_rt_sphere"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -3))
	local visual = entity:AddComponent("visual")
	visual:SetUseOcclusionCulling(false)
	local primitive = Entity.New{Name = "cluster_lod_rt_sphere_primitive", Parent = entity}
	primitive:AddComponent("transform")
	primitive:AddComponent("visual_primitive"):SetPolygon3D(polygon)
	primitive.visual_primitive:SetMaterial(Material.New())
	visual:BuildAABB()
	local started = system.GetTime()

	if cluster_rt.IsEnabled() then
		while not (cluster_lod.GetState(polygon) and cluster_rt.GetStats().instances > 0) do
			thread_pool.Update()
			draw()
			threads.sleep(5)
			T(system.GetTime() - started < 25)["=="](true)
		end

		local id = visual.scene_instances[1].id
		T(#visual.scene_instances)["=="](1)

		local function selected()
			for _ = 1, 6 do
				draw()
			end

			return cluster_rt.ReadSelectedCounts()[id]
		end

		pvars.SetSession("r_cluster_lod_error", 0.0001)
		local near = selected()
		T(read_traced_blas({id})[id] ~= 0)["=="](true)
		local hit_found, plane_distance, distance = trace_hit_plane_distance()
		T(hit_found)["=="](true)
		T(plane_distance < 0.001)["=="](true)
		T(distance > 1 and distance < 3.1)["=="](true)
		pvars.SetSession("r_cluster_lod_error", pvars.infos.r_cluster_lod_error.default)
		entity.transform:SetPosition(Vec3(0, 0, -300))
		local far = selected()
		T(far > 0)["=="](true)
		T(far < near)["=="](true)
		T(read_traced_blas({id})[id] ~= 0)["=="](true)
		entity:Remove()
		return
	end

	while not (cluster_lod.GetState(polygon) and #visual.scene_instances > 1) do
		thread_pool.Update()
		draw()
		threads.sleep(5)
		T(system.GetTime() - started < 25)["=="](true)
	end

	local state = cluster_lod.GetState(polygon)
	local list = visual.scene_instances
	T(#list)["=="](#state.cuts + 1)
	local ids = {}

	for i, item in ipairs(list) do
		ids[i] = item.id
	end

	local function traced_rows()
		for _ = 1, 6 do
			draw()
		end

		local traced = read_traced_blas(ids)
		local rows = meshes.GetTable():Get()
		local live = {}

		for i, item in ipairs(list) do
			live[i] = traced[item.id] ~= 0 and
				traced[item.id] == tonumber(rows[item.mesh_row].blas_address)
		end

		return live
	end

	pvars.SetSession("r_cluster_lod_error", 0.0001)
	local near = traced_rows()
	T(near[1])["=="](true)

	for i = 2, #list do
		T(near[i])["=="](false)
	end

	pvars.SetSession("r_cluster_lod_error", pvars.infos.r_cluster_lod_error.default)
	entity.transform:SetPosition(Vec3(0, 0, -300))
	local far = traced_rows()
	T(far[1])["=="](false)
	local coarse = 0

	for i = 2, #list do
		if far[i] then coarse = coarse + 1 end
	end

	T(coarse)["=="](1)
	entity:Remove()
end)

T.Test3DRayTracing("Graphics render3d cluster lod keeps an emissive model on its own mesh row for the emitters", function(draw)
	if not cluster_rt.IsEnabled() then return end

	local emitters = import("goluwa/render3d/scene/emitters.lua")
	local Texture = import("goluwa/render/texture.lua")
	local Color = import("goluwa/structs/color.lua")
	local vertices, vertex_count, indices, index_count = icosphere(6)
	local indices16 = ffi.new("uint16_t[?]", index_count)

	for i = 0, index_count - 1 do
		indices16[i] = indices[i]
	end

	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices16, index_count, true)
	local material = Material.New()
	material:SetEmissiveTexture(Texture.GetFallback())
	material:SetEmissiveMultiplier(Color(1, 1, 1, 1))
	local entity = Entity.New{Name = "cluster_lod_emissive_sphere"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -3))
	local visual = entity:AddComponent("visual")
	visual:SetUseOcclusionCulling(false)
	local primitive = Entity.New{Name = "cluster_lod_emissive_sphere_primitive", Parent = entity}
	primitive:AddComponent("transform")
	primitive:AddComponent("visual_primitive"):SetPolygon3D(polygon)
	primitive.visual_primitive:SetMaterial(material)
	visual:BuildAABB()
	local started = system.GetTime()

	while not (cluster_lod.GetState(polygon) and cluster_rt.IsReady(polygon)) do
		thread_pool.Update()
		draw()
		threads.sleep(5)
		T(system.GetTime() - started < 25)["=="](true)
	end

	for _ = 1, 4 do
		draw()
	end

	local row = meshes.Get(polygon.mesh)
	T(visual.scene_instances[1].mesh_row)["=="](row)
	local list = emitters.Get(true)
	local found = false

	for _, source in ipairs(list.sources) do
		if source.instance == visual.scene_instances[1].id then
			found = source.triangle_count == meshes.GetRecord(row).triangle_count
		end
	end

	T(found)["=="](true)
	entity:Remove()
end)

T.Test("cluster lod never simplifies one side of a thin shell through the other", function()
	local N, thickness = 64, 0.01

	local function ribs(x)
		return 0.03 * math.max(0, math.sin(x * 40))
	end

	local side_count = (N + 1) * (N + 1)
	local vertices = vertex_layout.ArrayType(side_count * 2)
	local faces = {}

	for side = 0, 1 do
		for j = 0, N do
			for i = 0, N do
				local x, z = i / N, j / N
				local v = vertices[side * side_count + j * (N + 1) + i]
				v.position[0], v.position[1], v.position[2] = x, ribs(x) + (side == 0 and thickness or 0), z
				v.normal[1] = side == 0 and 1 or -1
				v.uv[0], v.uv[1] = x, z
			end
		end

		for j = 0, N - 1 do
			for i = 0, N - 1 do
				local a = side * side_count + j * (N + 1) + i
				local b, c, d = a + 1, a + N + 1, a + N + 2

				for _, v in ipairs(side == 0 and {a, c, b, b, c, d} or {a, b, c, b, d, c}) do
					faces[#faces + 1] = v
				end
			end
		end
	end

	local indices = ffi.new("uint32_t[?]", #faces)

	for i = 1, #faces do
		indices[i - 1] = faces[i]
	end

	local meta, blob = build.Build{
		vertices = ffi.string(vertices, side_count * 2 * vertex_layout.Stride),
		vertex_count = side_count * 2,
		indices = ffi.string(indices, #faces * 4),
		index_count = #faces,
		index_size = 4,
	}
	local records = ffi.cast(Record, blob)
	local out = ffi.cast("uint32_t *", blob + meta.cluster_count * format.RECORD_SIZE)
	local crossed = 0

	for i = 0, meta.cluster_count - 1 do
		local r = records[i]

		for t = 0, r.index_count / 3 - 1 do
			local x, y = 0, 0
			local top = true

			for k = 0, 2 do
				local v = out[r.first_index + t * 3 + k]
				top = top and v < side_count
				x, y = x + vertices[v].position[0] / 3, y + vertices[v].position[1] / 3
			end

			if top and y < ribs(x) then crossed = crossed + 1 end
		end
	end

	T(crossed)["=="](0)
	T(meta.levels > 3)["=="](true)
end)

T.Test("cluster lod keeps bending vertices of different stiffness and pivot apart", function()
	local plain_meta, plain_records, plain_indices, vertex_count, triangles, plain_blob = run_build(5, false)
	local bend_meta, bend_records, bend_indices, _, _, bend_blob = run_build(5, true)
	T(bend_meta.bend)["=="](true)
	T(plain_meta.bend)["=="](false)
	local plain_cut = select_cut(plain_records, plain_meta.cluster_count, 80, 1)
	local bend_cut = select_cut(bend_records, bend_meta.cluster_count, 80, 1)
	local open, bend_triangles = open_edges(bend_records, bend_indices, bend_cut, vertex_count)
	local _, plain_triangles = open_edges(plain_records, plain_indices, plain_cut, vertex_count)
	T(open)["=="](0)
	T(bend_triangles >= plain_triangles)["=="](true)
	T(bend_triangles < triangles)["=="](true)
	T(ffi.sizeof(plain_blob) + ffi.sizeof(bend_blob) > 0)["=="](true)
end)

T.Test3D("Graphics render3d cluster rows made after the index pool moved still let every cluster row follow it", function()
	local function mesh_row(subdivisions)
		local vertices, vertex_count, indices, index_count = icosphere(subdivisions)
		local polygon = Polygon3D.New()
		polygon:UploadVertexArray(vertices, vertex_count, indices, index_count, true)
		return meshes.Get(polygon.mesh), polygon
	end

	local row_a, polygon_a = mesh_row(1)
	local row_b, polygon_b = mesh_row(2)
	local rows = meshes.GetTable():Get()
	meshes.SetClusterIndexAddress(4096)
	local first = meshes.GetClusterRow(row_a, 4096)
	local second = meshes.GetClusterRow(row_b, 8192)
	meshes.SetClusterIndexAddress(8192)
	T(tonumber(rows[first].index_address))["=="](8192)
	T(tonumber(rows[second].index_address))["=="](8192)
	meshes.SetClusterIndexAddress(index_pool.GetBuffer():GetDeviceAddress())
	T(polygon_a ~= polygon_b)["=="](true)
end)

T.Test3D("a cluster hierarchy saved in a model file is used again without building it", function()
	local vertices, vertex_count, indices, index_count = icosphere(4)
	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices, index_count, true)
	cluster_lod.Request(polygon, false)

	while not cluster_lod.GetState(polygon) do
		thread_pool.Update()
	end

	local built = cluster_lod.GetState(polygon)
	T(polygon.ClusterHierarchy ~= nil)["=="](true)
	local header, reader = model_file.Read(model_file.Serialize{meshes = {{polygon = polygon}}})
	local loaded = reader.Polygon(header.meshes[1])
	T(loaded.ClusterHierarchy.data == polygon.ClusterHierarchy.data)["=="](true)
	local run = thread_pool.Run
	local jobs = 0
	thread_pool.Run = function(...)
		jobs = jobs + 1
		return run(...)
	end
	local state = cluster_lod.Request(loaded, false)
	T(state.ready)["=="](false)
	event.Call("Update")
	thread_pool.Run = run
	T(jobs)["=="](0)
	T(cluster_lod.GetState(loaded) ~= nil)["=="](true)
	T(state.count)["=="](built.count)
	T(#state.cuts)["=="](#built.cuts)
end)

T.Test3D("Graphics render3d cluster lod takes alpha tested bending plants too", function(draw)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetNearZ(0.1)
	camera:SetFarZ(1000)
	camera:SetPosition(Vec3(0, 0, 0))
	camera:SetRotation(Quat():Identity())
	local vertices, vertex_count, indices, index_count = icosphere(6, true)
	local indices16 = ffi.new("uint16_t[?]", index_count)

	for i = 0, index_count - 1 do
		indices16[i] = indices[i]
	end

	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices16, index_count, true)
	polygon:SetBendHeight(2)
	local material = Material.New()
	material:SetAlphaTest(true)
	material:SetBending(1)
	local entity = Entity.New{Name = "cluster_lod_plant"}
	entity:AddComponent("transform")
	entity.transform:SetPosition(Vec3(0, 0, -3))
	local visual = entity:AddComponent("visual")
	visual:SetUseOcclusionCulling(false)
	local primitive = Entity.New{Name = "cluster_lod_plant_primitive", Parent = entity}
	primitive:AddComponent("transform")
	primitive:AddComponent("visual_primitive"):SetPolygon3D(polygon)
	primitive.visual_primitive:SetMaterial(material)
	visual:BuildAABB()
	local started = system.GetTime()

	while not cluster_lod.GetState(polygon) do
		thread_pool.Update()
		draw()
		threads.sleep(5)
		T(system.GetTime() - started < 25)["=="](true)
	end

	for _ = 1, 4 do
		draw()
	end

	T(scene_draw.GetClusterStats().rows)["=="](1)
	local result = scene_draw.ReadBackCull(0)
	T(result.commands > 1)["=="](true)
	T(result.triangles < index_count / 3)["=="](true)
	local record = cluster_lod.GetState(polygon)
	T(record.count > 0)["=="](true)
	entity:Remove()
end)

T.Test("cluster lod grows the pieces it keeps so a coarse cut covers what the left out ones did", function()
	local vertices, vertex_count, indices, index_count = card_field(6000)
	local meta, blob = build.Build{
		vertices = ffi.string(vertices, vertex_count * vertex_layout.Stride),
		vertex_count = vertex_count,
		indices = ffi.string(indices, index_count * 4),
		index_count = index_count,
		index_size = 4,
		grow_pieces = true,
	}
	local records = ffi.cast(Record, blob)
	local cluster_indices = ffi.cast("uint32_t *", blob + meta.cluster_count * format.RECORD_SIZE)
	local extra = ffi.cast(
		vertex_layout.PointerType,
		blob + meta.cluster_count * format.RECORD_SIZE + meta.index_count * 4
	)
	local sources = ffi.cast(
		"int32_t *",
		ffi.cast("uint8_t *", extra) + meta.extra_vertex_count * vertex_layout.Stride
	)
	T(meta.extra_vertex_count > 0)["=="](true)
	T(meta.grown_groups > 0)["=="](true)

	for i = 0, meta.extra_vertex_count - 1 do
		local source = vertices[sources[i]]
		T(sources[i] < vertex_count)["=="](true)
		T(extra[i].uv[0])["=="](source.uv[0])
		T(extra[i].uv[1])["=="](source.uv[1])
		T(extra[i].normal[1])["=="](source.normal[1])
	end

	local function position(index)
		local v = index < vertex_count and vertices[index] or extra[index - vertex_count]
		return v.position[0], v.position[1], v.position[2]
	end

	local function cut_area(error)
		local area, triangles = 0, 0

		for c = 0, meta.cluster_count - 1 do
			local r = records[c]

			if r.error <= error and error < r.parent_error then
				for t = 0, r.index_count / 3 - 1 do
					local at = r.first_index + t * 3
					T(cluster_indices[at] < vertex_count + meta.extra_vertex_count)["=="](true)
					local ax, ay, az = position(cluster_indices[at])
					local bx, by, bz = position(cluster_indices[at + 1])
					local cx, cy, cz = position(cluster_indices[at + 2])
					local e1x, e1y, e1z = bx - ax, by - ay, bz - az
					local e2x, e2y, e2z = cx - ax, cy - ay, cz - az
					area = area + 0.5 * math.sqrt(
							(
									e1y * e2z - e1z * e2y
								) ^ 2 + (
									e1z * e2x - e1x * e2z
								) ^ 2 + (
									e1x * e2y - e1y * e2x
								) ^ 2
						)
					triangles = triangles + 1
				end
			end
		end

		return area, triangles
	end

	local full_area, full_triangles = cut_area(0)
	T(full_triangles)["=="](index_count / 3)
	local coarse

	for c = 0, meta.cluster_count - 1 do
		local error = records[c].error
		local _, triangles = cut_area(error)

		if triangles <= full_triangles / 4 and (not coarse or error < coarse) then
			coarse = error
		end
	end

	local area, triangles = cut_area(coarse)
	T(triangles <= full_triangles / 4)["=="](true)
	T(math.abs(area / full_area - 1) < 0.05)["=="](true)
end)

T.Test("cluster lod only grows the pieces of meshes that ask for it", function()
	local vertices, vertex_count, indices, index_count = card_field(3000)
	local meta = build.Build{
		vertices = ffi.string(vertices, vertex_count * vertex_layout.Stride),
		vertex_count = vertex_count,
		indices = ffi.string(indices, index_count * 4),
		index_count = index_count,
		index_size = 4,
	}
	T(meta.grown_groups)["=="](0)
	T(meta.extra_vertex_count)["=="](0)
	T(meta.levels > 1)["=="](true)
end)

T.Test3D("Graphics render3d cluster lod draws the grown pieces of a coarse cut", function(draw)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetNearZ(0.1)
	camera:SetFarZ(1000)
	camera:SetPosition(Vec3(0, 4, 60))
	camera:SetRotation(Quat():Identity())
	local vertices, vertex_count, indices, index_count = card_field(3000, true)
	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices, index_count, true)
	polygon:SetBendHeight(8)
	local material = Material.New()
	material:SetAlphaTest(true)
	material:SetBending(1)
	local entity = Entity.New{Name = "cluster_lod_cards"}
	entity:AddComponent("transform")
	local visual = entity:AddComponent("visual")
	visual:SetUseOcclusionCulling(false)
	local primitive = Entity.New{Name = "cluster_lod_cards_primitive", Parent = entity}
	primitive:AddComponent("transform")
	primitive:AddComponent("visual_primitive"):SetPolygon3D(polygon)
	primitive.visual_primitive:SetMaterial(material)
	visual:BuildAABB()
	local started = system.GetTime()

	while not cluster_lod.GetState(polygon) do
		thread_pool.Update()
		draw()
		threads.sleep(5)
		T(system.GetTime() - started < 25)["=="](true)
	end

	local state = cluster_lod.GetState(polygon)
	T(state.vertex_count > vertex_count)["=="](true)
	T(polygon.mesh.vertex_buffer:GetVertexCount())["=="](state.vertex_count)
	T(polygon.packed.vertex_count)["=="](vertex_count)

	for _ = 1, 4 do
		draw()
	end

	T(scene_draw.GetClusterStats().rows)["=="](1)
	local result = scene_draw.ReadBackCull(0)
	T(result.commands > 0)["=="](true)
	T(result.triangles < index_count / 3)["=="](true)
	entity:Remove()
end)

T.Test3D("Graphics render3d cluster lod draws and casts the cut of every gpu written stream instance", function(draw)
	local DISTANCES = {10, 30, 90, 270}
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetNearZ(0.1)
	camera:SetFarZ(1000)
	camera:SetPosition(Vec3(0, 0, 0))
	camera:SetRotation(Quat():Identity())
	local vertices, vertex_count, indices, index_count = card_field(3000)
	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, vertex_count, indices, index_count, true)
	local material = Material.New()
	material:SetAlphaTest(true)
	local mesh_row = meshes.Get(polygon.mesh)
	meshes.EnsureRaster(mesh_row)
	local stream = scene_draw.CreateStream{
		parts = {
			{
				mesh = polygon.mesh,
				material = material,
				polygon3d = polygon,
				mesh_row = mesh_row,
			},
		},
		bounds = {0, 4, 0, 7},
		room = 16,
		shadow_room = 16,
	}
	local positions = {}

	for i, d in ipairs(DISTANCES) do
		positions[i] = string.format("vec3(0.0, -4.0, %f)", -d)
	end

	local producer = EasyPipelineCompute.New{
		Name = "cluster_lod_test_stream_producer",
		DescriptorSetCount = 1,
		LocalSize = {x = 64, y = 1, z = 1},
		Block = {
			{"streams", "uint64_t"},
			{"stream", "int"},
		},
		Write = function(self, block)
			block.streams = self.streams
			block.stream = self.stream
			return block
		end,
		CustomDeclarations = [[
			#extension GL_EXT_shader_explicit_arithmetic_types_int64 : require
			#extension GL_EXT_buffer_reference : require
			#extension GL_EXT_scalar_block_layout : require
		]] .. scene_draw.STREAM_GLSL,
		Shader = [[
			const vec3 positions[]] .. #positions .. [[] = vec3[](]] .. table.concat(positions, ", ") .. [[);

			void main() {
				uint i = gl_GlobalInvocationID.x;

				if (i >= ]] .. #positions .. [[u) return;

				mat4 world = mat4(1.0);
				world[3] = vec4(positions[i], 1.0);
				scene_stream_append(compute.streams, uint(compute.stream), 0u, world);
				scene_stream_append(compute.streams, uint(compute.stream), 1u, world);
			}
		]],
	}

	event.AddListener("PreSceneBuild", "cluster_lod_test_stream", function(cmd)
		producer.streams = scene_draw.BeginStreams(cmd)
		producer.stream = stream.index
		producer:Dispatch(cmd, 1, 1, 1, 1)
	end)

	local started = system.GetTime()

	while not cluster_lod.GetState(polygon) do
		thread_pool.Update()
		draw()
		threads.sleep(5)
		T(system.GetTime() - started < 25)["=="](true)
	end

	for _ = 1, 4 do
		draw()
	end

	T(stream.parts[1].cluster ~= nil)["=="](true)
	T(stream.parts[1].mesh)["=="](polygon.mesh)
	local result = scene_draw.ReadBackCull(0)
	local triangles_at = {}
	local commands = 0

	for _, entry in ipairs(result.by_group[stream.parts[1].group.id] or {}) do
		local z = math.floor(-entry.world[12] + 0.5)
		triangles_at[z] = (triangles_at[z] or 0) + entry.index_count / 3
		commands = commands + 1
	end

	T(commands > #DISTANCES)["=="](true)

	for i, d in ipairs(DISTANCES) do
		T((triangles_at[d] or 0) > 0)["=="](true)
		T(triangles_at[d] <= index_count / 3)["=="](true)

		if i > 1 then T(triangles_at[d] < triangles_at[DISTANCES[i - 1]])["=="](true) end
	end

	local planes = ffi.new("float[24]")

	local function set(i, x, y, z, d)
		planes[i * 4], planes[i * 4 + 1], planes[i * 4 + 2], planes[i * 4 + 3] = x, y, z, d
	end

	set(0, 1, 0, 0, 100)
	set(1, -1, 0, 0, 100)
	set(2, 0, 1, 0, 100)
	set(3, 0, -1, 0, 100)
	set(4, 0, 0, -1, 1000)
	set(5, 0, 0, 1, 1000)
	local buffers = scene_draw.NewShadowBuffers()
	local cmd = render.GetCommandPool():AllocateCommandBuffer()
	cmd:Begin()
	local count = scene_draw.CullShadow(cmd, buffers, planes, Vec3(0, 0, 0), 0, Matrix44())
	cmd:End()
	render.SubmitAndWait(cmd)
	local shadow = scene_draw.ReadBackShadowCull(buffers, count)
	T(shadow.streamed > #DISTANCES)["=="](true)
	scene_draw.RemoveShadowBuffers(buffers)
	cmd:Remove()
	event.RemoveListener("PreSceneBuild", "cluster_lod_test_stream")
	draw()
	scene_draw.RemoveStream(stream)
	draw()
end)

T.Test("cluster lod never spreads a simplified sheet over its holes by more than the error it claims", function()
	local N, thickness = 48, 0.004

	local function hole(i, j)
		return i % 6 >= 2 and i % 6 < 4 and j % 6 >= 2 and j % 6 < 4
	end

	local side_count = (N + 1) * (N + 1)
	local vertices = vertex_layout.ArrayType(side_count * 2)
	local faces = {}

	for side = 0, 1 do
		for j = 0, N do
			for i = 0, N do
				local v = vertices[side * side_count + j * (N + 1) + i]
				v.position[0], v.position[1], v.position[2] = i / N, side == 0 and thickness or 0, j / N
				v.normal[1] = side == 0 and 1 or -1
				v.uv[0], v.uv[1] = i / N, j / N
			end
		end

		for j = 0, N - 1 do
			for i = 0, N - 1 do
				if not hole(i, j) then
					local a = side * side_count + j * (N + 1) + i
					local b, c, d = a + 1, a + N + 1, a + N + 2

					for _, v in ipairs(side == 0 and {a, c, b, b, c, d} or {a, b, c, b, d, c}) do
						faces[#faces + 1] = v
					end
				end
			end
		end
	end

	local indices = ffi.new("uint32_t[?]", #faces)

	for i = 1, #faces do
		indices[i - 1] = faces[i]
	end

	local meta, blob = build.Build{
		vertices = ffi.string(vertices, side_count * 2 * vertex_layout.Stride),
		vertex_count = side_count * 2,
		indices = ffi.string(indices, #faces * 4),
		index_count = #faces,
		index_size = 4,
	}
	local records = ffi.cast(Record, blob)
	local out = ffi.cast("uint32_t *", blob + meta.cluster_count * format.RECORD_SIZE)
	local spread = 0

	for i = 0, meta.cluster_count - 1 do
		local r = records[i]

		for t = 0, r.index_count / 3 - 1 do
			local corners = {}

			for k = 0, 2 do
				local p = vertices[out[r.first_index + t * 3 + k]].position
				corners[k + 1] = {p[0] * N, p[2] * N}
			end

			for _, w in ipairs{{1 / 3, 1 / 3}, {0.5, 0.5}, {0.5, 0}, {0, 0.5}} do
				local u = corners[1][1] + (
						corners[2][1] - corners[1][1]
					) * w[1] + (
						corners[3][1] - corners[1][1]
					) * w[2]
				local v = corners[1][2] + (
						corners[2][2] - corners[1][2]
					) * w[1] + (
						corners[3][2] - corners[1][2]
					) * w[2]
				local ci, cj = math.floor(u), math.floor(v)

				if ci >= 0 and cj >= 0 and ci < N and cj < N and hole(ci, cj) then
					local a, b = ci - ci % 6 + 2, cj - cj % 6 + 2
					local depth = math.min(u - a, a + 2 - u, v - b, b + 2 - v) / N

					if depth > r.error + 1e-6 then spread = spread + 1 end
				end
			end
		end
	end

	T(spread)["=="](0)
	T(meta.levels > 2)["=="](true)
end)
