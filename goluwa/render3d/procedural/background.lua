local thread_lane = import("goluwa/thread_lane.lua")
local timer = import("goluwa/timer.lua")
local threads = import("goluwa/bindings/threads.lua")
local tasks = import("goluwa/tasks.lua")
local system = import("goluwa/system.lua")
-- makes models of a library (library.lua) on another thread, which hands them over in memory, and takes them in over several frames. After that
-- Build has them at once
local background = {}
-- how long of a frame taking one in may last, in seconds
local BUDGET = 0.003
local SOURCE = [[
	local input = ...
	local library = import(input.module)

	-- the sources were changed after this thread loaded them
	if library.GetVersion(input.name) ~= input.version then return {is_old = true} end

	local data = library.GetData(input.name, input.config, input.is_draft)
	library.cache = {}
	return {}, data
]]
-- the second one is for what has to be there soon, also while a model that takes long is made
local lanes = {thread_lane.New(SOURCE), thread_lane.New(SOURCE)}

function background.IsAvailable(library)
	return library.module ~= nil and thread_lane.IsAvailable()
end

local function adopt(job, library, name, config, is_draft, blob, done)
	local started = system.GetTime()

	local function wait()
		if system.GetTime() - started < BUDGET then return end

		tasks.Wait()
		started = system.GetTime()
	end

	local function finish()
		threads.release_blob(blob)

		if not job.is_cancelled then done() end
	end

	local task = tasks.CreateTask(
		function()
			library.Adopt(name, config, blob, is_draft, wait)
		end,
		finish,
		nil,
		function(_, err)
			logf("[procedural] %s was not taken over from the background: %s\n", name, err)
			finish()
		end,
		{defer_start = true}
	)
	-- once in a frame, instead of as often as fits into one of 30 fps
	task:SetEnsureFPS(0)
	task:ReleaseStart()
	task:Start(true)
end

-- calls done() once it is there, or if it cannot be made here, as then Build says what is wrong. Returns what Cancel takes, or
-- nil when there is nothing to do. is_draft is for a model that is changed again soon: it is not written to the disk and only remembered
-- for a while. is_smooth reads one that is on the disk there too, which takes longer until it is seen, but no frame does. is_quick does not wait for those
-- that are not
function background.Build(library, name, config, done, is_draft, is_smooth, is_quick)
	if
		not background.IsAvailable(library) or
		not library.HasAssets(name)
		or
		library.GetLoaded(name, config) or
		not is_smooth and
		library.IsCached(name, config)
	then
		done()
		return
	end

	local input = {
		module = library.module,
		name = name,
		config = config or {},
		version = library.GetVersion(name),
		is_draft = is_draft,
	}
	local has_new_thread = false
	local lane = lanes[is_quick and 2 or 1]
	local job = {lane = lane}

	local function run()
		job.running = lane:Run(input, function(result, err, blob)
			if err then
				logf("[procedural] %s was not made in the background: %s\n", name, err)
			elseif result.is_old then
				if not has_new_thread then
					has_new_thread = true
					lane:Reset()
					run()
					return
				end
			else
				adopt(job, library, name, config, is_draft, blob, done)
				return true
			end

			timer.Delay(0, done)
		end)
	end

	run()
	return job
end

-- makes a model there and nothing else, so that the thread has all it needs for the next one like it. Returns what Cancel takes
function background.Warm(library, name, config, done, is_quick)
	local lane = lanes[is_quick and 2 or 1]
	return {
		lane = lane,
		running = lane:Run({
			module = library.module,
			name = name,
			config = config,
			version = library.GetVersion(name),
			is_draft = true,
		}, function()
			if done then done() end
		end),
	}
end

function background.Cancel(job)
	job.is_cancelled = true
	job.lane:Cancel(job.running)
end

return background
