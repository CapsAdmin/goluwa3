local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local event = import("goluwa/event.lua")
local actors = import("lua/actors.lua")
local stagger = import("lua/jrpg/stagger.lua")
-- somebody who fights in phases and casts abilities in between the swings of the weapon. Phases is a list of
-- {From = the share of the health it starts at, Pause = {min, max} seconds between abilities, Enter = function(boss),
-- Abilities = names}. An ability is {Name, Cast = seconds, Cooldown, Range = {min, max}, Begin, Release, Weight}, both
-- functions get the boss and the target. A stagger breaks the cast. The first phase begins with Start
local META = objects.CreateTemplate("boss")
local TRANSITION = 2.4
local HOLD = {Move = "stay", Wait = true}
META:GetSet("Phases", {})
META:GetSet("Abilities", {})

function META:Initialize()
	self.phase = 0
	self.time = 0
	self.next_ability = 0
	self.ready_at = {}
	self.queue = {}
	self:AddGlobalEvent("Update")
end

function META:Start()
	local ai = self.Owner.ai_controller
	local plan = ai.PlanMelee

	function ai.PlanMelee(controller, target, melee, reach)
		if self:IsBusy() then return HOLD end

		return plan(controller, target, melee, reach)
	end

	self:EnterPhase(1)
end

function META:GetPhase()
	return self.phase
end

function META:IsBusy()
	return self.casting ~= nil or self.transition ~= nil or self.pending ~= nil
end

-- the ability that is being cast and how far it has come
function META:GetCast()
	if self.casting then
		return self.casting, self.cast_time / self.casting.Cast
	end
end

-- runs a function a while from now, unless the boss is dead by then
function META:After(seconds, callback)
	self.queue[#self.queue + 1] = {at = self.time + seconds, callback = callback}
end

function META:EnterPhase(index)
	self.phase = index
	self.casting = nil
	self.pending = nil
	local pause = self.Phases[index].Pause
	self.next_ability = self.time + math.randomf(pause[1], pause[2])

	if index > 1 then
		local runner = self.Owner.move_runner

		if runner:IsPlaying() then runner:Interrupt() end

		self.transition = TRANSITION
		self.Owner.health:SetGodMode(true)
	end

	if self.Phases[index].Enter then self.Phases[index].Enter(self) end

	event.Call("BossPhase", self.Owner, index)
end

function META:OnTakeDamage()
	local next_phase = self.Phases[self.phase + 1]

	if
		next_phase and
		self.phase > 0 and
		not self.Owner.health:IsDead()
		and
		self.Owner.health:GetFraction() <= next_phase.From
	then
		self:EnterPhase(self.phase + 1)
	end
end

function META:Pick(distance)
	local total = 0

	for _, name in ipairs(self.Phases[self.phase].Abilities) do
		local ability = self.Abilities[name]

		if
			self.time >= (
				self.ready_at[ability] or
				0
			)
			and
			distance >= ability.Range[1] and
			distance <= ability.Range[2]
		then
			total = total + ability.Weight
		end
	end

	local pick = math.random() * total

	for _, name in ipairs(self.Phases[self.phase].Abilities) do
		local ability = self.Abilities[name]

		if
			self.time >= (
				self.ready_at[ability] or
				0
			)
			and
			distance >= ability.Range[1] and
			distance <= ability.Range[2]
		then
			pick = pick - ability.Weight

			if pick < 0 then return ability end
		end
	end
end

function META:Cast(ability, target)
	self.casting = ability
	self.cast_time = 0
	self.target = target
	self.ready_at[ability] = self.time + ability.Cast + ability.Cooldown

	if ability.Begin then ability.Begin(self, target) end
end

function META:FinishCast()
	local pause = self.Phases[self.phase].Pause
	self.casting = nil
	self.next_ability = self.time + math.randomf(pause[1], pause[2])
end

function META:OnUpdate(dt)
	if not network.HasAuthority() or self.phase == 0 then return end

	local owner = self.Owner

	if owner.health:IsDead() then
		self.casting = nil
		self.pending = nil
		self.queue = {}
		return
	end

	self.time = self.time + dt

	for i = #self.queue, 1, -1 do
		local entry = self.queue[i]

		if self.time >= entry.at then
			table.remove(self.queue, i)
			entry.callback(self)
		end
	end

	-- it would go back on the back while nothing is swung
	if self:IsBusy() then
		local weapon = owner.weapon_holder:GetWeapon("right")

		if weapon then weapon.weapon:SetDrawn(true) end
	end

	if self.transition then
		self.transition = self.transition - dt

		if self.transition <= 0 then
			self.transition = nil
			owner.health:SetGodMode(false)
		end

		return
	end

	if self.casting then
		if stagger.IsStaggered(owner) or not actors.IsAlive(self.target) then
			event.Call("BossCastBroken", owner, self.casting)
			self:FinishCast()
			return
		end

		self.cast_time = self.cast_time + dt

		if self.cast_time >= self.casting.Cast then
			self.casting.Release(self, self.target)
			self:FinishCast()
		end

		return
	end

	local target = owner.ai_controller.target

	if not target or not actors.IsAlive(target) or stagger.IsStaggered(owner) then
		self.pending = nil
		return
	end

	-- the swing it is in comes to its end first, and no other begins
	if self.pending then
		if not owner.move_runner:IsPlaying() and not owner.character_pose:IsStunned() then
			local ability = self.pending
			self.pending = nil
			self:Cast(ability, target)
		end

		return
	end

	if self.time < self.next_ability then return end

	local offset = actors.GetCenter(target) - actors.GetCenter(owner)
	offset.y = 0
	self.pending = self:Pick(offset:GetLength())
end

return META:Register()
