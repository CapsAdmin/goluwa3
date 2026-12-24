local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local system = import("goluwa/system.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local dialog = import("lua/dialog.lua")
local subtitles = import("lua/subtitles.lua")
local BAR_HEIGHT = 0.09
local BAR_TIME = 0.8
local CHOICE_SIZE = 27
local CHOICE_PADDING = 12
local FADE_SPEED = 8
local state = dialog.GetState()
local text_alpha = 0
local choice_rects = {}
local hovered

event.AddListener("DrawHUD", "dialog_hud", function()
	local dt = system.GetUnscaledFrameTime()
	local bars = math.clamp(state.bars + (state.active and dt or -dt) / BAR_TIME, 0, 1)
	state.bars = bars

	if bars <= 0 then return end

	local w, h = render2d.GetSize()
	local S = h / 1080
	local ease = bars * bars * (3 - 2 * bars)
	local active = theme.active
	local light = active:GetColor("text_on_dark")
	local font, weight = active:GetTextStyle("caption")
	render2d.SetTexture(nil)
	render2d.SetColor(0, 0, 0, 1)
	render2d.DrawRect(0, 0, w, h * BAR_HEIGHT * ease)
	render2d.DrawRect(0, h - h * BAR_HEIGHT * ease, w, h * BAR_HEIGHT * ease)

	if not state.active then return end

	text_alpha = math.min(text_alpha + dt * FADE_SPEED, 1)

	if state.phase == "speak" and state.text then
		subtitles.Draw(
			state.speaker == state.npc and state.script.Name or "You",
			state.text,
			h - h * BAR_HEIGHT - 50 * S
		)
		return
	end

	if state.phase ~= "choose" then return end

	local size = CHOICE_SIZE * S
	local padding = CHOICE_PADDING * S
	local row = size * 1.2 + padding * 2
	local width = 0

	for _, entry in ipairs(state.choices) do
		width = math.max(width, render2d.GetTextSize(entry.Text, font, size, weight))
	end

	width = width + size * 3
	local x = (w - width) / 2
	local y = h - h * BAR_HEIGHT - 40 * S - row * #state.choices
	local mouse = system.GetWindow():GetMousePosition()
	local moved = hovered ~= nil and (mouse.x ~= hovered.x or mouse.y ~= hovered.y)
	hovered = hovered or {x = mouse.x, y = mouse.y}

	for i, entry in ipairs(state.choices) do
		local top = y + (i - 1) * row
		choice_rects[i] = {x, top, width, row}

		if
			moved and
			mouse.x >= x and
			mouse.x <= x + width and
			mouse.y >= top and
			mouse.y < top + row
		then
			state.selected = i
		end

		local selected = i == state.selected
		active:DrawHudPanel(
			x,
			top + 2,
			width,
			row - 4,
			{alpha = text_alpha, opacity = selected and 0.8 or 0.45}
		)
		active:DrawKeycap(
			x + padding,
			top + padding * 0.6,
			size * 1.3,
			row - padding * 1.2,
			tostring(i),
			size,
			text_alpha
		)
		render2d.DrawText{
			text = entry.Text,
			x = x + padding * 2 + size * 1.3,
			y = top + (row - select(2, render2d.GetTextSize(entry.Text, font, size, weight))) / 2,
			font = font,
			weight = weight,
			size = size,
			foreground_color = selected and active:GetColor("gold") or light,
			alpha = text_alpha * (selected and 1 or 0.8),
		}
	end

	hovered.x, hovered.y = mouse.x, mouse.y
end)

event.AddListener("MouseInput", "dialog_hud", function(key, press)
	if not state.active or state.phase ~= "choose" or not press or key ~= "button_1" then
		return
	end

	local mouse = system.GetWindow():GetMousePosition()

	for i = 1, #state.choices do
		local rect = choice_rects[i]

		if
			mouse.x >= rect[1] and
			mouse.x <= rect[1] + rect[3] and
			mouse.y >= rect[2] and
			mouse.y < rect[2] + rect[4]
		then
			dialog.Pick(i)
			return true
		end
	end
end)

event.AddListener("DialogStarted", "dialog_hud", function()
	text_alpha = 0
	hovered = nil
end)
