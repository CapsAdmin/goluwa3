local event = import("goluwa/event.lua")
local outfit = import("lua/outfit.lua")

-- any prefab in the editor's asset browser can be put on as the player's outfit
event.AddListener("EditorAssetActions", "outfit_wear", function(entry, actions)
	if entry.category ~= "prefabs" then return end

	actions[#actions + 1] = {
		Text = "Wear as outfit",
		Icon = "arrow_right",
		OnClick = function()
			outfit.Wear(entry.name)
		end,
	}
end)
