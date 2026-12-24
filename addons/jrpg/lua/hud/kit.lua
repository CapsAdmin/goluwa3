-- what the elements of the jrpg hud are drawn with: light type, hairlines and dark glass with cut corners. nothing in
-- lua/hud knows about the 3d world: whoever draws an element passes its place on the screen and the time, so they can
-- be drawn anywhere, see lua/examples/hud_gallery.lua
--
-- elements are laid out on a screen that is 1080 high. Push moves to their place and scales, so nothing in between has to
local render2d = import("goluwa/render2d/render2d.lua")
local Color = import("goluwa/structs/color.lua")
local JRPGTheme = import("goluwa/render2d/ui/themes/jrpg.lua")
local jrpg = import("lua/jrpg/jrpg.lua")
local status_effects = import("lua/jrpg/status_effects.lua")
local status_icons = import("lua/hud/status_icons.lua")
local kit = {}
kit.FONT = "Exo 2"
kit.WEIGHT = "Light"
kit.INK = Color.FromHex("#04060d")
kit.WHITE = Color.FromHex("#eef4ff")
kit.MUTED = Color.FromHex("#8fa8c8")
kit.LABEL = Color.FromHex("#6fc3d4")
kit.EDGE = jrpg.Colors.neon
kit.DANGER = jrpg.Colors.danger
-- what is urgent: hard hits, a stagger, the target
kit.HOT = Color.FromHex("#ff7a62")
kit.LOST = Color.FromHex("#b3261c")
kit.HEALTH = Color.FromHex("#86dfb8")
kit.MANA = Color.FromHex("#7db4f2")
kit.STAMINA = Color.FromHex("#f2bd4e")
kit.XP = Color.FromHex("#b79be0")
local INK, WHITE, EDGE = kit.INK, kit.WHITE, kit.EDGE
local GLASS = Color.FromHex("#060b17")
local GLASS_LIGHT = Color.FromHex("#1d4a78")
-- how much an element leans, like a pane turned away from the camera
kit.LEAN = 0.02
local pixel = 1
local style

function kit.GetStyle()
	if not style then
		style = JRPGTheme:CreateObject()
		style:Initialize()
	end

	return style
end

function kit.Push(x, y, S, lean)
	render2d.PushWorldMatrix()
	render2d.Translatef(x, y)

	if lean then render2d.Shear(0, lean) end

	render2d.Scalef(S, S)
	pixel = 1 / S
end

function kit.Pop()
	render2d.PopWorldMatrix()
end

function kit.SetColor(color, alpha)
	render2d.SetColor(color.r, color.g, color.b, alpha)
end

-- lines never get thinner than a pixel, they would come and go in small windows
function kit.Rect(x, y, w, h, color, alpha, texture)
	if w <= 0 then return end

	render2d.SetTexture(texture)
	kit.SetColor(color, alpha)
	render2d.DrawRectf(x, y, math.max(w, pixel), math.max(h, pixel))
	render2d.SetTexture(nil)
end

local function draw_point(x, y, w, h, color, alpha)
	render2d.SetTexture(kit.GetStyle().Textures.GlowPoint)
	kit.SetColor(color, alpha)
	render2d.DrawRectf(x - w / 2, y - h / 2, w, h)
	render2d.SetTexture(nil)
end

function kit.Glow(x, y, w, h, color, alpha)
	render2d.PushBlendPreset("additive")
	draw_point(x, y, w, h, color, alpha)
	render2d.PopBlendMode()
end

-- darkens what is behind, for what has no glass under it
function kit.Shade(x, y, w, h, alpha)
	draw_point(x, y, w, h, INK, alpha)
end

function kit.Line(x1, y1, x2, y2, width, color, alpha)
	kit.GetStyle():DrawHairline(x1, y1, x2, y2, math.max(width, pixel), color, alpha)
end

function kit.Width(str, size)
	return (render2d.GetTextSize(str, kit.FONT, size, kit.WEIGHT))
end

-- y is the middle of it. align_x is how much of its width is left of x
function kit.Text(str, x, y, size, color, alpha, align_x, glow)
	local w, h = render2d.GetTextSize(str, kit.FONT, size, kit.WEIGHT)
	render2d.DrawText{
		text = str,
		x = x - w * (align_x or 0),
		y = y - h / 2,
		font = kit.FONT,
		weight = kit.WEIGHT,
		size = size,
		foreground_color = color,
		background_color = glow or INK,
		-- in pixels, it does not scale with the rest
		softness = math.min(size * 0.16, 4) / math.max(pixel, 1),
		blur_intensity = 1.6,
		alpha = alpha or 1,
	}
	return w, h
end

-- a line that is filled up to value. what was lost stays behind it for a while
function kit.Gauge(x, y, w, h, value, trail, color, lost)
	local theme = kit.GetStyle()
	kit.Rect(x - 1, y - 1, w + 2, h + 2, INK, 0.6)
	kit.Rect(x, y, w, h, WHITE, 0.1)

	if trail and trail > value + 0.001 then
		kit.Rect(x + w * value, y, w * (trail - value), h, lost or kit.LOST, 0.95)
	end

	if value <= 0.001 then return end

	kit.Rect(x, y, w * value, h, color, 0.65)
	kit.Rect(x, y, w * value, h, color, 1, theme.ButtonFadeIn)

	if value < 0.995 then
		kit.Rect(x + w * value - 1, y - 1, 1.5, h + 2, theme:GetColor("text_on_dark"), 0.95)
		kit.Glow(x + w * value, y + h / 2, 26, h * 5 + 6, color, 0.5)
	end
end

local pane_cuts = {0, 0, 0, 0}
local pane_layers = {
	{color = GLASS, alpha = 0.62},
	{color = GLASS_LIGHT, alpha = 0.34},
	{color = EDGE, alpha = 0.38, outline_width = -1},
}

-- dark glass with two cut corners that catch light
function kit.Pane(x, y, w, h, cut)
	local theme = kit.GetStyle()
	pane_cuts[1], pane_cuts[3] = cut, cut
	pane_layers[2].texture = theme.ButtonFadeIn
	theme:DrawPlate(x, y, w, h, pane_cuts, pane_layers)
	local reach = w * 0.22
	kit.Line(x + cut, y + 0.5, x + cut + reach, y + 0.5, 1.5, EDGE, 1)
	kit.Line(x + cut, y + 0.5, x + 0.5, y + cut, 1.5, EDGE, 1)
	kit.Line(x + w - cut, y + h - 0.5, x + w - cut - reach, y + h - 0.5, 1.5, EDGE, 1)
	kit.Line(x + w - cut, y + h - 0.5, x + w - 0.5, y + h - cut, 1.5, EDGE, 1)
	render2d.SetTexture(nil)
end

local status_colors = {}
local corners = {0, -1, 1, 0, 0, 1, -1, 0, 0, -1}

-- the outline of a diamond, of which only the last part of the way around from the top is lit
local function draw_outline(x, y, radius, amount, color, alpha)
	local gone = (1 - amount) * 4

	for i = 0, 3 do
		local ax, ay = x + corners[i * 2 + 1] * radius, y + corners[i * 2 + 2] * radius
		local bx, by = x + corners[i * 2 + 3] * radius, y + corners[i * 2 + 4] * radius
		local from = math.clamp(gone - i, 0, 1)
		kit.Line(ax, ay, bx, by, 1, WHITE, 0.22 * alpha)

		if from < 1 then
			kit.Line(
				ax + (bx - ax) * from,
				ay + (by - ay) * from,
				bx,
				by,
				math.max(radius * 0.13, 1.6),
				color,
				alpha
			)
		end
	end
end

-- an icon for every status somebody has, in a diamond whose outline runs out with it. x is the left end of the row, y
-- the middle and radius half the height
function kit.Statuses(amounts, x, y, radius)
	if not amounts then return end

	local theme = kit.GetStyle()

	for _, definition in ipairs(status_effects.List) do
		local amount = amounts[definition.Name]

		if amount and amount > 0 then
			local color = status_colors[definition]

			if not color then
				color = definition.Color:GetLerped(0.35, WHITE)
				status_colors[definition] = color
			end

			local alpha = math.min(amount * 10, 1)
			local middle = x + radius
			render2d.SetTexture(nil)
			kit.SetColor(INK, 0.7 * alpha)
			theme:DrawDiamond(middle, y, radius * 2 ^ 0.5)
			draw_outline(middle, y, radius, math.min(amount, 1), color, alpha)

			if not status_icons.Draw(definition.Name, middle, y, radius * 0.96, color, alpha) then
				kit.Text(definition.Label, middle, y, radius * 0.7, color, alpha, 0.5)
			end

			x = x + radius * 2 + 3
		end
	end
end

return kit
