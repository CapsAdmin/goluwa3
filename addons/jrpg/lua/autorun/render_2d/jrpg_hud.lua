local players = import("goluwa/network/players.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = RENDER_3D and import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local AABB = import("goluwa/structs/aabb.lua")
local hitmarkers = import("lua/hitmarkers.lua")
local targeting = import("lua/targeting.lua")
local third_person = import("lua/third_person.lua")
local battlecam = import("lua/battlecam.lua")
local inventory_menu = import("lua/inventory_menu.lua")
local dialog = import("lua/dialog.lua")
local PlayerStatus = import("lua/hud/player_status.lua")
local entity_bar = import("lua/hud/entity_bar.lua")
local boss_bar = import("lua/hud/boss_bar.lua")
local ComboList = import("lua/hud/combo_list.lua")
local combo = import("lua/jrpg/combo.lua")
local killfeed = import("lua/killfeed.lua")
local killfeed_rows = import("lua/hud/killfeed.lua")

-- with and without rpg mode
function third_person.IsDefaultHudReplaced(rig)
	return true
end

local visual_bounds = import("lua/visual_bounds.lua")
local Health = import("lua/components/health.lua")
local NPC_LIFT = 0.25
local NPC_VISIBLE_TIME = 5
local NPC_FADE_TIME = 0.5
local NPC_LINGER = 2.5
local LETTERBOX = 0.11
local LETTERBOX_SPEED = 12
local bounds = AABB(0, 0, 0, 0, 0, 0)
local status = PlayerStatus.New()
local combo_list = ComboList.New()
local letterbox = 0
local records = table.weak("k")
local tracked = {}

local function get_record(health)
	local record = records[health]

	if record then return record end

	record = entity_bar.New(health)
	record.health_component = health
	record.anchor = Vec3()
	records[health] = record
	tracked[#tracked + 1] = record
	return record
end

local function draw_bar_at(camera, record, alpha, is_target, w, h, S, now)
	local screen = camera:WorldPositionToScreen(record.anchor, w, h)

	if screen then
		entity_bar.Draw(record, screen.x, screen.y, alpha, is_target, S, now)
	end
end

local function update_anchor(record, owner)
	local box = visual_bounds.GetCore(owner, bounds) or
		visual_bounds.Get(owner, bounds) or
		(
			owner.rigid_body and
			owner.rigid_body:GetBroadphaseAABB(nil, nil, bounds)
		)

	if box then
		record.anchor:Set(
			(box.min_x + box.max_x) * 0.5,
			box.max_y + NPC_LIFT,
			(box.min_z + box.max_z) * 0.5
		)
	end
end

local function draw_npcs(rig, camera, w, h, now, dt)
	local S = h / 1080
	local target = targeting.Get()
	local target_owner = target and target.Owner

	for _, health in ipairs(Health.Instances) do
		local owner = health.Owner

		if
			owner ~= rig and
			owner.rigid_body and
			owner.transform and
			not health:IsDead()
			and
			not boss_bar.IsShownFor(owner)
		then
			local record = get_record(health)
			entity_bar.Update(record, health, now, dt)
			local is_target = owner == target_owner
			local alpha = is_target and
				1 or
				math.min((record.time + NPC_VISIBLE_TIME + NPC_FADE_TIME - now) / NPC_FADE_TIME, 1)

			if record.status and next(record.status.amounts) then
				alpha = math.max(alpha, 1)
			end

			if record.stagger and record.stagger:IsStaggered() then alpha = 1 end

			if alpha > 0 then
				record.name = owner:GetName()
				update_anchor(record, owner)
				draw_bar_at(camera, record, alpha, is_target, w, h, S, now)
			end
		end
	end

	for i = #tracked, 1, -1 do
		local record = tracked[i]
		local health = record.health_component

		if not health:IsValid() or health:IsDead() then
			if not record.removed_time and now - record.time > NPC_VISIBLE_TIME then
				record.removed_time = now - NPC_LINGER
			end

			record.removed_time = record.removed_time or now
			local age = now - record.removed_time
			local alpha = math.min((NPC_LINGER - age) / NPC_FADE_TIME, 1)

			if alpha <= 0 then
				table.remove(tracked, i)
			else
				entity_bar.UpdateGone(record, dt)

				if health:IsValid() then update_anchor(record, health.Owner) end

				draw_bar_at(camera, record, alpha, false, w, h, S, now)
			end
		end
	end
end

local function draw_letterbox(w, h, dt)
	local target = battlecam.IsHudHidden() and LETTERBOX or 0
	letterbox = letterbox + (target - letterbox) * math.min(dt * LETTERBOX_SPEED, 1)
	local bar = letterbox * h

	if bar < 0.5 then return end

	render2d.SetTexture(nil)
	render2d.SetColor(0, 0, 0, 1)
	render2d.DrawRect(0, 0, w, bar)
	render2d.DrawRect(0, h - bar, w, bar)
end

event.AddListener("DrawHUD", "jrpg_hud", function(dt)
	local rig = players.GetLocal()

	if not rig or third_person.IsHudHidden() then return end

	dt = system.GetFrameTime()
	local now = system.GetElapsedTime()
	local w, h = render2d.GetSize()
	local camera = render3d.GetMainCamera()
	combo.Local:Update(now, dt)
	status:DrawVignette(rig, w, h, now)

	if rig.rpg then draw_letterbox(w, h, dt) end

	if battlecam.IsHudHidden() then return end

	draw_npcs(rig, camera, w, h, now, dt)
	boss_bar.Draw(w, h, now, dt)

	-- the black bars would cut them off
	if dialog.HasBars() and not rig.health:IsDead() then return end

	-- its panels are where these are
	if inventory_menu.IsOpen() then return end

	status:Draw(rig, w, h, now, dt)
	combo_list:Draw(combo.Local, w, h, now, dt, killfeed_rows.GetHeight(killfeed.Entries, h))
end)

if render3d then
	local function project(position)
		local screen = render3d.GetMainCamera():WorldPositionToScreen(position, render2d.GetSize())

		if screen then return screen.x, screen.y end
	end

	-- after everything else of the hud, so that nothing covers a number
	event.AddListener(
		"DrawHUD",
		"jrpg_hitmarkers",
		function()
			if third_person.IsHudHidden() then return end

			hitmarkers.Draw(project, system.GetElapsedTime(), system.GetFrameTime())
		end,
		{priority = -100}
	)
end
