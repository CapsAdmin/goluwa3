-- who killed whom
local render2d = import("goluwa/render2d/render2d.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local killfeed = import("lua/killfeed.lua")
-- on a screen that is 1080 high
local MARGIN = 20
local PADDING = 12
-- the band fades out over this in front of the text
local FADE_WIDTH = 60
local ROW_HEIGHT = 28
local ROW_GAP = 5
local FONT_SIZE = 18
local FADE_TIME = 0.5
local parts_scratch = {}
local killfeed_rows = {}

-- how much of the corner the rows take
function killfeed_rows.GetHeight(entries, screen_h)
	return #entries * (ROW_HEIGHT + ROW_GAP) * screen_h / 1080
end

function killfeed_rows.Draw(entries, screen_w, screen_h, now)
	while entries[1] and now - entries[1].time > killfeed.Duration + FADE_TIME do
		table.remove(entries, 1)
	end

	local active = theme.active
	local TEXT = active:GetColor("text_on_dark")
	local KILLER = active:GetColor("neutral")
	local VICTIM = active:GetColor("negative")
	local font, weight = active:GetTextStyle("body")
	local S = screen_h / 1080
	local margin, padding, row_height, size = MARGIN * S, PADDING * S, ROW_HEIGHT * S, FONT_SIZE * S
	local y = margin

	for _, entry in ipairs(entries) do
		local alpha = math.min((entry.time + killfeed.Duration + FADE_TIME - now) / FADE_TIME, 1)
		local parts = parts_scratch

		if entry.killer == "" then
			parts[1], parts[2], parts[3], parts[4], parts[5], parts[6] = entry.victim, VICTIM, " died", TEXT, nil, nil
		else
			parts[1], parts[2], parts[3], parts[4], parts[5], parts[6] = entry.killer, KILLER, " killed ", TEXT, entry.victim, VICTIM
		end

		local width = padding * 2

		for i = 1, 5, 2 do
			if parts[i] then
				width = width + render2d.GetTextSize(parts[i], font, size, weight)
			end
		end

		local x = screen_w - margin - width
		active:DrawHudBand(
			x - FADE_WIDTH * S,
			y,
			width + FADE_WIDTH * S,
			row_height,
			{alpha = alpha, side = "right"}
		)
		x = x + padding

		for i = 1, 5, 2 do
			if parts[i] then
				render2d.DrawText{
					text = parts[i],
					font = font,
					weight = weight,
					x = x,
					y = y + (row_height - size) / 2 - 2 * S,
					size = size,
					foreground_color = parts[i + 1],
					alpha = alpha,
				}
				x = x + render2d.GetTextSize(parts[i], font, size, weight)
			end
		end

		y = y + row_height + ROW_GAP * S
	end
end

return killfeed_rows
