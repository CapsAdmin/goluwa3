local event = import("goluwa/event.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local system = import("goluwa/system.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local action_wheel = import("lua/action_wheel.lua")
local FADE_SPEED = 9
local RING = 230
local CELL_WIDTH = 190
local CELL_HEIGHT = 40
local TEXT_SIZE = 19
local alpha = 0

local function draw_text(text, x, y, size, color, alpha, font, weight)
	local w, h = render2d.GetTextSize(text, font, size, weight)
	render2d.DrawText{
		text = text,
		x = x - w / 2,
		y = y - h / 2,
		size = size,
		font = font,
		weight = weight,
		foreground_color = color,
		alpha = alpha,
	}
end

event.AddListener("DrawHUD", "action_wheel", function()
	local open = action_wheel.IsOpen()
	alpha = math.clamp(
		alpha + (
				(
					open and
					1 or
					0
				) - alpha
			) * math.min(system.GetUnscaledFrameTime() * FADE_SPEED, 1),
		0,
		1
	)

	if alpha < 0.01 and not open then
		alpha = 0
		return
	end

	local state = action_wheel.GetState()
	local active = theme.active
	local text_color = active:GetColor("text_on_dark")
	local gold = active:GetColor("neutral")
	local on_color = active:GetColor("positive")
	local font, weight = active:GetTextStyle("body_strong")
	local screen_w, screen_h = render2d.GetSize()
	local S = screen_h / 1080
	local cx, cy = screen_w / 2, screen_h / 2
	local first, last = action_wheel.GetPageRange()
	local count = last - first + 1
	render2d.SetTexture(nil)
	active:DrawReticle(
		cx,
		cy,
		90 * S,
		{kind = "prompt", alpha = alpha, time = system.GetUnscaledElapsedTime()}
	)
	-- where the mouse points
	local reach = 45 * S / action_wheel.Radius
	active:DrawReticle(
		cx + state.cursor.x * reach,
		cy + state.cursor.y * reach,
		18 * S,
		{kind = "target", alpha = alpha, time = system.GetUnscaledElapsedTime()}
	)

	if count <= 0 then
		local w, h = 260 * S, CELL_HEIGHT * S
		active:DrawHudPanel(cx - w / 2, cy - (RING * S) - h / 2, w, h, {alpha = alpha, opacity = 0.7})
		draw_text(
			"Nothing to do",
			cx,
			cy - RING * S,
			TEXT_SIZE * S,
			text_color,
			alpha,
			font,
			weight
		)
		return
	end

	for i = first, last do
		local entry = state.entries[i]
		local angle = (i - first) / count * math.pi * 2
		local hovered = state.hovered == i
		local grow = hovered and 1.1 or 1
		local w, h = CELL_WIDTH * S * grow, CELL_HEIGHT * S * grow
		-- wider than high, as the screen is
		local x = cx + math.sin(angle) * RING * 1.3 * S
		local y = cy - math.cos(angle) * RING * S
		local shown = (entry.Dim and not hovered) and alpha * 0.55 or alpha
		active:DrawHudPanel(
			x - w / 2,
			y - h / 2,
			w,
			h,
			{
				alpha = shown,
				opacity = hovered and 0.95 or 0.65,
				accent = entry.Active and on_color or hovered and gold or nil,
				accent_side = "bottom",
			}
		)
		draw_text(
			entry.Name,
			x,
			y,
			TEXT_SIZE * S * grow,
			entry.Active and on_color or hovered and gold or text_color,
			shown,
			font,
			weight
		)
	end

	local pages = action_wheel.GetPageCount()

	if pages > 1 then
		draw_text(
			state.page .. " / " .. pages,
			cx,
			cy + 75 * S,
			16 * S,
			text_color,
			alpha,
			font,
			weight
		)
	end
end)
