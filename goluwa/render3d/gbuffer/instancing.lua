local render = import("goluwa/render/render.lua")
local system = import("goluwa/system.lua")
local render_stats = import("goluwa/render/stats.lua")
local orientation = import("goluwa/render3d/core/orientation.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local model_pipeline = import("goluwa/render3d/gbuffer/model_pipeline.lua")
local BatchTable = import("goluwa/render3d/model/batch_table.lua")
local index_pool = import("goluwa/render3d/model/index_pool.lua")
local InstanceBatcher = import("goluwa/render3d/model/instance_batcher.lua")
local cluster_lod = import("goluwa/render3d/model/cluster_lod/cluster_lod.lua")
local deformation = import("goluwa/render3d/animation/deformation.lua")
local gbuffer_instancing = {}
local queued_instances = 0
local last_stats = {
	queued_instances = 0,
	instanced_draws = 0,
	singleton_draws = 0,
	frame = 0,
}

-- per draw constants hold one material, so a material with a back material draws twice: its own front faces, then the back faces in the back material
local function draw_single(_, batch)
	render3d.SetWorldMatrix(batch.world_matrices[1], batch.prev_world_matrices[1])
	render3d.SetCurrentPolygon3D(batch.polygon3d)
	render3d.SetMaterial(batch.material)
	render3d.UploadGBufferConstants()
	local back = batch.material.BackMaterial

	if back then render.GetCommandBuffer():SetCullMode(orientation.CULL_MODE) end

	batch.polygon3d:Draw()

	if back then
		render3d.SetMaterial(back)
		render3d.UploadGBufferConstants()
		render.GetCommandBuffer():SetCullMode(orientation.BACK_ONLY_CULL_MODE)
		batch.polygon3d:Draw()
	end
end

local function draw_instanced(_, batch, instance_buffers, first_instance)
	render3d.SetCurrentPolygon3D(batch.polygon3d)
	render3d.SetMaterial(batch.material)
	render3d.UploadInstancedGBufferConstants()
	local back = batch.material.BackMaterial

	if back then render.GetCommandBuffer():SetCullMode(orientation.CULL_MODE) end

	batch.mesh:DrawInstanced(
		render.GetCommandBuffer(),
		batch.count,
		instance_buffers,
		nil,
		0,
		0,
		first_instance
	)

	if back then
		render3d.SetMaterial(back)
		render3d.UploadInstancedGBufferConstants()
		render.GetCommandBuffer():SetCullMode(orientation.BACK_ONLY_CULL_MODE)
		batch.mesh:DrawInstanced(
			render.GetCommandBuffer(),
			batch.count,
			instance_buffers,
			nil,
			0,
			0,
			first_instance
		)
	end
end

local batcher = InstanceBatcher.New{
	label = "render3d gbuffer instances",
	prev_matrices = true,
	per_frame = true,
	draw_single = draw_single,
	draw_instanced = draw_instanced,
}

function gbuffer_instancing.GetStats()
	return last_stats
end

function gbuffer_instancing.Reset()
	batcher:Reset()
	queued_instances = 0
end

function gbuffer_instancing.Queue(polygon3d, material, world_matrix, prev_world_matrix)
	if not render3d.pipelines.gbuffer_instanced then return false end

	local mesh = polygon3d:GetMesh()

	if not mesh then return false end

	batcher:Queue(polygon3d, mesh, material, world_matrix, prev_world_matrix)
	queued_instances = queued_instances + 1
	return true
end

function gbuffer_instancing.Flush()
	last_stats.instanced_draws, last_stats.singleton_draws = batcher:Flush(nil, system.GetFrameNumber())
	last_stats.queued_instances = queued_instances
	last_stats.frame = system.GetFrameNumber()
	queued_instances = 0
end

do
	local function write_record(_, pipeline, record, batch)
		render3d.SetCurrentPolygon3D(batch.first_polygon3d)
		render3d.SetMaterial(batch.material)
		model_pipeline.WritePBRBatchRecord(pipeline, record)

		if cluster_lod.GetDebugMode() == 1 then
			local color = record.m_color_model.ColorMultiplier

			if batch.cluster then
				color[0], color[1], color[2] = color[0] * 0.2, color[1], color[2] * 0.2
			else
				local status = cluster_lod.GetStatus(batch.first_polygon3d)

				if status and not status.ready and not status.failed then
					color[0], color[1], color[2] = color[0], color[1] * 0.8, color[2] * 0.1
				end
			end
		end
	end

	local function write_animated(_, pipeline, record, batch)
		render3d.SetCurrentPolygon3D(batch.first_polygon3d)
		render3d.SetMaterial(batch.material)
		model_pipeline.WritePBRBatchAnimationRecord(pipeline, record)
	end

	function gbuffer_instancing.NewBatchTable(label, changes)
		return BatchTable.New{
			label = label,
			record_type = model_pipeline.GetPBRBatchRecordType(),
			shared_records = true,
			back_records = true,
			changes = changes,
			write_record = write_record,
			write_animated = write_animated,
			animation_version = deformation.GetVersion,
			per_frame = true,
		}
	end
end

render_stats.RegisterGroup{
	id = "render3d_instancing",
	label = "RENDER3D INSTANCING",
}
render_stats.RegisterField{
	id = "r3d_instanced_draws",
	label = "R3D INST DRAWS",
	group = "render3d_instancing",
	getter = function()
		return last_stats.instanced_draws
	end,
}
render_stats.RegisterField{
	id = "r3d_instanced_singletons",
	label = "R3D INST SINGLE",
	group = "render3d_instancing",
	getter = function()
		return last_stats.singleton_draws
	end,
}
return gbuffer_instancing
