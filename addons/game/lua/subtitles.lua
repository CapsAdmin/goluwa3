local render2d = import("goluwa/render2d/render2d.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local TEXT_SIZE = 38
local NAME_SIZE = 30
local MAX_WIDTH = 0.7
local subtitles = {}

local function wrap(text, font, size, weight, width)
	local lines = {}
	local current = ""

	for word in text:gmatch("%S+") do
		local candidate = current == "" and word or current .. " " .. word

		if current ~= "" and render2d.GetTextSize(candidate, font, size, weight) > width then
			lines[#lines + 1] = current
			current = word
		else
			current = candidate
		end
	end

	lines[#lines + 1] = current
	return lines
end

-- draws a spoken line above bottom, returning the top of what it drew
function subtitles.Draw(name, text, bottom)
	local w, h = render2d.GetSize()
	local S = h / 1080
	local active = theme.active
	local font, weight = active:GetTextStyle("body_strong")
	local size = TEXT_SIZE * S
	local lines = wrap(text, font, size, weight, w * MAX_WIDTH)
	local line_height = size * 1.25
	local y = bottom - #lines * line_height
	local top = y - NAME_SIZE * S * 1.4
	render2d.DrawText{
		text = name,
		x = w * 0.15,
		y = top,
		font = font,
		weight = weight,
		size = NAME_SIZE * S,
		foreground_color = active:GetColor("gold"),
		background_color = true,
	}

	for i, line in ipairs(lines) do
		render2d.DrawText{
			text = line,
			x = (w - render2d.GetTextSize(line, font, size, weight)) / 2,
			y = y + (i - 1) * line_height,
			font = font,
			weight = weight,
			size = size,
			foreground_color = active:GetColor("text_on_dark"),
			background_color = true,
		}
	end

	return top
end

return subtitles
