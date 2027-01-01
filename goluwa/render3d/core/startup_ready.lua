local event = import("goluwa/event.lua")
local startup = import("goluwa/startup.lua")
local system = import("goluwa/system.lua")
local loaders = import("goluwa/loaders.lua")
local scene = import("goluwa/entities/scene.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local scene_loading = import("goluwa/render3d/core/scene_loading.lua")
local pvars = import("goluwa/cli/pvars.lua")
local loading_mode = import("goluwa/loading_mode.lua")
local QUIET_TIME = 1.5
local MAX_FRAME_TIME = 0.2
local last_version
local quiet_since
local snapshot
-- the first frames create what is only created once
local STARTUP_FRAMES = 60
local collect_pending = false
local collector_stopped = false
local COLLECT_TIME = 0.1
local COLLECT_STEP = 256
pvars.StartGroup("Engine", "Loading", {prefix = "loading_"})
pvars.Setup2{
	key = "r_loading_gc_pause",
	default = loading_mode.GC_PAUSE,
	type = "number",
	min = 100,
	max = 10000,
	integer = true,
	help = "the garbage collector pause while a map loads, in percent of the heap after the last collection. A load allocates millions of tables and a collection cycle at the default 200 took about 15 percent of the time, at 1000 the heap grows by about a gigabyte more and the load is 10 percent faster",
}
pvars.EndGroup()

event.AddListener("SceneLoad", "startup_gc_pause", function()
	collect_pending = true
	loading_mode.Begin(pvars.Get("r_loading_gc_pause"))
end)

-- what a load leaves behind takes the collector seconds of work, which is noticed less right when the load ends than
-- spread over the first minute of play. Like the load itself it is done in one go or in slices,
-- between which the window keeps responding
event.AddListener("Update", "startup_collect", function()
	if scene_loading.at_once then return end

	if not collect_pending then
		if system.GetFrameNumber() >= STARTUP_FRAMES then loading_mode.End() end

		return
	end

	if scene_loading.IsLoading() or scene.IsSpawning() then
		if collector_stopped then
			collectgarbage("restart")
			collector_stopped = false
		end

		return
	end

	-- the end of the cycle decides when the next one starts
	loading_mode.End()

	if loaders.LoadsAtOnce() then
		collectgarbage()
		collect_pending = false
		collector_stopped = false
		return
	end

	local deadline = system.GetTime() + COLLECT_TIME

	repeat
		if collectgarbage("step", COLLECT_STEP) then
			collect_pending = false
			collector_stopped = false
			return
		end	
	until system.GetTime() > deadline

	-- or it goes on by itself with every allocation of the frame, for longer than the slice
	collectgarbage("stop")
	collector_stopped = true
end)

event.AddListener("Update", "startup_ready", function(dt)
	if startup.IsReady() or not scene_rt.readied then return end

	local now = startup.GetTime()

	if
		scene_loading.IsLoading() or
		scene.IsSpawning() or
		collect_pending or
		instances.structure_version ~= last_version
	then
		last_version = instances.structure_version
		quiet_since = now
		snapshot = startup.Snapshot()
		return
	end

	if now - quiet_since >= QUIET_TIME and dt < MAX_FRAME_TIME then
		startup.SetReady(quiet_since, snapshot)

		if os.getenv("GOLUWA_STARTUP_REPORT") == "1" then
			logn("[startup]\n", startup.GetReport())
		end
	end
end)

local startup_ready = {}

-- until what the load left behind is collected too
function startup_ready.IsLoadingScene()
	return collect_pending or scene_loading.IsLoading() or scene.IsSpawning()
end

return startup_ready
