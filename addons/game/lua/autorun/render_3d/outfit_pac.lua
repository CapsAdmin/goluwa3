local event = import("goluwa/event.lua")
local outfit = import("lua/outfit.lua")
-- pac3 outfit files in a mounted addon's pac3/outfits/ are prefabs in the editor's asset browser
import("lua/outfit_pac.lua").Mount()

-- any prefab there can be put on as the player's outfit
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
