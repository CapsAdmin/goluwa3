return {
	Source = [=====[
local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local slash = import("lua/jrpg/slash.lua")
local movesets = import("lua/movesets.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local actors = import("lua/actors.lua")
local grab = import("lua/grab.lua")
local damage = import("lua/damage.lua")
local effects = import("lua/jrpg/effects.lua")
local sounds = import("lua/sounds.lua")
local clips = import("goluwa/render3d/animation/clips.lua")
local META = objects.CreateTemplate("weapon_melee")
META:StartStorable()
META:GetSet("Moveset", "sword")
META:GetSet("Damage", 22)
META:GetSet("Range", 1.7)
META:GetSet("SwingPitch", 1)
META:GetSet("TrailColor", Color(0.85, 0.92, 1, 1))
META:GetSet("Guard", 0.6)
META:GetSet("Parry", 0.18)
META:EndStorable()
local BUTTON = usercmd.BUTTON
local DASH_SPEED = 3
local VAULT_REACH = 3.5
local STICK = 0.5
local GUARD_ANGLE = 0.35
local GUARD_COST = 1.5
local GUARD_MAGIC = 0.5
local HOLD_HEAVY = 0.3
local MAX_COMMAND_GAP = 30
local PULL_GAP = 1.4
local PULL_TIME = 0.35
local NO_STAMINA = Color(1, 0.8, 0.3, 1)
local TRAIL_RELEASE = 1
local SWING_SOUNDS = {"npc/zombie/claw_miss1.wav", "npc/zombie/claw_miss2.wav"}

function META:Initialize()
	self.combo = 0
	self.idle = 0
	self.hold = 0
	self.last_number = 0
	self.guarding = false
	self.guard = {Angle = GUARD_ANGLE, Cost = GUARD_COST, Raised = 0}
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

	if pose:IsStunned() or holder:CallLocalEvent("OnCanAttack") == false then
		return false
	end

	local rpg = holder.rpg

	if rpg then
		if not authority then
			if not rpg:IsCheat() and rpg:GetStamina() < move.Stamina then return false end
		elseif not rpg:DrainStamina(move.Stamina) then
			effects.Text(holder, "NO STAMINA", NO_STAMINA)
			return false
		end
	end

	local weapon = self.Owner.weapon
	weapon:SetDrawn(true)
	self.queued = nil
	self:GetRunner():Begin(move, move.Duration / weapon.RateMultiplier, self, authority)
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
		local move = crouching and set.Plunge or kind == "heavy" and set.AirHeavy or set.Air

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

	if move then self:StartMove(move, authority) end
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

function META:WantsGuard(cmd)
	local weapon = self.Owner.weapon

	if not weapon:IsSecondaryDown(cmd) or not movesets.Get(self.Moveset).Guard then
		return false
	end

	return self.guarding or cmd.forward < -STICK
end

function META:SetGuarding(up)
	local holder = self:GetHolder()
	local pose = holder.character_pose
	local rpg = holder.rpg

	if up and not self.guarding then
		self.guard.Raised = system.GetElapsedTime()
		self.guard.Physical = self.Guard
		self.guard.Magic = self.Guard * GUARD_MAGIC
		self.guard.Parry = self.Parry
	end

	self.guarding = up
	pose:SetBlocking(up)
	pose:SetState(movesets.Get(self.Moveset).Guard, up and "" or nil)

	if rpg then rpg:SetGuard(up and self.guard or nil) end

	if up then self.Owner.weapon:SetDrawn(true) end
end

function META:UpdateGuard(cmd)
	local holder = self:GetHolder()
	local rpg = holder.rpg
	local able = not self:GetRunner():IsPlaying() and
		not holder.character_pose:IsStunned()
		and
		not holder.character_movement:IsRolling() and
		(
			not rpg or
			rpg:GetStamina() > 0 and
			not rpg:IsStunned()
		)
	local up = able and self:WantsGuard(cmd)

	if up ~= self.guarding then self:SetGuarding(up) end
end

function META:OnWeaponPrimary(cmd)
	self:Request("light", cmd, true)
	return false
end

function META:OnWeaponSecondary(cmd)
	if not self.guarding and cmd.forward >= -STICK then
		self:Request("heavy", cmd, true)
	end

	return false
end

function META:OnWeaponPredictPrimary(cmd)
	self:Request("light", cmd, false)
	return false
end

function META:OnWeaponPredictSecondary(cmd)
	if not self.guarding and cmd.forward >= -STICK then
		self:Request("heavy", cmd, false)
	end

	return false
end

function META:Hit(hit, forward)
	local weapon = self.Owner.weapon
	local holder = self:GetHolder()
	local _, _, hits, _, hit_world = slash.Strike(
		holder,
		self.Owner,
		forward,
		hit.Cut,
		self.Damage * hit.Damage * weapon:GetDamageScale(),
		hit.Damage,
		hit.Range or self.Range,
		"slash",
		weapon.Attributes
	)

	local blocked, landed = false, false

	for _, victim_hit in ipairs(hits) do
		if victim_hit.block == "block" then
			blocked = true
		elseif victim_hit.block ~= "parry" then
			landed = true
		end
	end

	if hit_world and #hits == 0 or blocked and not landed then
		self:GetRunner():Rewind()
	end

	local knock = hit.Knock

	for _, victim_hit in ipairs(hits) do
		local victim = victim_hit.victim

		if victim:IsValid() then
			victim.character_movement:IgnoreImpacts()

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

			local velocity = Vec3(-forward.z, 0, forward.x) * knock.x + Vec3(0, knock.y, 0) + forward * push

			if not (ragdoll and ragdoll:AddKnock(velocity)) then
				victim.character_movement:Push(velocity)
			end
		end

		if hit.Hang and alive then victim.character_movement:Hang(hit.Hang) end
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

	if target and not grab.IsHeld(target) then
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
	local forward = actors.GetForward(holder)
	local throw = grab.Get(victim):GetVelocity(f, self:GetRunner().duration) * event.Inherit + Vec3(-forward.z, 0, forward.x) * event.Throw.x + Vec3(0, event.Throw.y, 0) + forward * event.Throw.z
	local weapon = self.Owner.weapon

	if not victim.health:IsDead() then
		damage.Deal(
			victim,
			{
				Attacker = holder,
				Inflictor = self.Owner,
				Damage = self.Damage * event.Damage * weapon:GetDamageScale(),
				Type = "slash",
				Attributes = weapon.Attributes,
				Position = actors.GetCenter(victim),
				Direction = throw:GetNormalized(),
			}
		)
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
		self:Hit(event, self:GetRunner():GetStrikeForward())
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
			self.Damage * wall_hit.Damage * weapon:GetDamageScale()
		)
	end

	self.queued = nil
end

function META:Step(dt, cmd, authority)
	local ticks = cmd.number - self.last_number
	self.last_number = cmd.number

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

	if authority then self:UpdateGuard(cmd) end

	if not runner:IsPlaying() then
		self.idle = self.idle + dt
		self.hold = 0
		return
	end

	if self.Owner.weapon:IsPrimaryDown(cmd) then
		self.hold = self.hold + dt

		if self.hold >= HOLD_HEAVY and not self.queued then
			self.queued = "heavy"
			self.hold = -math.huge
		end
	else
		self.hold = 0
	end

	local state, move = runner:Step(dt, authority, self.queued)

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

local function get_world_position(node)
	return Vec3(node.transform:GetWorldMatrix():GetTranslation())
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

	local move = name and movesets.GetMove(name)
	local swing = move and not rewinding and movesets.IsSwinging(move, phase)

	if swing and swing ~= self.swing then
		sounds.PlayRandom(SWING_SOUNDS, holder.transform:GetPosition(), 0.7, math.randomf(1, 1.3) * self.SwingPitch)
	end

	if self.swing and swing ~= self.swing then self:EndTrail() end

	self.swing = swing

	if not swing then return end

	local instance = self.Owner.prefab
	local base = get_world_position(instance:GetNode("blade_base"))
	local tip = get_world_position(instance:GetNode("blade_tip"))

	if not self.blade then
		local attributes = weapon.Attributes
		self.color = #attributes > 0 and damage_types.MixColor(attributes) or self.TrailColor
		self.blade = clips.Play(
			"jrpg_blade_trail",
			{
				color = self.color,
				overlay = damage_types.Get(attributes[1] or "slash").Overlay,
				overlay_color = #attributes > 0 and self.color or nil,
				base = base:Copy(),
				tip = tip:Copy(),
				position = tip:Copy(),
			}
		)
	end

	local params = self.blade.params
	params.base:Set(base.x, base.y, base.z)
	params.tip:Set(tip.x, tip.y, tip.z)
	params.position:Set(tip.x, tip.y, tip.z)
end

function META:EndTrail()
	if not self.blade then return end

	self.blade:End(TRAIL_RELEASE)
	self.blade = nil
end

function META:OnRemove()
	if self.grabbed then self:EndGrab(Vec3()) end

	local holder = self:GetHolder()
	local runner = holder:IsValid() and holder.move_runner

	if runner and runner.listener == self then runner:Cancel() end

	self:LowerGuard()

	if self.blade then self.blade:Stop() end
end

return META:Register()
]=====],
}
