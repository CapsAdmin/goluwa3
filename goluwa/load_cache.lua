local load_cache = {}
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local tasks = import("goluwa/tasks.lua")
local queue = {}
local head = 1
local tail = 0
local budget = 0
local spent = 0

local function run_timed(run)
	local started = system.GetTime()
	run()
	spent = spent + system.GetTime() - started
end

event.AddListener("Update", "load_cache_joiners", function()
	spent = 0

	while head <= tail and spent < budget do
		local run = queue[head]
		queue[head] = nil
		head = head + 1
		run_timed(run)
	end

	if head > tail then
		head = 1
		tail = 0
	end
end)

function load_cache.Create(cache, frame_budget)
	local self = {}

	local function call(run)
		if not frame_budget or not tasks.IsEnabled() then return run() end

		budget = math.max(budget, frame_budget)

		if head > tail and spent < budget then return run_timed(run) end

		tail = tail + 1
		queue[tail] = run
	end

	function self:Join(path, callback, extra)
		local entry = cache[path]

		if not entry or not entry.loading then return end

		list.insert(entry.joiners, {callback = callback, extra = extra})

		for _, emitted in ipairs(entry.emitted) do
			local extra_callback = extra[emitted.key]

			if extra_callback then
				call(function()
					extra_callback(emitted.out)
				end)
			end
		end

		return true
	end

	function self:Begin(path, callback, extra)
		cache[path] = {
			loading = true,
			emitted = {},
			joiners = {{callback = callback, extra = extra}},
		}
	end

	function self:Emit(path, key, out)
		local entry = cache[path]

		if not entry or not entry.loading then return end

		entry.emitted[#entry.emitted + 1] = {key = key, out = out}

		for _, joiner in ipairs(entry.joiners) do
			local extra_callback = joiner.extra[key]

			if extra_callback then
				call(function()
					extra_callback(out)
				end)
			end
		end
	end

	function self:Finish(path, out, ...)
		local entry = cache[path]

		if not entry or not entry.loading then return end

		cache[path] = out
		local args = {...}
		local count = select("#", ...)

		for _, joiner in ipairs(entry.joiners) do
			call(function()
				local ok, err = xpcall(joiner.callback, debug.traceback, out, unpack(args, 1, count))

				if not ok then
					local on_fail = joiner.extra.on_fail

					if not on_fail then error(err, 0) end

					on_fail(err)
				end
			end)
		end
	end

	function self:Get(path)
		local entry = cache[path]
		return entry and not entry.loading and entry or nil
	end

	function self:Forget(path)
		cache[path] = nil
	end

	return self
end

return load_cache
