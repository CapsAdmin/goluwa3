local Color = import("goluwa/structs/color.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local fonts = import("goluwa/render2d/fonts.lua")
local visual_bounds = import("lua/visual_bounds.lua")
local AABB = import("goluwa/structs/aabb.lua")
local hitmarkers = {}
hitmarkers.Font = "Exo 2"
hitmarkers.FontWeight = "Light"
local bounds = AABB(0, 0, 0, 0, 0, 0)
local marks = {}
local REPLACE_FADE = 0.1
local FADE = 0.28
-- words land out of a larger size
local LAND = 0.11
local COOL = 0.35
-- numbers are there at once, larger, shrink to their size and stay where they are. at the end they go up and fade
local START_SCALE = 2
local SCALE_SPEED = 22
local LEAVE = 0.35
local LEAVE_RISE = 60
-- to either side, so that hits at the same place do not cover each other
local SPREAD = 60
-- what hits the same one again within this goes below the number before it, which makes room
local STACK_TIME = 0.8
local STACK = 0.8
-- what a stagger made worse, from the top of the digits to the bottom, and the glow around it
local STAGGER_TOP = Color.FromHex("#d42a08")
local STAGGER_BOTTOM = Color.FromHex("#ff7a62")
local EMBER = Color.FromHex("#e8380f")
local TIERS = {
	{max = 0.25, size = 39, life = 0.75},
	{max = 0.5, size = 51, life = 0.9},
	{max = 1, size = 66, life = 1.1},
	{max = math.huge, size = 87, life = 1.4},
}
local HEAL = {size = 41, life = 1}
local MISSED = {size = 30, life = 0.6}
-- line is how far the line under it reaches past the text
local TEXT = {size = 23, life = 1.5, slam = 0.3, tint = 0.7, line = 20}
local foreground = Color(1, 1, 1, 1)
local background = Color(0, 0, 0, 1)
-- filled in again for all words
local glyph = {
	foreground_color = foreground,
	background_color = background,
	blur_intensity = 1.5,
}
local line_texture

local function get_line_texture()
	line_texture = line_texture or
		render2d.CreateGradient{
			mode = "linear",
			angle = 90,
			width = 128,
			height = 1,
			stops = {
				{pos = 0, color = Color(1, 1, 1, 0)},
				{pos = 0.5, color = Color(1, 1, 1, 1)},
				{pos = 1, color = Color(1, 1, 1, 0)},
			},
		}
	return line_texture
end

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

function hitmarkers.Add(owner, amount, max_health, now, position, staggered)
	local tier, text

	if amount == 0 then
		tier, text = MISSED, "Miss"
	elseif amount < 0 then
		tier, text = HEAL, "+" .. math.ceil(-amount)
	else
		tier, text = get_tier(amount / math.max(max_health, 1)), tostring(math.ceil(amount))
	end

	for _, other in ipairs(marks) do
		if other.owner == owner and not other.titled and now - other.time < STACK_TIME then
			other.push = other.push + tier.size * STACK
		end
	end

	local mark = add(owner, now, position, tier, text)
	mark.staggered = staggered and amount > 0
end

-- over the head of the owner, or at a position
function hitmarkers.AddText(owner, text, color, now, position)
	for _, other in ipairs(marks) do
		if other.owner == owner and other.text == text and not other.fading then
			other.fading = true
			other.life = now - other.time + REPLACE_FADE
		end
	end

	local mark = add(owner, now, position or get_anchor(owner, true), TEXT, text, color)
	mark.follows = not position
	mark.titled = true
end

function hitmarkers.Clear()
	table.clear(marks)
end

-- a hairline that fades out at both ends. it is there at once and thins out while it reaches further
local function draw_line(color, half, y, age, life, alpha)
	half = half * (0.6 + 0.4 * (1 - math.exp(-age * 16)) + 0.2 * age / life)
	local r, g, b = color.r, color.g, color.b
	local flash = math.exp(-age * 9)
	render2d.SetTexture(get_line_texture())
	render2d.SetColor(r, g, b, alpha * 0.9)
	render2d.DrawRectf(-half, y, half * 2, 1.5)
	render2d.PushBlendPreset("additive")
	render2d.SetColor(r, g, b, alpha * flash * 0.6)
	render2d.DrawRectf(-half, y - 2, half * 2, 5)
	render2d.PopBlendMode()
	render2d.SetTexture(nil)
end

local number_fonts = {}

local function get_number_font(size)
	local font = number_fonts[size]

	if not font then
		font = fonts.New{
			Name = hitmarkers.Font,
			Weight = hitmarkers.FontWeight,
			Size = size,
			Mode = "msdf",
		}
		number_fonts[size] = font
	end

	return font
end

-- from the top of the digits to the bottom
local function new_gradient(top, bottom)
	local texture
	return function()
		texture = texture or
			render2d.CreateGradient{
				mode = "linear",
				width = 1,
				height = 64,
				stops = {{pos = 0, color = top}, {pos = 1, color = bottom}},
			}
		return texture
	end
end

hitmarkers.StaggeredHit = new_gradient(STAGGER_TOP, STAGGER_BOTTOM)
hitmarkers.StaggerAmount = new_gradient(Color(1, 1, 1, 1), STAGGER_BOTTOM)

-- softness is in pixels of the screen, whatever the matrix is
local function draw_soft(font, text, x, y, color, alpha, softness)
	render2d.SetColor(color.r, color.g, color.b, alpha)
	render2d.PushSDFSoftness(softness)
	font:DrawText(text, x, y)
	render2d.PopSDFSoftness()
end

local BLACK = Color(0, 0, 0, 1)

-- how much larger a number is this long after the hit
function hitmarkers.GetScale(age)
	return 1 + (START_SCALE - 1) * math.exp(-age * SCALE_SPEED)
end

-- x, y is the middle. the matrix scales the digits, the shadow and the glow as one, pixels is how large a unit is on the
-- screen before that. white without a gradient, and only what has one glows
function hitmarkers.DrawNumber(text, x, y, size, scale, pixels, alpha, gradient)
	local font = get_number_font(size)
	local w, h = font:GetTextSize(text)
	local left, top = -w / 2, -h / 2
	local drop = size * 0.05 + 1
	-- goes before the digits do, it would show through them
	local under = alpha ^ 2
	local soft = scale * pixels
	render2d.PushWorldMatrix()
	render2d.Translatef(x, y)
	render2d.Scalef(scale, scale)
	render2d.SetTexture(nil)

	if gradient then
		draw_soft(font, text, left, top, EMBER, 0.3 * under, size * 0.436 * soft)
		draw_soft(font, text, left, top, EMBER, 0.18 * under, size * 0.218 * soft)
	end

	draw_soft(
		font,
		text,
		left,
		top + drop,
		BLACK,
		0.6 * under,
		math.min(size * 0.1275, 7.5) * soft
	)
	draw_soft(
		font,
		text,
		left,
		top + drop,
		BLACK,
		0.4 * under,
		math.min(size * 0.06, 3.375) * soft
	)
	render2d.SetColor(1, 1, 1, alpha)

	if gradient then
		-- a digit is drawn with room for its softness around it, the gradient only goes over the digit
		local room = font:GetEffectiveSpread() * 1.5 / h
		render2d.SetTexture(gradient())
		render2d.PushColorUV(0, -room, 1, 1 + room)
		font:DrawText(text, left, top)
		render2d.PopColorUV()
		render2d.SetTexture(nil)
	else
		font:DrawText(text, left, top)
	end

	render2d.PopWorldMatrix()
end

local function draw_words(mark, age)
	local tier, color = mark.tier, mark.color
	local alpha = math.min((mark.life - age) / (mark.fading and REPLACE_FADE or FADE), 1)
	local font, size, weight = hitmarkers.Font, tier.size, hitmarkers.FontWeight
	local w, h = render2d.GetTextSize(mark.text, font, size, weight)
	draw_line(color, w / 2 + tier.line, h * 0.42, age, mark.life, alpha)
	local land = math.min(age / LAND, 1)
	local above = (1 - land) ^ 3
	-- white where it lands
	local hot = math.exp(-age / COOL * 3)
	local tint = tier.tint * (1 - hot)
	foreground:Set(1 + (color.r - 1) * tint, 1 + (color.g - 1) * tint, 1 + (color.b - 1) * tint, 1)
	local glow = 0.07 + 0.3 * hot
	background:Set(color.r * glow, color.g * glow, color.b * glow, 1)
	glyph.text = mark.text
	glyph.font = font
	glyph.weight = weight
	glyph.size = size
	glyph.x = -w / 2
	glyph.y = -h / 2 - above * tier.slam * size * 0.35
	glyph.scale = 1 + above * tier.slam - 0.08 * tier.slam * math.sin(math.clamp((age - LAND) / 0.12, 0, 1) * math.pi)
	glyph.softness = math.min(size * 0.16, 6) + 5 * hot
	glyph.alpha = alpha * land ^ 0.5
	render2d.DrawText(glyph)
end

-- x, y is where on the screen it was hit
local function draw_mark(mark, x, y, age)
	render2d.PushWorldMatrix()

	if mark.titled then
		local gone = 1 - math.min((mark.life - age) / (mark.fading and REPLACE_FADE or FADE), 1)
		render2d.Translatef(x, y - mark.lift - gone ^ 2 * 14)
		draw_words(mark, age)
	else
		local gone = math.clamp((age - mark.life + LEAVE) / LEAVE, 0, 1)
		render2d.Translatef(x + mark.side * SPREAD, y - mark.lift - gone ^ 2 * LEAVE_RISE)
		hitmarkers.DrawNumber(
			mark.text,
			0,
			0,
			mark.tier.size,
			hitmarkers.GetScale(age),
			1,
			1 - gone,
			mark.staggered and hitmarkers.StaggeredHit
		)
	end

	render2d.PopWorldMatrix()
end

local function draw_marks(project, now, titled)
	for _, mark in ipairs(marks) do
		if (mark.titled or false) == titled then
			local x, y = project(mark.last_position)

			if x then draw_mark(mark, x, y, now - mark.time) end
		end
	end
end

-- project(position) returns where it is on the screen as x and y, or nothing when it is behind it. numbers go over the
-- words, and the last one over all others
function hitmarkers.Draw(project, now, dt)
	for i = #marks, 1, -1 do
		local mark = marks[i]

		if now - mark.time > mark.life then
			table.remove(marks, i)
		else
			if mark.follows and mark.owner:IsValid() then
				mark.last_position = get_anchor(mark.owner, true)
			end

			mark.lift = mark.lift + (mark.push - mark.lift) * (1 - math.exp(-16 * dt))
		end
	end

	draw_marks(project, now, true)
	draw_marks(project, now, false)
end

return hitmarkers
