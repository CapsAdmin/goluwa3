local usercmd = import("goluwa/network/usercmd.lua")
local physics = import("goluwa/physics.lua")
local jrpg = import("lua/jrpg/jrpg.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local movesets = import("lua/movesets.lua")
local actors = import("lua/actors.lua")
local spells = import("lua/jrpg/spells.lua")
local MoveRunner = import("lua/components/move_runner.lua")
local BUTTON = usercmd.BUTTON
-- How an npc fights with a blade: it sees a swing come, takes a moment to react and guards if it is of that mind,
-- hits back into an opening, and steps away to breathe once it is spent. Everyone decides for themselves and there is
-- no parry in here, a guard that happens to go up late enough is one
local duelist = {}
-- what each npc is given at random the first time it fights
duelist.Traits = {
	-- the share of the swings it sees that it guards against
	Caution = {0.25, 0.9},
	-- the share of those that it rolls away from instead
	Nimble = {0, 0.7},
	-- and how many of those are a quick step instead of a roll
	Light = {0, 1},
	-- seconds from the start of a swing until the guard is up
	Reaction = {0.16, 0.38},
	-- how often the guard is up while it waits to attack
	Wary = {0, 0.5},
	-- the share of its stamina below which it backs off, and the one it comes back with
	Tired = {0.08, 0.3},
	Rested = {0.5, 0.9},
}
duelist.Buttons = {
	light = BUTTON.ATTACK1,
	heavy = BUTTON.ATTACK3,
	special = BUTTON.RELOAD,
}
-- how likely each attack is by what the target does
duelist.Choices = {
	open = {light = 2, heavy = 1, special = 1},
	guarding = {light = 1, heavy = 3, special = 1},
	stunned = {light = 1, heavy = 3, special = 2},
}
local THREAT_MARGIN = 0.8
local LINGER = {0.08, 0.3}
local JITTER = {0.8, 1.3}
local STAY_GUARDED = 0.9
local BREATHING_ROOM = 1.6
local LAST_STAMINA = 12
-- how long before a hit it rolls, in seconds. Nothing cuts it for the 0.4 s of a roll
local ROLL_LEAD = {0.08, 0.3}
-- a step is over sooner
local STEP_LEAD = {0.05, 0.15}
local ROLL_WAYS = {"left", "right", "back"}
-- there has to be ground this far away in the way it rolls, not further down than the drop
local ROLL_DISTANCE = 2.5
local ROLL_DROP = 1.5
-- how fast what a staff throws is taken to be, in m/s
local SPELL_SPEED = 20
local NOVA_RANGE = 4
-- how long a guard stays up at a time against what is held
local CHANNEL_TIME = 0.25
local ORDER = {"light", "heavy", "special"}
local weights = {}

local function random(range)
	return math.randomf(range[1], range[2])
end

function duelist.RollTraits()
	local traits = {}

	for name, range in pairs(duelist.Traits) do
		traits[name] = random(range)
	end

	return traits
end

-- a guard costs stamina, so whoever fights with one needs some. The health of an npc stays that of its kind
function duelist.Enable(entity)
	local health = entity.health
	local current, max = health:GetHealth(), health:GetMaxHealth()
	entity:AddComponent("rpg")
	entity.rpg.npc = true
	health:SetMaxHealth(max)
	health:SetHealth(current)
end

-- seconds until the last hit of a swing, nil when nothing more comes of it
local function get_last_hit(runner)
	local events = runner.move.Events

	for i = #events, runner.next_event, -1 do
		if events[i].Type == "hit" then
			return events[i].At * runner.duration - runner.time
		end
	end
end

-- seconds until the next hit of a swing
local function get_next_hit(runner)
	local events = runner.move.Events

	for i = runner.next_event, #events do
		if events[i].Type == "hit" then
			return events[i].At * runner.duration - runner.time
		end
	end
end

local function can_afford(rpg, cost)
	return rpg:GetStamina() >= cost + LAST_STAMINA
end

-- one of the ways around the target at random, the first that does not lead over an edge
local function pick_roll(owner, target)
	local position = owner.transform:GetPosition()
	local offset = target.transform:GetPosition() - position
	offset.y = 0
	local distance = offset:GetLength()

	if distance < 1e-3 then return end

	local x, z = offset.x / distance, offset.z / distance
	local first = math.random(#ROLL_WAYS)

	for i = 0, #ROLL_WAYS - 1 do
		local way = ROLL_WAYS[(first + i - 1) % #ROLL_WAYS + 1]
		local dx, dz = -x, -z

		if way == "left" then
			dx, dz = z, -x
		elseif way == "right" then
			dx, dz = -z, x
		end

		local from = position + Vec3(dx * ROLL_DISTANCE, 1, dz * ROLL_DISTANCE)

		if physics.RayCast(from, Vec3(0, -1, 0), 1 + ROLL_DROP, owner) then
			return way
		end
	end
end

-- the same for what it casts, and how far that goes. A spell for the caster is no threat
local function get_last_spell(runner, distance)
	local events = runner.move.Events

	for i = #events, 1, -1 do
		local event = events[i]

		if event.Type == "spell" then
			if event.Target == "self" and event.Spell ~= "nova" then return end

			local range = event.Spell == "nova" and NOVA_RANGE or spells.Get(event.Spell).Range

			if i >= runner.next_event then
				return event.At * runner.duration - runner.time + distance / SPELL_SPEED, range
			elseif runner.move.Channel then
				return CHANNEL_TIME, range
			end

			return
		end
	end
end

local function get_range(entity)
	local weapon = entity.weapon_holder and entity.weapon_holder:GetWeapon("right")
	return weapon and weapon.weapon_melee and weapon.weapon_melee.Range or 1.7
end

local function is_stunned(entity)
	return entity.rpg and entity.rpg:IsStunned() or entity.character_pose:IsStunned()
end

local function get_kind_move(set, kind)
	if kind == "light" then return set.Combo[1] end

	return kind == "heavy" and set.Heavy or set.Special
end

local function can_pay(rpg, move)
	return move ~= nil and rpg:GetMana() >= spells.GetMana(move)
end

local function choose(ai, target, melee)
	local set = movesets.Get(melee.Moveset)
	local state = is_stunned(target) and
		"stunned" or
		target.character_pose:IsBlocking() and
		"guarding" or
		"open"
	local total = 0

	for i, kind in ipairs(ORDER) do
		weights[i] = can_pay(ai.Owner.rpg, get_kind_move(set, kind)) and
			duelist.Choices[state][kind] or
			0
		total = total + weights[i]
	end

	if total == 0 then return end

	local pick = math.random() * total

	for i, kind in ipairs(ORDER) do
		pick = pick - weights[i]

		if pick < 0 then return duelist.Buttons[kind] end
	end
end

-- looks at every swing in reach of the npc and makes up its mind about each of them once. How long the guard should
-- be up is extended by those it guards against
local function watch(ai, mind)
	local owner = ai.Owner
	local center = actors.GetCenter(owner)
	local rpg = owner.rpg
	local guarding = owner.character_pose:IsBlocking()

	for _, runner in ipairs(MoveRunner.Instances) do
		local other = runner.Owner

		if other ~= owner and runner.move and not runner:IsRewinding() then
			local distance = (actors.GetCenter(other) - center):GetLength()
			local left = get_last_hit(runner)
			local range

			if left then
				range = get_range(other) + (runner.move.Approach or 0) + THREAT_MARGIN
			else
				left, range = get_last_spell(runner, distance)
			end

			if left and (runner.frame.target == owner or ai:IsHostileTo(other)) then
				if distance < range then
					local seen = mind.seen[runner]

					-- the runner has a new origin for every move it begins
					if not seen or seen.swing ~= runner.rewind_origin then
						local nerve = rpg:GetStamina() < LAST_STAMINA and
							0 or
							guarding and
							math.max(STAY_GUARDED, mind.Caution)
							or
							mind.Caution
						seen = {
							swing = runner.rewind_origin,
							guards = math.random() < nerve,
							at = ai.time + mind.Reaction * random(JITTER),
							linger = random(LINGER),
						}
						-- a roll does nothing against magic
						seen.steps = math.random() < mind.Light
						seen.rolls = seen.guards and
							get_next_hit(runner) ~= nil and
							can_afford(rpg, seen.steps and jrpg.StepCost or jrpg.RollCost) and
							math.random() < mind.Nimble
						seen.lead = random(seen.steps and STEP_LEAD or ROLL_LEAD)
						mind.seen[runner] = seen
					end

					if seen.rolls then
						local next_hit = get_next_hit(runner)

						if not next_hit then
							seen.rolls = false
						elseif ai.time < seen.at or next_hit > seen.lead then
							-- it waits for the moment and does not begin anything
							mind.poised_until = ai.time + next_hit
						else
							-- what still comes after the roll is guarded against
							seen.rolls = false
							mind.roll = pick_roll(owner, other)
							mind.steps = seen.steps
							mind.roll_until = ai.time + next_hit
						end
					elseif seen.guards then
						mind.guard_from = math.min(mind.guard_from or math.huge, seen.at)
						mind.guard_until = math.max(mind.guard_until, ai.time + left + seen.linger)
					end
				end
			end
		end
	end
end

-- what an npc with a blade is up to, called every tick it is able to do something. `Button` is what it would attack
-- with, `Guard` the button to hold, `Wait` keeps it from attacking and `Move` is "back", "left", "right" or "stay"
-- where it does not just close in, `Roll` goes there with a roll and `Step` with a quick
-- step, or what the weapon does for a step back
function duelist.Plan(ai, target, melee, reach)
	local owner = ai.Owner

	if not owner.rpg then duelist.Enable(owner) end

	local mind = ai.duel

	if not mind then
		mind = duelist.RollTraits()
		mind.seen = table.weak("k")
		mind.guard_until = 0
		mind.poised_until = 0
		mind.intent = {}
		ai.duel = mind
	end

	local intent, rpg = mind.intent, owner.rpg
	local rolling = owner.character_movement:IsRolling() or owner.character_movement:IsStepping()
	local time = ai.time
	local shield = owner.weapon_holder:GetWeapon("left")
	local guard = shield and
		shield.weapon:IsShield() and
		shield.weapon.PrimaryButton or
		melee:CanGuard() and
		owner.weapon_holder:GetWeapon("right").weapon.SecondaryButton or
		nil
	intent.Guard, intent.Move, intent.Wait, intent.Roll, intent.Step = nil, nil, false, false, false
	local attacking = owner.move_runner ~= nil and owner.move_runner:IsPlaying()
	local stamina = rpg:GetStamina() / rpg:GetMaxStamina()
	local helpless = is_stunned(target)
	mind.tired = not helpless and stamina < (mind.tired and mind.Rested or mind.Tired)

	if attacking then
		mind.attacked = true
	elseif mind.attacked then
		mind.attacked = false
		mind.wary = math.random() < mind.Wary
	end

	watch(ai, mind)

	if time >= mind.guard_until then mind.guard_from = nil end

	local threatened = mind.guard_from ~= nil and time >= mind.guard_from
	local runner = target.move_runner

	-- somebody who is stunned or was thrown back by the guard is hit before they are ready again
	if helpless or runner and runner:IsRewinding() then
		ai.next_fire = math.min(ai.next_fire, time + mind.Reaction)
		threatened = false
	end

	-- a swing of its own is not broken off, and the moment passes
	if mind.roll and (rolling or attacking or helpless or time > mind.roll_until) then
		mind.roll = nil
	end

	if mind.roll or rolling then
		intent.Wait = true
		intent.Move = mind.roll or "stay"
		-- the guard has to come down before it can roll
		local able = mind.roll ~= nil and not owner.character_pose:IsBlocking()
		intent.Roll = able and not mind.steps
		intent.Step = able and mind.steps
		return intent
	end

	if mind.tired then
		intent.Wait = true
		intent.Move = reach < get_range(target) + BREATHING_ROOM and "back" or "stay"
	elseif threatened or time < mind.poised_until and not helpless then
		intent.Wait = true
	end

	local ready = not intent.Wait and time >= ai.next_fire and reach <= melee.Range

	if ready and (not mind.choice or mind.choice_for ~= ai.next_fire) then
		mind.choice, mind.choice_for = choose(ai, target, melee), ai.next_fire
	end

	intent.Button = mind.choice

	if ready and not mind.choice then intent.Wait = true end

	if guard and not attacking and not ready then
		local waiting = mind.wary and
			not mind.tired and
			not helpless and
			reach < get_range(target) + THREAT_MARGIN

		if threatened or waiting then intent.Guard = guard end
	end

	-- the guard has to come down before a swing can begin
	if ready and owner.character_pose:IsBlocking() then intent.Wait = true end

	return intent
end

return duelist
