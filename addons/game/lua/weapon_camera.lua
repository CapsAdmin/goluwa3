local players = import("goluwa/network/players.lua")
local pvars = import("goluwa/cli/pvars.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local camera_modes = import("lua/camera_modes.lua")
-- a weapon may take over the camera while it is held in the right hand. Its entity answers the local events
-- HasWeaponCamera(holder) with true while it wants the view, OnWeaponCamera(view, holder, dt) by changing the view in
-- place (it starts as the first person one: Position, Rotation, FOV, NearZ, and FirstPerson, false to show the
-- holder's body) and OnWeaponCameraDisabled when another camera takes over, to drop its smoothing
local weapon_camera = {Priority = 50}
local enabled = pvars.Setup2{
	key = "cl_weapon_camera",
	category = "Game",
	group = "Camera",
	default = true,
	help = "let weapons that have a camera of their own, such as the fishing rod, take over the view",
}
local view = {Position = Vec3(), FOV = 0, NearZ = 0, FirstPerson = true}

local function get_weapon()
	local rig = players.GetLocal()
	local holder = rig and rig.weapon_holder
	local weapon = holder and holder:GetWeapon("right")
	return weapon and weapon:IsValid() and weapon or nil, rig
end

function weapon_camera.IsEnabled()
	if not enabled:Get() then return false end

	local weapon, rig = get_weapon()
	return weapon ~= nil and weapon:CallLocalEvent("HasWeaponCamera", rig) == true
end

function weapon_camera.IsFirstPerson()
	return view.FirstPerson
end

function weapon_camera.IsHudHidden()
	return false
end

function weapon_camera.Disable()
	local weapon = get_weapon()

	if weapon then weapon:CallLocalEvent("OnWeaponCameraDisabled") end
end

function weapon_camera.Update(owner, eye, view_offset, aim, aim_fov, velocity, dt)
	local weapon = get_weapon()
	view.Position = eye:Copy()
	view.Rotation = aim:Copy()
	view.FOV = aim_fov
	view.NearZ = 0.05
	view.FirstPerson = true
	weapon:CallLocalEvent("OnWeaponCamera", view, owner, dt)
	return view.Position, view.Rotation, view.FOV, view.NearZ
end

function weapon_camera.AddMouse(delta)
	return false
end

function weapon_camera.ApplyMovement(player_input, dt, attacking) end

function weapon_camera.AdjustCommand(cmd) end

function weapon_camera.AttackTarget(holder, target) end

camera_modes.Register(weapon_camera)
return weapon_camera
