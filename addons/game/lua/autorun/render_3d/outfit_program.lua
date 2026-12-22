local desktop = import("goluwa/render2d/ui/desktop.lua")
local prefab = import("goluwa/entities/prefab.lua")
local players = import("goluwa/network/players.lua")
local outfit = import("lua/outfit.lua")
local outfit_source = import("lua/outfit_source.lua")

-- the names under the outfits folder as menu entries, a folder a sub menu
local function get_load_items(pick)
	local folders, order, items = {}, {}, {}
	outfit_source.Register()

	for _, name in ipairs(prefab.GetNames()) do
		if name:sub(1, #outfit.Folder) == outfit.Folder then
			local rest = name:sub(#outfit.Folder + 1)
			local folder, leaf = rest:match("^([^/]+)/(.+)$")
			local entry = {
				Text = leaf or rest,
				Icon = "user",
				OnClick = function()
					pick(name)
				end,
			}

			if folder then
				if not folders[folder] then
					folders[folder] = {}
					order[#order + 1] = folder
				end

				table.insert(folders[folder], entry)
			else
				items[#items + 1] = entry
			end
		end
	end

	-- the player's own first
	table.sort(order, function(a, b)
		if (a == "custom") ~= (b == "custom") then return a == "custom" end

		return a < b
	end)

	for i, folder in ipairs(order) do
		table.insert(items, i, {Text = folder, Icon = "folder", Items = folders[folder]})
	end

	return items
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
-- the editor opened on the outfit the player wears, with nothing of the scene around it. One that is built in is
-- edited as a copy
desktop.RegisterProgram{
	Name = "Outfit editor",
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

		if not outfit.IsCustom(name) then outfit.Wear(outfit.Copy(name)) end
	end,
	OnEscape = function(window)
		if window:IsPlaying() then window:SetPlaying(false) else window:Deselect() end

		return true
	end,
}
