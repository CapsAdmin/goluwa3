-- the garbage collector of the main state during play. By itself LuaJIT makes every allocation pay for a piece of the
-- collection, and with the heap of a map a megabyte of garbage costs 20 milliseconds while it sweeps. Here it is
-- stopped during the frame and gets a slice of time after each one instead
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local startup_ready = import("goluwa/render3d/core/startup_ready.lua")
local pvars = import("goluwa/cli/pvars.lua")
local play_collector = {}
-- of the heap after the last collection
local START_GROWTH = 1.5
local LATE_GROWTH = 2
-- kilobytes, a small one so that the time is looked at often
local STEP = 8
local live
local collecting = false
pvars.StartGroup("Engine", "Garbage Collector", {prefix = "gc_"})
pvars.Setup2{
	key = "gc_frame_time",
	default = 1.5,
	type = "number",
	min = 0,
	max = 20,
	help = "milliseconds a frame spends on collecting garbage while a collection runs, more when the heap grows faster than that. 0 leaves it to LuaJIT, which takes it from whatever allocates",
}
pvars.EndGroup()

-- starts a collection now instead of when the heap has grown
function play_collector.Start()
	collecting = true
end

function play_collector.IsCollecting()
	return collecting
end

event.AddListener(
	"PostUpdate",
	"play_collector",
	function()
		local time = pvars.Get("gc_frame_time") / 1000

		if startup_ready.IsLoadingScene() or time == 0 then
			if live then
				live = nil
				collecting = false
				collectgarbage("restart")
			end

			return
		end

		collectgarbage("stop")
		local heap = collectgarbage("count")
		live = math.min(live or heap, heap)

		if not collecting then
			if heap < live * START_GROWTH then return end

			collecting = true
		end

		local deadline = system.GetTime() + time * math.max(1, (heap / live - LATE_GROWTH) * 10)

		repeat
			if collectgarbage("step", STEP) then
				collecting = false
				live = collectgarbage("count")

				break
			end		
		until system.GetTime() > deadline

		-- a step turns it back on
		collectgarbage("stop")
	end,
	{priority = -2000}
)

return play_collector
