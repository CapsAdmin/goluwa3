local fs = import("goluwa/filesystem/fs.lua")
local codec = import("goluwa/codec.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local pipeline_manifest = {}
pipeline_manifest.entries = pipeline_manifest.entries or {}
pipeline_manifest.session = pipeline_manifest.session or {}
local path
local dirty = false
local encoded = {}

local function set_dirty(name)
	encoded[name] = nil
	dirty = true
end

local function get_entry(name)
	local entry = pipeline_manifest.entries[name]

	if not entry then
		entry = {name = name}
		pipeline_manifest.entries[name] = entry
	end

	return entry
end

function pipeline_manifest.Load(file_path)
	path = file_path
	local data = fs.read_file(path)
	pipeline_manifest.entries = data and codec.Decode("luadata", data) or {}
	pipeline_manifest.session = {}
	encoded = {}
	dirty = false
end

-- encoding thousands of entries takes longer than a frame, so it can be done a bit at a time before Save; returns
-- true when nothing is left to encode
function pipeline_manifest.Encode(seconds)
	if not dirty then return true end

	local stop = system.GetTime() + seconds

	for name, entry in pairs(pipeline_manifest.entries) do
		if not encoded[name] then
			encoded[name] = codec.Encode("luadata", {[name] = entry})

			if system.GetTime() > stop then return false end
		end
	end

	return true
end

function pipeline_manifest.Save()
	if not dirty or not path then return end

	pipeline_manifest.Encode(math.huge)
	dirty = false
	local lines = {}

	for _, text in pairs(encoded) do
		lines[#lines + 1] = text
	end

	local data = table.concat(lines, "\n")

	if jit.os == "Windows" then
		assert(fs.write_file(path, data))
		return
	end

	local temp_path = path .. "." .. tostring(system.GetTimeNS()):strip_suffix("ULL") .. ".tmp"
	assert(fs.write_file(temp_path, data))
	assert(os.rename(temp_path, path))
end

function pipeline_manifest.Record(kind, name, shaders, milliseconds)
	local entry = get_entry(name)

	if
		not entry.shaders or
		table.concat(entry.shaders, " ") ~= table.concat(shaders, " ")
	then
		entry.shaders = shaders
		entry.cold_milliseconds = nil
	end

	entry.kind = kind
	entry.last_seen = os.time()
	entry.last_milliseconds = milliseconds
	entry.cold_milliseconds = math.max(entry.cold_milliseconds or 0, milliseconds)
	pipeline_manifest.session[name] = true
	set_dirty(name)
end

function pipeline_manifest.SetRecipe(name, recipe)
	get_entry(name).recipe = recipe
	set_dirty(name)
end

function pipeline_manifest.Remove(name)
	pipeline_manifest.entries[name] = nil
	set_dirty(name)
end

function pipeline_manifest.IsCompiledThisSession(name)
	return pipeline_manifest.session[name] == true
end

function pipeline_manifest.HasShadersOnDisk(entry)
	if not entry.shaders then return false end

	for _, shader_path in ipairs(entry.shaders) do
		if not fs.is_file(shader_path) then return false end
	end

	return true
end

event.AddListener("PipelineCompiled", "pipeline_manifest", function(job)
	if job.meta and job.pipeline_name then
		pipeline_manifest.Record(job.pipeline_kind, job.pipeline_name, job.pipeline_shaders, job.meta)
	end
end)

return pipeline_manifest
