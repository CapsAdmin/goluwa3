local jit_options = import("goluwa/jit/options.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local loading_mode = {}
loading_mode.GC_PAUSE = 1000
local normal_gc_pause

-- starting up and loading a map run a lot of code only a few times and leave little garbage behind for how much they
-- allocate, so compiling and collecting as eagerly as during play takes longer than it gains
function loading_mode.Begin(gc_pause)
	local previous = collectgarbage("setpause", gc_pause or loading_mode.GC_PAUSE)
	normal_gc_pause = normal_gc_pause or previous
	jit_options.SetEager(false)
	thread_pool.HoldBackground(true)
end

-- the pause only applies from the end of the collection that runs
function loading_mode.End()
	if not normal_gc_pause then return end

	collectgarbage("setpause", normal_gc_pause)
	normal_gc_pause = nil
	jit_options.SetEager(true)
	thread_pool.HoldBackground(false)
end

return loading_mode
