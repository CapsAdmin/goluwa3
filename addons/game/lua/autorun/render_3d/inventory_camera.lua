local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local View = import("goluwa/render3d/core/view.lua")
local screen_fields = import("goluwa/render3d/post/screen_fields.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local inventory_menu = import("lua/inventory_menu.lua")
local weapons = import("lua/weapons.lua")
local UP = Vec3(0, 1, 0)
local DISTANCE = 1.15
-- how much of the length of a weapon it goes further back, and how far it looks along it
local LENGTH_DISTANCE = 1.15
local LENGTH_AIM = 0.25
local LIFT = 0.1
local FOLLOW_SPEED = 6
local HERO_RADIUS = 1.8
-- how far back and how far around to the side it goes to show a combo, and how fast
local SHOW_DISTANCE = 4.6
local SHOW_SIDE = math.rad(68)
local SHOW_RADIUS = 9
local SHOW_SPEED = 5
local HERO_HOLD_AGE = 0.6
local HERO_RELEASE = 0.4
local view
local field
local view_position = Vec3()
local view_aim = Vec3()
local show = 0
local show_forward = Vec3()

event.AddListener("Update", "inventory_camera", function(dt)
	if not inventory_menu.IsOpen() then
		if view then
			view:Remove()
			view = nil
			show = 0
		end

		if field then
			field.Duration, field.Attack, field.age = HERO_RELEASE, 0.001, 0.001
			field = nil
		end

		return
	end

	local subject = inventory_menu.GetSubject()
	local place = inventory_menu.GetState().place
	local chest = subject.transform:GetPosition() + Vec3(0, subject.character_movement:GetHeight() * 0.6, 0)
	local focus = inventory_menu.GetSocketPosition(subject, place) or chest
	local held = subject.weapon_holder:GetWeapon(place)
	local length = 0

	-- a blade is on the back, and too long to see all of it from close by
	if held and held.weapon.Sheath ~= "" then
		local size = held.weapon.WorldSize
		length = math.max(size.x, size.y, size.z)

		if network.HasAuthority() then held.weapon:SetDrawn(true) end

		focus = focus:GetLerped(LENGTH_AIM, chest)
	end

	local forward = subject.transform:GetRotation():GetForward()
	forward.y = 0
	forward:Normalize()

	if not view then
		local camera = render3d.GetMainCamera()
		view_position:CopyFrom(camera:GetPosition())
		view_aim:CopyFrom(view_position + camera:GetRotation():GetForward() * 3)
		view = View.New{Priority = 100, HidePlayer = false, FOV = math.rad(50), ExposureHold = true}:Activate()
		field = screen_fields.Add{
			Position = chest,
			Duration = 1000,
			Attack = 0.0003,
			Radius = HERO_RADIUS,
			Expand = false,
			Thickness = 0.2,
			Darken = 0.995,
			Brightness = 0,
		}
	end

	local shown = weapons.Guide and weapons.Guide.GetPlaying() == subject
	show = math.lerp(1 - math.exp(-dt * SHOW_SPEED), show, shown and 1 or 0)

	-- it stays on its side however they turn during the combo
	if not shown and show < 0.05 or show_forward:GetLength() == 0 then
		show_forward:CopyFrom(forward)
	end

	local angle = show * SHOW_SIDE
	local side = show_forward:GetCross(UP)
	local around = show_forward * math.cos(angle) + side * math.sin(angle)
	local follow = 1 - math.exp(-dt * FOLLOW_SPEED)
	focus = focus:GetLerped(show, chest)
	view_position = view_position:GetLerped(
		follow,
		focus + around * math.lerp(show, DISTANCE + length * LENGTH_DISTANCE, SHOW_DISTANCE) + UP * LIFT
	)
	view_aim = view_aim:GetLerped(follow, focus)
	field.Radius = math.lerp(show, HERO_RADIUS, SHOW_RADIUS)
	view:SetPosition(view_position)
	view:SetRotation(Quat():SetLookDirection((view_aim - view_position):GetNormalized()))
	field.position:CopyFrom(chest)
	field.age = math.min(field.age, HERO_HOLD_AGE)
end)
