local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Rect = import("goluwa/structs/rect.lua")
local react = import("goluwa/render2d/ui/react.lua")
local ui = import("goluwa/render2d/ui/react_ui.lua")
local Breadcrumb = react.Element(import("goluwa/render2d/ui/widgets/breadcrumb.lua"))
local Panel = import("goluwa/render2d/ui/panel.lua")
local MenuItem = import("goluwa/render2d/ui/elements/context_menu_item.lua")
local input = import("goluwa/input.lua")
local system = import("goluwa/system.lua")
local timer = import("goluwa/timer.lua")
local easing = import("goluwa/math/easing.lua")
local View = import("goluwa/render3d/core/view.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local surface_overlays = import("goluwa/render3d/surfaces/overlays.lua")
local vfx = import("goluwa/render3d/vfx/vfx.lua")
local surface_overlay_preview = import("goluwa/render3d/tools/surface_overlay_preview.lua")
local MouseInput = import("goluwa/render2d/ui/components/mouse_input.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local Canvas = import("lua/editor_kit.lua").Canvas
local view_camera = import("lua/view_camera.lua")
local data_items = import("lua/data_items.lua")
local data_schema = import("lua/data_schema.lua")
local editor_document = import("lua/editor_document.lua")
local document_editor = import("lua/document_editor.lua")
local name_prompt = import("lua/name_prompt.lua")
local Gizmo = import("lua/gizmo.lua")
local npcs = import("lua/npcs.lua")
local sounds = import("lua/sounds.lua")
local emitters = import("lua/emitters.lua")
local emitter_data = import("goluwa/render3d/vfx/emitter_data.lua")
local pcf = import("lua/pcf.lua")
local steam = import("goluwa/steam/steam.lua")
local grenade_effects = import("lua/grenade_effects.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local status_effects = import("lua/jrpg/status_effects.lua")
local effects = import("lua/jrpg/effects.lua")
local effects_schema = import("lua/jrpg/effects_schema.lua")
local clip_edit = import("lua/jrpg/clip_edit.lua")
local particle_shader_library = import("lua/particle_shader_library.lua")
local effects_stage = import("lua/jrpg/effects_stage.lua")
local effects_editor = {}
local LEFT_WIDTH = 440
-- the controls below the timeline, its ruler and one of its rows
local TIMELINE_CHROME = 34 + 6 * 2
local TIMELINE_RULER = 22
local TIMELINE_ROW = 22
local SPEEDS = {"1", "0.5", "0.25", "0.1", "0.05"}
local PREVIEW_CLIP = "effects_editor_preview"
local UP = Vec3(0, 1, 0)
local GIZMO_MODES = {"move", "rotate", "combined"}
local RESTART_DELAY = 0.25
local PREVIEW_WIDTH = 420
local CATEGORY_WIDTH = 150
local LIST_COLUMNS = {{Key = "Text", Text = "", Grow = true, MinWidth = 100}}
effects_editor.Documents = {}
effects_editor.LastCategory = "damage types"
effects_editor.LastName = "fire"
effects_editor.OverlayPreviewShape = "sphere"
effects_editor.TexturePreviewView = "color"
effects_editor.LastStage = "player"
effects_editor.LastNpc = effects_stage.DefaultNpc
effects_editor.CategoryNames = {
	"damage types",
	"status effects",
	"clips",
	"overlays",
	"vfx textures",
	"particle shaders",
	"gpu emitters",
	"source particles",
	"grenade puffs",
	"scripts",
}

local OVERLAY_WINDOW_HEADER = 70
local TEXTURE_WINDOW_SIZE = 360
local TEXTURE_CHECKER_TILES = 16
local CLIP_DEFAULT_PARAMS = {size = 0.3, fade = 1, flicker = 1, lens_scale = 1, trail_radius = 0.03}

local REF_CATEGORIES = {
	status = "status effects",
	damage = "damage types",
	overlay = "overlays",
	script = "scripts",
	particle_shader = "particle shaders",
	emitter = "gpu emitters",
	texture = "vfx textures",
	flipbook = "vfx textures",
	sprite = "vfx textures",
}
effects_editor.Categories = {
	["damage types"] = {
		Schema = effects_schema.Schemas["damage types"],
		GetSchema = effects_schema.WithShaderParams,
		GetNames = effects_schema.Refs.damage,
		GetSource = |name|->damage_types.Files.Source[name],
		Update = |name, data|-> do
			damage_types.Update(name, data)
			effects.ResetType(name)
		end,
		ReadFile = |name|->damage_types.Files:TryRead(name),
		Save = damage_types.Save,
		Play = |stage, name|-> do
			effects.ShowImpact(stage.Chest, stage.Normal, name, 1.2, false, stage.Normal, 40)
			effects.ShowHitOverlay(stage.Target, name)
		end,
	},
	["status effects"] = {
		Schema = effects_schema.Schemas["status effects"],
		GetNames = effects_schema.Refs.status,
		GetSource = |name|->status_effects.Files.Source[name],
		GetSchema = effects_schema.WithShaderParams,
		Update = status_effects.Update,
		ReadFile = |name|->status_effects.Files:TryRead(name),
		Save = status_effects.Save,
		Play = |stage, name|-> do
			status_effects.Set(stage.Target, name, 0.8)

			return function()
				status_effects.Clear(stage.Target)
			end
		end,
	},
	clips = {
		Schema = effects_schema.Schemas.clips,
		Duration = |data|->data.Duration or 2,
		GetNames = ||->effects.ClipNames,
		GetSource = |name|->effects.ClipFiles.Source[name],
		Update = effects.UpdateClip,
		ReadFile = |name|->effects.ClipFiles:TryRead(name),
		Save = effects.SaveClip,
		Play = |stage, name, session|-> do
			local preview = session.Data.Preview
			local params = {
				position = stage.Chest:Copy(),
				normal = stage.Normal:Copy(),
				color = Color(1, 0.6, 0.2, 1),
				duration = session.Data.Duration or preview and preview.Duration or 2,
			}

			if preview and preview.Params then
				table.merge(params, effects_stage.ResolveParams(stage, preview.Params))
			else
				table.merge(params, CLIP_DEFAULT_PARAMS)
			end

			local mixed = effects_editor.GetMixedClip(session)

			if mixed then clips.Define(PREVIEW_CLIP, mixed) end

			local clip = effects_stage.PlayClip(
				stage,
				mixed and PREVIEW_CLIP or "jrpg_" .. name,
				params,
				preview and preview.Drive,
				preview and preview.Release
			)

			return function()
				clip:Stop()
			end
		end,
	},
	overlays = {
		Schema = effects_schema.Schemas.overlays,
		GetNames = ||->surface_overlays.GetKindNames(),
		GetSource = |name|->surface_overlays.Files.Source[name],
		Update = surface_overlays.UpdateKind,
		ReadFile = |name|->surface_overlays.Files:TryRead(name),
		Save = surface_overlays.SaveKind,
		Duplicate = surface_overlays.CreateKind,
		GetNewName = surface_overlays.GetNewName,
		Lasting = true,
		Play = |stage, name, session|-> do
			local handles = effects.PlayOverlay(stage.Target, name, {Duration = 0})
			session.OverlayHandles = handles

			return function()
				for _, handle in ipairs(handles) do
					handle:Remove(0)
				end

				session.OverlayHandles = nil
			end
		end,
	},
	["vfx textures"] = {
		Texture = true,
		Schema = effects_schema.Schemas["vfx textures"],
		GetNames = ||->vfx.GetFileNames(),
		GetSource = |name|->vfx.Files.Source[name],
		Update = vfx.UpdateFile,
		ReadFile = |name|->vfx.Files:TryRead(name),
		Save = vfx.SaveFile,
		Duplicate = vfx.CreateFile,
		GetNewName = vfx.GetNewFileName,
	},
	["particle shaders"] = {
		Schema = effects_schema.Schemas["particle shaders"],
		Duration = ||->5,
		GetNames = ||->particle_shader_library.Names,
		GetSource = |name|->particle_shader_library.Files.Source[name],
		Update = particle_shader_library.Update,
		ReadFile = |name|->particle_shader_library.Files:TryRead(name),
		Save = particle_shader_library.Save,
		Duplicate = particle_shader_library.Create,
		GetNewName = particle_shader_library.GetNewName,
		Play = |stage, name, session|-> do
			local emitter = effects.PlayParticleShader(stage.Chest, name, session.Data.Preview)

			return function()
				if emitter:IsValid() then effects.vfx.StopEmitter(emitter, 1) end
			end
		end,
	},
	["gpu emitters"] = {
		Schema = effects_schema.Schemas["gpu emitters"],
		GetSchema = effects_schema.WithEmitterShaderParams,
		TestInputs = true,
		Duration = ||->3,
		GetNames = ||->emitters.Names,
		GetSource = |name|->emitters.Files.Source[name],
		Update = emitters.Update,
		ReadFile = |name|->emitters.Files:TryRead(name),
		Save = emitters.Save,
		Duplicate = emitters.Create,
		GetNewName = emitters.GetNewName,
		Play = |stage, name, session|-> do
			effects_stage.PlayEmitter(
				stage,
				name,
				session.Inputs,
				session.Count,
				session.Data.Preview and session.Data.Preview.Drive
			)
		end,
	},
	["source particles"] = {
		Schema = effects_schema.Schemas["gpu emitters"],
		GetSchema = effects_schema.WithEmitterShaderParams,
		TestInputs = true,
		Duration = ||->3,
		Prepare = ||-> do
			if #pcf.GetNames() == 0 then effects_editor.MountSourceContent() end
		end,
		GetNames = ||->effects_editor.GetSourceParticleNames(),
		GetSource = |name|->effects_editor.GetSourceParticle(name),
		GetNotes = |name|-> do
			local system = pcf.GetSystem(name)

			if not system then return "" end

			local _, notes = pcf.Convert(system)
			return pcf.DescribeNotes(system, notes)
		end,
		Update = |name, data|-> do
			local key = "source " .. name
			emitters.Files:Remember(key, data)
			emitter_data.Set(key, data)
		end,
		ReadFile = |name|-> do
			local system = pcf.GetSystem(name)
			return system and (pcf.Convert(system)) or {MaxParticles = 1}
		end,
		Save = |name|-> do
			local saved = name:lower():gsub("[^%w]+", "_")
			emitters.Update(saved, table.copy(emitters.Files.Source["source " .. name]))
			return emitters.Save(saved)
		end,
		Play = |stage, name, session|->effects_editor.PlaySourceParticle(stage, name, session),
	},
	["grenade puffs"] = {
		Schema = effects_schema.Schemas["grenade puffs"],
		Duration = ||->6,
		GetNames = ||->{"grenade_puffs"},
		GetSource = ||->grenade_effects.PuffFiles.Source.grenade_puffs,
		Update = |name, data|->grenade_effects.UpdatePuffs(data),
		ReadFile = |name|->grenade_effects.PuffFiles:TryRead(name),
		Save = grenade_effects.SavePuffs,
		Play = |stage|-> do
			grenade_effects.Explode(stage.Ground, UP, 3)
		end,
	},
	scripts = {
		ReadOnly = true,
		Schema = {Refs = effects_schema.Refs, Fields = {}},
		GetNames = effects_schema.Refs.script,
		GetSource = |name|-> do
			local script = clips.Scripts[name]
			local functions, used_by = {}, {}

			for key in pairs(script) do
				functions[#functions + 1] = key
			end

			table.sort(functions)

			for _, clip_name in ipairs(effects.ClipNames) do
				if effects_editor.UsesScript(effects.ClipFiles.Source[clip_name], name) then
					used_by[#used_by + 1] = clip_name
				end
			end

			return {functions = functions, used_by = used_by}
		end,
	},
}

function effects_editor.GetSourceParticleNames()
	local names = pcf.GetNames()
	return #names > 0 and names or {"no pcf files, run mount gmod"}
end

function effects_editor.GetSourceParticle(name)
	local system = pcf.GetSystem(name)

	if not system then return {MaxParticles = 1} end

	local key = "source " .. name

	if emitters.Files.Source[key] then return emitters.Files.Source[key] end

	local data = pcf.Convert(system)
	emitters.Files:Remember(key, data)
	emitter_data.Set(key, data)
	return emitters.Files.Source[key]
end

function effects_editor.MountSourceContent()
	for _, game in ipairs{"gmod", "hl2"} do
		pcall(steam.MountSourceGame, game)
	end

	pcf.Clear()
end

function effects_editor.ListSourceParticles(text)
	if #pcf.GetNames() == 0 then
		effects_editor.MountSourceContent()
	end

	local found = {}

	for _, name in ipairs(pcf.GetNames()) do
		if not text or name:lower():find(text:lower(), 1, true) then found[#found + 1] = name end
	end

	return found
end

function effects_editor.PlaySourceParticle(stage, name, session)
	local entries, seen = {}, {}

	local function collect(system_name, delay, depth)
		if seen[system_name] or depth > 4 then return end

		seen[system_name] = true
		entries[#entries + 1] = {name = system_name, delay = delay}

		for _, child in ipairs(pcf.GetChildren(system_name)) do
			collect(child.name, delay + child.delay, depth + 1)
		end
	end

	collect(name, 0, 0)
	local stoppers = {}
	local stopped = false

	for _, entry in ipairs(entries) do
		if entry.name ~= name then effects_editor.GetSourceParticle(entry.name) end

		local function start()
			if not stopped then
				stoppers[#stoppers + 1] = effects_stage.PlayContinuousEmitter(stage, "source " .. entry.name, session.Inputs)
			end
		end

		if entry.delay > 0 then timer.Delay(entry.delay, start) else start() end
	end

	return function()
		stopped = true

		for _, stopper in ipairs(stoppers) do
			stopper()
		end
	end
end

function effects_editor.SelectSourceParticle(text)
	if #pcf.GetNames() == 0 then
		effects_editor.MountSourceContent()
	end

	local name = pcf.Find(text)

	if not name then return nil, "no source particle matches " .. text end

	effects_editor.LastCategory, effects_editor.LastName = "source particles", name
	return name
end

function effects_editor.UsesScript(value, name)
	if value == name then return true end

	if type(value) == "table" then
		for _, child in pairs(value) do
			if effects_editor.UsesScript(child, name) then return true end
		end
	end

	return false
end

function effects_editor.GetProblems(session)
	local category = effects_editor.Categories[session.Category]

	if category.ReadOnly then return {} end

	return data_schema.Check(
		category.GetSchema and category.GetSchema(category.Schema, session.Data, session.Name) or category.Schema,
		session.Data
	)
end

function effects_editor.Prepare(category_name)
	local category = effects_editor.Categories[category_name]

	if category.Prepare then category.Prepare() end
end

local function get_key(category_name, name)
	return category_name .. "/" .. name
end

local function read_file(category_name, name)
	local category = effects_editor.Categories[category_name]
	local ok, data = pcall(category.ReadFile or category.GetSource, name)

	if not ok or not data then return end

	data = table.copy(data)
	data_items.StripDefaults(data, category.Schema)
	return data
end

function effects_editor.GetDocument(category_name, name)
	local category = effects_editor.Categories[category_name]
	local source = category.GetSource(name)
	return editor_document.Open(
		effects_editor.Documents,
		get_key(category_name, name),
		source,
		||-> do
			local data = table.copy(source)
			data_items.StripDefaults(data, category.Schema)
			return editor_document.New(data, read_file(category_name, name))
		end
	)
end

function effects_editor.IsDirty(category_name, name)
	local document = effects_editor.Documents[get_key(category_name, name)]
	return document ~= nil and document:IsDirty()
end

-- {{Category, Name}, ...} of everything that was changed and not saved
function effects_editor.GetDirty()
	local dirty = {}

	for _, category_name in ipairs(effects_editor.CategoryNames) do
		for _, name in ipairs(effects_editor.Categories[category_name].GetNames()) do
			if effects_editor.IsDirty(category_name, name) then
				dirty[#dirty + 1] = {Category = category_name, Name = name}
			end
		end
	end

	return dirty
end

-- what of a clip is played here: its layers and events that are soloed, or else those that are not muted. Never saved
local MIX_LISTS = {"Events", "Layers"}

local function get_mix(document)
	document.Mix = document.Mix or {Solo = {}, Mute = {}}
	return document.Mix
end

-- the entries of a clip are other tables after undo
local function move_mix(document, from, to)
	local old = get_mix(document)
	document.Mix = nil
	local new = get_mix(document)

	for _, list_name in ipairs(MIX_LISTS) do
		for i, entry in ipairs(from[list_name] or {}) do
			local other = to[list_name] and to[list_name][i]

			if other then
				new.Solo[other] = old.Solo[entry]
				new.Mute[other] = old.Mute[entry]
			end
		end
	end
end

local function is_played(mix, solo, entry)
	if solo then return mix.Solo[entry] == true end

	return not mix.Mute[entry]
end

-- how many of the parts of the clip are played and how many there are
function effects_editor.CountPlayed(session)
	if session.Category ~= "clips" then return 0, 0 end

	local mix = get_mix(session.Document)
	local solo, played, count = false, 0, 0

	for _, list_name in ipairs(MIX_LISTS) do
		for _, entry in ipairs(session.Data[list_name] or {}) do
			solo = solo or mix.Solo[entry] == true
		end
	end

	for _, list_name in ipairs(MIX_LISTS) do
		for _, entry in ipairs(session.Data[list_name] or {}) do
			count = count + 1

			if is_played(mix, solo, entry) then played = played + 1 end
		end
	end

	return played, count, solo
end

-- a copy without what is not played, nil when all of it is
function effects_editor.GetMixedClip(session)
	local played, count, solo = effects_editor.CountPlayed(session)

	if played == count then return end

	local mix = get_mix(session.Document)
	local data = table.copy(session.Data)

	for _, list_name in ipairs(MIX_LISTS) do
		if data[list_name] then
			local kept = {}

			for i, entry in ipairs(session.Data[list_name]) do
				if is_played(mix, solo, entry) then
					kept[#kept + 1] = data[list_name][i]
				end
			end

			data[list_name] = kept
		end
	end

	return data
end

local function mix_changed(session)
	session.SelectId = session.SelectId + 1
	session.MixChanged = true
	effects_editor.QueueRestart(session)
end

-- kind is Solo or Mute
function effects_editor.ToggleMix(session, kind, entry)
	local set = get_mix(session.Document)[kind]
	set[entry] = not set[entry] or nil
	mix_changed(session)
end

function effects_editor.ClearMix(session)
	session.Document.Mix = nil
	mix_changed(session)
end

function effects_editor.SetSpeed(session, speed)
	session.Speed = speed
	system.SetTimeScale(speed)
end

function effects_editor.Load(session, category_name, name)
	local category = effects_editor.Categories[category_name]
	session.Category = category_name
	session.Name = name or category.GetNames()[1]
	session.Trail = {}
	local document = effects_editor.GetDocument(category_name, session.Name)
	session.Document = document
	session.Data = document.Data

	document.OnRestore = function(data)
		move_mix(document, session.Data, data)
		session.Data = data
		session.Selection = nil
		session.LoadId = session.LoadId + 1

		if effects_editor.Apply(session) then effects_editor.QueueRestart(session) end
	end

	session.Inputs = {}
	session.Status = ""
	session.Notes = category.GetNotes and category.GetNotes(session.Name) or ""
	session.Selection = nil
	session.LoadId = session.LoadId + 1
	session.Problems = effects_editor.GetProblems(session)
	effects_editor.LastCategory, effects_editor.LastName = session.Category, session.Name
	local count = session.Data.Preview and session.Data.Preview.Count

	-- only this effect is played with its count, the one that was set before comes back after it
	if count then
		session.OwnCount = session.OwnCount or session.Count
		session.Count = count
	elseif session.OwnCount then
		session.Count, session.OwnCount = session.OwnCount, nil
	end
end

function effects_editor.Open(session, category_name, name)
	local trail = session.Trail
	trail[#trail + 1] = {Category = session.Category, Name = session.Name}
	effects_editor.Load(session, category_name, name)
	session.Trail = trail
end

function effects_editor.Back(session, index)
	local entry = session.Trail[index]
	local trail = {table.unpack(session.Trail, 1, index - 1)}
	effects_editor.Load(session, entry.Category, entry.Name)
	session.Trail = trail
end

function effects_editor.GetTrailLabels(session)
	if not session.Trail[1] then return {} end

	local entries = {table.unpack(session.Trail)}
	entries[#entries + 1] = {Category = session.Category, Name = session.Name}
	local labels = {}
	local counts = {}

	for _, entry in ipairs(entries) do
		counts[entry.Name] = (counts[entry.Name] or 0) + 1
	end

	for i, entry in ipairs(entries) do
		labels[i] = counts[entry.Name] > 1 and entry.Name .. " (" .. entry.Category .. ")" or entry.Name
	end

	return labels
end

function effects_editor.Apply(session)
	local category = effects_editor.Categories[session.Category]

	if category.ReadOnly then return false end

	data_items.StripDefaults(session.Data, category.Schema)
	local ok, err = pcall(category.Update, session.Name, table.copy(session.Data))
	session.Document.Applied = category.GetSource(session.Name)
	session.Status = ok and "" or document_editor.ErrorText(err)
	session.Problems = effects_editor.GetProblems(session)
	return ok
end

function effects_editor.Commit(session, force)
	data_items.StripDefaults(session.Data, effects_editor.Categories[session.Category].Schema)
	session.Document:Commit(force)

	if effects_editor.Apply(session) then effects_editor.QueueRestart(session) end
end

function effects_editor.Step(session, redo)
	session.Document:Step(redo)
end

function effects_editor.Save(session)
	local category = effects_editor.Categories[session.Category]

	if not category.Save or not effects_editor.Apply(session) then return false end

	session.Document:Commit()
	local ok, result = pcall(category.Save, session.Name)

	if not ok then
		session.Status = document_editor.ErrorText(result)
		return false
	end

	session.Document:MarkSaved()
	session.Status = "saved " .. result
	return true
end

function effects_editor.SaveAll(session)
	local count, failed = 0, {}

	for _, entry in ipairs(effects_editor.GetDirty()) do
		local category = effects_editor.Categories[entry.Category]
		local document = effects_editor.Documents[get_key(entry.Category, entry.Name)]
		local ok = pcall(category.Update, entry.Name, table.copy(document.Data))
		document.Applied = category.GetSource(entry.Name)

		if ok and pcall(category.Save, entry.Name) then
			document:Commit()
			document:MarkSaved()
			count = count + 1
		else
			failed[#failed + 1] = entry.Name
		end
	end

	session.Status = failed[1] and
		"has errors and was not saved: " .. table.concat(failed, ", ") or
		"saved " .. count .. (count == 1 and " file" or " files")
	return not failed[1]
end

function effects_editor.CanRevert(session)
	return session.Document.Saved ~= nil and session.Document:IsDirty()
end

-- can be undone
function effects_editor.Revert(session)
	local saved = read_file(session.Category, session.Name)

	if not saved then return false end

	session.Document:SetSaved(saved)
	move_mix(session.Document, session.Data, saved)
	session.Data = saved
	session.Document:Adopt(saved, "revert to file")
	session.Selection = nil
	session.LoadId = session.LoadId + 1

	if effects_editor.Apply(session) then effects_editor.QueueRestart(session) end

	return true
end

function effects_editor.Duplicate(session, name)
	local category = effects_editor.Categories[session.Category]
	category.Duplicate(name, session.Name)
	effects_editor.Load(session, session.Category, name)
end

function effects_editor.GetNameError(category_name, name)
	if not name:find("^[%a_][%w_]*$") then
		return "only letters, digits and underscores"
	end

	if table.has_value(effects_editor.Categories[category_name].GetNames(), name) then
		return "there is one with this name already"
	end
end

function effects_editor.GetNodes(category_name, filter)
	local nodes = {}
	filter = filter:lower()

	for _, name in ipairs(effects_editor.Categories[category_name].GetNames()) do
		if name:lower():find(filter, 1, true) then
			nodes[#nodes + 1] = {
				Key = name,
				Text = effects_editor.IsDirty(category_name, name) and name .. " *" or name,
				Icon = false,
			}
		end
	end

	return nodes
end

function effects_editor.Stop(session)
	local stopper = session.Stopper
	session.Stopper = nil
	session.PlayStart = nil
	session.RestartAt = nil

	if stopper then stopper() end

	effects_stage.StopDrive(session.Stage)
end

function effects_editor.Play(session)
	local category = effects_editor.Categories[session.Category]

	if not category.Play then return end

	effects_editor.Stop(session)

	-- in slow motion the particles of what is now left out would stay for long
	if session.MixChanged then
		session.MixChanged = nil
		vfx.ClearParticles()
	end

	local ok, result = pcall(category.Play, session.Stage, session.Name, session)

	-- a loop leaves what saving or the last edit said
	if not ok then session.Status = tostring(result) end

	session.Stopper = ok and type(result) == "function" and result or nil
	session.PlayStart = not category.Lasting and system.GetElapsedTime() or nil
end

function effects_editor.StartPreview(session)
	if effects_editor.Categories[session.Category].Lasting then
		effects_editor.Play(session)
	elseif session.OverlayHandles then
		effects_editor.Stop(session)
	end
end

function effects_editor.GetPreviewTexture(name, view)
	if vfx.IsFlipbook(name) then
		local flipbook = vfx.GetFlipbook(name)
		return view == "normal" and flipbook.Normal or flipbook.Texture
	end

	return vfx.GetTexture(name)
end

function effects_editor.GetTextureInfo(name)
	if vfx.IsFlipbook(name) then
		local flipbook = vfx.GetFlipbook(name)
		return string.format("%d x %d frames of %d px", flipbook.Columns, flipbook.Rows, flipbook.TileSize)
	end

	local texture = vfx.GetTexture(name)
	return string.format("%d x %d", texture:GetWidth(), texture:GetHeight())
end

function effects_editor.GetTexturePreviewViews(name)
	if vfx.IsFlipbook(name) and vfx.GetFlipbook(name).Normal then
		return {"color", "alpha", "normal"}
	end

	return {"color", "alpha"}
end

function effects_editor.RenderOverlayPreview(session)
	local size = effects_editor.OverlayPreviewCanvas
	local width = size and math.max(math.floor(size.x), surface_overlay_preview.MIN_SIZE) or surface_overlay_preview.SIZE
	local height = size and math.max(math.floor(size.y), surface_overlay_preview.MIN_SIZE) or surface_overlay_preview.SIZE
	local handle = session.OverlayHandles and session.OverlayHandles[1]
	local ok, result = pcall(
		surface_overlay_preview.Render,
		width,
		height,
		effects_editor.OverlayPreviewShape,
		session.Name,
		handle and handle:IsActive() and handle.layer or nil,
		surface_overlays.GetTime()
	)

	if ok then
		effects_editor.OverlayPreviewTexture = result
	else
		session.Status = surface_overlays.ParseError(tostring(result))
	end
end

function effects_editor.FadeOutOverlay(session)
	for _, handle in ipairs(session.OverlayHandles) do
		handle:Remove()
	end
end

function effects_editor.SetOverlayFade(session, fade)
	if not session.OverlayHandles or not session.OverlayHandles[1]:IsActive() then
		effects_editor.Play(session)
	end

	for _, handle in ipairs(session.OverlayHandles) do
		handle:SetFade(fade)
	end
end

function effects_editor.GetOverlayFade(session)
	local handle = session.OverlayHandles and session.OverlayHandles[1]
	return handle and handle:GetFade() or 0
end

function effects_editor.QueueRestart(session)
	local category = effects_editor.Categories[session.Category]

	if (session.AutoRestart or category.Lasting) and category.Play then
		-- a moment of real time, however slow the effects are
		session.RestartAt = system.GetElapsedTime() + RESTART_DELAY * system.GetTimeScale()
	end
end

function effects_editor.Tick(session, now)
	if session.RestartAt and now >= session.RestartAt then
		effects_editor.Play(session)
	elseif session.PlayStart and now - session.PlayStart > effects_editor.GetDuration(session) + 0.4 then
		session.PlayStart = nil

		if session.Loop then effects_editor.Play(session) end
	end
end

function effects_editor.GetDuration(session)
	local preview = session.Data.Preview

	if preview and preview.Duration then return preview.Duration end

	local duration = effects_editor.Categories[session.Category].Duration

	return duration and duration(session.Data) or 1.5
end

function effects_editor.ApplyPreview(session)
	local preview = session.Data.Preview

	if not preview then return end

	local stage = preview.Stage or preview.Npc and "npc" or nil

	if
		stage and
		(
			stage ~= session.StageKind or
			stage == "npc" and
			preview.Npc and
			preview.Npc ~= session.NpcName
		)
	then
		effects_editor.SetStage(session, stage, preview.Npc or session.NpcName)
	end

	if preview.Loop ~= nil then session.Loop = preview.Loop end

	if preview.View then
		local offset = preview.View.Offset
		view_camera.Set(
			session.Fly,
			effects_stage.GetSubject(session.Stage) + Vec3(offset[1], offset[2], offset[3]),
			preview.View.Pitch,
			preview.View.Yaw
		)
	elseif preview.Camera then
		effects_editor.SetCamera(session, preview.Camera)
	end
end

function effects_editor.SaveView(session)
	local preview = session.Data.Preview or {}
	local eye, pitch, yaw = view_camera.Get()
	local offset = eye - effects_stage.GetSubject(session.Stage)
	session.Data.Preview = preview
	preview.Stage = session.StageKind
	preview.Npc = session.StageKind == "npc" and session.NpcName or nil
	preview.Loop = session.Loop
	preview.Camera = nil
	preview.View = {
		Offset = {math.round(offset.x, 3), math.round(offset.y, 3), math.round(offset.z, 3)},
		Pitch = math.round(pitch, 2),
		Yaw = math.round(yaw, 2),
	}
	session.LoadId = session.LoadId + 1
	effects_editor.Commit(session, true)
end

function effects_editor.SetCamera(session, name)
	local stage = session.Stage
	local offsets = {front = Vec3(0, 0.5, 3.6), side = Vec3(3.6, 0.5, 0), high = Vec3(0, 3, 3)}
	local toward, right = stage.Toward, Vec3(stage.Toward.z, 0, -stage.Toward.x)
	local offset = offsets[name]
	local eye = effects_stage.GetSubject(stage) + toward * offset.z + right * offset.x + Vec3(0, 1 + offset.y, 0)
	local direction = (stage.Chest - eye):GetNormalized()
	view_camera.Set(
		session.Fly,
		eye,
		math.deg(math.asin(direction.y)),
		math.deg(math.atan2(-direction.x, -direction.z))
	)
	session.Camera = name
end

function effects_editor.SetStage(session, kind, npc_name)
	if session.Stage then
		effects_editor.Stop(session)
		effects_stage.Remove(session.Stage)
	end

	effects_editor.LastStage, effects_editor.LastNpc = kind, npc_name
	session.Stage = effects_stage.New(kind, npc_name)
	session.StageKind, session.NpcName = kind, npc_name

	if session.Fly then effects_editor.SetCamera(session, session.Camera) end
end

function effects_editor.CreateSession()
	local session = {
		LoadId = 0,
		-- goes up with every value that is changed
		EditId = 0,
		SelectId = 0,
		Loop = true,
		AutoRestart = true,
		Camera = "front",
		Count = 24,
		GizmoMode = Gizmo.GetMode(),
		Speed = 1,
		TimeScale = system.GetTimeScale(),
	}
	effects_editor.SetSpeed(session, 1)
	session.View = View.New{
		Priority = 1000,
		HidePlayer = false,
		HideHud = true,
	}
	session.View:Activate()
	effects_editor.SetStage(session, effects_editor.LastStage, effects_editor.LastNpc)
	session.Fly = view_camera.Start(session.View, 6)
	effects_editor.SetCamera(session, "front")
	effects_editor.Prepare(effects_editor.LastCategory)
	effects_editor.Load(session, effects_editor.LastCategory, effects_editor.LastName)
	effects_editor.ApplyPreview(session)
	effects_editor.StartPreview(session)
	effects_editor.Current = session
	return session
end

function effects_editor.DestroySession(session)
	effects_editor.Current = nil
	system.SetTimeScale(session.TimeScale)
	view_camera.Stop(session.Fly)
	session.View:Remove()
	effects_stage.Remove(session.Stage)
end

function effects_editor.BuildItems(session, h)
	local category = effects_editor.Categories[session.Category]
	local options = {
		Changed = h.changed,
		Restructured = h.restructured,
		Name = session.Name,
		Schema = category.GetSchema and category.GetSchema(category.Schema, session.Data, session.Name) or category.Schema,
		Open = h.open,
		CanOpen = |ref|->REF_CATEGORIES[ref] ~= nil,
		Focus = session.Focus,
		GetItemButtons = |list, element|-> do
			if session.Category ~= "clips" or list ~= session.Data.Events and list ~= session.Data.Layers then return end

			local mix = get_mix(session.Document)

			local function button(kind, text, color, tooltip)
				return {
					Text = text,
					TextColor = mix[kind][element] and color or "text_disabled",
					Tooltip = tooltip,
					OnClick = ||-> do
						effects_editor.ToggleMix(session, kind, element)
						h.refresh()
					end,
				}
			end

			return {
				button("Solo", "S", "yellow", "solo: play only this here, and what else is soloed"),
				button("Mute", "M", "negative", "mute: leave this out here"),
			}
		end,
		PlaySound = |path|->sounds.Play(path, session.Stage.Chest, sounds.SPLToVolume(101), 1),
	}
	session.Focus = nil
	local items = data_items.Build(session.Data, options)
	local selection = session.Selection

	if selection then
		local children

		if selection.Track and not selection.Index then
			local tracks, name = session.Data.Tracks, selection.Track

			if type(tracks[name]) == "string" then
				children = {
					{
						Key = "track/expression",
						Text = "expression",
						Description = "the value from f, which goes from 0 to 1 over the clip",
						Type = "string",
						Value = tracks[name],
						OnChange = |_, value|-> do
							tracks[name] = value
							h.changed()
						end,
					},
				}
			else
				local track_options = table.shallow_copy(options)
				track_options.Restructured = |_, focus|->h.restructured(true, focus)
				children = data_items.BuildTable({[name] = tracks[name]}, track_options, "/track", "Tracks")
			end
		elseif selection.Track then
			local key = session.Data.Tracks[selection.Track][selection.Index]
			local ease_names = {{Text = "(none)", Value = "(none)"}}

			for _, name in ipairs(effects_schema.Refs.easing()) do
				ease_names[#ease_names + 1] = {Text = name, Value = name}
			end

			if clips.IsExpression(key[3]) then
				ease_names[#ease_names + 1] = {Text = key[3], Value = key[3]}
			end

			children = {
				{
					Key = "key/time",
					Text = "time",
					Type = "number",
					Value = key[1],
					Precision = 3,
					OnChange = |_, value|-> do
						clip_edit.MoveKey(session.Data, {Track = selection.Track}, selection.Index, value)
						h.changed()
					end,
				},
				{
					Key = "key/value",
					Text = "value",
					Type = "number",
					Value = key[2],
					Precision = 3,
					OnChange = |_, value|-> do
						key[2] = value
						h.changed()
					end,
				},
				{
					Key = "key/ease",
					Text = "ease",
					Type = "enum",
					Value = key[3] or "(none)",
					Options = ease_names,
					OnChange = |_, value|-> do
						key[3] = value ~= "(none)" and value or nil
						h.changed()
					end,
				},
			}
		else
			children = data_items.BuildTable(session.Data.Events[selection.Index], options, "/key", "Events")
		end

		table.insert(items, 1, {
			Key = "/selected",
			Text = selection.Track and
				(selection.Index and "selected key of " or "selected track ") .. selection.Track or
				"selected event",
			Expanded = true,
			Children = children,
		})
	end

	return items
end

function effects_editor.BuildTestInputs(session)
	local items = {
		{
			Key = "/test/count",
			Text = "count",
			Description = "how many particles a burst spawns",
			Type = "number",
			Value = session.Count,
			Precision = 0,
			Min = 1,
			Max = math.max(200, (session.Data.Preview and session.Data.Preview.Count or 0) * 3),
			ShowSlider = true,
			OnChange = |_, value|-> do
				session.Count = value
				effects_editor.QueueRestart(session)
			end,
		},
	}

	for name, spec in table.sorted_pairs(session.Data.Inputs or {}, |a, b|->a.key < b.key) do
		local item = {
			Key = "/test/input/" .. name,
			Text = name,
			Description = "an input the caller passes to this emitter, only used while playing here",
			OnChange = |_, value|-> do
				session.Inputs[name] = value
				effects_editor.QueueRestart(session)
			end,
		}

		if spec.DefaultColor then
			item.Type = "color"
			item.Value = session.Inputs[name] or Color(unpack(spec.DefaultColor))
		else
			item.Type = "number"
			item.Value = session.Inputs[name] or spec.Default
			item.Precision = 3
			item.Min, item.Max = spec.Min, spec.Max
			item.ShowSlider = spec.Min ~= nil and spec.Max ~= nil
		end

		items[#items + 1] = item
	end

	return items
end

function effects_editor.BuildMenu(session, h)
	return {
		{
			Text = "FILE",
			Items = ||-> {
				MenuItem{
					Text = "save",
					Icon = "save",
					Tooltip = "ctrl+s",
					Disabled = not effects_editor.Categories[session.Category].Save,
					OnClick = h.save,
				},
				MenuItem{
					Text = "save all (" .. #effects_editor.GetDirty() .. ")",
					Icon = "save",
					Disabled = not effects_editor.GetDirty()[1],
					OnClick = ||-> do
						effects_editor.SaveAll(session)
						h.refresh()
					end,
				},
				MenuItem{
					Text = "duplicate",
					Icon = "copy",
					Disabled = not effects_editor.Categories[session.Category].Duplicate,
					OnClick = ||-> do
						local category_name = session.Category
						name_prompt{
							Title = "DUPLICATE " .. session.Name,
							Text = effects_editor.Categories[category_name].GetNewName(session.Name),
							Validate = |name|->effects_editor.GetNameError(category_name, name),
							OnSubmit = |name|-> do
								if session.Category ~= category_name then return end

								effects_editor.Duplicate(session, name)
								h.loaded()
							end,
						}
					end,
				},
				MenuItem{
					Text = "revert to file",
					Icon = "file",
					Disabled = not effects_editor.CanRevert(session),
					OnClick = ||-> do
						effects_editor.Revert(session)
						h.refresh()
					end,
				},
				MenuItem{Text = "close", Icon = "close", OnClick = ||->h.close()},
			},
		},
		{
			Text = "EDIT",
			Items = ||-> do
				local items = document_editor.HistoryItems(session, h)

				if session.Category == "clips" then
					items[#items + 1] = MenuItem{
						Text = "delete selected key or track",
						Icon = "trash",
						Tooltip = "delete",
						Disabled = not session.Selection,
						OnClick = h.delete_key,
					}
					local played, count = effects_editor.CountPlayed(session)
					items[#items + 1] = MenuItem{
						Text = "clear solo and mute",
						Disabled = played == count,
						OnClick = ||-> do
							effects_editor.ClearMix(session)
							h.refresh()
						end,
					}
				end

				return items
			end,
		},
		{
			Text = "VIEW",
			Items = ||-> {
				MenuItem{
					Text = "stage",
					Items = ||->document_editor.Choices(
						effects_stage.Kinds,
						session.StageKind,
						|value|-> do
							effects_editor.SetStage(session, value, session.NpcName)
							h.refresh()
						end
					),
				},
				MenuItem{
					Text = "npc",
					Disabled = session.StageKind ~= "npc",
					Items = ||->document_editor.Choices(
						npcs.GetNames(),
						session.NpcName,
						|value|-> do
							effects_editor.SetStage(session, "npc", value)
							h.refresh()
						end
					),
				},
				MenuItem{
					Text = effects_stage.GizmoShown and "hide gizmo (G)" or "show gizmo (G)",
					Tooltip = "the handles that move and turn the point the effect plays on",
					Disabled = session.StageKind ~= "gizmo",
					OnClick = ||-> do
						effects_stage.SetGizmoShown(session.Stage, not effects_stage.GizmoShown)
						h.refresh()
					end,
				},
				MenuItem{
					Text = "gizmo mode",
					Disabled = session.StageKind ~= "gizmo",
					Items = ||->document_editor.Choices(
						GIZMO_MODES,
						session.GizmoMode,
						|value|-> do
							session.GizmoMode = value
							Gizmo.SetMode(value)
							h.refresh()
						end
					),
				},
				MenuItem{
					Text = "camera",
					Items = ||->document_editor.Choices(
						effects_stage.Cameras,
						session.Camera,
						|value|-> do
							effects_editor.SetCamera(session, value)
							h.refresh()
						end
					),
				},
				MenuItem{
					Text = "save view as preview",
					Icon = "file",
					Tooltip = "write the stage, camera and loop into the file's preview block",
					Disabled = not effects_editor.Categories[session.Category].Schema.Fields.Preview,
					OnClick = ||-> do
						effects_editor.SaveView(session)
						h.refresh()
					end,
				},
			},
		},
	}
end

function effects_editor.FlyOverlayPreview(session, dt)
	local hovered = MouseInput.GetHoveredObject()
	local over = session.Category == "overlays" and hovered:IsValid() and hovered.Name == "OverlayPreview"
	session.Fly.BlockMovement = over

	if not over or document_editor.IsTyping() then return end

	local speed = input.IsShiftDown() and 3 or 1
	local forward = (input.IsKeyDown("w") and 1 or 0) - (input.IsKeyDown("s") and 1 or 0)
	local right = (input.IsKeyDown("d") and 1 or 0) - (input.IsKeyDown("a") and 1 or 0)
	local up = (input.IsKeyDown("e") and 1 or 0) - (input.IsKeyDown("q") and 1 or 0)

	if forward ~= 0 or right ~= 0 or up ~= 0 then
		surface_overlay_preview.Move(forward * speed, right * speed, up * speed, dt)
	end
end

local EffectsEditor = react.Component(
	|props|-> do
		local version, set_version = react.UseState(0)
		local session = react.UseResource(effects_editor.CreateSession, effects_editor.DestroySession, {})
		local properties = react.UseRef()
		local test_properties = react.UseRef()
		local h = react.UseMemo(
			||-> do
				local h = {}

				function h.refresh()
					set_version(|value|->value + 1)
				end

				function h.loaded()
					effects_editor.ApplyPreview(session)
					effects_editor.StartPreview(session)
					h.refresh()
				end

				function h.save()
					effects_editor.Save(session)
					h.refresh()
				end

				function h.changed()
					session.EditId = session.EditId + 1
					effects_editor.Commit(session, false)
					h.refresh()
				end

				function h.restructured(keep_selection, focus)
					if keep_selection ~= true then session.Selection = nil end

					session.Focus = focus

					session.LoadId = session.LoadId + 1
					effects_editor.Commit(session, true)
					h.refresh()
				end

				function h.open(ref, name)
					local category = REF_CATEGORIES[ref]

					if category then
						effects_editor.Open(session, category, name)
						h.loaded()
					end
				end

				function h.on_breadcrumb(index)
					if index <= #session.Trail then
						effects_editor.Back(session, index)
						h.loaded()
					end
				end

				function h.close()
					props.OnClose()
				end

				function h.delete_key()
					if not session.Selection then return false end

					clip_edit.RemoveKey(session.Data, session.Selection)
					h.restructured()
				end

				function h.add_track()
					local data = session.Data
					name_prompt{
						Title = "NEW TRACK",
						Text = "",
						Validate = |name|->clip_edit.GetTrackNameError(data, name),
						OnSubmit = |name|-> do
							if session.Data ~= data then return end

							clip_edit.AddTrack(data, name)
							h.restructured()
							h.select({Track = name})
						end,
					}
				end

				function h.select(selection)
					session.Selection = selection
					session.SelectId = session.SelectId + 1
					h.refresh()
				end

				return h
			end,
			{}
		)
		react.UseEvent(
			"Update",
			||-> do
				local dt = math.min(system.GetUnscaledFrameTime(), 0.1)
				effects_editor.FlyOverlayPreview(session, dt)
				view_camera.Update(session.Fly, dt)
				effects_stage.Update(session.Stage, session.View:GetPosition())
				effects_editor.Tick(session, system.GetElapsedTime())

				if session.Category == "overlays" then
					effects_editor.RenderOverlayPreview(session)

					local shown = tostring(surface_overlays.IsRebuilding()) .. (surface_overlay_preview.GetShapeStatus(effects_editor.OverlayPreviewShape) or "")

					if session.ShownPreviewState ~= shown then
						session.ShownPreviewState = shown
						h.refresh()
					end
				end

				if session.PlayStart or session.OverlayHandles and session.OverlayHandles[1]:IsActive() then
					h.refresh()
				end
			end
		)
		document_editor.UseShortcuts(
			session,
			h,
			{
				delete = h.delete_key,
				space = ||-> do
					effects_editor.Play(session)
					h.refresh()
				end,
				g = ||-> do
					if session.StageKind ~= "gizmo" then return false end

					effects_stage.SetGizmoShown(session.Stage, not effects_stage.GizmoShown)
					h.refresh()
				end,
			}
		)
		local menu = react.UseMemo(||->effects_editor.BuildMenu(session, h), {})
		local items = react.UseMemo(
			||->effects_editor.BuildItems(session, h),
			{session.LoadId, session.SelectId}
		)
		local category = effects_editor.Categories[session.Category]
		local draw_overlay_preview = react.UseCallback(
			|self|-> do
				local size = self.Owner.transform:GetSize()
				effects_editor.OverlayPreviewCanvas = size
				render2d.PushTexture(effects_editor.OverlayPreviewTexture)
				render2d.PushColorUV(0, 1, 1, 0, 0)
				render2d.SetColor(1, 1, 1, 1)
				render2d.DrawRect(0, 0, size.x, size.y)
				render2d.PopColorUV()
				render2d.PopTexture()
			end,
			{}
		)
		local draw_texture_preview = react.UseCallback(
			|self|-> do
				local size = self.Owner.transform:GetSize()
				local texture = effects_editor.GetPreviewTexture(session.Name, effects_editor.TexturePreviewView)
				local side = math.min(size.x, size.y)
				local x, y = (size.x - side) / 2, (size.y - side) / 2
				local tile = side / TEXTURE_CHECKER_TILES
				render2d.SetTexture(nil)

				for i = 0, TEXTURE_CHECKER_TILES - 1 do
					for j = 0, TEXTURE_CHECKER_TILES - 1 do
						local value = (i + j) % 2 == 0 and 0.32 or 0.22
						render2d.SetColor(value, value, value, 1)
						render2d.DrawRect(x + i * tile, y + j * tile, tile, tile)
					end
				end

				render2d.PushSwizzleMode(effects_editor.TexturePreviewView == "alpha" and "aaa" or "none")
				render2d.SetTexture(texture)
				render2d.SetColor(1, 1, 1, 1)
				render2d.DrawRect(x, y, side, side)
				render2d.SetTexture(nil)
				render2d.PopSwizzleMode()
			end,
			{}
		)
		local look = react.UseDrag{
			OnDrag = |_, _, dx, dy|-> do
				surface_overlay_preview.Look(dx, dy)
			end,
		}
		local overlay_canvas_input = react.UseMemo(
			||-> {
				OnMouseInput = function(self, button, press, local_position)
					if press and button == "mwheel_up" then
						surface_overlay_preview.Zoom(1)

						return true
					elseif press and button == "mwheel_down" then
						surface_overlay_preview.Zoom(-1)

						return true
					end

					return look.OnMouseInput(self, button, press, local_position)
				end,
				OnGlobalMouseMove = look.OnGlobalMouseMove,
				OnGlobalMouseInput = look.OnGlobalMouseInput,
			},
			{}
		)
		local screen = Panel.World.transform:GetSize()
		local overlay_window_size = Vec2(surface_overlay_preview.SIZE, surface_overlay_preview.SIZE + OVERLAY_WINDOW_HEADER)
		local preview_position = react.UseMemo(||->Vec2(LEFT_WIDTH + 12, 12), {})
		local test_items = react.UseMemo(
			||->category.TestInputs and effects_editor.BuildTestInputs(session) or {},
			{session.LoadId, session.Category}
		)
		local is_clip = session.Category == "clips"
		local rows = react.UseMemo(
			||-> do
				if not is_clip then return false end

				local rows = clip_edit.Rows(session.Data)
				rows[#rows + 1] = {Name = "+ add track", Button = true, Keys = {}}
				return rows
			end,
			{session.LoadId, session.EditId, is_clip}
		)
		local playhead = session.PlayStart and
			math.clamp((system.GetElapsedTime() - session.PlayStart) / effects_editor.GetDuration(session), 0, 1) or
			0
		local selected_row, selected_track

		if is_clip and session.Selection then
			for i, row in ipairs(rows) do
				if row.Track and row.Track == session.Selection.Track and not session.Selection.Index then
					selected_track = i
				end

				for j, key in ipairs(row.Keys) do
					if
						(
							session.Selection.Track and
							key.Track == session.Selection.Track and
							key.Index == session.Selection.Index
						) or
						(
							session.Selection.Event and
							key.Event and
							key.Index == session.Selection.Index
						)
					then
						selected_row = {{i, j}}
					end
				end
			end
		end

		local filter, set_filter = react.UseState("")
		local dirty = {}

		for _, entry in ipairs(effects_editor.GetDirty()) do
			dirty[#dirty + 1] = get_key(entry.Category, entry.Name)
		end

		local nodes = react.UseMemo(
			||->effects_editor.GetNodes(session.Category, filter),
			{session.Category, filter, session.LoadId, table.concat(dirty, " ")}
		)
		local problem_text = session.Problems[1] and
			(#session.Problems .. " reference problems: " .. session.Problems[1]) or
			""
		-- below the timeline when there is one
		local controls = {
			ui.Button{
				Text = category.Lasting and "Fade in" or "Play",
				Mode = "outline",
				Tooltip = "space, plays again from the start",
				OnClick = ||-> do
					effects_editor.Play(session)
					h.refresh()
				end,
			},
			category.Lasting and ui.Button{
				Text = "Fade out",
				Mode = "outline",
				OnClick = ||-> do
					if session.OverlayHandles then effects_editor.FadeOutOverlay(session) end
				end,
			},
			ui.Button{
				Text = category.Lasting and "Clear" or "Stop",
				Mode = "outline",
				OnClick = ||-> do
					effects_editor.Stop(session)
					h.refresh()
				end,
			},
			not category.Lasting and ui.Checkbox{Text = "Loop", Value = session.Loop, OnChange = |value|-> do
				session.Loop = value
			end},
			not category.Lasting and ui.Checkbox{
				Text = "Auto restart",
				Value = session.AutoRestart,
				OnChange = |value|-> do
					session.AutoRestart = value
				end,
			},
			ui.Text{Text = "Speed", Color = "text_disabled", layout = {FitWidth = true}},
			ui.Dropdown{
				Key = "speed",
				Options = SPEEDS,
				Value = tostring(session.Speed),
				Padding = "XS",
				OnSelect = |value|-> do
					effects_editor.SetSpeed(session, tonumber(value))
					h.refresh()
				end,
				layout = {MinSize = Vec2(70, 0), MaxSize = Vec2(70, 0), GrowWidth = 0},
			},
		}
		local timeline_height = is_clip and TIMELINE_CHROME + TIMELINE_RULER + #rows * TIMELINE_ROW or 0
		local timeline_text

		if is_clip then
			local played, count, solo = effects_editor.CountPlayed(session)
			timeline_text = string.format("%s   %.3f   %.2fs", session.Name, playhead, playhead * effects_editor.GetDuration(session))

			if played < count then
				timeline_text = timeline_text .. string.format("   %s, %d of %d parts play", solo and "solo" or "muted", played, count)
			end
		end

		return document_editor.Window{
			Title = "EFFECTS EDITOR",
			Name = "effects editor",
			Width = LEFT_WIDTH,
			Dirty = session.Document:IsDirty(),
			Menu = menu,
			Session = session,
			H = h,
			Children = {
			ui.Row{layout = {GrowWidth = 1, ChildGap = 6, AlignmentY = "center", Padding = Rect() + 6}}{
				ui.Dropdown{
					Key = "category",
					Options = effects_editor.CategoryNames,
					Value = session.Category,
					Padding = "XS",
					Searchable = true,
					OnSelect = |value|-> do
						effects_editor.Prepare(value)
						effects_editor.Load(session, value)
						set_filter("")
						h.loaded()
					end,
					layout = {MinSize = Vec2(CATEGORY_WIDTH, 0), MaxSize = Vec2(CATEGORY_WIDTH, 0), GrowWidth = 0},
				},
				document_editor.SearchField{
					Key = "filter " .. session.Category,
					Hint = "search " .. session.Category,
					OnChange = set_filter,
				},
			},
			document_editor.Browser{
				Editor = effects_editor,
				Width = LEFT_WIDTH,
				Nodes = nodes,
				Columns = LIST_COLUMNS,
				ShowHeader = false,
				SelectedKey = session.Name,
				OnSelect = |node|-> do
					effects_editor.Load(session, session.Category, node.Key)
					h.loaded()
				end,
				Ref = properties,
				Items = items,
				Between = ui.Column{
					layout = {GrowWidth = 1, FitHeight = true, AlignmentX = "stretch", ChildGap = 0, Padding = Rect(6, 4, 6, 4)},
				}{
					Breadcrumb{Items = effects_editor.GetTrailLabels(session), OnSelect = h.on_breadcrumb},
					document_editor.Status(session, problem_text ~= "" and problem_text or session.Notes),
				},
			},
			category.Play and not is_clip and react.Portal{Target = Panel.World}{
				ui.Window{
					Key = "EffectsEditorPreview",
					Name = "effects editor preview",
					RequestMouse = true,
					Headerless = true,
					Size = Vec2(PREVIEW_WIDTH, 0),
					Position = preview_position,
					Padding = Rect(),
					layout = {FitHeight = true, FitWidth = true},
				}{
					ui.Column{
						layout = {
							GrowWidth = 1,
							FitHeight = true,
							AlignmentX = "stretch",
							ChildGap = 6,
							Padding = Rect() + 8,
							MinSize = Vec2(PREVIEW_WIDTH, 0),
						},
					}{
						ui.Row{layout = {GrowWidth = 1, ChildGap = 8, AlignmentY = "center"}}{controls},
						category.Lasting and ui.Column{layout = {GrowWidth = 1, ChildGap = 2, AlignmentX = "stretch"}}{
							ui.Text{
								Text = string.format("Fade %.2f", effects_editor.GetOverlayFade(session)),
								Color = "text_disabled",
								Font = "body XS",
								IgnoreMouseInput = true,
							},
							ui.Slider{
								Value = effects_editor.GetOverlayFade(session),
								OnChange = |value|-> do
									effects_editor.SetOverlayFade(session, value)
								end,
								layout = {GrowWidth = 1},
							},
						},
								category.Lasting and ui.Text{
									Text = surface_overlays.IsRebuilding() and "building the game shaders..." or "",
									Color = "text_disabled",
									Font = "body XS",
									IgnoreMouseInput = true,
								},
						category.TestInputs and ui.PropertyEditor{
							Ref = test_properties,
							Items = {{Key = "/test", Text = "test inputs", Expanded = true, Children = test_items}},
							layout = {GrowWidth = 1, FitHeight = true, FitWidth = false},
						},
					},
				},
			},
			category.Lasting and react.Portal{Target = Panel.World}{
				ui.Window{
					Key = "EffectsEditorOverlayPreview",
					Title = "OVERLAY PREVIEW",
					Name = "effects editor overlay preview",
					RequestMouse = true,
					Size = overlay_window_size,
					Position = Vec2(
						math.floor((screen.x - overlay_window_size.x) / 2),
						math.floor((screen.y - overlay_window_size.y) / 2)
					),
					Padding = Rect(),
					Closable = false,
					Minimizable = false,
					Maximizable = false,
					layout = {FitHeight = false, FitWidth = false},
				}{
					ui.Column{
						layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, AlignmentX = "stretch", ChildGap = 4},
					}{
						ui.Row{layout = {GrowWidth = 1, ChildGap = 8, AlignmentY = "center", Padding = Rect(6, 4, 6, 0)}}{
							ui.Dropdown{
								Key = "overlay preview shape",
								Options = surface_overlay_preview.SHAPES,
								Value = effects_editor.OverlayPreviewShape,
								Padding = "XS",
								OnSelect = |value|-> do
									effects_editor.OverlayPreviewShape = value
									h.refresh()
								end,
								layout = {MinSize = Vec2(110, 0), MaxSize = Vec2(110, 0), GrowWidth = 0},
							},
							ui.Text{
								Text = surface_overlay_preview.GetShapeStatus(effects_editor.OverlayPreviewShape) or "drag look, wasd qe fly, wheel zoom",
								Color = "text_disabled",
								Font = "body XS",
								IgnoreMouseInput = true,
							},
						},
						Canvas{
							Name = "OverlayPreview",
							OnDraw = draw_overlay_preview,
							Drag = overlay_canvas_input,
							layout = {GrowWidth = 1, GrowHeight = 1},
						},
					},
				},
			},
			category.Texture and react.Portal{Target = Panel.World}{
				ui.Window{
					Key = "EffectsEditorTexturePreview",
					Title = "TEXTURE PREVIEW",
					Name = "effects editor texture preview",
					RequestMouse = true,
					Size = Vec2(TEXTURE_WINDOW_SIZE, TEXTURE_WINDOW_SIZE + OVERLAY_WINDOW_HEADER),
					Position = Vec2(
						math.floor((screen.x - TEXTURE_WINDOW_SIZE) / 2),
						math.floor((screen.y - TEXTURE_WINDOW_SIZE - OVERLAY_WINDOW_HEADER) / 2)
					),
					Padding = Rect(),
					Closable = false,
					Minimizable = false,
					Maximizable = false,
					layout = {FitHeight = false, FitWidth = false},
				}{
					ui.Column{
						layout = {GrowWidth = 1, GrowHeight = 1, FitHeight = false, AlignmentX = "stretch", ChildGap = 4},
					}{
						ui.Row{layout = {GrowWidth = 1, ChildGap = 8, AlignmentY = "center", Padding = Rect(6, 4, 6, 0)}}{
							ui.Dropdown{
								Key = "texture preview view",
								Options = effects_editor.GetTexturePreviewViews(session.Name),
								Value = effects_editor.TexturePreviewView,
								Padding = "XS",
								OnSelect = |value|-> do
									effects_editor.TexturePreviewView = value
									h.refresh()
								end,
								layout = {MinSize = Vec2(110, 0), MaxSize = Vec2(110, 0), GrowWidth = 0},
							},
							ui.Text{
								Text = effects_editor.GetTextureInfo(session.Name),
								Color = "text_disabled",
								Font = "body XS",
								IgnoreMouseInput = true,
							},
						},
						Canvas{
							Name = "TexturePreview",
							OnDraw = draw_texture_preview,
							layout = {GrowWidth = 1, GrowHeight = 1},
						},
					},
				},
			},
			is_clip and react.Portal{Target = Panel.World}{
				ui.Window{
					Key = "EffectsEditorTimeline",
					Name = "effects editor timeline",
					RequestMouse = true,
					Headerless = true,
					Size = Vec2(screen.x - LEFT_WIDTH, timeline_height),
					Position = Vec2(LEFT_WIDTH, screen.y - timeline_height),
					Padding = Rect(),
					layout = {FitHeight = false, FitWidth = false},
				}{
					ui.Column{
						layout = {
							GrowWidth = 1,
							GrowHeight = 1,
							FitHeight = false,
							AlignmentX = "stretch",
						},
					}{
						ui.Timeline{
							Rows = rows,
							Time = playhead,
							Selection = selected_row,
							SelectedRow = selected_track,
							OnRowAction = h.add_track,
							OnRowSelect = |row|-> do
								if not rows[row].Track then return end

								h.select({Track = rows[row].Track})
								return true
							end,
							OnSelect = |row, index|-> do
								local key = row and rows[row].Keys[index]
								h.select(key and {Track = key.Track, Event = key.Event and true, Index = key.Index} or nil)
							end,
							OnKeyMove = |row, index, time|-> do
								clip_edit.MoveKey(session.Data, rows[row], index, time)
								h.changed()

								if properties.current and rows[row].Track then
									properties.current:UpdateValueForKey("key/time", time)
								end
							end,
							OnKeyDrop = ||-> do
								if session.Data.Events then
									local event = session.Selection and session.Selection.Event and
										session.Data.Events[session.Selection.Index]
									clip_edit.SortEvents(session.Data)

									if event then
										for index, other in ipairs(session.Data.Events) do
											if other == event then session.Selection.Index = index end
										end
									end
								end

								h.restructured(true)
							end,
							OnKeyAdd = |row, time|-> do
								local selection = clip_edit.AddKey(session.Data, rows[row], time)

								if selection then
									h.restructured(true)
									h.select(selection)
								end
							end,
							layout = {GrowWidth = 1, GrowHeight = 1},
						},
						ui.Row{layout = {GrowWidth = 1, ChildGap = 8, AlignmentY = "center", Padding = Rect() + 6}}{
							controls,
							ui.Text{
								Text = timeline_text,
								Color = "text_disabled",
								IgnoreMouseInput = true,
								layout = {GrowWidth = 1},
							},
						},
					},
				},
			},
			},
		}
	end
)

function effects_editor.Create()
	local root

	root = react.Mount(EffectsEditor{OnClose = ||->root:Unmount()}, Panel.World)
	return root:GetEntity()
end

return effects_editor
