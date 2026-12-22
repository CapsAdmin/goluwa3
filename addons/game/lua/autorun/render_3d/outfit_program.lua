local desktop = import("goluwa/render2d/ui/desktop.lua")
local prefab = import("goluwa/entities/prefab.lua")
local assets = import("goluwa/assets.lua")
local players = import("goluwa/network/players.lua")
local outfit = import("lua/outfit.lua")
local outfit_source = import("lua/outfit_source.lua")

-- every outfit there is as menu entries, a folder a sub menu with the folders in it as sub menus of their own. The
-- ones that are only listed, such as a pac3 outfit that was never worn, are among them
local function get_load_items(pick)
	local names = {}
	outfit_source.Register()

	for name in pairs(prefab.definitions) do
		names[name] = true
	end

	for _, entry in ipairs(assets.Enumerate("prefabs", {prefix = "prefabs/" .. outfit.Folder, recursive = true})) do
		names[prefab.GetAssetName(entry)] = true
	end

	local root = {folders = {}, order = {}, entries = {}}

	for name in pairs(names) do
		if name:sub(1, #outfit.Folder) == outfit.Folder then
			local folder = root
			local rest = name:sub(#outfit.Folder + 1)

			for part in rest:gmatch("([^/]+)/") do
				if not folder.folders[part] then
					folder.folders[part] = {folders = {}, order = {}, entries = {}}
					folder.order[#folder.order + 1] = part
				end

				folder = folder.folders[part]
			end

			folder.entries[#folder.entries + 1] = {
				Text = rest:match("[^/]+$"),
				Icon = "user",
				OnClick = function()
					pick(name)
				end,
			}
		end
	end

	local function to_items(folder, top)
		local items = {}

		-- the player's own first
		table.sort(folder.order, function(a, b)
			if top and (a == "custom") ~= (b == "custom") then return a == "custom" end

			return a:lower() < b:lower()
		end)

		table.sort(folder.entries, function(a, b)
			return a.Text:lower() < b.Text:lower()
		end)

		for _, name in ipairs(folder.order) do
			local child = folder.folders[name]
			items[#items + 1] = {
				Text = name,
				Icon = "folder",
				Items = function()
					return to_items(child)
				end,
			}
		end

		for _, entry in ipairs(folder.entries) do
			items[#items + 1] = entry
		end

		return items
	end

	return to_items(root, true)
end

-- what FILE has for the outfit that is worn and edited
local function get_file_items()
	local editor_history = import("lua/editor_history.lua")
	local name = outfit.GetLocalName()
	return {
		{
			Text = "Save as copy",
			Icon = "copy",
			Tooltip = "save what is here as a new outfit and go on with that one",
			OnClick = function()
				prefab.Flush()
				outfit.Wear(outfit.Copy(name))
				editor_history.Barrier("the outfit was saved as a copy")
			end,
		},
		{
			Text = "Load",
			Icon = "folder_open",
			Tooltip = "wear and edit another outfit, a built in one as a copy",
			Items = function()
				return get_load_items(function(picked)
					prefab.Flush()
					outfit.Wear(outfit.IsCustom(picked) and picked or outfit.Copy(picked))
					editor_history.Barrier("another outfit was loaded")
				end)
			end,
		},
		{
			Text = "Wear",
			Icon = "user",
			Tooltip = "show other players the outfit as it is now",
			OnClick = function()
				prefab.Flush()
				outfit.Wear(name)
			end,
		},
		{
			Text = "Clear",
			Icon = "trash",
			Tooltip = "take everything off but the model the outfit is built on",
			Items = {
				{
					Text = "OK",
					Icon = "trash",
					OnClick = function()
						prefab.Flush()

						editor_history.EditPrefab("clear outfit", name, function()
							outfit.Clear(name)
						end)
					end,
				},
			},
		},
	}
end

local function edit(name)
	outfit.Wear(name)
	desktop.Open("Outfit editor")
end

-- what can be done with an outfit: the built in ones are worn or copied, the player's own are also edited
local function get_actions(entry, browser)
	local name = prefab.GetAssetName(entry)
	local actions = {
		{
			Text = "Wear",
			Icon = "user",
			OnClick = function()
				outfit.Wear(name)
			end,
		},
	}

	if outfit.IsCustom(name) then
		actions[#actions + 1] = {
			Text = "Edit",
			Icon = "edit",
			OnClick = function()
				edit(name)
			end,
		}
	end

	actions[#actions + 1] = {
		Text = "Copy and edit",
		Icon = "copy",
		OnClick = function()
			local copy = outfit.Copy(name)
			browser.refresh()
			edit(copy)
		end,
	}

	if outfit.IsCustom(name) then
		actions[#actions + 1] = {
			Text = "Delete",
			Icon = "trash",
			OnClick = function()
				outfit.Delete(name)
				browser.refresh()
			end,
		}
	end

	return actions
end

-- the outfits are the prefabs under outfits/, looked at with the asset browser
desktop.RegisterProgram{
	Name = "Outfit",
	Icon = "user",
	Create = function()
		outfit_source.Register()
		return import("lua/asset_browser.lua"){
			Key = "OutfitBrowserWindow",
			Title = "OUTFITS",
			Categories = {"prefabs"},
			RootPath = "prefabs/" .. outfit.Folder,
			SelectedPath = "prefabs/" .. outfit.GetLocalName() .. ".prefab",
			Actions = get_actions,
		}
	end,
}
-- the editor opened on the outfit the player wears, with nothing of the scene around it. One that is not the
-- player's own is edited as their copy of it, which is made the first time
desktop.RegisterProgram{
	Name = "Outfit editor",
	After = "Editor",
	Icon = "edit",
	Positioned = true,
	Interactive = true,
	Create = function()
		return import("lua/editor.lua"){
			Key = "OutfitEditorWindow",
			RequestMouse = true,
			Document = {
				Kind = "prefab",
				Title = "OUTFIT EDITOR",
				GetFileItems = get_file_items,
				GetEntity = function()
					local player = players.GetLocal()
					local avatar = player and player:IsValid() and player.player_avatar
					return avatar and outfit.IsCustom(avatar.outfit_name or "") and avatar.outfit or nil
				end,
			},
			OnClose = function(self)
				self:Remove()
			end,
		}
	end,
	OnOpen = function()
		local name = outfit.GetLocalName()

		if not outfit.IsCustom(name) then outfit.Wear(outfit.GetEditable(name)) end
	end,
	OnEscape = function(window)
		if window:IsPlaying() then window:SetPlaying(false) else window:Deselect() end

		return true
	end,
}
