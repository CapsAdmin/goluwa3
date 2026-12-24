-- what somebody says: the name over a thin line, the words under it, and a soft shade behind the words
local render2d = import("goluwa/render2d/render2d.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local Color = import("goluwa/structs/color.lua")
local TEXT_SIZE = 29
local NAME_SIZE = 19
local LINE_HEIGHT = 36
-- under the line and over it
local RULE_GAP = 19
local NAME_GAP = 3
local MAX_WIDTH = 800
local RULE_WIDTH = 380
local SHADE = 0.325
local SHADE_SCALE = 1.5
local CACHE_SIZE = 32
local subtitles = {}
local shadow_color = Color(0, 0, 0, 0.9)
local wrapped = {}
local wrapped_count = 0
local rule_texture
local shade_texture

local function fill_lines(words, font, size, weight, width)
	local lines = {}
	local current

	for _, word in ipairs(words) do
		local candidate = current and current .. " " .. word or word

		if current and render2d.GetTextSize(candidate, font, size, weight) > width then
			lines[#lines + 1] = current
			current = word
		else
			current = candidate
		end
	end

	lines[#lines + 1] = current
	return lines
end

-- as narrow as it gets without another line, so that the lines are about as long
local function wrap(text, font, size, weight, width)
	local words = {}

	for word in text:gmatch("%S+") do
		words[#words + 1] = word
	end

	local lines = fill_lines(words, font, size, weight, width)
	local low, high = 0, width

	for _ = 1, 7 do
		local middle = (low + high) / 2
		local candidate = fill_lines(words, font, size, weight, middle)

		if #candidate > #lines then
			low = middle
		else
			lines, high = candidate, middle
		end
	end

	local widest = 0

	for _, line in ipairs(lines) do
		widest = math.max(widest, (render2d.GetTextSize(line, font, size, weight)))
	end

	return {lines = lines, width = widest}
end

local function get_wrapped(text, font, size, weight, width)
	local key = text .. "\0" .. font .. "\0" .. size .. "\0" .. width
	local found = wrapped[key]

	if found then return found end

	if wrapped_count >= CACHE_SIZE then
		wrapped = {}
		wrapped_count = 0
	end

	found = wrap(text, font, size, weight, width)
	wrapped[key] = found
	wrapped_count = wrapped_count + 1
	return found
end

local function get_rule_texture()
	rule_texture = rule_texture or
		render2d.CreateGradient{
			mode = "linear",
			angle = 90,
			width = 256,
			height = 1,
			stops = {
				{pos = 0, color = Color(1, 1, 1, 0)},
				{pos = 0.28, color = Color(1, 1, 1, 1)},
				{pos = 0.72, color = Color(1, 1, 1, 1)},
				{pos = 1, color = Color(1, 1, 1, 0)},
			},
		}
	return rule_texture
end

-- flat in the middle and gone at the edge without a visible end
local function get_shade_texture()
	if not shade_texture then
		local stops = {}

		for i = 0, 8 do
			local t = i / 8
			stops[#stops + 1] = {pos = t, color = Color(1, 1, 1, (math.cos(t * math.pi) + 1) / 2)}
		end

		shade_texture = render2d.CreateGradient{mode = "radial", width = 128, height = 128, stops = stops}
	end

	return shade_texture
end

local function draw_text(text, x, baseline, size, S, font, weight, color)
	render2d.DrawText{
		text = text,
		x = x,
		y = baseline,
		align_x = "center",
		align_y = "baseline",
		font = font,
		weight = weight,
		size = size * S,
		foreground_color = color,
		softness = 0,
		shadow_x = 0,
		shadow_y = (size * 0.05 + 1) * S,
		shadow_color = shadow_color,
		shadow_softness = math.max(size * 0.17 * S, 2),
	}
end

-- draws a spoken line above bottom, returning the top of what it drew
function subtitles.Draw(name, text, bottom)
	local w, h = render2d.GetSize()
	local S = h / 1080
	local active = theme.active
	local font, weight = active:GetTextStyle("caption")
	local name_font, name_weight = active:GetTextStyle("body")
	local light = active:GetColor("text_on_dark")
	local accent = active:GetColor("primary")
	local block = get_wrapped(text, font, TEXT_SIZE * S, weight, math.min(MAX_WIDTH * S, w * 0.9))
	local ascent, descent = render2d.GetTextMetrics(font, TEXT_SIZE * S, weight)
	local name_ascent, name_descent = render2d.GetTextMetrics(name_font, NAME_SIZE * S, name_weight)
	local x = w / 2
	-- the words go from the ascent of the first line to the descent of the last
	local baseline = bottom - descent - (#block.lines - 1) * LINE_HEIGHT * S
	local words_top = baseline - ascent
	local words_h = bottom - words_top
	local shade_w = (block.width * 1.4 + 120 * S) * SHADE_SCALE
	local shade_h = (words_h * 1.35 + 43 * S) * SHADE_SCALE
	render2d.SetTexture(get_shade_texture())
	render2d.SetColor(0, 0, 0, SHADE)
	render2d.DrawRectf(x - shade_w / 2, words_top + (words_h - shade_h) / 2, shade_w, shade_h)
	local rule_w = RULE_WIDTH * S
	local rule_y = words_top - RULE_GAP * S
	render2d.SetTexture(get_rule_texture())
	render2d.SetColor(accent.r, accent.g, accent.b, 0.9)
	render2d.DrawRectf(x - rule_w / 2, rule_y, rule_w, math.max(1.5 * S, 1))
	render2d.SetTexture(nil)
	local name_baseline = rule_y - NAME_GAP * S - name_descent
	draw_text(
		name,
		x,
		name_baseline,
		NAME_SIZE,
		S,
		name_font,
		name_weight,
		accent:GetLerped(0.3, light)
	)

	for i, line in ipairs(block.lines) do
		draw_text(line, x, baseline + (i - 1) * LINE_HEIGHT * S, TEXT_SIZE, S, font, weight, light)
	end

	return name_baseline - name_ascent
end

return subtitles
