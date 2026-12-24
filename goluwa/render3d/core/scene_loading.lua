local readiness = import("goluwa/readiness.lua")
local scene_loading = {}
scene_loading.pending = 0
-- while a map loads in one go, and in the frame after it where the players and what they wear spawn
scene_loading.at_once = false

function scene_loading.Begin()
	scene_loading.pending = scene_loading.pending + 1
end

function scene_loading.End()
	scene_loading.pending = scene_loading.pending - 1
end

function scene_loading.IsLoading()
	return scene_loading.pending > 0
end

function scene_loading.HoldTask(task)
	local on_remove = task.OnRemove
	scene_loading.Begin()

	function task:OnRemove()
		scene_loading.End()
		return on_remove(self)
	end
end

readiness.AddSource("scene loading", scene_loading.IsLoading)
return scene_loading
