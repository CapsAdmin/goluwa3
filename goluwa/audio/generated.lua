-- sounds a script synthesizes instead of reading from a file: each is a virtual asset under sound/ (so the asset browser
-- lists and previews it and audio.CreateSource / assets.Load take its path like a file's), made once by make(seed) and kept
-- in a disk cache keyed by its path and the version of the sources that make it, so the next start reads it back
local ffi = require("ffi")
local fs = import("goluwa/filesystem/fs.lua")
local assets = import("goluwa/assets.lua")
local source_version = import("goluwa/source_version.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local generated = {}
generated.CACHE_DIRECTORY = "storage/cache/sounds/"
generated.entries = generated.entries or {}
local float_array = ffi.typeof("float[?]")
-- what Build made, until assets.Load picks it up, so it is not read back from the disk it was just written to
local just_built = {}

local function normalize(path)
	if not path:starts_with("sound/") then path = "sound/" .. path end

	return path
end

local function get_entry(path)
	return assert(generated.entries[normalize(path)], "no generated sound " .. tostring(path))
end

function generated.GetCachePath(path)
	local entry = get_entry(path)
	local relative = entry.path:sub(#"sound/" + 1):gsub("%.[^./]+$", "")
	local directory, stem = relative:match("^(.*/)([^/]+)$")
	directory = generated.CACHE_DIRECTORY .. (directory or "")
	stem = stem or relative
	return directory .. stem .. "_" .. source_version.Get(entry.sources) .. ".f32",
	directory,
	stem
end

function generated.IsCached(path)
	return fs.is_file((generated.GetCachePath(path)))
end

local function wrap(entry, data, frames)
	return {
		data = data,
		samples = frames,
		channels = entry.channels,
		sample_rate = entry.sample_rate,
	}
end

local function read_cache(entry)
	local bytes = fs.read_file((generated.GetCachePath(entry.path)))

	if not bytes or #bytes == 0 then return end

	local values = #bytes / 4
	local data = float_array(values)
	ffi.copy(data, bytes, values * 4)
	return wrap(entry, data, values / entry.channels)
end

-- runs make, which may yield when called from a coroutine, and stores what it made
function generated.Build(path)
	local entry = get_entry(path)
	local data, frames = entry.make(entry.seed)
	local file, directory, stem = generated.GetCachePath(entry.path)
	assert(fs.create_directory_recursive(directory))

	for _, name in ipairs(fs.get_files(directory) or {}) do
		if
			name:sub(1, #stem + 1) == stem .. "_" and
			name:sub(#stem + 2):match("^%-?%d+%.f32$")
		then
			fs.remove_file(directory .. name)
		end
	end

	assert(fs.write_file(file, ffi.string(data, frames * entry.channels * 4)))
	local result = wrap(entry, data, frames)
	just_built[entry.path] = result
	return result
end

function generated.Load(path)
	local entry = get_entry(path)
	local result = just_built[entry.path] or read_cache(entry) or generated.Build(entry.path)
	just_built[entry.path] = nil
	return result
end

-- the file a function was written in, for sources when make calls into another file
function generated.SourceOf(fn)
	return import.SourceToPath(debug.getinfo(fn, "S").source) or nil
end

-- path: under sound/, e.g. "sound/generated/surf/crash_1.lua"; make(seed) returns mono or interleaved float samples and
-- the frame count. sources are what the cache version follows, the calling file by default.
function generated.Register(path, config)
	path = normalize(path)
	assert(type(config.make) == "function", "generated sound needs make(seed)")
	local replaced = generated.entries[path] ~= nil
	generated.entries[path] = {
		path = path,
		make = config.make,
		seed = config.seed or 0,
		sample_rate = config.sample_rate or 44100,
		channels = config.channels or 1,
		sources = config.sources or {source_version.GetCaller(2) or nil},
	}
	assets.Uncache(path, {category = "sounds"})
	assets.RegisterVirtualAsset(
		path,
		{
			category = "sounds",
			kind = "lua",
			load = function()
				return generated.Load(path)
			end,
		}
	)

	-- registered again (a hot reload of the script that makes it): whoever holds sources of the old samples drops them
	if replaced then
		just_built[path] = nil
		event.Call("GeneratedSoundChanged", path)
	end

	return path
end

function generated.Unregister(path)
	path = normalize(path)
	assets.Uncache(path, {category = "sounds"})
	assets.UnregisterVirtualAsset(path)
	generated.entries[path] = nil
	just_built[path] = nil
	event.Call("GeneratedSoundChanged", path)
end

do
	-- seconds of every frame that go to making queued sounds
	local BUDGET = 0.003
	local TICKS = 2048
	local queue = {}
	local running
	local deadline = math.huge
	local work = 0

	-- a make that runs in the queue calls this in its loops, which gives the frame back when it has had its share
	function generated.Tick()
		work = work + 1

		if work >= TICKS then
			work = 0

			if system.GetTime() > deadline then coroutine.yield() end
		end
	end

	local function update()
		if not running then
			local job = table.remove(queue, 1)

			if not job then return event.destroy_tag end

			if generated.IsCached(job.path) then
				job.on_ready(job.path)
				return
			end

			running = {
				job = job,
				co = coroutine.create(function()
					generated.Build(job.path)
				end),
			}
		end

		deadline = system.GetTime() + BUDGET
		local ok, err = coroutine.resume(running.co)
		deadline = math.huge

		if not ok then
			running = nil
			error(err, 0)
		end

		if coroutine.status(running.co) == "dead" then
			running.job.on_ready(running.job.path)
			running = nil
		end
	end

	-- on_ready(path) runs once the sound is in the cache: at once in the next frame when it already is, else after it was
	-- made over as many frames as it takes
	function generated.Queue(path, on_ready)
		queue[#queue + 1] = {path = path, on_ready = on_ready}
		event.AddListener("Update", "generated_sounds", update)
	end
end

function generated.IsGenerated(path)
	return generated.entries[normalize(path)] ~= nil
end

-- the samples, from memory, the disk cache or made now
function generated.Get(path)
	return assets.Load(normalize(path), {category = "sounds"})
end

return generated
