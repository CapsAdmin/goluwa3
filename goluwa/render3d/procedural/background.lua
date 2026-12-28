local thread_lane = import("goluwa/thread_lane.lua")
local timer = import("goluwa/timer.lua")
-- makes models of a library (library.lua) on another thread, which writes them to the cache on the disk, from where Build has them
-- quickly after that
local background = {}
local lane = thread_lane.New[[
	local input = ...
	local library = import(input.module)

	-- the sources were changed after this thread loaded them
	if library.GetVersion(input.name) ~= input.version then return {is_old = true} end

	if not library.IsCached(input.name, input.config) then
		library.Build(input.name, input.config)
	end

	library.cache = {}
	return {}
]]

function background.IsAvailable(library)
	return library.module ~= nil and thread_lane.IsAvailable()
end

-- calls done() once it is there, or if it cannot be made here, as then Build says what is wrong. Returns what Cancel takes, or
-- nil when there is nothing to do
function background.Build(library, name, config, done)
	if not background.IsAvailable(library) or library.IsCached(name, config) then
		done()
		return
	end

	local input = {
		module = library.module,
		name = name,
		config = config or {},
		version = library.GetVersion(name),
	}
	local has_new_thread = false
	local job = {}

	local function run()
		job.running = lane:Run(input, function(result, err)
			if err then
				logf("[procedural] %s was not made in the background: %s\n", name, err)
			elseif result.is_old and not has_new_thread then
				has_new_thread = true
				lane:Reset()
				run()
				return
			end

			-- reads it, so that what comes next does not have to in the same frame
			if library.IsCached(name, config) then library.Build(name, config) end

			timer.Delay(0, done)
		end)
	end

	run()
	return job
end

function background.Cancel(job)
	lane:Cancel(job.running)
end

return background
