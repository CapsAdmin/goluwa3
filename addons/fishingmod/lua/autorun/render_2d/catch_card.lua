local players = import("goluwa/network/players.lua")
local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local system = import("goluwa/system.lua")
local AABB = import("goluwa/structs/aabb.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local third_person = import("lua/third_person.lua")
local camera_modes = import("lua/camera_modes.lua")
local visual_bounds = import("lua/visual_bounds.lua")
local fishing = import("lua/fishing.lua")
-- what a catch is, how done and what it is worth, under the use reticle while it is looked at, as fishingmod 1 showed it
local TITLE_SIZE = 26
local TEXT_SIZE = 20
local LINE_GAP = 4
local PADDING = 14
local OFFSET = 56
local FADE_IN_SPEED = 6
local FADE_OUT_SPEED = 3
local bounds = AABB(0, 0, 0, 0, 0, 0)
local looked_at
local shown
local alpha = 0

local function find_item(entity)
	while entity and entity:IsValid() do
		if entity.fishing_item then return entity.fishing_item end

		entity = entity:GetParent()
	end
end

event.AddListener("UseAim", "fishing_catch_card", function(user, origin, direction, hit)
	if user ~= players.GetLocal() then return end

	local item = hit and find_item(hit.entity)
	looked_at = item and fishing.GetInfo(item:GetClass()).Catch and item or nil
end)

local function get_lines(item)
	local lines = {
		{text = fishing.GetInfo(item:GetClass()).Label, size = TITLE_SIZE, strong = true},
	}
	lines[#lines + 1] = {text = "it is " .. fishing.GetDoneness(item.Cooked)}
	local catcher = item:GetCatcher()

	if catcher then
		lines[#lines + 1] = {text = catcher:GetName() .. " caught this"}
	end

	local low, high = fishing.GetValueRange(item)
	lines[#lines + 1] = {
		text = low == high and "worth $" .. low or "worth $" .. low .. " to $" .. high,
		money = true,
	}
	return lines
end

event.AddListener("DrawHUD", "fishing_catch_card", function()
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

	if looked_at and looked_at:IsValid() and not rig.health:IsDead() then
		shown = looked_at
		alpha = math.min(alpha + dt * FADE_IN_SPEED, 1)
	else
		alpha = math.max(alpha - dt * FADE_OUT_SPEED, 0)
	end

	if alpha <= 0 or not (shown and shown:IsValid()) then return end

	local box = visual_bounds.Get(shown.Owner, bounds)
	local center = box and box:GetCenter() or shown:GetPosition()
	local w, h = render2d.GetSize()
	local screen = render3d.GetMainCamera():WorldPositionToScreen(center, w, h)

	if not screen then return end

	local ease = alpha * alpha
	local active = theme.active
	local light = active:GetColor("text_on_dark")
	local lines = get_lines(shown)
	local width, height = 0, 0

	for _, line in ipairs(lines) do
		line.font, line.weight = active:GetTextStyle(line.strong and "body_strong" or "body")
		line.size = line.size or TEXT_SIZE
		line.w, line.h = render2d.GetTextSize(line.text, line.font, line.size, line.weight)
		width = math.max(width, line.w)
		height = height + line.h + LINE_GAP
	end

	height = height - LINE_GAP
	local x = screen.x - width / 2
	local y = screen.y + OFFSET * h / 1080
	active:DrawHudPanel(
		x - PADDING,
		y - PADDING / 2,
		width + PADDING * 2,
		height + PADDING,
		{alpha = ease, opacity = 0.55}
	)

	for _, line in ipairs(lines) do
		render2d.DrawText{
			text = line.text,
			x = screen.x - line.w / 2,
			y = y,
			font = line.font,
			weight = line.weight,
			size = line.size,
			foreground_color = line.money and active:GetColor("positive") or light,
			alpha = ease,
		}
		y = y + line.h + LINE_GAP
	end
end)
