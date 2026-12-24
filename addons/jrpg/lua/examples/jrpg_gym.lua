-- a place to try fighting where nothing is random: every dummy does one thing on a fixed rhythm, only the one closest to
-- the player is awake, and every hit is written down with what the guard did to it. The pedestal behind each pad changes the weapon of its dummy
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local steam = import("goluwa/steam/steam.lua")
local players = import("goluwa/network/players.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local debug_draw = import("goluwa/debug_draw.lua")
local render2d = import("goluwa/render2d/render2d.lua")
local shapes = import("goluwa/entities/shapes.lua")
local Entity = import("goluwa/entities/entity.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Color = import("goluwa/structs/color.lua")
steam.MountSourceGame("gmod")
local npcs = import("lua/npcs.lua")
local jrpg = import("lua/jrpg/jrpg.lua")
local battlecam = import("lua/battlecam.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local attributes = import("lua/jrpg/attributes.lua")
local BUTTON = usercmd.BUTTON
local SPACING = 7
local START = Vec3(0, 0.05, 8)
local MODEL = "alyx"
local HEALTH = 1000
-- how much damage the time to kill is measured to, the health someone has without any levels
local KILL = attributes.ByName.health.Base + attributes.ByName.health.Init
local MELEE_RANGE = 3
local MAGIC_RANGE = 16
local PRESS_TIME = 0.08
-- how soon the first attack comes after stepping up to a dummy, the ones after it follow the rhythm
local LEAD_TIME = 0.7
-- how long and how often the button is tapped for a string of attacks
local COMBO_TIME = 2.6
local TAP_TIME = 0.25
-- everything heals and forgets its numbers after this long without a hit
local QUIET_TIME = 4
local LATE_TIME = 0.5
local LEASH = 6
-- frames
local CAMERA_WAIT = 3
local HOME_START = 0.35
local HOME_STOP = 0.1
local LOG_LINES = 10
local LABEL_DISTANCE = 18
local LABEL_HEIGHT = 2.35
local BLADES = {
	"weapon_sword",
	"weapon_greatsword",
	"weapon_rapier",
	"weapon_reaper",
	"weapon_shovel",
}
local STAFF = {"weapon_staff"}
local STATIONS = {
	{
		Name = "light",
		Help = "one light attack",
		Kind = "light",
		Period = 2,
		Weapons = BLADES,
	},
	{
		Name = "heavy",
		Help = "one heavy attack",
		Kind = "heavy",
		Period = 3,
		Weapons = BLADES,
		Weapon = 2,
	},
	{
		Name = "combo",
		Help = "lights in a row",
		Kind = "combo",
		Period = 4.5,
		Weapons = BLADES,
	},
	{Name = "passive", Help = "does nothing", Weapons = BLADES},
	{Name = "shield", Help = "shield always up", Guard = "shield", Weapons = BLADES},
	{
		Name = "blade guard",
		Help = "guard always up, never fresh",
		Guard = "blade",
		Weapons = BLADES,
	},
	{Name = "parry", Help = "parries every blow", Guard = "parry", Weapons = BLADES},
	{
		Name = "magic",
		Help = "one light cast",
		Kind = "light",
		Period = 2.5,
		Weapons = STAFF,
		Range = MAGIC_RANGE,
	},
}
local RHYTHMS = {{"normal", 1}, {"slow", 1.5}, {"fast", 0.7}}
local TITLE = Color(0.7, 0.9, 1, 1)
local AWAKE = Color(1, 0.8, 0.35, 1)
local TEXT = Color(0.9, 0.9, 0.94, 1)

if _G.jrpg_gym then _G.jrpg_gym.Remove() end

local gym = {dummies = {}, log = {}, element = nil, rhythm = 1}
_G.jrpg_gym = gym
local root = Entity.New{Name = "jrpg_gym", transform = {}}
gym.root = root
local by_entity = {}
-- when each one raised the guard it has up
local raised = {}
local pending = table.weak("k")
local time = 0

local function short(name)
	return (name:gsub("^weapon_", ""))
end

local function get_roll(element)
	return {rarity = "common", bonus = 0, names = {element}}
end

local function matte(r, g, b)
	return Material.FromConfig{Color = Color(r, g, b, 1), Roughness = 0.85, Metallic = 0}
end

local function box(name, position, size, material)
	return shapes.Box{
		Name = name,
		Parent = root,
		Position = position,
		Size = size,
		Material = material,
		RigidBody = {MotionType = "static", WorldGeometry = true, Friction = 0.8},
	}
end

local function flat_distance(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

local function set_look(rotation, dx, dy, dz)
	rotation:SetLookDirection(Vec3(dx, dy, dz):GetNormalized())
end

local function arm(dummy)
	local holder = dummy.entity.weapon_holder

	if dummy.weapon then dummy.weapon:Remove() end

	local name = dummy.station.Weapons[dummy.weapon_index]
	local weapon = holder:Give(name, get_roll(gym.element or name == "weapon_staff" and "fire" or nil))
	holder:Equip(weapon, "right")
	dummy.weapon = weapon
	dummy.rearm = nil

	if dummy.station.Guard == "parry" then
		weapon.weapon_melee:SetParry(math.huge)
	elseif dummy.station.Guard == "blade" then
		weapon.weapon_melee:SetParry(0)
	end
end

local function reset_numbers(dummy)
	dummy.hits, dummy.dealt, dummy.first_hit, dummy.last_hit = 0, 0, nil, nil
	dummy.kill_hits, dummy.kill_time = nil, nil
	dummy.guarded, dummy.broke = 0, nil
	dummy.done = false
end

local function get_period(dummy)
	return (dummy.station.Period or 0) * RHYTHMS[gym.rhythm][2]
end

-- how long the button of the attack is held or tapped
local function get_hold(dummy)
	return dummy.station.Kind == "combo" and COMBO_TIME or PRESS_TIME
end

-- in place of what an npc would think of
local function next_command(self, dt)
	local dummy = by_entity[self.Owner]
	local entity = self.Owner
	local cmd = self.cmd
	local station = dummy.station
	local position = entity.rigid_body:GetOriginPosition()
	local previous = cmd.buttons
	cmd.number = cmd.number + 1
	cmd.mode = "walk"
	cmd.forward, cmd.side = 0, 0
	cmd.buttons = BUTTON.ACTIVE
	local target = dummy.awake and players.GetLocal()
	local eye = position + entity.character_movement:GetViewOffset()
	local look_x, look_y, look_z = 0, 0, 1

	if target then
		local at = target.transform:GetPosition()
		look_x, look_z = at.x - eye.x, at.z - eye.z
		look_y = at.y + target.character_movement:GetHeight() * 0.6 - eye.y
	end

	set_look(cmd.view, look_x, look_y, look_z)
	cmd.aim:CopyFrom(cmd.view)
	local runner = entity.move_runner
	local attacking = runner ~= nil and runner:IsPlaying()
	local stunned = entity.rpg:IsStunned() or entity.character_pose:IsStunned()

	if stunned then
		dummy.held = nil
		cmd.pressed = 0
		return cmd
	end

	if dummy.rearm and not attacking then
		arm(dummy)
		dummy.clock, dummy.held = get_period(dummy) - LEAD_TIME, nil
	end

	local weapon = dummy.weapon.weapon
	local away = flat_distance(position, dummy.home)

	if away > LEASH then
		entity.character_movement:TeleportTo(dummy.home:Copy())
	elseif not attacking and not dummy.held then
		dummy.returning = away > (dummy.returning and HOME_STOP or HOME_START)

		if dummy.returning then
			local dx, dz = (dummy.home.x - position.x) / away, (dummy.home.z - position.z) / away
			local length = math.sqrt(look_x * look_x + look_z * look_z)
			local fx, fz = look_x / length, look_z / length
			cmd.forward = dx * fx + dz * fz
			cmd.side = dz * fx - dx * fz
		end
	end

	if station.Kind then
		if target then
			dummy.clock = dummy.clock + dt
		else
			dummy.clock = get_period(dummy) - LEAD_TIME
		end

		if
			not dummy.held and
			dummy.clock >= get_period(dummy)
			and
			not attacking and
			not dummy.returning
		then
			dummy.clock, dummy.held = 0, 0
		end

		if dummy.held then
			dummy.held = dummy.held + dt

			if dummy.held % TAP_TIME <= PRESS_TIME then
				cmd.buttons = bit.bor(
					cmd.buttons,
					station.Kind == "heavy" and weapon.TertiaryButton or weapon.PrimaryButton
				)
			end

			if dummy.held >= get_hold(dummy) then dummy.held = nil end
		end
	elseif station.Guard == "shield" then
		cmd.buttons = bit.bor(cmd.buttons, dummy.shield.weapon.PrimaryButton)
	elseif station.Guard then
		cmd.buttons = bit.bor(cmd.buttons, weapon.SecondaryButton)
	end

	cmd.pressed = bit.band(cmd.buttons, bit.bnot(previous))
	return cmd
end

local function button(name, x, z, get_prompt, press)
	box(name .. "_pedestal", Vec3(x, 0.5, z), Vec3(0.4, 1, 0.4), matte(0.3, 0.3, 0.33))
	local cap = box(name, Vec3(x, 1.05, z), Vec3(0.3, 0.1, 0.3), matte(0.9, 0.5, 0.1))
	cap:AddComponent("usable", {Prompt = get_prompt()})

	function cap:OnUsed()
		press()
		self.usable:SetPrompt(get_prompt())
		return true
	end
end

local function create_dummy(index, station)
	local home = Vec3((index - (#STATIONS + 1) / 2) * SPACING, 0.05, 0)
	local entity = npcs.Spawn(MODEL, home, math.pi, {Faction = "enemy"})
	entity:SetParent(root)
	local dummy = {
		entity = entity,
		station = station,
		home = home,
		clock = 0,
		weapon_index = station.Weapon or 1,
	}
	by_entity[entity] = dummy
	gym.dummies[index] = dummy
	reset_numbers(dummy)
	entity:AddComponent("rpg")
	entity.health:SetMaxHealth(HEALTH)
	entity.health:SetHealth(HEALTH)
	entity.health:SetUnkillable(true)
	entity.ai_controller.NextCommand = next_command

	if station.Guard == "shield" then
		dummy.shield = entity.weapon_holder:Give("weapon_shield", get_roll())
		entity.weapon_holder:Equip(dummy.shield, "left")
	end

	arm(dummy)
	entity.usable:SetEnabled(false)

	if #station.Weapons > 1 then
		button(
			"weapon",
			home.x + 1.4,
			home.z + 3.8,
			function()
				return "weapon: " .. short(station.Weapons[dummy.weapon_index])
			end,
			function()
				dummy.weapon_index = dummy.weapon_index % #station.Weapons + 1
				dummy.rearm = true
				reset_numbers(dummy)
			end
		)
	end

	local range = station.Range and 8 or 1.8
	box(
		"pad",
		home + Vec3(0, -0.045, range),
		Vec3(1.2, 0.02, 1.2),
		matte(0.75, 0.55, 0.2)
	)
	box("pad", home + Vec3(0, -0.045, 0), Vec3(1.2, 0.02, 1.2), matte(0.25, 0.4, 0.6))
	return dummy
end

local WEAPONS = {
	"weapon_sword",
	"weapon_greatsword",
	"weapon_rapier",
	"weapon_reaper",
	"weapon_shovel",
	"weapon_staff",
	"weapon_shield",
}

-- a player with a plain copy of every weapon, the ones it had could be better than they look
local function setup_player(rig)
	local holder = rig.weapon_holder

	if not rig.rpg then jrpg.SetEnabled(rig, true) end

	for _, name in ipairs(WEAPONS) do
		local old = holder:FindWeapon(name)

		if old then old:Remove() end

		holder:Give(name, get_roll(name == "weapon_staff" and "fire" or nil))
	end

	holder:Equip(holder:FindWeapon("weapon_sword"), "right")
	holder:Equip(holder:FindWeapon("weapon_shield"), "left")
	rig.health:SetUnkillable(true)
	rig.character_movement:TeleportTo(START:Copy())
	rig.player_input:SetRotation(Quat(0, 0, 0, 1))
	-- the battle camera starts behind where the player looks, which it only knows a moment after the turn
	battlecam.SetEnabled(false)
	gym.camera_wait = CAMERA_WAIT
end

box(
	"floor",
	Vec3(0, -0.5, 4),
	Vec3(#STATIONS * SPACING + 20, 1, 44),
	matte(0.3, 0.31, 0.34)
)

for index, station in ipairs(STATIONS) do
	create_dummy(index, station)
end

button(
	"element",
	-1,
	START.z + 3,
	function()
		return "element of the dummies: " .. (gym.element or "none")
	end,
	function()
		local names = {}

		for _, name in ipairs(damage_types.Names) do
			if name ~= "generic" and name ~= "heal" then names[#names + 1] = name end
		end

		local index = 0

		for i, name in ipairs(names) do
			if name == gym.element then index = i end
		end

		gym.element = names[index + 1]

		for _, dummy in ipairs(gym.dummies) do
			dummy.rearm = true
		end
	end
)

button(
	"rhythm",
	1,
	START.z + 3,
	function()
		return "rhythm: " .. RHYTHMS[gym.rhythm][1]
	end,
	function()
		gym.rhythm = gym.rhythm % #RHYTHMS + 1
	end
)

local function get_name(entity)
	local dummy = by_entity[entity]

	if dummy then return dummy.station.Name end

	return entity == players.GetLocal() and "you" or entity:GetName()
end

local function log(entry)
	table.insert(gym.log, 1, entry)
	gym.log[LOG_LINES + 1] = nil
end

local function describe(entry)
	local line = string.format(
		"%s > %s  %s  %.1f %s",
		entry.attacker,
		entry.victim,
		entry.block and entry.block:upper() or entry.canceled and "DODGE" or "HIT",
		entry.raw,
		entry.kind
	)

	if entry.taken ~= entry.raw then
		line = line .. string.format("  took %.1f", entry.taken)
	end

	if entry.stamina > 0.05 then
		line = line .. string.format("  stamina -%.1f", entry.stamina)
	end

	if entry.up then line = line .. string.format("  guard up %.2f s", entry.up) end

	if entry.late then
		line = line .. string.format("  guard %.2f s late", entry.late)
	end

	return line
end

event.AddListener(
	"ModifyDamage",
	"jrpg_gym_before",
	function(victim, info)
		if not victim.rpg then return end

		pending[info] = {raw = info.Damage, stamina = victim.rpg:GetStamina()}
	end,
	{priority = 1000}
)

event.AddListener(
	"ModifyDamage",
	"jrpg_gym_after",
	function(victim, info)
		local before = pending[info]

		if not before then return end

		pending[info] = nil
		local taken = info.Cancel and 0 or info.Damage
		local dummy = by_entity[victim]

		if dummy then
			if dummy.done then reset_numbers(dummy) end

			dummy.last_hit = time

			if taken > 0 then
				dummy.first_hit = dummy.first_hit or time
				dummy.hits = dummy.hits + 1
				dummy.dealt = dummy.dealt + taken

				if not dummy.kill_hits and dummy.dealt >= KILL then
					dummy.kill_hits, dummy.kill_time = dummy.hits, time - dummy.first_hit
				end
			end

			if info.Block == "block" or info.Block == "broken" then
				dummy.guarded = dummy.guarded + 1

				if info.Block == "broken" then dummy.broke, dummy.guarded = dummy.guarded, 0 end
			end
		else
			gym.player_hit = time
		end

		if info.Status then return end

		local entry = {
			time = time,
			entity = victim,
			victim = get_name(victim),
			attacker = info.Attacker and info.Attacker:IsValid() and get_name(info.Attacker) or "?",
			kind = #info.Attributes > 0 and
				table.concat(info.Attributes, "+") .. " " .. info.Type or
				info.Type,
			raw = before.raw,
			taken = taken,
			stamina = before.stamina - victim.rpg:GetStamina(),
			block = info.Block,
			canceled = info.Cancel,
			up = info.Block and raised[victim] and time - raised[victim] or nil,
		}
		log(entry)

		if gym.OnHit then gym.OnHit(entry) end
	end,
	{priority = -1000}
)

-- when a guard went up, which the shield does not remember by itself
local function watch_guard(entity)
	local up = entity.character_pose:IsBlocking()

	if up and not raised[entity] then
		raised[entity] = time
		local last = gym.log[1]

		if
			last and
			last.entity == entity and
			not last.block and
			not last.canceled and
			time - last.time < LATE_TIME
		then
			last.late = time - last.time
		end
	elseif not up then
		raised[entity] = nil
	end
end

local function get_label(dummy)
	local station = dummy.station
	local rpg = dummy.entity.rpg
	local lines = {
		station.Name .. (
			#station.Weapons > 1 and
			" (" .. short(station.Weapons[dummy.weapon_index]) .. ")" or
			""
		),
		station.Help,
	}

	if station.Period then
		lines[#lines + 1] = not dummy.awake and
			"step on the pad" or
			dummy.held and
			"now" or
			string.format("next in %.1f s", math.max(get_period(dummy) - dummy.clock, 0))
	end

	if station.Guard then
		lines[#lines + 1] = rpg:IsStunned() and
			"BROKEN" or
			string.format("stamina %d / %d", rpg:GetStamina(), rpg:GetMaxStamina())

		if dummy.broke then lines[#lines + 1] = "broke in " .. dummy.broke .. " hits" end
	end

	local gauge = dummy.entity.stagger

	if gauge and gauge:GetAmount() > 0 then
		lines[#lines + 1] = gauge:IsStaggered() and
			string.format("STAGGERED x%.1f", gauge:GetMultiplier()) or
			string.format("stagger %d%%", gauge:GetAmount() * 100)
	end

	if dummy.hits > 0 then
		local spent = dummy.last_hit - dummy.first_hit
		lines[#lines + 1] = string.format("%d hits, %.1f damage", dummy.hits, dummy.dealt)

		if spent > 0.5 then
			lines[#lines + 1] = string.format("%.1f a second", dummy.dealt / spent)
		end

		if dummy.kill_hits then
			lines[#lines + 1] = string.format("%d health in %d hits, %.1f s", KILL, dummy.kill_hits, dummy.kill_time)
		end
	end

	return lines
end

event.AddListener("Update", "jrpg_gym", function(dt)
	time = system.GetElapsedTime()
	local rig = players.GetLocal()

	if
		not rig or
		not rig:IsValid()
		or
		not rig.character_movement or
		not rig.weapon_holder
	then
		return
	end

	if gym.player ~= rig then
		gym.player = rig
		setup_player(rig)
		return
	end

	if gym.camera_wait then
		gym.camera_wait = gym.camera_wait - 1

		if gym.camera_wait <= 0 then
			gym.camera_wait = nil
			battlecam.SetEnabled(true)
		end
	end

	local position = rig.transform:GetPosition()
	local nearest, nearest_distance

	for _, dummy in ipairs(gym.dummies) do
		-- from where it belongs, so that a swing that steps in does not wake the one next to it
		local distance = flat_distance(position, dummy.home)

		if not nearest or distance < nearest_distance then
			nearest, nearest_distance = dummy, distance
		end
	end

	watch_guard(rig)

	for _, dummy in ipairs(gym.dummies) do
		dummy.awake = dummy == nearest and nearest_distance < (dummy.station.Range or MELEE_RANGE)
		watch_guard(dummy.entity)

		if not dummy.done and dummy.last_hit and time - dummy.last_hit > QUIET_TIME then
			-- the numbers stay to be read until the next hit
			dummy.done = true
			dummy.entity.health:SetHealth(HEALTH)
		end

		-- the one that is awake is written on the screen, up close its sign would be above it
		if not dummy.awake and flat_distance(position, dummy.home) < LABEL_DISTANCE then
			debug_draw.DrawText{
				id = "jrpg_gym_" .. dummy.station.Name,
				position = dummy.home + Vec3(0, LABEL_HEIGHT, 0),
				lines = get_label(dummy),
				time = 0.1,
				padding = 6,
				line_gap = 2,
				background_alpha = 0.6,
				title_color = TITLE,
				text_color = TEXT,
			}
		end
	end

	if gym.player_hit and time - gym.player_hit > QUIET_TIME then
		gym.player_hit = nil
		rig.health:SetHealth(rig.health:GetMaxHealth())
	end
end)

event.AddListener("Draw2D", "jrpg_gym", function()
	local width, height = render2d.GetSize()
	local y = height * 0.15

	local function draw(lines, title_color)
		local _, used = debug_draw.DrawTextBlock(
			lines,
			width,
			y,
			{
				padding = 8,
				line_gap = 3,
				background_alpha = 0.6,
				title_color = title_color,
				text_color = TEXT,
			}
		)
		y = y + used + 24
	end

	for _, dummy in ipairs(gym.dummies) do
		if dummy.awake then draw(get_label(dummy), AWAKE) end
	end

	if not gym.log[1] then return end

	local lines = {"last hits"}

	for _, entry in ipairs(gym.log) do
		lines[#lines + 1] = describe(entry)
	end

	draw(lines, TITLE)
end)

function gym.Goto(name)
	for _, dummy in ipairs(gym.dummies) do
		if dummy.station.Name == name then
			players.GetLocal().character_movement:TeleportTo(dummy.home + Vec3(0, 0, dummy.station.Range and 8 or 1.8))
			return dummy
		end
	end

	error("unknown gym station " .. name, 2)
end

function gym.Remove()
	event.RemoveListener("Update", "jrpg_gym")
	event.RemoveListener("Draw2D", "jrpg_gym")
	event.RemoveListener("ModifyDamage", "jrpg_gym_before")
	event.RemoveListener("ModifyDamage", "jrpg_gym_after")

	if root:IsValid() then root:Remove() end

	_G.jrpg_gym = nil
end

return gym
