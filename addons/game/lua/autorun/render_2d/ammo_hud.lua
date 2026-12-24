local players = import("goluwa/network/players.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local third_person = import("lua/third_person.lua")
local inventory_menu = import("lua/inventory_menu.lua")
local ammo = import("lua/hud/ammo.lua")

event.AddListener("DrawHUD", "ammo_hud", function()
	local rig = players.GetLocal()

	if
		not (
			rig and
			rig:IsValid()
		) or
		third_person.IsDefaultHudReplaced(rig) or
		third_person.IsHudHidden() or
		inventory_menu.IsOpen()
	then
		return
	end

	ammo.Draw(rig.weapon_holder, render2d.GetSize())
end)
