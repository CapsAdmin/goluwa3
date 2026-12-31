-- a player and enemies that are only tables, and the hud elements of the game drawn with them, see hud_gallery.lua. a
-- cell is a cut out of a 1920x1080 screen
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local theme = import("goluwa/render2d/ui/theme.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local jrpg = import("lua/jrpg/jrpg.lua")
local hitmarkers = import("lua/hitmarkers.lua")
local PlayerStatus = import("lua/hud/player_status.lua")
local entity_bar = import("lua/hud/entity_bar.lua")
local use_prompt = import("lua/hud/use_prompt.lua")
local HealthBar = import("lua/hud/health_bar.lua")
local WeaponBar = import("lua/hud/weapon_bar.lua")
local ammo = import("lua/hud/ammo.lua")
local killfeed_rows = import("lua/hud/killfeed.lua")
local ComboList = import("lua/hud/combo_list.lua")
local combo = import("lua/jrpg/combo.lua")
local W, H = 1920, 1080
-- whole screens are shown as a window of this size has them
local SMALL_W, SMALL_H = 480, 270
local LOOP = 4
local stage = {}
stage.W, stage.H = W, H
stage.LABEL = Color.FromHex("#8fa8c8")
stage.WHITE = Color.FromHex("#eef4ff")

local function yes()
	return true
end

local function no()
	return false
end

local function new_health(owner, health, max)
	return {
		Owner = owner,
		Health = health,
		MaxHealth = max,
		IsValid = yes,
		GetFraction = |self|->math.clamp(self.Health / self.MaxHealth, 0, 1),
		IsDead = |self|->self.Health <= 0,
	}
end

local function new_rpg(values)
	local rpg = table.merge(
		{
			Mana = 125,
			MaxMana = 125,
			Stamina = 100,
			MaxStamina = 100,
			XP = 640,
			Level = 3,
			AttributePoints = 0,
			Stunned = false,
			Cheat = false,
		},
		values or {}
	)

	for _, key in ipairs{"Mana", "MaxMana", "Stamina", "MaxStamina", "XP", "Level", "AttributePoints"} do
		rpg["Get" .. key] = |self|->self[key]
	end

	rpg.IsStunned = |self|->self.Stunned
	rpg.IsCheat = |self|->self.Cheat
	rpg.GetNextLevelXP = ||->1400
	return rpg
end

local function new_stagger(amount, staggered, multiplier)
	return {
		GetAmount = ||->amount,
		IsStaggered = ||->staggered == true,
		GetMultiplier = ||->multiplier or 1,
	}
end

-- x, y is where its bar goes
function stage.NewEnemy(name, x, y, config)
	local entity = {name = name, x = x, y = y}
	entity.health = new_health(entity, config.health or 100, config.max_health or 100)
	entity.rpg = config.rpg and new_rpg(config.rpg)
	entity.stagger = config.stagger and new_stagger(unpack(config.stagger))
	entity.status_effects = config.status and {amounts = config.status}
	entity.record = entity_bar.New(entity.health)
	entity.record.name = name
	return entity
end

local WEAPONS = {
	{"Shield", 0, "defense", offhand = true},
	{"Physgun", 1, "tools"},
	{"Pistol", 2, "weapons", ammo = "pistol"},
	{"Flashlight", 3, "tools", mount = "chest"},
	{"Sword", 4.5, "melee"},
	{"Greatsword", 4.6, "melee"},
	{"Rapier", 4.7, "melee"},
	{"Staff", 5, "magic", element = "fire"},
	{"HP Potion", 15, "items"},
}

function stage.NewWeapon(definition)
	local info = {
		Clip = 11,
		ClipSize = 18,
		AmmoType = definition.ammo or "",
		SecondaryAmmoType = "",
		Attributes = {definition.element},
		Rarity = definition.rarity,
		equipped = false,
		reloading = false,
	}
	info.GetDisplayName = ||->definition[1]
	info.GetTitle = ||->definition.title or definition[1]
	info.GetSlot = ||->definition[2]
	info.GetCategory = ||->definition[3]
	info.GetMount = ||->definition.mount or "hand"
	info.IsEquipped = ||->info.equipped
	info.IsReloading = ||->info.reloading
	info.UsesAmmo = ||->info.AmmoType ~= ""
	info.CanEquip = function(_, where)
		if definition.mount then return where == definition.mount end

		return where == "left" or not definition.offhand
	end
	return {weapon = info, IsValid = yes}
end

function stage.NewPlayer(config)
	config = config or {}
	local rig = {IsValid = yes, GetName = ||->"Alyx"}
	local weapons, by_name, held = {}, {}, {}

	for i, definition in ipairs(WEAPONS) do
		weapons[i] = stage.NewWeapon(definition)
		by_name[definition[1]] = weapons[i]
	end

	rig.weapon_holder = {
		GetWeapons = ||->weapons,
		GetWeapon = |_,where|->held[where],
		GetAmmoCount = ||->72,
		IsAmmoInfinite = no,
	}

	function rig.Hold(where, name)
		held[where] = by_name[name]

		for _, weapon in ipairs(weapons) do
			weapon.weapon.equipped = weapon == held.left or weapon == held.right or weapon == held.chest
		end
	end

	rig.Hold("chest", "Flashlight")
	rig.Hold("left", "Shield")
	rig.Hold("right", config.right or "Sword")
	rig.health = new_health(rig, config.health or 200, 200)
	rig.rpg = config.rpg and new_rpg(config.rpg)
	rig.status_effects = {amounts = config.status or {}}
	rig.weapons = by_name
	return rig
end

function stage.Draw(cell, dt)
	local state = cell.state
	local last = state and state.time

	if not state or last + dt >= LOOP then
		stage.Restart(cell)
		state, last = cell.state, -1
	end

	state.time = math.max(last, 0) + dt
	local now = state.start + state.time

	if cell.update then cell.update(state, state.time, last, now) end

	cell.draw(state, now, dt)
end

local started = 100

function stage.Restart(cell)
	started = started + 100
	cell.state = {time = 0, start = started}
	cell.setup(cell.state, started)
end

-- was this moment of the loop passed in this frame?
function stage.At(moment, time, last)
	return last < moment and time >= moment
end

-- the numbers of a hit and the words over somebody, at their places on the screen
function stage.PlayHits(hits, now, time, last)
	for _, hit in ipairs(hits) do
		if stage.At(hit.at, time, last) then
			if hit.text then
				hitmarkers.AddText(hit, hit.text, hit.color, now, Vec3(hit.x, hit.y, 0))
			else
				hitmarkers.Add(hit, hit.amount, 100, now, Vec3(hit.x, hit.y, 0), hit.multiplier)
			end
		end
	end
end

function stage.Project(position)
	return position.x, position.y
end

function stage.Hits(x, y)
	local C = damage_types.GetColor
	return {
		{at = 0.75, x = x + 90, y = y + 90, amount = 8},
		{at = 0.77, x = x + 240, y = y + 90, amount = 36},
		{at = 0.79, x = x + 420, y = y + 90, amount = 74},
		{at = 0.81, x = x + 650, y = y + 90, amount = 212},
		{at = 0.75, x = x + 90, y = y + 215, amount = -25},
		{at = 0.77, x = x + 240, y = y + 215, amount = 0},
		{at = 0.79, x = x + 420, y = y + 215, amount = 48},
		{at = 0.81, x = x + 650, y = y + 215, amount = 96, multiplier = 1.6},
		{at = 0.7, x = x + 110, y = y + 330, text = "Parry", color = jrpg.Colors.neon},
		{at = 0.7, x = x + 290, y = y + 330, text = "No mana", color = jrpg.Colors.mana},
		{at = 0.7, x = x + 490, y = y + 330, text = "+120 XP", color = jrpg.Colors.xp},
		{
			at = 0.7,
			x = x + 690,
			y = y + 330,
			text = "Knockdown",
			color = Color(1, 0.4, 0.85, 1),
		},
	}
end

-- what the enemies of the bars cell go through
function stage.NewEnemies(x, y)
	return {
		stage.NewEnemy("Headcrab", x + 110, y, {health = 100}),
		stage.NewEnemy("Alyx", x + 320, y, {health = 90, rpg = {}, status = {fire = 0.8, poison = 0.5}}),
		stage.NewEnemy(
			"Barney",
			x + 560,
			y,
			{
				health = 400,
				max_health = 400,
				rpg = {Stamina = 70, Mana = 60},
				stagger = {0.55},
			}
		),
		stage.NewEnemy(
			"Kleiner",
			x + 800,
			y,
			{
				health = 150,
				max_health = 400,
				rpg = {Stamina = 20},
				stagger = {0.8, true, 1.7},
			}
		),
		stage.NewEnemy("Zombie", x + 1000, y, {health = 40}),
	}
end

function stage.UpdateEnemies(state, time, last)
	if stage.At(0.75, time, last) then
		for i, health in ipairs{65, 60, 230, 110, 18} do
			state.enemies[i].health.Health = health
		end
	end
end

function stage.UpdateFight(state, time, last)
	local player = state.player

	if stage.At(0.7, time, last) then
		player.health.Health = 128

		if player.rpg then player.rpg.Mana, player.rpg.Stamina = 85, 62 end
	end

	if stage.At(2, time, last) then player.Hold("right", "Staff") end

	if stage.At(3, time, last) then player.Hold("right", "Greatsword") end
end

-- a clip is emptied and reloaded, and something else is taken in the hand
function stage.UpdateShots(state, time, last)
	local player = state.player
	local pistol = player.weapons.Pistol.weapon

	if stage.At(0.7, time, last) then
		player.health.Health = 128

		if player.rpg then player.rpg.Mana, player.rpg.Stamina = 85, 62 end
	end

	pistol.reloading = time > 2.2 and time < 2.9
	pistol.Clip = time < 2.9 and math.max(18 - math.floor(time * 9), 0) or 18

	if stage.At(3.4, time, last) then player.Hold("right", "Sword") end
end

-- name, hits, damage of each
local COMBO = {
	{"Opening Cut", 1, 31},
	{"Return Cut", 1, 28},
	{"Low Reaper", 1, 40},
	{"Southern Cross", 2, 22},
	{"Spiral", 5, 12},
	{"Braver", 1, 120},
}

function stage.NewCombo()
	local set = {Combo = {}}

	for i, definition in ipairs(COMBO) do
		local move = {Name = definition[1], Title = definition[1]}
		set.Combo[i] = move
	end

	return set, combo.New()
end

function stage.UpdateCombo(state, time, last, now)
	for i, definition in ipairs(COMBO) do
		local move = state.set.Combo[i]
		local at = i * 0.12

		if stage.At(at, time, last) then state.combo:Start(state.set, move, now) end

		for hit = 1, definition[2] do
			if stage.At(at + 0.02 + hit * 0.015, time, last) then
				state.combo:Hit(move.Name, definition[3], i > 4, now)
			end
		end
	end

	state.combo:Update(now, math.max(time - last, 0))
end

function stage.CurrentCells()
	local cells = {}

	local function add(title, rect, cell)
		cell.title = title
		cell.x, cell.y, cell.w, cell.h = unpack(rect)
		cells[#cells + 1] = cell
	end

	local function player_status(config, update, w, h)
		w, h = w or W, h or H
		return {
			update = update,
			setup = function(state)
				state.player = stage.NewPlayer(config)
				state.status = PlayerStatus.New()
			end,
			draw = function(state, now, dt)
				state.status:DrawVignette(state.player, w, h, now)
				state.status:Draw(state.player, w, h, now, dt)
			end,
		}
	end

	local fight = {
		rpg = {AttributePoints = 2},
		status = {
			fire = 0.9,
			frozen = 0.7,
			lightning = 0.55,
			poison = 0.4,
			decay = 0.28,
			confused = 0.12,
		},
	}
	local corner = {1410, 890, 460, 190}
	add("rpg mode: status", corner, player_status(fight, stage.UpdateFight))
	add(
		"rpg mode: a weapon with ammo",
		corner,
		player_status({rpg = {AttributePoints = 2}, right = "Pistol"}, stage.UpdateShots)
	)
	add("without rpg mode: status", corner, player_status({}, stage.UpdateFight))
	add(
		"without rpg mode: a weapon with ammo",
		corner,
		player_status({right = "Pistol", status = {fire = 0.8}}, stage.UpdateShots)
	)
	add("quick selection", {0, 825, 500, 235}, player_status(fight, stage.UpdateFight))
	add(
		"hit markers: damage by share of health, heal, miss, element, staggered, words",
		{0, 55, 830, 335},
		{
			setup = function(state)
				hitmarkers.Clear()
				state.hits = stage.Hits(0, 40)
			end,
			update = function(state, time, last, now)
				stage.PlayHits(state.hits, now, time, last)
			end,
			draw = function(_, now, dt)
				hitmarkers.Draw(stage.Project, now, dt)
			end,
		}
	)
	add(
		"killfeed",
		{1500, 0, 420, 130},
		{
			setup = function(state, start)
				state.kills = {
					{killer = "Alyx", victim = "Barney", time = start},
					{killer = "", victim = "Kleiner", time = start},
				}
			end,
			draw = function(state, now)
				killfeed_rows.Draw(state.kills, W, H, now)
			end,
		}
	)
	add(
		"combo",
		{1500, 0, 420, 420},
		{
			setup = function(state)
				state.set, state.combo = stage.NewCombo()
				state.list = ComboList.New()
			end,
			update = stage.UpdateCombo,
			draw = function(state, now, dt)
				state.list:Draw(state.combo, W, H, now, dt, 0)
			end,
		}
	)
	add(
		"bars above entities: plain, with a blade and statuses, battlecam target, staggered, low",
		{0, 140, 1130, 160},
		{
			setup = function(state)
				state.enemies = stage.NewEnemies(0, 240)
			end,
			update = stage.UpdateEnemies,
			draw = function(state, now, dt)
				for i, enemy in ipairs(state.enemies) do
					entity_bar.Update(enemy.record, enemy.health, now, dt)
					entity_bar.Draw(enemy.record, enemy.x, enemy.y, 1, i == 3, 1, now)
				end
			end,
		}
	)

	-- used once in every loop
	local function prompt(text, name, locked, color)
		return {
			setup = function(state)
				state.shown = {
					alpha = 0,
					prompt_alpha = 0,
					prompt = text,
					name = name,
					name_color = color,
					locked = locked,
				}
			end,
			draw = function(state, now)
				local shown = state.shown
				shown.alpha = math.min(state.time * 6, 1)
				shown.prompt_alpha = text and shown.alpha or 0
				shown.use_age = text and state.time > 2.5 and state.time - 2.5 or nil
				use_prompt.Draw(960, 540, 1, now, shown)
			end,
		}
	end

	add("use", {760, 430, 400, 180}, prompt("open"))
	add(
		"use, something with a name",
		{640, 430, 640, 180},
		prompt("pick up", "Burning Sword of Haste", false, Color.FromHex("#9b5de5"))
	)
	add("battlecam target", {860, 430, 200, 180}, prompt(nil, nil, true))
	add("target that can be used", {760, 430, 400, 180}, prompt("talk", nil, true))

	for _, blocked in ipairs{false, true} do
		add(
			blocked and "blocked" or "crosshair",
			{910, 450, 100, 180},
			{
				setup = function() end,
				draw = function()
					theme.active:DrawReticle(960, 540, 5, {kind = "crosshair", alpha = 1, time = 0, blocked = blocked})
				end,
			}
		)
	end

	add(
		"without rpg mode: reloading",
		corner,
		player_status({right = "Pistol"}, function(state)
			state.player.weapons.Pistol.weapon.reloading = true
		end)
	)
	add(
		"without the jrpg addon: quick selection",
		{360, 980, 1190, 100},
		{
			setup = function(state)
				state.player = stage.NewPlayer()
				state.bar = WeaponBar.New()
			end,
			update = stage.UpdateFight,
			draw = function(state, now)
				state.bar:Draw(state.player.weapon_holder, W, H, now)
			end,
		}
	)
	add(
		"without the jrpg addon: health",
		{0, 0, 560, 100},
		{
			setup = function(state)
				state.player = stage.NewPlayer()
				state.bar = HealthBar.New()
			end,
			update = stage.UpdateFight,
			draw = function(state, now, dt)
				state.bar:Draw(state.player.health, W, H, now, dt)
			end,
		}
	)

	for _, reloading in ipairs{false, true} do
		add(
			reloading and "reloading" or "without the jrpg addon: ammo",
			{1640, 900, 280, 130},
			{
				setup = function(state)
					state.player = stage.NewPlayer{right = "Pistol"}
					state.player.weapons.Pistol.weapon.reloading = reloading
				end,
				draw = function(state)
					ammo.Draw(state.player.weapon_holder, W, H)
				end,
			}
		)
	end

	add(
		"rpg mode: low health",
		{0, 0, SMALL_W, SMALL_H},
		player_status({rpg = {}, health = 24}, nil, SMALL_W, SMALL_H)
	)
	add(
		"rpg mode: guard broken",
		{0, 0, SMALL_W, SMALL_H},
		player_status({rpg = {Stunned = true, Stamina = 4}}, nil, SMALL_W, SMALL_H)
	)
	add(
		"rpg mode: defeated",
		{0, 0, SMALL_W, SMALL_H},
		player_status({rpg = {}, health = 0}, nil, SMALL_W, SMALL_H)
	)
	return cells
end

return stage
