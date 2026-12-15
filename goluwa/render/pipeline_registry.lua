local event = import("goluwa/event.lua")
local readiness = import("goluwa/readiness.lua")
local system = import("goluwa/system.lua")
local pipeline_manifest = import("goluwa/render/pipeline_manifest.lua")
local pipeline_registry = {}
pipeline_registry.entries = pipeline_registry.entries or {}
pipeline_registry.status = pipeline_registry.status or {}
pipeline_registry.recipe_kinds = pipeline_registry.recipe_kinds or {}
pipeline_registry.progress = pipeline_registry.progress or {total = 0, done = 0, failed = 0}
local queue = {}
local building = {}
local FRAME_BUDGET = 0.008
local Entry = {}
Entry.__index = Entry

local function for_each_pipeline(result, callback, ...)
	if result.IsValid then
		callback(result, ...)
	else
		for _, pipeline in pairs(result) do
			callback(pipeline, ...)
		end
	end
end

local function tag(pipeline, entry_name)
	pipeline_manifest.SetRecipe(pipeline.config.Name, {kind = "registry", entry = entry_name})
end

function Entry:Create()
	local result = self.create()
	for_each_pipeline(result, tag, self.name)
	return result
end

function pipeline_registry.Register(config)
	local entry = setmetatable({name = config.Name, group = config.Group, create = config.Create}, Entry)
	pipeline_registry.entries[entry.name] = entry
	return entry
end

function pipeline_registry.RegisterRecipeKind(kind, resolve)
	pipeline_registry.recipe_kinds[kind] = resolve
end

pipeline_registry.RegisterRecipeKind("registry", function(recipe)
	local entry = pipeline_registry.entries[recipe.entry]

	if entry then return function()
		return entry:Create()
	end, true end
end)

function pipeline_registry.GetCreate(name)
	local entry = pipeline_registry.entries[name]

	if entry then return function()
		return entry:Create()
	end, true end

	local record = pipeline_manifest.entries[name]
	local recipe = record and record.recipe
	local resolve = recipe and pipeline_registry.recipe_kinds[recipe.kind]

	if resolve then return resolve(recipe) end
end

function pipeline_registry.IsBusy(name)
	local status = pipeline_registry.status[name]
	return status == "queued" or status == "building"
end

function pipeline_registry.Compile(name)
	if pipeline_registry.IsBusy(name) then return end

	local create, discard = pipeline_registry.GetCreate(name)
	assert(create, "nothing knows how to build pipeline " .. name)

	if not queue[1] and not building[1] then
		pipeline_registry.progress = {total = 0, done = 0, failed = 0}
	end

	queue[#queue + 1] = {name = name, create = create, discard = discard}
	pipeline_registry.status[name] = "queued"
	pipeline_registry.progress.total = pipeline_registry.progress.total + 1
end

function pipeline_registry.IsCompiling()
	return queue[1] ~= nil or building[1] ~= nil
end

readiness.AddSource("pipelines compiling", pipeline_registry.IsCompiling)

local function fail(item, err)
	pipeline_registry.status[item.name] = "failed: " .. tostring(err)
	pipeline_registry.progress.failed = pipeline_registry.progress.failed + 1
	logf("[pipeline] could not build %s: %s\n", item.name, tostring(err))
end

local function check_job(pipeline, item)
	local internal = pipeline.pipeline and pipeline.pipeline.pipeline

	if not internal then return end

	local err = internal:GetError()

	if err then
		item.err = err
	elseif not internal:IsReady() then
		item.waiting = true
	end
end

local function remove_pipeline(pipeline)
	pipeline:Remove()
end

event.AddListener("Update", "pipeline_registry", function()
	if not queue[1] and not building[1] then return end

	local start = system.GetTime()

	while queue[1] and system.GetTime() - start < FRAME_BUDGET do
		local item = table.remove(queue, 1)
		local ok, result = xpcall(item.create, debug.traceback)

		if ok then
			item.result = result
			building[#building + 1] = item
			pipeline_registry.status[item.name] = "building"
		else
			fail(item, result)
		end
	end

	for i = #building, 1, -1 do
		local item = building[i]
		item.waiting = false
		item.err = nil
		for_each_pipeline(item.result, check_job, item)

		if not item.waiting then
			table.remove(building, i)

			if item.err then
				fail(item, item.err)
			else
				pipeline_registry.status[item.name] = nil
				pipeline_registry.progress.done = pipeline_registry.progress.done + 1
			end

			if item.discard then for_each_pipeline(item.result, remove_pipeline) end
		end
	end
end)

return pipeline_registry
