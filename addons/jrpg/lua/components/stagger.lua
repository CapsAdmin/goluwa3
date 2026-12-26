local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local grab = import("lua/grab.lua")
local effects = import("lua/jrpg/effects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
-- the stagger gauge of an npc. What hurts it fills the gauge, a full one leaves it on its knees until the gauge has
-- run out again, and every hit it takes there raises what the next one does. lua/jrpg/stagger.lua fills it
local META = objects.CreateTemplate("stagger")
local TEXT = Color(1, 0.4, 0.85, 1)
META.Network = {
	Amount = {"number", 0.1, "reliable", to_owner = true},
	Staggered = {"boolean", 0.05, "reliable", to_owner = true},
	Multiplier = {"number", 0.05, "reliable", to_owner = true},
}
META:GetSet("Amount", 0)
META:IsSet("Staggered", false)
META:GetSet("Multiplier", 1)
-- seconds
META.Duration = 6
-- how long the gauge stays after a hit, and what it loses a second then
META.DecayDelay = 4
META.Decay = 0.12
META.FirstMultiplier = 1.5
META.MultiplierStep = 0.1
META.MaxMultiplier = 2.5

function META:Initialize()
	self.idle = 0
	self:AddGlobalEvent("Update")
end

function META:Fill(share)
	if self.Staggered then return end

	self.idle = 0
	self:SetAmount(math.clamp(self.Amount + share, 0, 1))
end

-- a hit landed on the staggered
function META:Raise()
	self:SetMultiplier(math.min(self.Multiplier + META.MultiplierStep, META.MaxMultiplier))
end

local function is_taken(entity)
	return grab.IsHeld(entity) or entity.ragdoll ~= nil and entity.ragdoll.Limp
end

-- not while a move, a grab or a fall has them
function META:CanEnter()
	local movement = self.Owner.character_movement
	return not self.Staggered and
		self.Amount >= 1 and
		not (
			movement and
			movement:IsPinned()
		)
		and
		not is_taken(self.Owner)
end

-- nothing with a place on the body to go to stays in the hands of somebody on their knees
local function put_away(entity)
	local holder = entity.weapon_holder

	if not holder then return end

	for _, weapon in ipairs(holder:GetWeapons()) do
		weapon.weapon:SetDrawn(false)
	end
end

function META:Enter()
	local owner = self.Owner
	self:SetAmount(1)
	self:SetMultiplier(META.FirstMultiplier)
	self:SetStaggered(true)
	owner.character_pose:SetState("weakened", "")
	-- what staggers them does not send them off
	owner.rigid_body:SetVelocity(Vec3(0, math.min(owner.rigid_body:GetVelocity().y, 0), 0))

	if owner.move_runner and owner.move_runner:IsPlaying() then
		owner.move_runner:Interrupt()
	end

	put_away(owner)
	effects.Text(owner, "Staggered", TEXT)
end

function META:Leave()
	self.idle = 0
	self:SetAmount(0)
	self:SetMultiplier(1)
	self:SetStaggered(false)
	self.Owner.character_pose:SetState("weakened", nil)
end

function META:OnUpdate(dt)
	if not network.HasAuthority() then return end

	local owner = self.Owner

	if owner.health:IsDead() then
		if self.Staggered or self.Amount > 0 then self:Leave() end

		return
	end

	if self.Staggered then
		put_away(owner)
		self:SetAmount(math.max(self.Amount - dt / META.Duration, 0))

		if self.Amount <= 0 then
			self:Leave()
		else
			owner.character_pose:SetState("weakened", not is_taken(owner) and "" or nil)
		end

		return
	end

	if self:CanEnter() then
		self:Enter()
		return
	end

	self.idle = self.idle + dt

	if self.idle > META.DecayDelay and self.Amount > 0 and self.Amount < 1 then
		self:SetAmount(math.max(self.Amount - META.Decay * dt, 0))
	end
end

return META:Register()
