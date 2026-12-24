local players = import("goluwa/network/players.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local system = import("goluwa/system.lua")
local third_person = import("lua/third_person.lua")
local bar = import("lua/hud/health_bar.lua").New()

event.AddListener("DrawHUD", "health_hud", function()
	local rig = players.GetLocal()

	if
		not (
			rig and
			rig:IsValid()
		) or
		third_person.IsDefaultHudReplaced(rig) or
		third_person.IsHudHidden()
	then
		return
	end

	local w, h = render2d.GetSize()
	bar:Draw(rig.health, w, h, system.GetUnscaledElapsedTime(), system.GetUnscaledFrameTime())
end)
