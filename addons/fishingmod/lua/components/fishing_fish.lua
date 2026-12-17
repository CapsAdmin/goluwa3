local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local fishing = import("lua/fishing.lua")
local UP = Vec3(0, 1, 0)
-- a fish that swims is an npc (kind "fish", motor "fins", one herd per catch): it wanders when calm, goes for bait
-- when hungry and, hooked, is frightened of the angler and fights the line. This component keeps what is a catch's:
-- the swimming tuning the motor reads, biting, turning to where it swims and floating up when dead.
-- A component next to it takes over the swimming by returning false from the local event OnFishMove(body, dt).
-- Speeds and rates were per 66 Hz tick in Source units in the original, these are per second in meters
local META = objects.CreateTemplate("fishing_fish")
META:StartStorable()
-- the model axis that points where the fish swims; a zero vector for fish that do not turn
-- false for things that only sink or float: they neither go for bait nor fight the line
META:GetSet("Swims", true)
META:GetSet("Forward", Vec3(0, 0, -1))
-- turn only around the vertical axis
META:IsSet("KeepUpright", false)
META:GetSet("TurnRate", 4)
META:GetSet("IdleVertical", 1)
META:GetSet("IdleAcceleration", fishing.Units(66))
META:GetSet("IdleDamping", 0.66)
-- how hard it swims at bait and how much a bite takes from it
META:GetSet("BiteAcceleration", 8)
META:GetSet("BiteDamping", 5)
META:GetSet("BaitDamage", 10)
-- pulling away from the player once hooked, scaled by size
META:GetSet("FightAcceleration", 12)
META:GetSet("LinearDamping", 0)
META:GetSet("AngularDamping", 0)
META:GetSet("DeadBuoyancyDensity", 500)
-- seconds a dead fish stays when nobody is near
META:GetSet("CorpseTime", 10)
META:EndStorable()
local BITE_REACH = fishing.BiteReach
-- how frightened a hooked fish is of the angler every tick it is on the hook
local HOOKED_FEAR = 1

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self:AddGlobalEvent("PhysicsUpdate")
end

function META:OnEntityConstructed()
	local ai = self.Owner.ai_controller

	if not ai then return end

	local item = self:GetItem()
	ai.tuning = self
	ai.power = item.Size
	ai.reach = BITE_REACH * item.Size
	ai.herd = item:GetClass()
end

-- calm: not hooked and going for nothing
function META:IsIdle()
	local ai = self.Owner.ai_controller
	return not self:GetItem():GetHook() and (not ai or ai:GetMood() == "calm")
end

function META:OnNPCEat(bait)
	if not bait.fishing_bait then return end

	local item = self:GetItem()
	-- the bite can finish the bait off and remove it
	local hook = bait.fishing_item:GetHook()
	bait.fishing_bait:TakeBite(self)

	if hook and not hook:GetAttached("fish") and item:CanAttach() then
		hook:GetRod():Attach(item)
	end
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:OnPhysicsUpdate(dt)
	local item = self:GetItem()
	local body = network.HasAuthority() and item:GetBody()

	if not body then return end

	if item:IsDead() then
		if not self.floating then
			self.floating = true
			body:SetBuoyancyDensity(self.DeadBuoyancyDensity)
			body:SetAngularVelocity(Vec3())
		end

		if item:IsInWater() then item:Damp(1, dt) end

		return
	end

	if self.floating then
		self.floating = false
		body:SetBuoyancyDensity(item:GetBuoyancyDensity())
	end

	local ai = self.Owner.ai_controller

	if self.Swims and ai then
		ai.paused = self.Owner:CallLocalEvent("OnFishMove", body, dt) == false
		local hook = item:GetHook()
		local player = hook and hook:IsInWater() and hook:GetPlayer()

		if player then ai:Startle(player, HOOKED_FEAR) end
	end

	if self.LinearDamping > 0 then item:Damp(self.LinearDamping, dt) end

	if self.AngularDamping > 0 then
		body:SetAngularVelocity(body:GetAngularVelocity() * math.max(1 - self.AngularDamping * dt, 0))
	end

	if not item:GetHook() then self:Orient(body) end
end

-- turns the body so its Forward axis follows its velocity while it swims
function META:Orient(body)
	if self.Forward:GetLength() == 0 or not self:GetItem():IsInWater() then
		return
	end

	local direction = body:GetVelocity():Copy()

	if self.KeepUpright then direction.y = 0 end

	if direction:GetLength() < 0.3 then return end

	direction:Normalize()
	local target = Quat():SetLookDirection(direction, UP) * Quat():SetLookDirection(self.Forward, UP):GetConjugated()
	local error = target * body:GetRotation():GetConjugated()

	if error.w < 0 then error = error * -1 end

	body:SetAngularVelocity(Vec3(error.x, error.y, error.z) * (2 * self.TurnRate))
end

function META:OnDeath()
	if network.HasAuthority() then self:GetItem():DelayRemove(self.CorpseTime) end
end

return META:Register()
