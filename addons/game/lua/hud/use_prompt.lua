-- what is looked at: a reticle on it, and what the use key does to it
local render2d = import("goluwa/render2d/render2d.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local KEY = "E"
local TEXT_SIZE = 22
local NAME_SIZE = 19
local KEY_SIZE = 16
local KEY_BOX = 24
local BAND_HEIGHT = 36
local BASE_SIZE = 60
local TARGET_SIZE = 44
local PULSE_TIME = 0.35
local use_prompt = {}

local function draw_text(text, x, middle, size, S, style, color, alpha)
	local w, h = render2d.GetTextSize(text, style.font, size * S, style.weight)
	render2d.DrawText{
		text = text,
		x = x,
		y = middle - h / 2,
		font = style.font,
		weight = style.weight,
		size = size * S,
		foreground_color = color,
		background_color = style.shadow,
		softness = size * S * 0.16,
		blur_intensity = 1.2,
		alpha = alpha,
	}
	return w
end

local style = {}

-- x, y is the middle of it on the screen. state: alpha, prompt_alpha, locked: the battlecam holds it, use_age: seconds
-- since it was used, prompt, name, name_color
function use_prompt.Draw(x, y, S, now, state)
	local active = theme.active
	local ease = state.alpha * state.alpha
	local pulse = math.max(1 - (state.use_age or math.huge) / PULSE_TIME, 0)
	local size = state.locked and TARGET_SIZE or BASE_SIZE
	local motion = size / BASE_SIZE
	active:DrawReticle(
		x,
		y,
		(size + ((1 - ease) * 50 + pulse * 30) * motion) * S,
		{kind = state.locked and "target" or "prompt", alpha = ease, time = now}
	)

	if state.prompt_alpha <= 0 then return end

	ease = state.prompt_alpha * state.prompt_alpha
	local light = active:GetColor("text_on_dark")
	style.font, style.weight = active:GetTextStyle("body")
	style.shadow = active:GetColor("actual_black")
	local text = state.prompt:sub(1, 1):upper() .. state.prompt:sub(2)
	local text_w = render2d.GetTextSize(text, style.font, TEXT_SIZE * S, style.weight)
	local name_w = state.name and
		render2d.GetTextSize(state.name, style.font, NAME_SIZE * S, style.weight) + 12 * S or
		0
	local left = x - 30 * S
	local middle = y - (size * 0.57 + 34 + pulse * 15) * S
	local height = BAND_HEIGHT * S
	active:DrawHudBand(
		left,
		middle - height / 2,
		(KEY_BOX + 80) * S + text_w + name_w,
		height,
		{alpha = ease, opacity = 0.55}
	)
	local box = KEY_BOX * S
	active:DrawKeycap(left + 10 * S, middle - box / 2, box, box, KEY, KEY_SIZE * S, ease)
	left = left + (KEY_BOX + 20) * S
	left = left + draw_text(text, left, middle, TEXT_SIZE, S, style, light, ease) + 12 * S

	if state.name then
		-- lighter, a deep color is lost on the band
		local color = state.name_color and state.name_color:GetLerped(0.35, light) or light
		draw_text(state.name, left, middle + S, NAME_SIZE, S, style, color, ease)
	end
end

return use_prompt
