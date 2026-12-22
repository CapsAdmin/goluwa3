local event = import("goluwa/event.lua")
local desktop = import("goluwa/render2d/ui/desktop.lua")
local prefab = import("goluwa/entities/prefab.lua")
local Entity = import("goluwa/entities/entity.lua")
local PLACE_DISTANCE = 4
-- the prefab that is edited, and the one instance of it that was made to edit it on
local editing_name
local instance = NULL

local function remove_instance()
	if instance:IsValid() then instance:Remove() end

	instance = NULL
end

-- the editor opened on one prefab, with nothing of the scene around it: an instance of it is put in front of the
-- camera for as long as it is open, and what is changed on it is a change to the prefab
desktop.RegisterProgram{
	Name = "Prefab editor",
	Icon = "edit",
	NoButton = true,
	Positioned = true,
	Interactive = true,
	Create = function()
		local camera = import("lua/camera.lua")
		local name = editing_name
		remove_instance()
		instance = Entity.New{Name = name:match("[^/]+$"), Transient = true, prefab = {Path = name}}

		if instance.transform then
			instance.transform:SetPosition(camera.GetPosition() + camera.GetRotation():GetForward() * PLACE_DISTANCE)
		end

		local made = instance
		local window = import("lua/editor.lua"){
			Key = "PrefabEditorWindow/" .. name,
			RequestMouse = true,
			Document = {
				Kind = "prefab",
				Title = "PREFAB EDITOR",
				SaveText = "Save",
				GetEntity = function()
					return made:IsValid() and made or nil
				end,
			},
			OnClose = function(self)
				self:Remove()
			end,
		}

		-- however the window goes, the instance goes with it
		window:CallOnRemove(function()
			if made:IsValid() then made:Remove() end
		end)

		return window
	end,
	OnEscape = function(window)
		if window:IsPlaying() then window:SetPlaying(false) else window:Deselect() end

		return true
	end,
}

local function edit(name)
	local program = desktop.GetProgram("Prefab editor")

	-- one that is open on another prefab is closed first
	if program.Window:IsValid() and editing_name ~= name then
		program.Window:Remove()
	end

	editing_name = name
	desktop.Open("Prefab editor")
end

-- a prefab that is a file of its own can be edited as it is: one that is built in or only listed cannot be saved
event.AddListener("EditorAssetActions", "prefab_editor", function(entry, actions)
	if entry.category ~= "prefabs" or entry.source == "virtual" then return end

	local name = prefab.GetAssetName(entry)
	actions[#actions + 1] = {
		Text = "Edit",
		Icon = "edit",
		OnClick = function()
			edit(name)
		end,
	}
end)
