local desktop = import("goluwa/render2d/ui/desktop.lua")
local prefab = import("goluwa/entities/prefab.lua")
local players = import("goluwa/network/players.lua")
local outfit = import("lua/outfit.lua")
local outfit_source = import("lua/outfit_source.lua")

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
