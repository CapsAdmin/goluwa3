local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local assets = import("goluwa/assets.lua")
local visual_bounds = import("lua/visual_bounds.lua")
local AABB = import("goluwa/structs/aabb.lua")
local hitmarkers = {}
hitmarkers.Font = "Exo"
hitmarkers.FontWeight = "Bold"
local bounds = AABB(0, 0, 0, 0, 0, 0)
local JITTER = 0.12
local marks = {}
-- of what a stagger multiplied the damage by, next to the number
local MULTIPLIER_SIZE = 0.6
local REPLACE_FADE = 0.1
local FADE = 0.28
-- degrees
local SLANT = -12
local TILT = math.rad(-4)
-- the digits land one after the other, out of a larger size
local LAND = 0.11
local STAGGER = 0.022
local COOL = 0.35
-- up and out of the burst of the hit
local RISE = 110
local DRIFT = 60
-- what hits the same one again within this goes below the number before it, which makes room
local STACK_TIME = 0.8
local STACK = 0.8
local TIERS = {
	{max = 0.25, size = 30, life = 0.75, slam = 0.7, tint = 0.3},
	{max = 0.5, size = 37, life = 0.9, slam = 1, tint = 0.38, line = 0.55},
	{max = 1, size = 46, life = 1.1, slam = 1.4, tint = 0.45, line = 0.8},
	{max = math.huge, size = 60, life = 1.4, slam = 1.9, tint = 0.5, line = 1.1},
}
local HEAL = {size = 26, life = 1, slam = 0.25, tint = 0.6}
local MISSED = {size = 20, life = 0.6, slam = 0.2, tint = 1}
local TEXT = {size = 22, life = 1.5, slam = 0.5, tint = 0.75, line = 0.8}
local DAMAGE_LINE = Color(1, 0.35, 0.3, 1)
local HEAL_LINE = Color(0.4, 1, 0.5, 1)
local STAGGERED = Color(1, 0.4, 0.85, 1)
local MISS = Color(0.75, 0.78, 0.85, 1)
local foreground = Color(1, 1, 1, 1)
local background = Color(0, 0, 0, 1)
-- filled in again for every digit
local glyph = {
	foreground_color = foreground,
	background_color = background,
	skew_x = SLANT,
	blur_intensity = 1.5,
}
local glow_line

local function get_anchor(owner, top)
	local box = visual_bounds.Get(owner, bounds) or
		(
			owner.rigid_body and
			owner.rigid_body:GetBroadphaseAABB(nil, nil, bounds)
		)

	if box then
		local center = box:GetCenter()

		if top then center.y = box.max_y end

		return center
	end

	return owner.transform:GetPosition():Copy()
end

local function add(owner, now, position, tier, text, color)
	local mark = {
		owner = owner,
		tier = tier,
		text = text,
		color = color,
		last_position = position and position:Copy() or get_anchor(owner, false),
		time = now,
		life = tier.life,
		side = math.randomf(-1, 1),
		lift = 0,
		push = 0,
	}
	marks[#marks + 1] = mark
	return mark
end

local function get_tier(fraction)
	for _, tier in ipairs(TIERS) do
		if fraction <= tier.max then return tier end
	end
end

function hitmarkers.Add(owner, amount, max_health, now, position, color, multiplier)
	local tier, text

	if amount == 0 then
		tier, text, color = MISSED, "MISS", MISS
	elseif amount < 0 then
		tier, text, color = HEAL, "+" .. math.ceil(-amount), color or HEAL_LINE
	else
		tier, text, color = get_tier(amount / math.max(max_health, 1)),
		tostring(math.ceil(amount)),
		color or DAMAGE_LINE

		if multiplier then color = STAGGERED end
	end

	for _, other in ipairs(marks) do
		if other.owner == owner and not other.titled and now - other.time < STACK_TIME then
			other.push = other.push + tier.size * STACK
		end
	end

	local mark = add(owner, now, position, tier, text, color)
	mark.multiplier = multiplier and amount > 0 and ("x%.1f"):format(multiplier) or nil
	mark.last_position = mark.last_position + Vec3(
			math.randomf(-JITTER, JITTER),
			math.randomf(-JITTER, JITTER),
			math.randomf(-JITTER, JITTER)
		)
end

function hitmarkers.AddText(owner, text, color, now)
	for _, other in ipairs(marks) do
		if other.owner == owner and other.text == text and not other.fading then
			other.fading = true
			other.life = now - other.time + REPLACE_FADE
		end
	end

	local mark = add(owner, now, get_anchor(owner, true), TEXT, text, color)
	mark.titled = true
	mark.side = 0
end

function hitmarkers.Clear()
	table.clear(marks)
end

local function get_glow_line()
	if not glow_line then
		glow_line = assets.GetTexture(
			"textures/render/glow_line.lua",
			{config = {core_thickness = 1, glow_radius = 9, glow_intensity = 0.2}}
		)
	end

	return glow_line
end

-- it is there at once and thins out while it reaches further
local function draw_line(color, width, y, age, life, alpha)
	local out = 1 - math.exp(-age * 16)
	local thick = 20 * (0.35 + 0.65 * math.exp(-age * 9))
	width = width * (0.5 + 0.5 * out + 0.25 * age / life)
	render2d.PushBlendPreset("additive")
	render2d.SetTexture(get_glow_line())
	render2d.SetColor(color.r, color.g, color.b, alpha * (0.35 + 0.65 * math.exp(-age * 7)))
	render2d.DrawRect(-width / 2, y - thick / 2, width, thick)
	render2d.PopBlendMode()
	render2d.SetTexture(nil)
end

local function draw_glyph(mark, text, x, w, h, age, alpha, size)
	if age < 0 then return end

	local tier, color = mark.tier, mark.color
	local land = math.min(age / LAND, 1)
	local above = (1 - land) ^ 3
	-- white where it lands, and then what it was hit with
	local hot = math.exp(-age / COOL * 3)
	local tint = tier.tint * (1 - hot)
	foreground:Set(1 + (color.r - 1) * tint, 1 + (color.g - 1) * tint, 1 + (color.b - 1) * tint, 1)
	local glow = 0.07 + 0.3 * hot
	background:Set(color.r * glow, color.g * glow, color.b * glow, 1)
	glyph.text = text
	glyph.font = hitmarkers.Font
	glyph.weight = hitmarkers.FontWeight
	glyph.size = size or tier.size
	glyph.x = x
	glyph.y = -h / 2 - above * tier.slam * tier.size * 0.35
	glyph.scale = 1 + above * tier.slam - 0.08 * tier.slam * math.sin(math.clamp((age - LAND) / 0.12, 0, 1) * math.pi)
	glyph.softness = 5 + 7 * hot
	glyph.alpha = alpha * land ^ 0.5
	render2d.DrawText(glyph)
end

function hitmarkers.Draw(camera, screen_w, screen_h, now, dt)
	for i = #marks, 1, -1 do
		local mark = marks[i]
		local age = now - mark.time

		if age > mark.life then
			table.remove(marks, i)
		else
			if mark.titled and mark.owner:IsValid() then
				mark.last_position = get_anchor(mark.owner, true)
			end

			mark.lift = mark.lift + (mark.push - mark.lift) * (1 - math.exp(-16 * dt))
			local screen = camera:WorldPositionToScreen(mark.last_position, screen_w, screen_h)

			if screen then
				local tier, text = mark.tier, mark.text
				local out = 1 - math.exp(-age * 11)
				local left = math.min((mark.life - age) / (mark.fading and REPLACE_FADE or FADE), 1)
				local gone = (1 - left) ^ 2
				render2d.PushWorldMatrix()
				render2d.Translatef(
					screen.x + mark.side * DRIFT * out,
					screen.y - (mark.titled and 0 or RISE * out) - mark.lift - gone * 14
				)
				render2d.Rotate(TILT)
				local font, size, weight = hitmarkers.Font, tier.size, hitmarkers.FontWeight
				local w, h = render2d.GetTextSize(text, font, size, weight)

				if tier.line then
					draw_line(mark.color, w * 1.6 + 260 * tier.line, h * 0.36, age, mark.life, left * tier.line)
				end

				if mark.titled then
					draw_glyph(mark, text, -w / 2, w, h, age, left)
				else
					local x = -w / 2

					for n = 1, #text do
						local character = text:sub(n, n)
						local advance = render2d.GetTextSize(character, font, size, weight)
						draw_glyph(mark, character, x, advance, h, age - (n - 1) * STAGGER, left)
						x = x + advance
					end

					if mark.multiplier then
						local small = tier.size * MULTIPLIER_SIZE
						local small_w, small_h = render2d.GetTextSize(mark.multiplier, font, small, weight)
						draw_glyph(
							mark,
							mark.multiplier,
							x + small * 0.35,
							small_w,
							small_h,
							age - #text * STAGGER,
							left,
							small
						)
					end
				end

				render2d.PopWorldMatrix()
			end
		end
	end
end

return hitmarkers
