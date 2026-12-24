-- the quick selection: what the hands can hold in a list that moves under the one in the right hand
local render2d = import("goluwa/render2d/render2d.lua")
local Color = import("goluwa/structs/color.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local weapon_categories = import("lua/weapon_categories.lua")
local kit = import("lua/hud/kit.lua")
local INK, WHITE, LABEL, EDGE = kit.INK, kit.WHITE, kit.LABEL, kit.EDGE
local GLASS_LIGHT = Color.FromHex("#1d4a78")
local STEP = 34
-- the one in the hand has more room around it
local GAP = 5
-- how many show on each side of it, with one more that is fading
local REACH = 2
local BAND = 38
local TEXT_X = 60
local ICON_X = 38
local SCROLL_SPEED = 12
local WeaponList = {}
WeaponList.__index = WeaponList

function WeaponList.New()
	return setmetatable({weapons = {}, icon_colors = {}}, WeaponList)
end

function WeaponList:GetIconColor(info)
	local base = weapon_categories.Get(info:GetCategory()).Color

	if info:GetCategory() == "magic" then
		base = damage_types.GetColor(info.Attributes[1] or "generic")
	end

	local color = self.icon_colors[base]

	if not color then
		color = base:GetLerped(0.4, WHITE)
		self.icon_colors[base] = color
	end

	return color
end

function WeaponList:Scroll(selected, count, wraps, dt)
	local last = self.selected or selected
	local target = self.target or selected

	if not wraps or count ~= self.count then
		target = selected
	elseif selected ~= last then
		target = target + math.wrapped_delta(last, selected, count)
	end

	local scroll = self.scroll or target

	-- another number of weapons is another list
	if count ~= self.count then scroll = target end

	self.selected, self.target, self.count = selected, target, count
	self.scroll = scroll + (target - scroll) * math.min(dt * SCROLL_SPEED, 1)
	return self.scroll
end

local icon_size = Vec2()
local icon = {inset = 0}

function WeaponList:DrawRow(info, y, size, alpha)
	icon_size.x, icon_size.y = size * 0.84, size * 0.84
	icon.size = size * 0.84
	icon.color = self:GetIconColor(info)
	render2d.PushAlphaMultiplier(alpha)

	-- the number that takes it in the hand
	if info:GetMount() == "hand" then
		kit.Text(tostring(math.floor(info:GetSlot())), 16, y, 13, LABEL, 0.9, 0.5)
	end

	render2d.PushWorldMatrix()
	render2d.Translatef(ICON_X - icon.size / 2, y - icon.size / 2)
	kit.GetStyle():DrawSVGIcon(weapon_categories.Get(info:GetCategory()).Icon, icon_size, icon)
	render2d.PopWorldMatrix()
	render2d.SetTexture(nil)
	local w = kit.Text(info:GetDisplayName(), TEXT_X, y - 1, size, WHITE)
	render2d.PopAlphaMultiplier()
	return w
end

-- x is the left edge, y the middle of the one in the hand
function WeaponList:Draw(holder, x, y, S, dt)
	local weapons = self.weapons
	table.clear(weapons)

	for _, weapon in ipairs(holder:GetWeapons()) do
		if weapon.weapon:CanEquip("right") then weapons[#weapons + 1] = weapon end
	end

	local count = #weapons

	if count == 0 then return end

	local active = holder:GetWeapon("right")
	local left = holder:GetWeapon("left")
	local selected = math.min(self.selected or 1, count)

	for i, weapon in ipairs(weapons) do
		if weapon == active then selected = i end
	end

	-- a short list ends, a long one goes around
	local wraps = count > REACH * 2 + 1
	local scroll = self:Scroll(selected, count, wraps, dt)
	local fade = kit.GetStyle().ButtonFadeOut
	kit.Push(x, y, S, -kit.LEAN)

	if active then
		kit.Rect(0, -BAND / 2, 300, BAND, INK, 0.85, fade)
		kit.Rect(0, -BAND / 2, 270, BAND, GLASS_LIGHT, 0.75, fade)
		kit.Rect(0, -BAND / 2, 240, 1, EDGE, 0.85, fade)
		kit.Rect(0, BAND / 2 - 1, 240, 1, EDGE, 0.85, fade)
		kit.Rect(-3, -BAND / 2, 2, BAND, EDGE, 1)
		kit.Glow(-2, 0, 20, 70, EDGE, 0.5)
	end

	for i, weapon in ipairs(weapons) do
		local offset = i - scroll

		if wraps then offset = (offset + count / 2) % count - count / 2 end

		local distance = math.abs(offset)
		local alpha = math.clamp(REACH + 1 - distance, 0, 1) * (1 - 0.2 * math.min(distance, REACH))

		if alpha > 0.01 then
			local near = math.max(1 - distance, 0)
			local row_y = offset * STEP + math.clamp(offset, -1, 1) * GAP

			if near < 0.5 or not active then
				kit.Rect(0, row_y - 14, 210, 28, INK, 0.5 * alpha * (1 - near), fade)
			end

			local w = self:DrawRow(weapon.weapon, row_y, 19 + 6 * near, alpha)

			if weapon == active and near > 0.5 and left and left ~= active then
				kit.Text(left.weapon:GetDisplayName(), TEXT_X + w + 22, 3, 16, LABEL, near * 2 - 1)
			end
		end
	end

	-- a rail that holds the list together
	local top = STEP * REACH + 12
	kit.Line(-9, -top, -9, top, 1, EDGE, 0.4)
	kit.Line(-9, -top, -3, -top - 8, 1, EDGE, 0.4)
	kit.Line(-9, top, -3, top + 8, 1, EDGE, 0.4)
	kit.Pop()
end

return WeaponList
