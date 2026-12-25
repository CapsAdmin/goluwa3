local event = import("goluwa/event.lua")
local startup = import("goluwa/startup.lua")
local system = import("goluwa/system.lua")
local loaders = import("goluwa/loaders.lua")
local scene = import("goluwa/entities/scene.lua")
local scene_rt = import("goluwa/render3d/scene/rt.lua")
local instances = import("goluwa/render3d/scene/instances.lua")
local scene_loading = import("goluwa/render3d/core/scene_loading.lua")
local pvars = import("goluwa/cli/pvars.lua")
local QUIET_TIME = 1.5
local MAX_FRAME_TIME = 0.2
local last_version
local quiet_since
local snapshot
local normal_gc_pause
local collector_stopped = false
local COLLECT_TIME = 0.1
local COLLECT_STEP = 256
pvars.StartGroup("Engine", "Loading", {prefix = "loading_"})
pvars.Setup2{
	key = "r_loading_gc_pause",
	default = 1000,
	type = "number",
	min = 100,
	max = 10000,
	integer = true,
	help = "the garbage collector pause while a map loads, in percent of the heap after the last collection. A load allocates millions of tables and a collection cycle at the default 200 took about 15 percent of the time, at 1000 the heap grows by about a gigabyte more and the load is 10 percent faster",
}
pvars.EndGroup()

event.AddListener("SceneLoad", "startup_gc_pause", function()
	normal_gc_pause = normal_gc_pause or collectgarbage("setpause", pvars.Get("r_loading_gc_pause"))
end)

-- what a load leaves behind takes the collector seconds of work, which is noticed less right when the load ends than
-- spread over the first minute of play. Like the load itself it is done in one go or in slices,
-- between which the window keeps responding
event.AddListener("Update", "startup_collect", function()
	if not normal_gc_pause or scene_loading.at_once then return end

	if scene_loading.IsLoading() or scene.IsSpawning() then
		if collector_stopped then
			collectgarbage("restart")
			collector_stopped = false
		end

		return
	end

	-- the end of the cycle decides when the next one starts
	collectgarbage("setpause", normal_gc_pause)

	if loaders.LoadsAtOnce() then
		collectgarbage()
		normal_gc_pause = nil
		collector_stopped = false
		return
	end

	local deadline = system.GetTime() + COLLECT_TIME

	repeat
		if collectgarbage("step", COLLECT_STEP) then
			normal_gc_pause = nil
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
		normal_gc_pause or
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
	return normal_gc_pause ~= nil or scene_loading.IsLoading() or scene.IsSpawning()
end

return startup_ready
