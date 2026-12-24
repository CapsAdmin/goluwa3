local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local system = import("goluwa/system.lua")
local killfeed = import("lua/killfeed.lua")
local third_person = import("lua/third_person.lua")
local killfeed_rows = import("lua/hud/killfeed.lua")

event.AddListener("DrawHUD", "killfeed_hud", function()
	if third_person.IsHudHidden() then return end

	local w, h = render2d.GetSize()
	killfeed_rows.Draw(killfeed.Entries, w, h, system.GetUnscaledElapsedTime())
end)
