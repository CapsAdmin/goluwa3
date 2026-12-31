local players = import("goluwa/network/players.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local third_person = import("lua/third_person.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local camera_modes = import("lua/camera_modes.lua")
local inventory_menu = import("lua/inventory_menu.lua")
local RADIUS = 2.5
local AIM_DISTANCE = 100
local settings = third_person.Settings

event.AddListener("DrawHUD", "crosshair", function()
	local rig = players.GetLocal()

	if not rig then return end

	if camera_modes.GetActive() or inventory_menu.IsOpen() then return end

	local w, h = render2d.GetSize()
	local x, y = w / 2, h / 2
	local blocked = false

	if settings.enabled then
		local bar = third_person.GetBlackBarHeight()

		if bar > 0 then
			render2d.SetTexture(nil)
			render2d.SetColor(0, 0, 0, 1)
			render2d.DrawRect(0, 0, w, bar)
			render2d.DrawRect(0, h - bar, w, bar)
		end

		if not settings.crosshair then return end

		local point, is_blocked = third_person.GetCrosshairPoint()
		local screen = render3d.GetMainCamera():WorldPositionToScreen(point, w, h)

		if not screen then return end

		x, y = screen.x, screen.y

		if is_blocked then blocked = true end
	end

	local player_input = rig.player_input

	if not settings.enabled and player_input and player_input.aim_slack then
		local camera = render3d.GetMainCamera()
		local screen = camera:WorldPositionToScreen(
			camera:GetPosition() + player_input:GetAimRotation():GetForward() * AIM_DISTANCE,
			w,
			h
		)

		if screen then x, y = screen.x, screen.y end
	end

	theme.active:DrawReticle(x, y, RADIUS * 2, {kind = "crosshair", alpha = 1, time = 0, blocked = blocked})
end)
