local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local actors = import("lua/actors.lua")
local grab = import("lua/grab.lua")
local animations = import("lua/animations.lua")
local stumble_pose = import("lua/stumble_pose.lua")
local reel_pose = import("lua/reel_pose.lua")
local effects = import("lua/jrpg/effects.lua")
import("lua/components/stagger.lua")
local weakened_pose = import("lua/weakened_pose.lua")
local stagger = {}
-- the damage that fills the gauge of an npc, the same for a lot of health and for little, and what else fills it
stagger.GaugeDamage = 150
stagger.ParryFill = 0.35
-- the share of the full health a single hit has to take to have somebody reel or fall
stagger.Fraction = 0.25
stagger.MinDamage = 20
stagger.KnockdownFraction = 0.5
stagger.KnockdownMinDamage = 40
stagger.KnockdownSpeed = 5
stagger.KnockdownMaxSpeed = 9
stagger.KnockdownLift = 3.6
stagger.DeathKnockdownScale = 1
stagger.Duration = stumble_pose.Duration
stagger.FreezeFraction = 0.2
stagger.Hitstop = 0.08
stagger.MaxHitstop = 0.16
stagger.Knockback = 0.8
-- somebody a move holds in place reels from each of its hits, faster than from a blow of its own
stagger.HeldDuration = 0.8
-- the length of a push is how far the feet step along with it, and they stay where they are
local HELD_PUSH = 0.01
-- how much longer than the time to the next hit somebody staggers who is as good as dead
local DYING_MARGIN = 0.25
local CUT_SHARE = 0.6
-- seconds, for what a plain swing deals and on top of it for every time more
local STOP = 0.03
local STOP_DAMAGE = 0.028
local MAX_STOP = 0.12
-- how hard somebody has to be thrown to stay down, and how much of it is left where they land
local THROWN_DOWN = 0.6
local THROWN_LEFT = Vec3(0.45, 0, 0.45)
-- the feet have stopped by then, the rest is still coming down
local THROWN_FALL = Vec3(0, -5, 0)
local TEXT = Color(1, 0.85, 0.35, 1)

function stagger.GetThreshold(max_health)
	return math.max(stagger.MinDamage, max_health * stagger.Fraction)
end

function stagger.GetKnockdownThreshold(health)
	return math.max(stagger.KnockdownMinDamage, health * stagger.KnockdownFraction)
end

function stagger.GetHitstop(amount, threshold)
	return math.lerp(math.clamp(amount / threshold - 1, 0, 1), stagger.Hitstop, stagger.MaxHitstop)
end

local function is_held(victim, attacker)
	local movement = victim.character_movement

	if movement and movement:IsPinned() then return true end

	local runner = attacker and attacker:IsValid() and attacker.move_runner
	return runner ~= nil and runner ~= false and runner:IsHolding(victim)
end

function stagger.IsStaggered(entity)
	return entity.stagger ~= nil and entity.stagger:IsStaggered()
end

-- staggered, or about to be once what holds them lets go. Nothing throws or pushes them out of reach then
function stagger.IsAnchored(entity)
	return entity.stagger ~= nil and
		entity.stagger:GetAmount() > 0 and
		(
			entity.stagger:IsStaggered() or
			entity.stagger:GetAmount() >= 1
		)
end

event.AddListener("CanKnockdown", "jrpg_stagger", function(entity)
	if stagger.IsAnchored(entity) or entity.health:IsDying() then return false end
end)

-- npcs that got a deadly hit from a move which goes on hitting, with the move. They stay up until it is over
local dying = table.weak("k")

-- seconds until the next one
local function get_next_hit(runner)
	local events = runner.move.Events

	for i = runner.next_event, #events do
		local kind = events[i].Type

		if kind == "hit" or kind == "release" then
			return events[i].At * runner.duration - runner.time
		end
	end
end

local function goes_on(entry)
	local runner = entry.runner

	if
		not runner:IsValid() or
		runner.move ~= entry.move or
		runner.time < entry.time or
		runner:IsRewinding()
	then
		return false
	end

	entry.time = runner.time
	return true
end

event.AddListener("CanDie", "jrpg_stagger", function(victim, info)
	local entry = dying[victim]

	if entry then
		if
			goes_on(entry) and
			(
				info.Inflictor ~= entry.weapon or
				get_next_hit(entry.runner)
			)
		then
			return false
		end

		dying[victim] = nil
		return
	end

	local weapon = info.Inflictor

	if
		not victim.ai_controller or
		not victim.character_pose or
		victim.ragdoll and
		victim.ragdoll.Limp or
		not weapon or
		not weapon.weapon_melee
	then
		return
	end

	local runner = weapon.weapon_melee:GetRunner()

	if
		not runner:IsPlaying() or
		runner.listener ~= weapon.weapon_melee or
		not get_next_hit(runner)
	then
		return
	end

	dying[victim] = {runner = runner, move = runner.move, time = runner.time, weapon = weapon}
	return false
end)

event.AddListener("Update", "jrpg_stagger", function()
	for victim, entry in pairs(dying) do
		if not victim:IsValid() or not victim.health:IsDying() then
			dying[victim] = nil
		elseif not goes_on(entry) then
			dying[victim] = nil
			victim.health:Die()
		else
			local pose = victim.character_pose

			-- the next hit is far off or misses
			if not pose:IsStunned() and not pose.airborne and not grab.IsHeld(victim) then
				local left = entry.runner.duration - entry.runner.time
				pose:PlayAction(
					"stagger",
					math.clamp(left, stagger.HeldDuration, stagger.Duration),
					nil,
					actors.GetForward(victim) * -HELD_PUSH
				)
			end
		end
	end
end)

-- players have no gauge
function stagger.Fill(entity, share)
	if not entity.ai_controller or not entity.character_pose or entity.health:IsDead() then
		return
	end

	local forced = entity.character_pose:GetForcedReaction()

	if forced == "flinch" or forced == "knockdown" then return end

	local gauge = entity:EnsureComponent("stagger")
	gauge:Fill(share)
	return gauge
end

-- has somebody reel for a moment, which is less than being staggered. Returns how long they are out of it
function stagger.Apply(victim, attacker, push, hitstop, part, direction, cut)
	local freeze = stagger.Duration * stagger.FreezeFraction
	local pose = victim.character_pose

	if cut then pose:Freeze(freeze, true) end

	local held = is_held(victim, attacker)

	if pose.airborne then
		pose:PlayAction("reel", reel_pose.Duration, part, direction)
	else
		pose:PlayAction(
			"stagger",
			stagger.Duration,
			part,
			push * (held and HELD_PUSH or stagger.Knockback)
		)
	end

	local movement = victim.character_movement

	if movement and not held then
		movement:Lunge(
			push,
			stagger.Knockback,
			-- the freeze does not hold a player where they are
			cut and victim.player_controller and freeze or 0,
			stagger.Duration * stumble_pose.Travel,
			animations.Eases.out
		)
	end

	if
		cut and
		attacker and
		attacker ~= victim and
		attacker:IsValid() and
		attacker.character_pose
	then
		attacker.character_pose:Freeze(freeze)
	end

	effects.Stagger(victim, attacker or victim, hitstop, direction)
	return stagger.Duration + (cut and freeze or 0)
end

-- they stagger until the next hit and stay within its reach
function stagger.Dying(victim, attacker, push, hitstop, part, direction)
	if grab.IsHeld(victim) then
		stagger.Hold(victim, attacker, hitstop, direction)
		return
	end

	local pose = victim.character_pose
	local entry = dying[victim]
	local wait = goes_on(entry) and get_next_hit(entry.runner) or 0

	if pose.airborne then
		pose:PlayAction("reel", math.max(wait + DYING_MARGIN, reel_pose.Duration), part, direction)
	else
		pose:PlayAction(
			"stagger",
			math.max(wait + DYING_MARGIN, stagger.HeldDuration),
			part,
			push * HELD_PUSH
		)
	end
end

-- they reel from what did it and go down on their knees
function stagger.Enter(victim, attacker, push, hitstop, part, direction, cut)
	victim.stagger:Enter()
	return stagger.Apply(victim, attacker, push, hitstop, part, direction, cut)
end

function stagger.GetKnockdownVelocity(push, power)
	return push * math.lerp(power, stagger.KnockdownSpeed, stagger.KnockdownMaxSpeed) + Vec3(0, stagger.KnockdownLift, 0)
end

function stagger.Knockdown(victim, attacker, push, hitstop, power, direction, cut)
	if cut then victim.character_pose:Freeze(hitstop, true) end

	victim.ragdoll:Knockdown(stagger.GetKnockdownVelocity(push, power), attacker)

	if
		cut and
		attacker and
		attacker ~= victim and
		attacker:IsValid() and
		attacker.character_pose
	then
		attacker.character_pose:Freeze(hitstop)
	end

	effects.Text(victim, "Knockdown", TEXT)
	effects.Stagger(victim, attacker or victim, hitstop, direction)
end

function stagger.Hold(victim, attacker, hitstop, direction)
	victim.character_pose:Freeze(hitstop, true)

	if
		attacker and
		attacker ~= victim and
		attacker:IsValid() and
		attacker.character_pose
	then
		attacker.character_pose:Freeze(hitstop)
	end

	effects.Stagger(victim, attacker or victim, hitstop, direction or actors.GetForward(victim) * -1)
end

-- what a blow is worth holds still for a moment, both who struck and who was hit
function stagger.Stop(victim, attacker, damage)
	local time = math.clamp(STOP + damage * STOP_DAMAGE, STOP, MAX_STOP)

	if
		victim:IsValid() and
		victim.character_pose and
		not victim.character_pose:IsFrozen()
	then
		victim.character_pose:Freeze(time, true)
	end

	if attacker.character_pose and not attacker.character_pose:IsFrozen() then
		attacker.character_pose:Freeze(time)
	end
end

function stagger.Kill(victim, attacker, hitstop, direction)
	victim.character_pose:Freeze(stagger.Duration * stagger.FreezeFraction, true)

	if
		attacker and
		attacker ~= victim and
		attacker:IsValid() and
		attacker.character_pose
	then
		attacker.character_pose:Freeze(stagger.Duration * stagger.FreezeFraction)
	end

	effects.Stagger(victim, attacker or victim, hitstop, direction)
end

event.AddListener("ThrownLanded", "jrpg_stagger", function(victim, power)
	if not network.HasAuthority() or power < THROWN_DOWN then return end

	if
		victim.ai_controller and
		victim.ragdoll and
		not victim.health:IsDead()
		and
		not grab.IsHeld(victim)
		and
		not victim.ragdoll.Limp
	then
		victim.ragdoll:Knockdown(victim.rigid_body:GetVelocity() * THROWN_LEFT + THROWN_FALL)
	end
end)

event.AddListener("HealthDamaged", "jrpg_stagger", function(victim, amount, max_health, info)
	if not network.HasAuthority() then return end

	if info.Status or amount <= 0 then return end

	if not victim.character_pose then return end

	local before = victim.health:GetHealth() + amount
	local threshold = stagger.GetThreshold(max_health)
	local attacker = info.Attacker
	local push = Vec3()

	if attacker and attacker:IsValid() and attacker ~= victim then
		push = actors.GetCenter(victim) - actors.GetCenter(attacker)
		push.y = 0
		push = push:GetLength() > 1e-3 and push:GetNormalized() or push
	end

	if info.Direction then
		push = push + Vec3(info.Direction.x, 0, info.Direction.z) * CUT_SHARE
	end

	push = push:GetLength() > 1e-3 and
		push:GetNormalized() or
		actors.GetForward(victim) * -1
	local direction = info.Direction or push
	local hitstop = stagger.GetHitstop(amount, threshold)
	-- a corpse flies by how much more than enough it was
	local knockdown = stagger.GetKnockdownThreshold(victim.health:IsDead() and before or max_health)
	local cut = info.Type == "slash"

	if victim.health:IsDead() then
		if cut then
			stagger.Kill(victim, attacker, hitstop, info.Direction or actors.GetForward(victim) * -1)
		end

		local ragdoll = victim.ragdoll

		if
			ragdoll and
			info.Inflictor and
			info.Inflictor.weapon_melee and
			not grab.IsHeld(victim)
		then
			local movement = victim.character_movement
			ragdoll:Knockdown(
				movement and
					movement:IsPinned() and
					Vec3() or
					stagger.GetKnockdownVelocity(push, math.clamp(amount / knockdown - 1, 0, 1)) * stagger.DeathKnockdownScale,
				attacker
			)
		end

		return
	end

	if victim.health:IsDying() and not stagger.IsStaggered(victim) then
		info.Staggered = true
		stagger.Dying(victim, attacker, push, hitstop, info.Part, direction)
		return
	end

	local forced = victim.character_pose:GetForcedReaction()

	if stagger.IsStaggered(victim) then
		victim.stagger:Raise()

		-- they are down already, only a move that holds them moves them
		if not is_held(victim, attacker) and not grab.IsHeld(victim) then
			info.Staggered = true
			victim.character_pose:PlayAction("weakened_hit", weakened_pose.HitDuration, info.Part, push)
			return
		end
	elseif info.Block ~= "broken" then
		local gauge = stagger.Fill(victim, amount / stagger.GaugeDamage)

		if gauge and gauge:CanEnter() then
			info.Staggered = true
			stagger.Enter(victim, attacker, push, hitstop, info.Part, direction, cut)
			return
		end
	end

	-- a guard break has staggered already, only a knockdown is more than that
	if info.Block == "broken" and forced == "" and amount < knockdown then
		info.Staggered = true
		return
	end

	if
		forced == "" and
		amount < threshold and
		is_held(victim, attacker) and
		not info.Block
	then
		info.Staggered = true
		victim.character_pose:PlayAction("stagger", stagger.HeldDuration, info.Part, push * HELD_PUSH)
		return
	end

	if forced == "flinch" or forced == "" and amount < threshold then return end

	info.Staggered = true

	if grab.IsHeld(victim) then
		stagger.Hold(victim, attacker, hitstop, info.Direction)
		return
	end

	if
		victim.ragdoll and
		not is_held(victim, attacker)
		and
		forced ~= "stagger" and
		(
			forced == "knockdown" or
			amount >= knockdown
		)
	then
		stagger.Knockdown(
			victim,
			attacker,
			push,
			hitstop,
			math.clamp(amount / knockdown - 1, 0, 1),
			direction,
			cut
		)
		return
	end

	stagger.Apply(victim, attacker, push, hitstop, info.Part, direction, cut)
end)

return stagger
