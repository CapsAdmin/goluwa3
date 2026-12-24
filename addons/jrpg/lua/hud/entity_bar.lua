-- name, health, stamina, mana, stagger and statuses over somebody who is not the player
local render2d = import("goluwa/render2d/render2d.lua")
local hitmarkers = import("lua/hitmarkers.lua")
local kit = import("lua/hud/kit.lua")
local INK, WHITE, DANGER, HOT = kit.INK, kit.WHITE, kit.DANGER, kit.HOT
local HOT_GLOW = HOT:GetLerped(0.75, INK)
local WIDTH = 116
local TARGET_WIDTH = 196
-- stamina and mana under the health, for who has them
local RESOURCES = {
	{key = "mana", max = "MaxMana", value = "Mana", color = kit.MANA},
	{key = "stamina", max = "MaxStamina", value = "Stamina", color = kit.STAMINA},
}
local RESOURCE_ROW = 6
local STAGGER_ROW = 6
local STAGGER_TEXT = 26
local STATUS_ROW = 28
local LIFT_SPEED = 10
local TRAIL_DELAY = 0.6
local TRAIL_SPEED = 0.8
local SMOOTH_SPEED = 8
local entity_bar = {}

function entity_bar.New(health)
	return {
		health = health.Health,
		time = -math.huge,
		hit_time = -math.huge,
		shown = health:GetFraction(),
		trail = health:GetFraction(),
		trail_time = 0,
		name = "",
		status = nil,
		rpg = nil,
		stagger = nil,
		stagger_amount = nil,
		stamina = nil,
		mana = nil,
		lift = 0,
	}
end

-- middle, bottom is where the health goes when there is nothing under it. what is under it pushes everything up, never
-- down over the head
function entity_bar.Draw(record, middle, bottom, alpha, is_target, S, now)
	local w = is_target and TARGET_WIDTH or WIDTH
	local h = is_target and 5 or 3
	local x = -w / 2
	local rpg, gauge = record.rpg, record.stagger
	kit.Push(middle, bottom - record.lift * S, S)
	render2d.PushAlphaMultiplier(alpha)
	kit.Shade(0, 2, w * 1.8, is_target and 130 or 100, is_target and 0.6 or 0.5)
	local size = is_target and 21 or 16
	kit.Text(record.name, 0, is_target and -17 or -13, size, WHITE, 1, 0.5)
	local color = record.shown < 0.25 and HOT or kit.HEALTH
	kit.Gauge(x, 0, w, h, record.shown, record.trail, color)
	local y = h + 5

	if rpg then
		local half = (w - 6) / 2

		for i, resource in ipairs(RESOURCES) do
			local row_x = x + (i - 1) * (half + 6)
			local resource_color = resource.color

			if resource.key == "stamina" and rpg:IsStunned() then
				resource_color = resource_color:GetLerped(0.5 + 0.5 * math.sin(now * 14), DANGER)
			end

			kit.Rect(row_x, y, half, 2, INK, 0.6)
			kit.Rect(row_x, y, half * record[resource.key], 2, resource_color, 0.95)
		end

		y = y + RESOURCE_ROW
	end

	if gauge then
		local staggered = gauge:IsStaggered()
		local stagger_color = staggered and HOT:GetLerped(0.3 + 0.3 * math.sin(now * 7), WHITE) or HOT
		local filled = w * math.clamp(record.stagger_amount, 0, 1)
		kit.Rect(x, y, w, 3, INK, 0.6)
		kit.Rect(x, y, filled, 3, stagger_color, 1)
		kit.Glow(x + filled, y + 1.5, 24, 16, HOT, 0.7)
		y = y + STAGGER_ROW

		if staggered then
			local text_size = is_target and 18 or 14
			local percent = ("%d"):format(gauge:GetMultiplier() * 100 + 0.5)
			kit.Text("Staggered", x, y + 13, text_size, HOT, 1, 0, HOT_GLOW)
			local sign_size = text_size * 0.9
			local percent_size = is_target and 29 or 19
			local percent_y = is_target and y + 11 or y + 12
			local sign_w = kit.Text("%", -x, y + 14, sign_size, WHITE, 1, 1, HOT_GLOW)
			local percent_w = kit.Width(percent, percent_size)
			local right = -x - sign_w - 1
			kit.Text("x", right - percent_w - 1, y + 14, sign_size, WHITE, 1, 1, HOT_GLOW)
			-- jumps with every hit like the number of the hit does
			hitmarkers.DrawNumber(
				percent,
				right - percent_w / 2,
				percent_y,
				percent_size,
				hitmarkers.GetScale(now - record.hit_time),
				S,
				1,
				hitmarkers.StaggerAmount
			)
			y = y + STAGGER_TEXT
		end
	end

	local radius = is_target and 14 or 12
	kit.Statuses(record.status and record.status.amounts, x - 1, y + radius + 2, radius)
	render2d.PopAlphaMultiplier()
	kit.Pop()
end

local function get_lift(record)
	local lift = record.rpg and RESOURCE_ROW or 0

	if record.stagger then
		lift = lift + STAGGER_ROW + (record.stagger:IsStaggered() and STAGGER_TEXT or 0)
	end

	if record.status and next(record.status.amounts) then
		lift = lift + STATUS_ROW
	end

	return lift
end

-- what is shown follows what is there
function entity_bar.Update(record, health, now, dt)
	record.status = health.Owner.status_effects
	local rpg = health.Owner.rpg
	record.rpg = rpg
	local gauge = health.Owner.stagger
	record.stagger = gauge and (gauge:IsStaggered() or gauge:GetAmount() > 0) and gauge or nil

	if record.stagger then
		local shown = record.stagger_amount or 0
		record.stagger_amount = shown + (gauge:GetAmount() - shown) * math.min(dt * SMOOTH_SPEED, 1)
	else
		record.stagger_amount = nil
	end

	if rpg then
		for _, resource in ipairs(RESOURCES) do
			local fraction = math.clamp(rpg[resource.value] / math.max(rpg[resource.max], 1), 0, 1)
			local shown = record[resource.key] or fraction
			record[resource.key] = shown + (fraction - shown) * math.min(dt * SMOOTH_SPEED, 1)
		end
	end

	record.lift = record.lift + (get_lift(record) - record.lift) * math.min(dt * LIFT_SPEED, 1)

	if health.Health ~= record.health then
		record.time = now

		if health.Health < record.health then
			record.trail_time = now + TRAIL_DELAY
			record.hit_time = now
		end
	end

	record.health = health.Health
	record.shown = record.shown + (
			health:GetFraction() - record.shown
		) * math.min(dt * SMOOTH_SPEED, 1)

	if now > record.trail_time then
		record.trail = math.max(record.trail - dt * TRAIL_SPEED, record.shown)
	end

	record.trail = math.max(record.trail, record.shown)
end

-- it runs empty once whoever it was is gone
function entity_bar.UpdateGone(record, dt)
	record.status = nil
	record.rpg = nil
	record.stagger = nil
	record.shown = math.max(record.shown - dt * 4, 0)
	record.trail = math.max(record.trail - dt * TRAIL_SPEED, record.shown)
end

return entity_bar
