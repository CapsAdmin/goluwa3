local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local UP = Vec3(0, 1, 0)
-- swims about, goes for bait, fights the line once hooked and floats up when dead, on the authority.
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
-- how far it notices bait, how hard it swims at it and how much a bite takes from it
META:GetSet("BiteRange", fishing.Units(200))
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

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.move = "Idle"
	self:AddGlobalEvent("PhysicsUpdate")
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

	if self.Swims and self.Owner:CallLocalEvent("OnFishMove", body, dt) ~= false then
		local hook = item:GetHook()

		if hook then
			if hook:IsInWater() then self:MoveHooked(dt, hook:GetPlayer()) end
		elseif self.move == "Idle" then
			self:MoveIdle(dt)
		elseif self:MoveToBite(dt) then
			self.move = "Idle"
		end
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

function META:MoveIdle(dt)
	local item = self:GetItem()
	local now = system.GetElapsedTime()

	if (self.next_idle or 0) < now then
		self.idle_direction = Vec3(
			math.randomf(-1, 1),
			math.randomf(-1, 1) * self.IdleVertical,
			math.randomf(-1, 1)
		)
		self.next_idle = now + math.random() * 3
	end

	self.smooth_direction = self.smooth_direction or Vec3()
	self.smooth_direction = self.smooth_direction + (
			self.idle_direction - self.smooth_direction
		) * math.min(dt * 5, 1)

	if item:IsInWater() then
		item:Accelerate(self.smooth_direction * self.IdleAcceleration, dt)
		item:Damp(self.IdleDamping, dt)
	end

	for _, bait in ipairs(FishingItem.FindInRadius(item:GetPosition(), self.BiteRange, "bait")) do
		local chance = bait.rand + item.rand + bait:GetVelocity():GetLength() / fishing.Units(100)

		if chance > 1 then
			self.move = "Bite"
			self.bait = bait
			return
		end
	end
end

-- swims at the bait it saw and bites it; true when it is done
function META:MoveToBite(dt)
	local bait = self.bait

	if not bait:IsValid() then return true end

	local item = self:GetItem()
	local offset = bait:GetPosition() - item:GetPosition()
	local distance = offset:GetLength()

	if item:IsInWater() then
		item:Accelerate(offset / math.max(distance, 0.01) * self.BiteAcceleration, dt)
		item:Damp(self.BiteDamping, dt)
	end

	if distance < 0.15 * bait.Size + 0.15 * item.Size then
		bait.Owner.fishing_bait:TakeBite(self)
		local hook = bait:GetHook()

		if hook and not hook:GetAttached("fish") and item:CanAttach() then
			hook:GetRod():Attach(item)
		end

		return true
	end
end

-- a hooked fish swims away from the player, diving in random bursts
function META:MoveHooked(dt, player)
	if not player then return end

	local item = self:GetItem()
	local now = system.GetElapsedTime()

	if (self.next_idle or 0) < now then
		self.idle_direction = Vec3(
			math.randomf(-1, 1),
			math.randomf(-2, -1) * self.IdleVertical,
			math.randomf(-1, 1)
		)
		self.next_idle = now + math.random()
	end

	local away = item:GetPosition() - bullets.GetEye(player)
	away.y = away.y * 0.1
	local target = (away:GetNormalized() + self.idle_direction * 0.7):GetNormalized()
	self.smooth_direction = self.smooth_direction or target
	self.smooth_direction = self.smooth_direction + (target - self.smooth_direction) * math.min(dt * 5, 1)
	item:Accelerate(self.smooth_direction:GetNormalized() * (self.FightAcceleration * item.Size), dt)
end

function META:OnDeath()
	if network.HasAuthority() then self:GetItem():DelayRemove(self.CorpseTime) end
end

return META:Register()
