-- the player: health, ammo and statuses, in rpg mode mana, stamina and level too, the quick selection, and what the
-- whole screen shows when things go badly
local render2d = import("goluwa/render2d/render2d.lua")
local Color = import("goluwa/structs/color.lua")
local Texture = import("goluwa/render/texture.lua")
local progress_bar = import("goluwa/render2d/ui/elements/progress_bar.lua")
local status_effects = import("lua/jrpg/status_effects.lua")
local WeaponList = import("lua/hud/weapon_list.lua")
local kit = import("lua/hud/kit.lua")
local INK, WHITE, MUTED, LABEL, DANGER = kit.INK, kit.WHITE, kit.MUTED, kit.LABEL, kit.DANGER
local MANA_LOST = Color.FromHex("#33557f")
local STAMINA_LOST = Color.FromHex("#7d6230")
-- from the corners of the screen
local STATUS_X, STATUS_Y = 470, 32
local LIST_X, LIST_Y = 70, 140
local BAR = 268
-- mana and ammo are beside the health
local COLUMN_X = BAR + 18
local COLUMN = 86
local FULL_HEIGHT, SHORT_HEIGHT = 92, 54
local COLUMN_SPEED = 12
local MAX_ROUNDS = 30
local ROUND_GAP = 2
-- the part of a clip that is nearly nothing
local LOW_CLIP = 0.2
local XP_BAR = 64
local vignette

local function get_vignette()
	if vignette then return vignette end

	vignette = Texture.New{
		width = 256,
		height = 256,
		format = "r8g8b8a8_unorm",
		mip_map_levels = "auto",
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
	vignette:Shade[[
		float2 p = uv * 2.0 - 1.0;
		float v = smoothstep(0.7, 1.45, length(p * float2(1.0, 1.15)));
		return float4(float3(v), v);
	]]
	return vignette
end

local PlayerStatus = {}
PlayerStatus.__index = PlayerStatus

function PlayerStatus.New()
	local trackers = {}

	for _, key in ipairs{"health", "mana", "stamina", "xp"} do
		trackers[key] = progress_bar.NewTracker()
	end

	return setmetatable({list = WeaponList.New(), trackers = trackers}, PlayerStatus)
end

-- the weapon whose ammo is shown, the right hand goes first. nothing when it uses none or never runs out
local function get_ammo_weapon(holder)
	for _, where in ipairs{"right", "left"} do
		local entity = holder:GetWeapon(where)
		local weapon = entity and entity.weapon

		if weapon and weapon:UsesAmmo() then
			if weapon.ClipSize <= 0 and holder:IsAmmoInfinite() then return end

			return weapon
		end
	end
end

-- a mark for every round, or a plain gauge when there are too many to count
local function draw_rounds(weapon, x, y, h, color, alpha)
	local size = weapon.ClipSize

	if size > MAX_ROUNDS then
		kit.Gauge(x, y, COLUMN, h, math.clamp(weapon.Clip / size, 0, 1), nil, color)
		return
	end

	local step = (COLUMN + ROUND_GAP) / size

	for i = 0, size - 1 do
		local left = i < weapon.Clip
		kit.Rect(x + i * step, y - 1, step - ROUND_GAP, h + 2, INK, 0.6)
		kit.Rect(
			x + i * step,
			y,
			step - ROUND_GAP,
			h,
			left and color or MUTED,
			(left and 0.95 or 0.25) * alpha
		)
	end
end

-- number_y is the middle of the number, rounds_y where the marks start
local function draw_ammo(holder, weapon, x, number_y, size, rounds_y, rounds_h, now)
	local clip = weapon.ClipSize > 0
	local count = clip and weapon.Clip or holder:GetAmmoCount(weapon.AmmoType)
	local right = x + COLUMN
	local small = math.max(size * 0.53, 14)
	local small_y = number_y + size * 0.17
	local reloading = weapon:IsReloading()
	local color = WHITE

	if count <= math.max(weapon.ClipSize, 0) * LOW_CLIP then color = kit.HOT end

	if clip then
		draw_rounds(
			weapon,
			x,
			rounds_y,
			rounds_h,
			color,
			reloading and 0.45 + 0.3 * math.sin(now * 10) or 1
		)
	end

	if reloading then
		kit.Text("Reloading", right, small_y, 14, LABEL, 1, 1)
	else
		if clip and not holder:IsAmmoInfinite() then
			right = right - kit.Text(" / " .. holder:GetAmmoCount(weapon.AmmoType), right, small_y, small, LABEL, 1, 1)
		end

		kit.Text(tostring(count), right, number_y, size, color, 1, 1)
	end

	if weapon.SecondaryAmmoType ~= "" and not holder:IsAmmoInfinite() then
		kit.Text(
			"Alt " .. holder:GetAmmoCount(weapon.SecondaryAmmoType),
			x + COLUMN,
			-34,
			16,
			LABEL,
			1,
			1
		)
	end
end

function PlayerStatus:DrawHealth(rig, width, now, dt)
	local health = rig.health
	local fraction = health.Health / math.max(health.MaxHealth, 1)
	local color = kit.HEALTH

	if fraction < 0.25 then
		color = color:GetLerped(0.5 + 0.5 * math.sin(now * 10), DANGER)
	end

	kit.Text(rig:GetName(), 0, 5, 23, WHITE)
	local right = width - kit.Text(" / " .. math.floor(health.MaxHealth + 0.5), width, 9, 16, WHITE, 0.8, 1)
	right = right - kit.Text(tostring(math.ceil(health.Health)), right, 4, 30, WHITE, 1, 1) - 5
	kit.Text("HP", right, 9, 14, LABEL, 1, 1)
	local shown, trail = self.trackers.health:Update(math.clamp(fraction, 0, 1), dt, now)
	kit.Gauge(0, 25, width, 5, shown, trail, color)
end

-- what only rpg mode uses up
function PlayerStatus:DrawResources(rpg, now, dt)
	local trackers = self.trackers
	local stamina_color = kit.STAMINA

	if rpg:IsStunned() then
		stamina_color = stamina_color:GetLerped(0.5 + 0.5 * math.sin(now * 14), DANGER)
	end

	local shown, trail = trackers.stamina:Update(math.clamp(rpg:GetStamina() / math.max(rpg:GetMaxStamina(), 1), 0, 1), dt, now)
	kit.Gauge(0, 42, BAR, 3, shown, trail, stamina_color, STAMINA_LOST)
	local right = BAR - kit.Text("Stamina", BAR, 60, 14, LABEL, 1, 1) - 7
	kit.Text(tostring(math.floor(rpg:GetStamina() + 0.5)), right, 59, 17, WHITE, 1, 1)
	local x = kit.Text("Lv", 0, 60, 14, LABEL) + 5
	x = x + kit.Text(tostring(rpg:GetLevel()), x, 59, 17, WHITE) + 12
	shown = trackers.xp:Update(math.clamp(rpg:GetXP() / math.max(rpg:GetNextLevelXP(), 1), 0, 1), dt, now)
	kit.Rect(x, 59.5, XP_BAR, 1, WHITE, 0.25)
	kit.Rect(x, 59, XP_BAR * shown, 2, kit.XP, 1)
	kit.Glow(x + XP_BAR * shown, 60, 14, 14, kit.XP, 0.9)
	x = x + XP_BAR + 9

	if rpg:IsCheat() then
		kit.Text("Cheat", x, 60, 13, kit.HOT)
	elseif rpg:GetAttributePoints() > 0 then
		kit.Text(
			"+" .. rpg:GetAttributePoints() .. " !level",
			x,
			60,
			13,
			kit.STAMINA,
			0.7 + 0.3 * math.sin(now * 4)
		)
	end

	kit.Text("MP", COLUMN_X, 9, 14, LABEL)
	kit.Text(tostring(math.floor(rpg:GetMana() + 0.5)), COLUMN_X + COLUMN, 5, 24, WHITE, 1, 1)
	shown, trail = trackers.mana:Update(math.clamp(rpg:GetMana() / math.max(rpg:GetMaxMana(), 1), 0, 1), dt, now)
	kit.Gauge(COLUMN_X, 25, COLUMN, 5, shown, trail, kit.MANA, MANA_LOST)
end

-- x, bottom is the lower left corner of what is in the panel. without rpg mode it is only as high as health needs, and
-- ammo is where mana would be
function PlayerStatus:DrawStatus(rig, x, bottom, S, now, dt)
	local rpg = rig.rpg
	local weapon = get_ammo_weapon(rig.weapon_holder)
	local height = rpg and FULL_HEIGHT or SHORT_HEIGHT
	-- health makes room for ammo and takes it back
	local target = (rpg or weapon) and 1 or 0
	self.column = (
			self.column or
			target
		) + (
			target - (
				self.column or
				target
			)
		) * math.min(dt * COLUMN_SPEED, 1)
	kit.Push(x, bottom - (height - 14) * S, S, kit.LEAN)
	kit.Pane(-16, -14, COLUMN_X + COLUMN + 32, height, 12)
	self:DrawHealth(rig, COLUMN_X + COLUMN + (BAR - COLUMN_X - COLUMN) * self.column, now, dt)

	if rpg then self:DrawResources(rpg, now, dt) end

	if weapon then
		if rpg then
			draw_ammo(rig.weapon_holder, weapon, COLUMN_X, 57, 19, 42, 3, now)
		else
			render2d.PushAlphaMultiplier(self.column ^ 4)
			draw_ammo(rig.weapon_holder, weapon, COLUMN_X, 4, 30, 25, 5, now)
			render2d.PopAlphaMultiplier()
		end
	end

	kit.Statuses(rig.status_effects and rig.status_effects.amounts, -2, -38, 18)
	kit.Pop()
end

function PlayerStatus:DrawVignette(rig, w, h, now)
	local color = Color(0, 0, 0, 0)
	local strength = 0
	local fraction = rig.health:GetFraction()

	if fraction < 0.35 and fraction > 0 then
		local pulse = 0.5 + 0.5 * math.sin(now * (4 + (1 - fraction) * 8))
		color = kit.DANGER
		strength = (1 - fraction / 0.35) * (0.3 + 0.35 * pulse)
	end

	local statuses = rig.status_effects

	if statuses then
		for name, amount in pairs(statuses.amounts) do
			local definition = status_effects.Registered[name]

			if amount * 0.45 > strength then
				color = definition.Color
				strength = math.min(amount, 1) * 0.45
			end
		end
	end

	if rig.rpg and rig.rpg:IsStunned() then
		color = kit.DANGER
		strength = math.max(strength, 0.45)
	end

	if strength <= 0.01 then return end

	render2d.SetTexture(get_vignette())
	kit.SetColor(color, strength)
	render2d.DrawRect(0, 0, w, h)
	render2d.SetTexture(nil)
end

function PlayerStatus:DrawDefeat(w, h, now)
	local dead_time = self.dead_time or now
	self.dead_time = dead_time
	local f = math.min((now - dead_time) / 1.5, 1)
	local theme = kit.GetStyle()
	local S = h / 1080
	local half = w / S / 2
	kit.Push(w / 2, h / 2, S)
	kit.Rect(-half, -86, half * 2, 172, kit.INK, 0.6 * f)

	for side = -1, 1, 2 do
		local reach = half * 0.8 * f
		kit.Rect(-reach, side * 86, reach, 1, kit.HOT, 0.9 * f, theme.ButtonFadeIn)
		kit.Rect(0, side * 86, reach, 1, kit.HOT, 0.9 * f, theme.ButtonFadeOut)
	end

	kit.Glow(0, 0, 900, 200, kit.HOT, 0.1 * f)
	kit.Text("Defeated", 0, -12, 76 * (1.06 - f * 0.06), kit.HOT, f, 0.5)

	if f >= 1 then
		kit.Text("Click to rise again", 0, 48, 20, MUTED, 0.75 + 0.25 * math.sin(now * 3), 0.5)
	end

	kit.Pop()
end

function PlayerStatus:Draw(rig, w, h, now, dt, hide_list)
	if rig.health:IsDead() then
		self:DrawDefeat(w, h, now)
		return
	end

	self.dead_time = nil
	local S = h / 1080
	self:DrawStatus(rig, w - STATUS_X * S, h - STATUS_Y * S, S, now, dt)

	if not hide_list then
		self.list:Draw(rig.weapon_holder, LIST_X * S, h - LIST_Y * S, S, dt)
	end
end

return PlayerStatus
