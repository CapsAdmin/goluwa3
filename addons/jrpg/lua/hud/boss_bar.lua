-- the wide bar of a boss at the top of the screen: name, title, health with a notch for every phase, the stagger gauge,
-- statuses and what it is casting. Whoever it is shown for has no bar over the head, see jrpg_hud.lua
local kit = import("lua/hud/kit.lua")
local entity_bar = import("lua/hud/entity_bar.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local INK, WHITE, HOT = kit.INK, kit.WHITE, kit.HOT
local HOT_GLOW = HOT:GetLerped(0.75, INK)
local WIDTH = 900
local HEIGHT = 9
local TOP = 82
local FADE_SPEED = 3
local CAST_WIDTH = 320
local CAST_TOP = 74
local boss_bar = {}
local current

-- info = {Name, Title, Phases = the shares of the health where the next phase starts}
function boss_bar.Show(entity, info)
	local record = entity_bar.New(entity.health)
	-- it fills up when it comes in
	record.shown, record.trail = 0, 0
	current = {
		entity = entity,
		info = info,
		record = record,
		alpha = 0,
		cast = nil,
	}
end

function boss_bar.Hide()
	current = nil
end

function boss_bar.IsShownFor(entity)
	return current ~= nil and current.entity == entity
end

-- an attack that takes a while, fraction is how far it has come. nil when there is none
function boss_bar.SetCast(name, fraction)
	if not current then return end

	current.cast = name
	current.cast_fraction = fraction
end

function boss_bar.Draw(w, h, now, dt)
	if not current then return end

	local entity, record, info = current.entity, current.record, current.info

	if not entity:IsValid() then
		current = nil
		return
	end

	entity_bar.Update(record, entity.health, now, dt)
	current.alpha = math.min(current.alpha + dt * FADE_SPEED, 1)
	local S = h / 1080
	local x = -WIDTH / 2
	kit.Push(w / 2, TOP * S, S)
	render2d.PushAlphaMultiplier(current.alpha)
	kit.Shade(0, 0, WIDTH * 1.5, 190, 0.6)
	local name_w = kit.Text(info.Name, x, -24, 34, WHITE, 1, 0)
	kit.Text(info.Title, x + name_w + 16, -19, 20, WHITE, 0.8, 0)
	kit.Gauge(x, 0, WIDTH, HEIGHT, record.shown, record.trail, kit.DANGER)

	for _, share in ipairs(info.Phases) do
		kit.Rect(
			x + WIDTH * share - 1,
			-4,
			2,
			HEIGHT + 8,
			WHITE,
			record.shown > share and 0.9 or 0.25
		)
	end

	local gauge = record.stagger

	if gauge then
		local staggered = gauge:IsStaggered()
		local filled = WIDTH * math.clamp(record.stagger_amount, 0, 1)
		kit.Rect(x, HEIGHT + 6, WIDTH, 4, INK, 0.6)
		kit.Rect(
			x,
			HEIGHT + 6,
			filled,
			4,
			staggered and HOT:GetLerped(0.3 + 0.3 * math.sin(now * 7), WHITE) or HOT,
			1
		)

		if staggered then
			kit.Text(
				("Staggered  x%d%%"):format(gauge:GetMultiplier() * 100 + 0.5),
				-x,
				-22,
				24,
				HOT,
				1,
				1,
				HOT_GLOW
			)
		end
	end

	kit.Statuses(record.status and record.status.amounts, x, HEIGHT + 34, 15)

	if current.cast then
		local left = -CAST_WIDTH / 2
		kit.Text(current.cast, 0, CAST_TOP - 18, 24, WHITE, 1, 0.5, HOT_GLOW)
		kit.Gauge(left, CAST_TOP, CAST_WIDTH, 5, math.clamp(current.cast_fraction, 0, 1), nil, HOT)
	end

	render2d.PopAlphaMultiplier()
	kit.Pop()
end

return boss_bar
