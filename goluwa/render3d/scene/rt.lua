local system = import("goluwa/system.lua")
local event = import("goluwa/event.lua")
local readiness = import("goluwa/readiness.lua")
local gpu_timing = import("goluwa/render/gpu_timing.lua")
local store = import("goluwa/render3d/scene/store.lua")
local accel = import("goluwa/render3d/scene/accel.lua")
local meshes = import("goluwa/render3d/scene/meshes.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local render = import("goluwa/render/render.lua")
local rt = {}
local frame_state = {frame = -1, prepared = -1}

-- producers write their rows on PreSceneBuild, before the scene is built and before any pass of the frame traces it
function rt.PrepareScene(cmd)
	local frame = system.GetFrameNumber()

	if frame_state.prepared == frame then return end

	frame_state.prepared = frame
	event.Call("PreSceneBuild", cmd)
end

local function mark_ready()
	if rt.readied or instances.GetCount() == 0 or meshes.GetPendingCount() > 0 then
		return
	end

	rt.readied = true
	event.Call("RTSceneReady")
end

-- once per frame before anything is drawn. Without ray tracing there is nothing to trace, but the tables that drawing
-- reads are still kept and the scene still gets ready
function rt.Update(cmd)
	if render.GetDevice().acceleration_structure_supported then
		rt.GetTLAS(cmd)
		return
	end

	rt.PrepareScene(cmd)
	store.Update()
	meshes.Update()
	meshes.Build(cmd)
	mark_ready()
end

function rt.GetTLAS(cmd)
	local frame = system.GetFrameNumber()

	if frame_state.frame == frame then return frame_state.tlas end

	frame_state.frame = frame
	rt.PrepareScene(cmd)
	store.Update()
	accel.Update()
	meshes.Update()
	gpu_timing.BeginScope(cmd, "rt_build", "scene acceleration")
	frame_state.tlas = instances.Build(cmd) or accel.GetPlaceholderTLAS(cmd)
	gpu_timing.EndScope(cmd, "rt_build")
	accel.MarkTLASUsed()
	mark_ready()
	return frame_state.tlas
end

-- the last scene built, for producers tracing static surfaces before this frame's build
function rt.GetBuiltTLAS(cmd)
	if not frame_state.tlas then return accel.GetPlaceholderTLAS(cmd) end

	accel.MarkTLASUsed()
	return frame_state.tlas
end

do
	local seen_version

	readiness.AddSource("ray scene", function()
		local changed = instances.structure_version ~= seen_version
		seen_version = instances.structure_version
		return changed or
			meshes.GetPendingCount() > 0 or
			(
				not rt.readied and
				instances.GetCount() > 0
			)
	end)
end

return rt
