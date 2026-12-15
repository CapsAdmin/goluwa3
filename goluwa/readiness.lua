-- is everything that was started finished? Whatever works over several frames (compiling, loading, warming up) adds a
-- source here saying if it is busy, and waits for them with WhenReady or the "Ready" and "Busy" events instead of
-- guessing how many seconds it takes.
--
-- Effects that feed on their own earlier frames (antialiasing, global illumination) are not sources: they are never
-- finished, only close enough after a number of frames
local event = import("goluwa/event.lua")
local readiness = {}
readiness.sources = readiness.sources or {}
-- work often starts the frame after the work it follows, so nothing counts as done until this many idle frames
local QUIET_FRAMES = 10
local quiet = 0
local ready = false
local waiting = {}

function readiness.AddSource(name, is_busy)
	readiness.sources[name] = is_busy
end

-- the names of the sources still working
function readiness.GetBusy()
	local out = {}

	for name, is_busy in pairs(readiness.sources) do
		if is_busy() then out[#out + 1] = name end
	end

	table.sort(out)
	return out
end

function readiness.IsReady()
	return ready
end

-- calls back once nothing has been busy for this many frames, counted from now
function readiness.WhenReady(callback, frames)
	waiting[#waiting + 1] = {callback = callback, frames = frames or QUIET_FRAMES, quiet = 0}
end

event.AddListener("PostUpdate", "readiness", function()
	local busy = readiness.GetBusy()
	quiet = busy[1] and 0 or quiet + 1
	local now_ready = quiet >= QUIET_FRAMES

	if now_ready ~= ready then
		ready = now_ready
		event.Call(ready and "Ready" or "Busy", busy)
	end

	local done

	for i = #waiting, 1, -1 do
		local item = waiting[i]
		item.quiet = busy[1] and 0 or item.quiet + 1

		if item.quiet >= item.frames then
			done = done or {}
			table.insert(done, 1, table.remove(waiting, i))
		end
	end

	-- called after the list is settled, a callback may well wait again
	for _, item in ipairs(done or {}) do
		item.callback()
	end
end)

return readiness
