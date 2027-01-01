local protected_call = import("goluwa/protected_call.lua")
local model_loader = {}
import.loaded["goluwa/render3d/model/loader.lua"] = model_loader
local callback = import("goluwa/callback.lua")
local event = import("goluwa/event.lua")
local resource = import("goluwa/resource.lua")
local utility = import("goluwa/utility.lua")
local load_cache = import("goluwa/load_cache.lua")
local tasks = import("goluwa/tasks.lua")
local vfs = import("goluwa/vfs.lua")
local scene_loading = import("goluwa/render3d/core/scene_loading.lua")
local thread_pool = import("goluwa/thread_pool.lua")
local assets = import("goluwa/assets.lua")
model_loader.model_decoders = model_loader.model_decoders or {}

function model_loader.AddModelDecoder(id, callback, ext)
	model_loader.RemoveModelDecoder(id)

	if ext == false then ext = "" else ext = "." .. id end

	list.insert(model_loader.model_decoders, {id = id, ext = ext, callback = callback})

	list.sort(model_loader.model_decoders, function(a, b)
		return #a.ext > #b.ext
	end)
end

function model_loader.RemoveModelDecoder(id)
	for i, v in ipairs(model_loader.model_decoders) do
		if v.id == id then
			list.remove(model_loader.model_decoders, i)

			list.sort(model_loader.model_decoders, function(a, b)
				return #a.ext > #b.ext
			end)

			return true
		end
	end

	return false
end

function model_loader.FindModelDecoder(path)
	for _, decoder in ipairs(model_loader.model_decoders) do
		if path:ends_with(decoder.ext) or decoder.ext == "" then
			return decoder.callback
		end
	end

	local module = vfs.GetAddonModules("model_decoders")[path:lower():match("%.([^%./]+)$")]

	if module and not import.loaded[module] then
		import(module)
		return model_loader.FindModelDecoder(path)
	end
end

local single_bones = {}

-- the rotation and position of the bone of a model that has only one, as its format's decoder reads them, nil for
-- any other model. Such a model is not skinned, but its bone still has axes
function model_loader.GetSingleBone(path)
	local found = single_bones[path]

	if found == nil then
		local module = vfs.GetAddonModules("model_decoders")[path:lower():match("%.([^%./]+)$")]
		local decoder = module and import(module)
		found = false

		if decoder and decoder.GetSingleBone then
			local ok, rotation, position = pcall(decoder.GetSingleBone, path)

			if ok and rotation then found = {rotation, position} end
		end

		single_bones[path] = found
	end

	if found then return found[1], found[2] end
end

model_loader.model_cache = {}
model_loader.model_loads = load_cache.Create(model_loader.model_cache, 0.004)
local threaded_decoders = {}
local preloaded = {}
local preload_queue = {}
local preload_collision = {}
local preload_head = 1
local preload_in_flight = 0
local PRELOAD_WINDOW = 48

local function run_decoder(decoder, input, size)
	local job = thread_pool.Run(decoder.job, input, size)

	if decoder.Continue then
		job:OnDone(function(job)
			if not job.err then decoder.Continue(input, job.meta) end
		end)
	end

	return job
end

local function pump_preload()
	while preload_in_flight < PRELOAD_WINDOW and preload_head <= #preload_queue do
		local path = preload_queue[preload_head]
		preload_head = preload_head + 1
		local callback = model_loader.FindModelDecoder(path)
		local decoder = threaded_decoders[callback]

		if decoder and not preloaded[path] and not model_loader.model_cache[path] then
			local input, _, kept = decoder.Gather(path, path, preload_collision[path])
			-- never on this thread, however small
			preloaded[path] = {input = kept or input, job = run_decoder(decoder, input, math.huge)}
			preload_in_flight = preload_in_flight + 1
		end
	end
end

-- the models that the entities of a scene load, in the order they are spawned, and a set of those with a body
function model_loader.GetScenePaths(scene_data)
	local paths, collision, seen = {}, {}, {}

	local function add(path)
		if not path or path == "" or seen[path] then return end

		seen[path] = true
		paths[#paths + 1] = path
	end

	for _, record in ipairs(scene_data.entities) do
		local components = record.components

		if components then
			add(components.visual and components.visual.ModelPath)
			local shape_path = components.rigid_body and components.rigid_body.ShapeModelPath

			if shape_path then
				add(shape_path)
				collision[shape_path] = true
			end
		end
	end

	return paths, collision
end

-- Starts the worker jobs of threaded decoders for paths (readable through the vfs) that are about to be loaded, in
-- that order, at most PRELOAD_WINDOW unconsumed at a time. A load that never comes keeps its slot until the next call.
-- collision has the paths whose physics will be needed, for the others it is decoded when something asks for it
function model_loader.Preload(paths, collision)
	preloaded = {}
	preload_in_flight = 0
	preload_queue = paths
	preload_collision = collision or {}
	preload_head = 1
	pump_preload()
end

-- Gather(path, full_path, collision) returns the input of the job, its size, and what Finish gets in place of that input if it is not the
-- same. Finish makes the model of what the job returns. Continue gets that too, as soon as the job is done, to start further jobs
-- that Finish waits for
function model_loader.AddThreadedDecoder(id, decoder, ext)
	local function callback(
		path,
		full_path,
		mesh_callback,
		physics_callback,
		skeleton_callback,
		bounds_callback,
		skins_callback
	)
		local entry = preloaded[path]
		local input, job

		if entry then
			preloaded[path] = nil
			preload_in_flight = preload_in_flight - 1
			input, job = entry.input, entry.job
		else
			local size, kept
			input, size, kept = decoder.Gather(path, full_path)
			job = run_decoder(decoder, input, size)
			input = kept or input
		end

		pump_preload()
		local meta, blob = job:Await()
		return decoder.Finish(
			path,
			full_path,
			input,
			meta,
			blob,
			mesh_callback,
			physics_callback,
			skeleton_callback,
			bounds_callback,
			skins_callback
		)
	end

	threaded_decoders[callback] = decoder
	model_loader.AddModelDecoder(id, callback, ext)
end

local function fail_model_load(loads, path, reason)
	local message = tostring(reason)
	logf("model loader failed for %q: %s\n", path, message)
	loads:Emit(path, "on_fail", message)
	loads:Forget(path)
	return message
end

function model_loader.LoadModel(path, callback, callback2, on_fail, config)
	if scene_loading.at_once and tasks.IsEnabled() then
		return tasks.RunBlocking(model_loader.LoadModel, path, callback, callback2, on_fail, config)
	end

	local loads = model_loader.model_loads
	local key = config and path .. "|" .. table.serialize_sorted(config) or path

	if loads:Join(key, callback, {mesh = callback2, on_fail = on_fail}) then
		return true
	end

	local data = loads:Get(key)

	if data then
		if callback2 then
			for _, entry in ipairs(data) do
				callback2(entry)
			end
		end

		callback(data)
		return true
	end

	event.Call("PreLoad3DModel", path)
	loads:Begin(key, callback, {mesh = callback2, on_fail = on_fail})

	if path:ends_with(".lua") then
		local entry = assets.GetModel(path)

		if not entry then
			fail_model_load(loads, key, "unable to resolve model asset")
			return true
		end

		if entry.error then
			fail_model_load(loads, key, entry.error)
			return true
		end

		local function create()
			local ok, err = protected_call.call(function()
				local out = {}
				local primitives = entry.value.create_primitives(config or {})

				for _, primitive in ipairs(primitives) do
					local ext = {
						mesh = primitive.mesh,
						material = primitive.material,
						position = primitive.position,
						rotation = primitive.rotation,
						scale = primitive.scale,
					}
					loads:Emit(key, "mesh", ext)
					list.insert(out, ext)
				end

				out.physics = primitives.physics
				out.skeleton = primitives.skeleton
				out.cloth = primitives.cloth
				out.weathering = primitives.weathering
				out.planar_card = primitives.planar_card and not primitives.has_planar_card
				loads:Finish(key, out)
			end)

			if not ok then fail_model_load(loads, key, err) end
		end

		if entry.value.prepare then entry.value.prepare(create) else create() end

		return true
	end

	assert(not config, "only lua models take a config")

	resource.Download(path, nil, path:ends_with(".mdl")):Then(function(full_path)
		local out = {}
		local bad_normal_meshes = 0

		local function mesh_callback(mesh, material)
			if mesh.normals_off_faces and mesh.normals_off_faces > 0.5 then
				bad_normal_meshes = bad_normal_meshes + 1
			end

			local ext = {mesh = mesh, material = material}
			loads:Emit(path, "mesh", ext)
			list.insert(out, ext)
		end

		local function physics_callback(physics)
			out.physics = physics
		end

		local function skeleton_callback(skeleton)
			out.skeleton = skeleton
		end

		local function bounds_callback(min, max)
			out.bounds = {min = min, max = max}
		end

		local function skins_callback(skins)
			out.skins = skins
		end

		local decode_callback = model_loader.FindModelDecoder(path)

		if decode_callback then
			local function on_error(task, err)
				fail_model_load(loads, path, err)
			end

			local thread = tasks.CreateTask(nil, nil, nil, on_error)
			thread:SetName(path)

			function thread:OnStart()
				decode_callback(
					path,
					full_path,
					mesh_callback,
					physics_callback,
					skeleton_callback,
					bounds_callback,
					skins_callback
				)

				if bad_normal_meshes > 0 then
					wlog(
						"%s: %d of %d meshes have vertex normals that do not follow their faces",
						path,
						bad_normal_meshes,
						#out
					)
				end

				loads:Finish(path, out)
			end

			local function start()
				utility.PushTimeWarning()
				thread:Start()
				utility.PopTimeWarning("decoding " .. path, 0.5)
			end

			local decoder = threaded_decoders[decode_callback]

			if decoder and decoder.job_reads_files then
				start()
			else
				vfs.Prefetch(full_path, start)
			end
		else
			fail_model_load(loads, path, "unknown format " .. path)
		end
	end):Catch(function(reason)
		fail_model_load(loads, path, reason)
	end)

	return true
end

import.loaded["goluwa/render3d/model/loader.lua"] = model_loader
import("goluwa/render3d/model/decoders/mesh.lua")
return model_loader
