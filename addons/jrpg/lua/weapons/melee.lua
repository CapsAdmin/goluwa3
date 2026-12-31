return {
	Source = [=====[
local event = import("goluwa/event.lua")
local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local sounds = import("lua/sounds.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local slash = import("lua/jrpg/slash.lua")
local movesets = import("lua/movesets.lua")
local actors = import("lua/actors.lua")
local grab = import("lua/grab.lua")
local spells = import("lua/jrpg/spells.lua")
local damage = import("lua/damage.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local effects = import("lua/jrpg/effects.lua")
local guards = import("lua/jrpg/guards.lua")
local stagger = import("lua/jrpg/stagger.lua")
local BladeVisuals = effects.Visual and import("lua/jrpg/blade_visuals.lua")
local META = objects.CreateTemplate("weapon_melee")
META:StartStorable()
META:GetSet("Moveset", "sword")
META:GetSet("Damage", 22)
META:GetSet("Range", 1.7)
META:GetSet("SwingPitch", 1)
META:GetSet("TrailColor", Color(0.25, 0.85, 1, 1))
META:GetSet("TrailEndColor", Color(0.08, 0.2, 1, 1))
META:GetSet("Sound", "sword")
META:GetSet("EdgeCount", 1)
-- what is heard instead of a blade when it is swung, when it meets a body and when it meets the world
META:GetSet("SwingSounds", {})
META:GetSet("FleshSounds", {})
META:GetSet("HitSounds", {})
-- it casts from its head: what it throws hovers there while it is drawn
META:GetSet("Focus", false)
META:GetSet("EffectSize", 1)
META:GetSet("Guard", 0.6)
META:GetSet("Parry", 0.22)
META:EndStorable()
META.GuardPitch = 1
local BUTTON = usercmd.BUTTON
local GLOW_HIT = {block = 0.4, parry = 1.2, ["break"] = 1.5}
local DASH_SPEED = 3
-- how much of what tells the swings of the weapons apart is heard in their hits
local HIT_PITCH = 0.65
local HIT_SPL = 101
local VAULT_REACH = 3.5
local STICK = 0.5
local GUARD_ANGLE = 0.35
local GUARD_COST = 1.3
local GUARD_MAGIC = 0.5
-- how long a hit in the air keeps the attacker up after the move, about as long as it does the victim
local AIR_HOLD = 0.5
local HOLD_HEAVY = 0.3
local MAX_COMMAND_GAP = 30
local PULL_GAP = 1.4
local PULL_TIME = 0.35
-- the least mana a held spell goes on with
local CHANNEL_MANA = 1
local NO_MANA = Color(0.5, 0.6, 1, 1)
local NO_STAMINA = Color(1, 0.8, 0.3, 1)

function META:Initialize()
	self.combo = 0
	self.idle = 0
	self.hold = 0
	self.last_number = 0
	self.guarding = false
	self.guard = {Weapon = self.Owner, Angle = GUARD_ANGLE, Cost = GUARD_COST, Raised = 0}
	self:AddGlobalEvent("Update")
end

function META:GetHolder()
	return self.Owner:GetParent()
end

function META:GetRunner()
	return self:GetHolder():EnsureComponent("move_runner")
end

function META:StartMove(move, authority)
	local holder = self:GetHolder()
	local pose = holder.character_pose

	if pose:IsStunned() or pose:IsBlocking() or holder:CallLocalEvent("OnCanAttack") == false then
		return false
	end

	local rpg = holder.rpg

	if rpg then
		local mana = spells.GetMana(move)

		if not rpg:IsCheat() and rpg:GetMana() < mana then
			if authority then effects.Text(holder, "No mana", NO_MANA) end

			return false
		end

		if not authority then
			if not rpg:IsCheat() and rpg:GetStamina() < move.Stamina then return false end
		elseif not rpg:DrainStamina(move.Stamina) then
			effects.Text(holder, "No stamina", NO_STAMINA)
			return false
		end

		if authority then rpg:DrainMana(mana) end
	end

	local weapon = self.Owner.weapon
	weapon:SetDrawn(true)
	self.queued = nil
	self.air_hit = false
	-- what a later press in the air goes on with
	self.air_next = move.Vertical and move.Next or nil
	self:GetRunner():Begin(move, move.Duration / weapon.RateMultiplier, self, authority)
	event.Call("MoveStarted", holder, self.Moveset, move)
	return true
end

function META:PickMove(kind, cmd, chained)
	local holder = self:GetHolder()
	local set = movesets.Get(self.Moveset)

	if kind == "evade" or kind == "vault" then
		return kind == "evade" and set.Evade or set.Vault
	end

	if kind == "special" then return set.Special end

	local crouching = usercmd.HasButton(cmd, BUTTON.CROUCH)

	if not holder.character_movement:GetGrounded() then
		local move = crouching and
			set.Plunge or
			kind == "heavy" and
			set.AirHeavy or
			self.air_next or
			set.Air

		if move then return move end
	end

	if crouching then
		local move = kind == "heavy" and set.CrouchHeavy or set.Crouch

		if move then return move end
	end

	if kind == "heavy" then return set.Heavy end

	local velocity = holder.rigid_body:GetVelocity()

	if
		not chained and
		set.Dash and
		usercmd.HasButton(cmd, BUTTON.SPRINT) and
		velocity.x * velocity.x + velocity.z * velocity.z > DASH_SPEED * DASH_SPEED
	then
		return set.Dash
	end

	local combo = self.idle < set.ComboWindow and self.combo % #set.Combo + 1 or 1
	return set.Combo[combo], combo
end

function META:Request(kind, cmd, authority, chained)
	if self:GetRunner():IsPlaying() then
		self.queued = kind
		return
	end

	local move, combo = self:PickMove(kind, cmd, chained)
	self.combo = combo or 0

	if move then
		self.held_kind = kind
		self:StartMove(move, authority)
	end
end

-- whether the button of the move goes on being held, and whoever holds it can go on
function META:IsHeld(cmd)
	local holder = self:GetHolder()
	local weapon = self.Owner.weapon
	local rpg = holder.rpg

	if rpg and not rpg:IsCheat() and rpg:GetMana() < CHANNEL_MANA then return false end

	if holder.character_movement:IsRolling() then return false end

	if self.held_kind == "light" then return weapon:IsPrimaryDown(cmd) end

	if self.held_kind == "heavy" then
		return weapon:IsTertiaryDown(cmd) or
			not self:CanGuard()
			and
			weapon:IsSecondaryDown(cmd)
	end

	return usercmd.HasButton(cmd, BUTTON.ACTIVE) and
		usercmd.HasButton(cmd, BUTTON.RELOAD)
end

function META:GetJumpKind(cmd)
	local holder = self:GetHolder()

	if not holder.character_movement:GetGrounded() then return end

	local set = movesets.Get(self.Moveset)

	if cmd.forward < -STICK and set.Evade then return "evade" end

	if
		cmd.forward > STICK and
		set.Vault and
		movesets.FindTarget(holder, actors.GetCenter(holder), actors.GetForward(holder), VAULT_REACH)
	then
		return "vault"
	end
end

function META:GetGuardColor()
	local attributes = self.Owner.weapon.Attributes
	return #attributes > 0 and damage_types.MixColor(attributes) or self.TrailColor
end

function META:OnGuardHit(kind)
	if self.visuals then self.visuals.glow:Flash(GLOW_HIT[kind]) end
end

function META:CanGuard()
	return movesets.Get(self.Moveset).Guard ~= nil
end

function META:WantsGuard(cmd)
	return self:CanGuard() and self.Owner.weapon:IsSecondaryDown(cmd)
end

function META:SetGuarding(up)
	local holder = self:GetHolder()
	local pose = holder.character_pose

	if up and not self.guarding then
		self.guard.Raised = system.GetElapsedTime()
		self.guard.Physical = self.Guard
		self.guard.Magic = self.Guard * GUARD_MAGIC
		self.guard.Parry = self.Parry
	end

	self.guarding = up
	pose:SetBlocking(up)
	pose:SetState(movesets.Get(self.Moveset).Guard, up and "" or nil)
	guards.Set(holder, up and self.guard or nil)

	if up then self.Owner.weapon:SetDrawn(true) end
end

function META:UpdateGuard(cmd)
	local holder = self:GetHolder()
	local rpg = holder.rpg
	local able = not self:GetRunner():IsPlaying() and
		not holder.character_pose:IsStunned()
		and
		not holder.character_movement:IsRolling() and
		not holder.character_movement:IsPinned() and
		(
			not rpg or
			rpg:GetStamina() > 0 and
			not rpg:IsStunned()
		)
	local up = able and self:WantsGuard(cmd)

	if up ~= self.guarding then self:SetGuarding(up) end

	-- it would be put on the back while it still guards
	if up then self.Owner.weapon:SetDrawn(true) end
end

function META:OnWeaponPrimary(cmd)
	self:Request("light", cmd, true)
	return false
end

-- what can not guard has the heavy attack there too
function META:OnWeaponSecondary(cmd)
	if not self:CanGuard() then self:Request("heavy", cmd, true) end

	return false
end

function META:OnWeaponPredictPrimary(cmd)
	self:Request("light", cmd, false)
	return false
end

function META:OnWeaponPredictSecondary(cmd)
	if not self:CanGuard() then self:Request("heavy", cmd, false) end

	return false
end

-- of its hits, 0 when it has sounds of its own for them
function META:GetHitPitch()
	return #self.HitSounds > 0 and 0 or self.SwingPitch ^ HIT_PITCH
end

function META:PlayHit(paths)
	if #paths > 0 then sounds.EmitRandom(self.Owner, paths, HIT_SPL) end
end

function META:Hit(move, hit, forward)
	local weapon = self.Owner.weapon
	local holder = self:GetHolder()
	local _, _, hits, _, hit_world, hit_wall, hit_corpse = slash.Strike(
		holder,
		self.Owner,
		forward,
		hit.Cut,
		self.Damage * hit.Damage * weapon:GetDamageScale(),
		hit.Damage,
		hit.Range or self.Range,
		"slash",
		weapon.Attributes,
		nil,
		self.TrailColor,
		self:GetHitPitch()
	)

	local blocked, landed = false, false

	for _, victim_hit in ipairs(hits) do
		if victim_hit.block == "block" then
			blocked = true
		elseif victim_hit.block ~= "parry" then
			landed = true
		end
	end

	self.air_hit = self.air_hit or landed

	if landed or hit_corpse then
		self:PlayHit(self.FleshSounds)
	elseif hit_world then
		self:PlayHit(self.HitSounds)
	end

	if blocked and not landed and #move.Locks > 0 then
		-- there is no way back out of the middle of a special, whoever guards against it stops it
		local victim = hits[1].victim
		local push = actors.GetCenter(holder) - actors.GetCenter(victim)
		push.y = 0
		push = push:GetLength() > 1e-3 and push:GetNormalized() or forward * -1
		stagger.Fill(holder, stagger.ParryFill)
		stagger.Apply(holder, victim, push, stagger.MaxHitstop, nil, push, true)
	-- swings go through the ground, only a wall stops one
	elseif hit_wall and #hits == 0 or blocked and not landed then
		self:GetRunner():Rewind()
	end

	if landed then
		local cut = Vec3(-forward.z, 0, forward.x) * hit.Cut.x + Vec3(0, hit.Cut.y, 0) + forward * hit.Cut.z

		for _, victim_hit in ipairs(hits) do
			if victim_hit.block ~= "block" and victim_hit.block ~= "parry" then
				effects.Landed(
					holder,
					victim_hit.victim,
					cut:GetNormalized(),
					hit.Damage,
					move.Name,
					victim_hit.dealt
				)
			end
		end
	end

	local knock = hit.Knock

	for _, victim_hit in ipairs(hits) do
		local victim = victim_hit.victim
		local movement = victim:IsValid() and victim.character_movement

		if victim:IsValid() then
			if movement then movement:IgnoreImpacts() end

			if not victim_hit.block then
				if #weapon.Attributes == 0 then
					effects.HitOverlay(victim, "slash")
				end

				for _, name in ipairs(weapon.Attributes) do
					effects.HitOverlay(victim, name)
				end
			end
		end

		local alive = victim:IsValid() and not victim.health:IsDead() and not grab.IsHeld(victim)

		local ragdoll = victim:IsValid() and victim.ragdoll

		if
			knock and
			victim_hit.block ~= "block" and
			victim_hit.block ~= "parry" and
			(
				alive or
				ragdoll and
				victim.health:IsDead()
			)
		then
			local push = knock.z

			if push < 0 then
				local gap = actors.GetCenter(victim) - actors.GetCenter(holder)
				gap.y = 0
				push = -math.min(-push, math.max(gap:GetLength() - PULL_GAP, 0) / PULL_TIME)
			end

			local side = knock.x

			-- pulled closer or up in the air, but never away
			if alive and stagger.IsAnchored(victim) then
				side = 0
				push = math.min(push, 0)
			end

			local velocity = Vec3(-forward.z, 0, forward.x) * side + Vec3(0, knock.y, 0) + forward * push

			if not (ragdoll and ragdoll:AddKnock(velocity)) then
				local body = victim.rigid_body

				if movement then
					movement:Push(velocity)
				elseif body and body:IsDynamic() then
					body:SetVelocity(body:GetVelocity() + velocity)
				end
			end
		end

		if hit.Hang and alive and movement then movement:Hang(hit.Hang) end

		if not victim_hit.block then stagger.Stop(victim, holder, hit.Damage) end
	end
end

function META:EndGrab(velocity)
	local victim = self.grabbed
	self.grabbed = nil

	if victim:IsValid() and grab.IsHeld(victim) then grab.Release(victim, velocity) end
end

function META:Latch(move, event)
	local holder = self:GetHolder()
	local runner = self:GetRunner()
	local target = runner.frame.target

	if
		not target or
		not actors.IsAlive(target) or
		(
			actors.GetCenter(target) - actors.GetCenter(holder)
		):GetLength() > event.Range
	then
		target = movesets.FindTarget(holder, actors.GetCenter(holder), actors.GetForward(holder), event.Range)
	end

	if
		target and
		not grab.IsHeld(target)
		and
		not damage.IsSpared(holder, target, "slash", self.Owner.weapon.Attributes)
	then
		if grab.Latch(holder, target, {
				Def = move,
				Bones = grab.GetCarryBones(target, move.CarryBones),
				Weapon = self.Owner,
				PhaseLimit = movesets.GetEvent(move, "release").At,
			}) then
			self.grabbed = target
			holder.character_pose:SetFocusOn(nil, runner.frame.point)
		end
	end
end

function META:Throw(event, f)
	local victim = self.grabbed

	if not victim then return end

	if not victim:IsValid() or not grab.IsHeld(victim) then
		self.grabbed = nil
		return
	end

	local holder = self:GetHolder()
	local throw = grab.Get(victim):GetThrow(event, event.At, self:GetRunner().duration)
	local weapon = self.Owner.weapon

	if not victim.health:IsDead() then
		local direction = throw:GetNormalized()
		local dealt = damage.Deal(
			victim,
			{
				Attacker = holder,
				Inflictor = self.Owner,
				Damage = self.Damage * event.Damage * weapon:GetDamageScale(),
				Type = "slash",
				Attributes = weapon.Attributes,
				Position = actors.GetCenter(victim),
				Direction = direction,
			}
		)
		effects.Landed(holder, victim, direction, event.Damage, self:GetRunner().move.Name, dealt)
	end

	-- the throw carries the grab's motion on, so the hitstop of the release and of the hits on its frame must not stop either fighter
	victim.character_pose:Freeze(0)
	holder.character_pose:Freeze(0)
	self:EndGrab(throw)
end

function META:Chain(move, cmd, authority)
	local queued = self.queued
	self.queued = nil
	self.idle = 0

	if queued == "heavy" and move.Branch then
		self.combo = 0
		self:StartMove(move.Branch, authority)
	elseif queued == "light" and move.Next then
		self:StartMove(move.Next, authority)
	elseif queued then
		self:Request(queued, cmd, authority, true)
	end
end

function META:OnMoveEvent(move, event, f)
	if event.Type == "hit" then
		self:Hit(move, event, self:GetRunner():GetStrikeForward())
	elseif event.Type == "spell" then
		spells.Cast(event, self:GetHolder(), self.Owner, self.aim, move)
	elseif event.Type == "latch" then
		self:Latch(move, event)
	else
		self:Throw(event, f)
	end
end

function META:OnMoveInterrupted()
	if self.grabbed then self:EndGrab(Vec3()) end

	self.queued = nil
end

function META:OnMoveCanceled(move, wall_hit)
	if self.grabbed then self:EndGrab(Vec3()) end

	if wall_hit then
		local weapon = self.Owner.weapon
		local forward = self:GetRunner():GetStrikeForward()
		local cut = (
			Vec3(-forward.z, 0, forward.x) * wall_hit.Cut.x + Vec3(0, wall_hit.Cut.y, 0) + forward * wall_hit.Cut.z
		):GetNormalized()
		slash.StrikeWorld(
			self:GetHolder(),
			forward,
			cut,
			wall_hit.Range or self.Range,
			"slash",
			weapon.Attributes,
			wall_hit.Damage,
			self.Damage * wall_hit.Damage * weapon:GetDamageScale(),
			self.TrailColor,
			self:GetHitPitch()
		)
		self:PlayHit(self.HitSounds)
	end

	self.queued = nil
end

function META:Step(dt, cmd, authority)
	local ticks = cmd.number - self.last_number
	self.last_number = cmd.number
	self.aim = cmd.aim

	if ticks < 0 or ticks > MAX_COMMAND_GAP then ticks = 1 end

	dt = dt * ticks
	local runner = self:GetRunner()

	if runner:IsPlaying() and runner.listener ~= self then return end

	if usercmd.WasPressed(cmd, BUTTON.JUMP) and usercmd.HasButton(cmd, BUTTON.ACTIVE) then
		local kind = self:GetJumpKind(cmd)

		if kind then
			if authority and self.guarding then self:SetGuarding(false) end

			self:Request(kind, cmd, authority)
		end
	end

	if
		usercmd.WasPressed(cmd, BUTTON.RELOAD) and
		usercmd.HasButton(cmd, BUTTON.ACTIVE) and
		movesets.Get(self.Moveset).Special
	then
		if authority and self.guarding then self:SetGuarding(false) end

		self:Request("special", cmd, authority)
	end

	if self.Owner.weapon:WasTertiaryPressed(cmd) then
		if authority and self.guarding then self:SetGuarding(false) end

		self:Request("heavy", cmd, authority)
	end

	if authority then self:UpdateGuard(cmd) end

	if not runner:IsPlaying() then
		self.idle = self.idle + dt
		self.hold = 0

		if self:GetHolder().character_movement:GetGrounded() then self.air_next = nil end

		return
	end

	if self.Owner.weapon:IsPrimaryDown(cmd) then
		self.hold = self.hold + dt

		if self.hold >= HOLD_HEAVY and not self.queued then
			self.queued = movesets.Get(self.Moveset).Hold
			-- a held button goes through the combo, but only once to the heavy attack
			self.hold = self.queued == "heavy" and -math.huge or 0
		end
	else
		self.hold = 0
	end

	if runner.move.Channel and not self:IsHeld(cmd) then runner:ReleaseChannel() end

	local state, move = runner:Step(dt, authority, self.queued)

	if state == "finished" and self.air_hit then
		local movement = self:GetHolder().character_movement

		if not movement:GetGrounded() then movement:Hang(AIR_HOLD) end
	end

	if state == "finished" then self:Chain(move, cmd, authority) end
end

function META:OnWeaponThink(dt, cmd)
	self:Step(dt, cmd, true)
end

function META:OnWeaponPredictThink(dt, cmd)
	self:Step(dt, cmd, false)
end

function META:LowerGuard()
	if self.guarding and network.HasAuthority() and self:GetHolder():IsValid() then
		self:SetGuarding(false)
	end
end

function META:OnWeaponHolster()
	if self.grabbed then self:EndGrab(Vec3()) end

	self:LowerGuard()
	self:GetRunner():Cancel()
	self.queued = nil
end

function META:OnUpdate(dt)
	if not effects.Visual then return end

	local holder = self:GetHolder()
	local pose = holder:IsValid() and holder.character_pose
	local weapon = self.Owner.weapon
	local name, phase, rewinding

	if pose and weapon:IsEquipped() and not weapon:IsSheathed() then
		name, phase, rewinding = pose:GetActiveAction()
	end

	self.visuals = self.visuals or BladeVisuals.New(self)
	self.visuals:Update(dt, pose and weapon:IsEquipped() and holder or nil, name, phase, rewinding)
end

function META:OnRemove()
	if self.grabbed then self:EndGrab(Vec3()) end

	local holder = self:GetHolder()
	local runner = holder:IsValid() and holder.move_runner

	if runner and runner.listener == self then runner:Cancel() end

	self:LowerGuard()

	if self.visuals then self.visuals:Remove() end
end

return META:Register()
]=====],
}
