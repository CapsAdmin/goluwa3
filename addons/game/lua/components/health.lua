local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local timer = import("goluwa/timer.lua")
local META = objects.CreateTemplate("health")
-- found by where it is through goluwa/entities/spatial.lua
META.SpatialIndexed = true
META.Network = {
	Health = {"number", 0.1, "reliable", to_owner = true},
	MaxHealth = {"number", 0.5, "reliable", to_owner = true},
	GodMode = {"boolean", 0.5, "reliable", to_owner = true},
}
META:StartStorable()
META:GetSet("Health", 100)
META:GetSet("MaxHealth", 100)
META:IsSet("RemoveOnDeath", false)
META:GetSet("RefillDelay", 0)
META:IsSet("GodMode", false)
META:IsSet("Unkillable", false)
META:GetSet("UnkillableRefillDelay", 2)
META:EndStorable()
-- what is left of somebody whose death has to wait
local DYING_HEALTH = 0.01

local function revive(self)
	self.refilling = nil
	self:Revive()
end

function META:IsDead()
	return self.Health <= 0
end

function META:GetFraction()
	return self.Health / self.MaxHealth
end

-- a CanDie listener that returns false keeps somebody up who got a deadly hit, until Die or a hit it lets through
function META:IsDying()
	return self.dying_from ~= nil
end

function META:Heal(amount)
	if self.dying_from then return end

	self:SetHealth(math.min(self.Health + amount, self.MaxHealth))
end

function META:Revive()
	self.dying_from = nil
	self:SetHealth(self.MaxHealth)
end

local function die(self, info)
	self.dying_from = nil
	self.Owner:CallLocalEvent("OnDeath", info)
	event.Call("EntityKilled", self.Owner, info)

	if self.RefillDelay > 0 then
		timer.Delay(self.RefillDelay, revive, nil, self, self)
		return
	end

	if self.RemoveOnDeath then self.Owner:Remove() end
end

function META:Die()
	local info = self.dying_from
	self:SetHealth(0)
	die(self, info)
end

function META:TakeDamage(info)
	if self.Health <= 0 then return end

	local before = self.Health
	local was_dying = self:IsDying()
	local after = math.clamp(self.Health - info.Damage, 0, self.MaxHealth)

	if self.Unkillable and after <= 0 then after = math.min(1, self.MaxHealth) end

	if after <= 0 and event.Call("CanDie", self.Owner, info) == false then
		after = math.min(DYING_HEALTH, self.MaxHealth)
		self.dying_from = info
	end

	self:SetHealth(after)
	event.Call(
		"HealthDamaged",
		self.Owner,
		was_dying and info.Damage or before - self.Health,
		self.MaxHealth,
		info
	)
	self.Owner:CallLocalEvent("OnTakeDamage", info)

	if self.Unkillable and self.Health <= 1 and not self.refilling then
		self.refilling = true
		timer.Delay(self.UnkillableRefillDelay, revive, nil, self, self)
	end

	if self.Health > 0 then return end

	die(self, info)
end

return META:Register()
