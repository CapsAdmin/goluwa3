local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local list = import("goluwa/list.lua")
local surface_rebuild = {}
-- the passes whose shaders contain generated surface code (overlays)
local PASS_PATHS = {"goluwa/render3d/gbuffer/pass.lua", "goluwa/render3d/translucent/pass.lua"}
local state = {active = 0}

local function on_rebuild_done(err)
	state.active = state.active - 1

	if err then event.Call("SurfaceRebuildFailed", tostring(err)) end
end

local function rebuild_pipelines()
	local render3d = import("goluwa/render3d/render3d.lua")
	local passes = {}

	for i, path in ipairs(PASS_PATHS) do
		import.loaded[path] = nil
		passes[i] = import(path)
	end

	for bundle in pairs(render3d.bundles) do
		local names = {}

		for _, pass in ipairs(passes) do
			for _, config in ipairs(list.flatten(pass:GetPipelines())) do
				if bundle.pipelines[config.Name] then names[#names + 1] = config.Name end
			end
		end

		for name in pairs(bundle.variants) do
			names[#names + 1] = name
		end

		if names[1] then
			state.active = state.active + 1
			local ok, err = pcall(render3d.RebuildPipelinesAsync, bundle, names, on_rebuild_done)

			if not ok then
				state.active = state.active - 1
				event.Call("SurfaceRebuildFailed", tostring(err))
			end
		end
	end
end

event.AddListener("Update", "surface_rebuild", function()
	if state.at and system.GetTime() >= state.at and state.active == 0 then
		state.at = nil
		event.Call("SurfaceRebuildStarted")
		rebuild_pipelines()
	end
end)

-- rebuilds every pipeline with generated surface code after a delay, so several changes share one rebuild
function surface_rebuild.Request(delay)
	state.at = system.GetTime() + delay
end

function surface_rebuild.IsRebuilding()
	return state.at ~= nil or state.active > 0
end

return surface_rebuild
