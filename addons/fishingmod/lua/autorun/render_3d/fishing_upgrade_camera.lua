local event = import("goluwa/event.lua")
local players = import("goluwa/network/players.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local View = import("goluwa/render3d/core/view.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local AABB = import("goluwa/structs/aabb.lua")
local visual_bounds = import("lua/visual_bounds.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local upgrade_menu = import("lua/fishing/upgrade_menu.lua")
-- while the merchant's upgrades are open he holds up your rod, and the camera eases round to face him, framing him and
-- the rod in the left of the view beside the panel: the longer the rod, the further back it pulls and the narrower it
-- zooms, so a long rod stays in view without him shrinking away. On closing it eases back to the player's eye
local UP = Vec3(0, 1, 0)
local HAND = "ValveBiped.Bip01_R_Hand"
-- the held rod in the merchant's frame: from his right hand, moved out to his side so it stands beside him, upright
-- and leaning out
local HOLD_OFFSET = Vec3(0.25, 0, 0)
local HOLD_ROTATION = QuatDeg3(75, 0, -15)
local WIDE_FOV = math.rad(50)
local NARROW_FOV = math.rad(25)
-- the radius of what is framed at which the view is fully wide, and the share of the view's height it fills
local WIDE_RADIUS = 1.4
local FILL = 0.85
-- where across the view the framed center sits, -1 the left edge and 1 the right
local SCREEN_X = -0.35
local FOLLOW_SPEED = 5
local RETURN_TIME = 0.4
local bounds = AABB(0, 0, 0, 0, 0, 0)
local hand = Matrix44()
local view
local view_position = Vec3()
local view_aim = Vec3()
local view_fov = WIDE_FOV
local returning
local held

local function hold_rod(merchant)
	if not held then
		held = Entity.New{
			Name = "merchant_held_rod",
			Parent = merchant,
			Transient = true,
			transform = {Rotation = HOLD_ROTATION},
			prefab = {Path = "fishing_rod_display"},
		}
	end

	fishing.StretchRod(held.prefab, fishing.GetLocalStats().rod_length)
	local matrix = merchant.animator and merchant.animator:GetBoneMatrix(HAND, hand)

	if matrix then
		held.transform:SetPosition(Vec3(matrix:GetTranslation()) + HOLD_OFFSET)
	end
end

local function drop_rod()
	if held then
		held:Remove()
		held = nil
	end
end

local function get_aspect()
	local w, h = render2d.GetSize()
	return w / h
end

event.AddListener("Update", "fishing_upgrade_camera", function(dt)
	local merchant = upgrade_menu.IsOpen() and upgrade_menu.GetMerchant()

	if not (merchant and merchant:IsValid()) then
		if not view then return end

		local rig = players.GetLocal()

		if not returning then
			returning = {
				time = 0,
				position = view_position:Copy(),
				rotation = view:GetRotation():Copy(),
				fov = view_fov,
			}
		end

		returning.time = returning.time + dt
		local t = 1 - (1 - math.min(returning.time / RETURN_TIME, 1)) ^ 3

		if t >= 1 or not rig then
			view:Remove()
			view = nil
			returning = nil
			drop_rod()
			return
		end

		view:SetPosition(returning.position:GetLerped(t, bullets.GetEye(rig)))
		view:SetRotation(returning.rotation:Interpolate(rig.player_input:GetRotation(), t))
		view:SetFOV(returning.fov + (rig.player_input:GetFOV() - returning.fov) * t)
		return
	end

	hold_rod(merchant)

	if returning then
		view_position:CopyFrom(view:GetPosition())
		view_aim:CopyFrom(view_position + view:GetRotation():GetForward())
		returning = nil
	end

	if not view then
		local camera = render3d.GetMainCamera()
		view_position:CopyFrom(camera:GetPosition())
		view_aim:CopyFrom(view_position + camera:GetRotation():GetForward())
		view_fov = camera:GetFOV()
		view = View.New{Priority = 100, ExposureHold = true}:Activate()
	end

	local box = visual_bounds.Get(merchant, bounds)
	local center = box:GetCenter()
	local radius = math.max(
		Vec3(box.max_x - box.min_x, box.max_y - box.min_y, box.max_z - box.min_z):GetLength() / 2,
		0.1
	)
	local fov = math.max(WIDE_FOV * math.min(WIDE_RADIUS / radius, 1), NARROW_FOV)
	local half_tan = math.tan(fov / 2)
	local distance = radius / (half_tan * FILL)
	local forward = merchant.transform:GetWorldRotation():GetForward()
	forward.y = 0
	forward:Normalize()
	local right = (forward * -1):GetCross(UP):GetNormalized()
	local target_aim = center - right * (SCREEN_X * distance * half_tan * get_aspect())
	local follow = 1 - math.exp(-dt * FOLLOW_SPEED)
	view_position = view_position:GetLerped(follow, center + forward * distance)
	view_aim = view_aim:GetLerped(follow, target_aim)
	view_fov = view_fov + (fov - view_fov) * follow
	view:SetPosition(view_position)
	view:SetRotation(Quat():SetLookDirection((view_aim - view_position):GetNormalized()))
	view:SetFOV(view_fov)
end)
