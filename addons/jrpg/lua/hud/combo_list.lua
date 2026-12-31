-- the combo of the local player in the top right corner: how stylish it is, its hits, the time that is left to go on with
-- it, and the moves that led there with what was pressed for each
local render2d = import("goluwa/render2d/render2d.lua")
local Color = import("goluwa/structs/color.lua")
local combo = import("lua/jrpg/combo.lua")
local kit = import("lua/hud/kit.lua")
local WHITE = kit.WHITE
local MARGIN = 44
local WIDTH = 300
local RANK_COLORS = {
	kit.MUTED,
	kit.LABEL,
	kit.MANA,
	kit.HEALTH,
	kit.STAMINA,
	kit.HOT,
	Color.FromHex("#ff4f8b"),
}
local ROW = 27
-- the move that ends a combo with a name
local NAMED_ROW = 46
local ROWS = 7
local KEY_HEIGHT = 20
local KEY_SIZE = 12
local LIST_TOP = 166
local FADE_TIME = 0.45
local ComboList = {}
ComboList.__index = ComboList

function ComboList.New()
	return setmetatable({alpha = 0, scroll = 0, shown_damage = 0, top = MARGIN}, ComboList)
end

-- 1 at the time and 0 when it is over
local function get_age(time, now, length)
	return time and math.clamp(1 - (now - time) / length, 0, 1) or 0
end

local function draw_scaled(str, x, y, size, scale, color, alpha, align, glow)
	render2d.PushWorldMatrix()
	render2d.Translatef(x, y)
	render2d.Scalef(scale, scale)
	kit.Text(str, 0, 0, size, color, alpha, align, glow)
	render2d.PopWorldMatrix()
end

local function draw_keys(keys, x, y, alpha)
	local theme = kit.GetStyle()

	for i = #keys, 1, -1 do
		local w = math.max(kit.Width(keys[i], KEY_SIZE) + 12, KEY_HEIGHT)
		x = x - w
		theme:DrawKeycap(x, y - KEY_HEIGHT / 2, w, KEY_HEIGHT, keys[i], KEY_SIZE, alpha)
		x = x - 4
	end

	return x - 6
end

-- which steps are of the combo with a name that was last done, and which of them ended it
local function get_named(state)
	if not state.named then return 0, -1 end

	for i = #state.steps, 1, -1 do
		if state.steps[i] == state.named_step then
			return i - #state.named.Steps + 1, i
		end
	end

	return 0, -1
end

local function draw_rank(state, now, color, alpha)
	local info = combo.Ranks[state.rank]
	local pop = state.rank_up and get_age(state.rank_time, now, 0.3) or 0
	local glow = state.rank_up and get_age(state.rank_time, now, 0.7) or 0
	local size = 78 + state.rank * 4
	local width = kit.Width(info.Letter, size)

	if glow > 0 then
		kit.Glow(-width / 2, 40, width * 2 + 160, 190, color, 0.5 * glow * alpha)
		kit.Rect(
			-WIDTH * (1.4 - glow * 0.4),
			40,
			WIDTH * (1.4 - glow * 0.4),
			1.5,
			color,
			glow * alpha
		)
	end

	draw_scaled(info.Letter, 0, 40, size, 1 + pop * pop * 0.9, color, alpha, 1)
	kit.Text(info.Word, -width - 14, 52, 25, WHITE, alpha, 1)
	kit.Rect(-width - 134, 72, 120, 2, WHITE, 0.14 * alpha)
	local progress = state:GetProgress() * 120
	kit.Rect(-width - 14 - progress, 72, progress, 2, color, 0.9 * alpha)
end

local function draw_hits(self, state, now, color, alpha)
	local pop = get_age(state.last_hit, now, 0.16)
	local label = state.hits == 1 and "hit" or "hits"
	local label_width = kit.Width(label, 19)
	kit.Text(label, 0, 116, 19, WHITE, alpha * 0.75, 1)
	local size = 44
	draw_scaled(
		tostring(state.hits),
		-label_width - 9,
		112,
		size,
		1 + pop * pop * 0.45,
		WHITE:GetLerped(pop * 0.6, color),
		alpha,
		1
	)
	kit.Text(
		("%i damage"):format(math.floor(self.shown_damage + 0.5)),
		-WIDTH,
		116,
		19,
		WHITE,
		alpha * 0.75,
		0
	)
	-- it runs out towards the right, where the eye is on the hits
	local left = state:GetTimeLeft(now)
	kit.Rect(-WIDTH, 142, WIDTH, 2, WHITE, 0.14 * alpha)
	kit.Rect(-WIDTH * left, 142, WIDTH * left, 2, left < 0.3 and kit.HOT or WHITE, 0.9 * alpha)
end

local function draw_steps(self, state, now, dt, color, alpha)
	local steps = state.steps
	local first, last = get_named(state)
	local total = 0

	for i = 1, #steps do
		total = total + (i == last and NAMED_ROW or ROW)
	end

	local room = ROWS * ROW
	local target = math.max(total - room, 0)

	-- the oldest one was dropped, the rest stays where it is
	if self.first_step ~= steps[1] then
		if self.first_step and #steps >= combo.MaxSteps then
			self.scroll = self.scroll - ROW
		end

		self.first_step = steps[1]
	end

	self.scroll = target < self.scroll - ROW * 2 and
		target or
		math.lerp(math.min(dt * 16, 1), self.scroll, target)
	local y = LIST_TOP - self.scroll

	for i, step in ipairs(steps) do
		local height = i == last and NAMED_ROW or ROW
		local middle = y + height / 2
		-- the ones that scroll out of the top fade
		local shown = math.clamp((middle - LIST_TOP + ROW * 0.6) / ROW, 0, 1)
		y = y + height

		if shown > 0 then
			local arrive = get_age(step.time, now, 0.14)
			local x = arrive * arrive * 46
			local a = alpha * shown * (1 - arrive)
			local is_named = i >= first and i <= last
			local is_new = i == #steps

			if not is_named and not is_new then a = a * 0.8 end

			-- nothing was hit with it
			if step.hits == 0 and not is_new then a = a * 0.5 end

			local flash = get_age(step.hit_time, now, 0.25)
			x = draw_keys(step.keys, x, middle, a)

			if i == last then
				local pop = get_age(state.named_time, now, 0.28)
				local glow = get_age(state.named_time, now, 1)
				local width = kit.Width(step.title, 32)
				kit.Glow(x - width / 2, middle, width + 140, 84, color, (0.16 + 0.5 * glow) * a)
				draw_scaled(step.title, x, middle, 32, 1 + pop * pop * 0.6, WHITE:GetLerped(0.35, color), a, 1)
				x = x - width
			else
				local base = is_named and color:GetLerped(0.35, WHITE) or WHITE
				kit.Text(step.title, x, middle, 20, base:GetLerped(flash, WHITE), a, 1)
				x = x - kit.Width(step.title, 20)
			end

			if step.hits > 1 then
				kit.Text("×" .. step.hits, x - 9, middle, 17, WHITE, a * (0.7 + flash * 0.3), 1)
			end
		end
	end
end

-- top is what is already in the corner, in pixels
function ComboList:Draw(state, w, h, now, dt, top)
	local S = h / 1080
	self.top = math.lerp(math.min(dt * 10, 1), self.top, MARGIN + top / S)

	if state.hits == 0 then
		self.shown_damage, self.scroll, self.first_step = 0, 0, nil
		return
	end

	self.shown_damage = math.lerp(math.min(dt * 14, 1), self.shown_damage, state.damage)
	local alpha = 1
	local slide = 0

	if state.ended then
		alpha = math.clamp((combo.Linger - (now - state.ended)) / FADE_TIME, 0, 1)
		slide = (1 - alpha) * (1 - alpha) * 60
	end

	local color = RANK_COLORS[state.rank]
	kit.Push(w - (MARGIN - slide) * S, self.top * S, S)
	draw_rank(state, now, color, alpha)
	draw_hits(self, state, now, color, alpha)
	draw_steps(self, state, now, dt, color, alpha)
	kit.Pop()
end

return ComboList
