local players = import("goluwa/network/players.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local AABB = import("goluwa/structs/aabb.lua")
local targeting = import("lua/targeting.lua")
local third_person = import("lua/third_person.lua")
local camera_modes = import("lua/camera_modes.lua")
local visual_bounds = import("lua/visual_bounds.lua")
local use_prompt = import("lua/hud/use_prompt.lua")
local usable_component = import("lua/components/usable.lua")
local bounds = AABB(0, 0, 0, 0, 0, 0)
local FADE_IN_SPEED = 6
local FADE_OUT_SPEED = 3
local current
local last_center
local alpha = 0
local prompt_alpha = 0
local shown = {prompt = ""}

event.AddListener("DrawHUD", "use_hud", function()
	local rig = players.GetLocal()

	if
		not (
			rig and
			rig:IsValid()
		) or
		third_person.IsHudHidden() or
		camera_modes.IsHudHidden()
	then
		return
	end

	local dt = system.GetUnscaledFrameTime()
	local target = targeting.Get()
	local usable

	if not rig.health:IsDead() and not rig.character_pose:GetSeat():IsValid() then
		usable = usable_component.Find(rig)

		if usable and target and usable.Owner ~= target.Owner then usable = nil end
	end

	local focus = target and target.Owner or usable and usable.Owner

	if focus then
		shown.locked = target ~= nil
		-- a usable may have no body, and no bounds while its model loads
		local box = visual_bounds.Get(focus, bounds) or
			focus.rigid_body and
			focus.rigid_body:GetBroadphaseAABB(nil, nil, bounds)
		last_center = box and box:GetCenter() or focus.transform:GetWorldPosition()
		alpha = math.min(alpha + dt * FADE_IN_SPEED, 1)
	else
		alpha = math.max(alpha - dt * FADE_OUT_SPEED, 0)
	end

	if usable then
		current = usable
		shown.prompt = usable.Prompt
		shown.name = usable.Owner.weapon and usable.Owner.weapon:GetTitle()
		shown.name_color = event.Call("GetUseColor", usable.Owner)
		prompt_alpha = math.min(prompt_alpha + dt * FADE_IN_SPEED, 1)
	else
		prompt_alpha = math.max(prompt_alpha - dt * FADE_OUT_SPEED, 0)
	end

	if alpha <= 0 then return end

	local w, h = render2d.GetSize()
	local screen = render3d.GetMainCamera():WorldPositionToScreen(last_center, w, h)

	if not screen then return end

	local now = system.GetUnscaledElapsedTime()
	shown.alpha = alpha
	shown.prompt_alpha = prompt_alpha
	shown.use_age = current and current:IsValid() and now - current.last_use or math.huge
	use_prompt.Draw(screen.x, screen.y, h / 1080, now, shown)
end)
