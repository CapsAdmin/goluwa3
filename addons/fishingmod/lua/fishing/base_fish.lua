local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local system = import("goluwa/system.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local UP = Vec3(0, 1, 0)
-- speeds and rates were per 66 Hz tick in Source units in the original, these are per second in meters
local FISH = {
	ClassName = "base_fish",
	Type = "fish",
	Model = "models/props/de_inferno/goldfish.mdl",
	Mass = 5,
	-- the model axis that points where the fish swims, nil for fish that do not turn
	Forward = Vec3(0, 0, -1),
	-- turn only around the vertical axis
	KeepUpright = false,
	TurnRate = 4,
	IdleVertical = 1,
	IdleAcceleration = fishing.Units(66),
	IdleDamping = 0.66,
	-- how far a fish notices bait, how hard it swims at it and how much a bite takes from it
	BiteRange = fishing.Units(200),
	BiteAcceleration = 8,
	BiteDamping = 5,
	BaitDamage = 10,
	-- pulling away from the player once hooked, scaled by size
	FightAcceleration = 12,
	LinearDamping = 0,
	AngularDamping = 0,
	DeadBuoyancyDensity = 500,
}

function FISH:SetMoveMode(name, ...)
	self.move = {name = "Move" .. name, ...}
end

function FISH:PhysicsSimulate(body, dt)
	local definition = self:GetDefinition()

	if self.Dead then
		if not self.floating then
			self.floating = true
			body:SetBuoyancyDensity(definition.DeadBuoyancyDensity)
			body:SetAngularVelocity(Vec3())
		end

		if self:IsInWater() then self:Damp(1, dt) end

		return
	end

	if self.floating then
		self.floating = false
		body:SetBuoyancyDensity(definition.BuoyancyDensity)
	end

	self.move = self.move or {name = "MoveIdle"}

	if self:Call("PreMove", body, dt) ~= false then
		local hook = self:GetHook()

		if hook then
			if hook:IsInWater() then self:Call("MoveHook", body, dt, hook:GetPlayer()) end
		elseif self:Call(self.move.name, body, dt, unpack(self.move)) == true then
			self:Call("SetMoveMode", "Idle")
		end
	end

	if definition.LinearDamping > 0 then self:Damp(definition.LinearDamping, dt) end

	if definition.AngularDamping > 0 then
		body:SetAngularVelocity(body:GetAngularVelocity() * math.max(1 - definition.AngularDamping * dt, 0))
	end

	if not self:GetHook() then self:Call("Orient", body, dt) end
end

-- turns the body so its Forward axis follows its velocity while it swims
function FISH:Orient(body, dt)
	local definition = self:GetDefinition()

	if not definition.Forward or not self:IsInWater() then return end

	local direction = body:GetVelocity():Copy()

	if definition.KeepUpright then direction.y = 0 end

	if direction:GetLength() < 0.3 then return end

	direction:Normalize()
	local target = Quat():SetLookDirection(direction, UP) * Quat():SetLookDirection(definition.Forward, UP):GetConjugated()
	local error = target * body:GetRotation():GetConjugated()

	if error.w < 0 then error = error * -1 end

	body:SetAngularVelocity(Vec3(error.x, error.y, error.z) * (2 * definition.TurnRate))
end

function FISH:MoveIdle(body, dt)
	local definition = self:GetDefinition()
	local now = system.GetElapsedTime()

	if (self.next_idle or 0) < now then
		self.idle_direction = Vec3(
			math.randomf(-1, 1),
			math.randomf(-1, 1) * definition.IdleVertical,
			math.randomf(-1, 1)
		)
		self.next_idle = now + math.random() * 3
	end

	self.smooth_direction = self.smooth_direction or Vec3()
	self.smooth_direction = self.smooth_direction + (
			self.idle_direction - self.smooth_direction
		) * math.min(dt * 5, 1)

	if self:IsInWater() then
		self:Accelerate(self.smooth_direction * definition.IdleAcceleration, dt)
		self:Damp(definition.IdleDamping, dt)
	end

	for _, bait in ipairs(fishing.FindInRadius(self:GetPosition(), definition.BiteRange, "bait")) do
		local chance = bait.rand + self.rand + bait:GetVelocity():GetLength() / fishing.Units(100)

		if chance > 1 then
			self:Call("SetMoveMode", "AttemptBite", bait)
			return
		end
	end
end

function FISH:MoveAttemptBite(body, dt, bait)
	if not bait:IsValid() then return true end

	local definition = self:GetDefinition()
	local offset = bait:GetPosition() - self:GetPosition()
	local distance = offset:GetLength()

	if self:IsInWater() then
		self:Accelerate(offset / math.max(distance, 0.01) * definition.BiteAcceleration, dt)
		self:Damp(definition.BiteDamping, dt)
	end

	if distance < 0.15 * bait.Size + 0.15 * self.Size then
		bait:Call("DrainHealth", self)
		return true
	end
end

-- a hooked fish swims away from the player, diving in random bursts
function FISH:MoveHook(body, dt, player)
	if not player then return end

	local definition = self:GetDefinition()
	local now = system.GetElapsedTime()

	if (self.next_idle or 0) < now then
		self.idle_direction = Vec3(
			math.randomf(-1, 1),
			math.randomf(-2, -1) * definition.IdleVertical,
			math.randomf(-1, 1)
		)
		self.next_idle = now + math.random()
	end

	local away = self:GetPosition() - bullets.GetEye(player)
	away.y = away.y * 0.1
	local target = (away:GetNormalized() + self.idle_direction * 0.7):GetNormalized()
	self.smooth_direction = self.smooth_direction or target
	self.smooth_direction = self.smooth_direction + (target - self.smooth_direction) * math.min(dt * 5, 1)
	self:Accelerate(
		self.smooth_direction:GetNormalized() * (
				definition.FightAcceleration * self.Size
			),
		dt
	)
end

function FISH:OnTakeDamage()
	self:Kill()
end

function FISH:OnDeath()
	self:DelayRemove(10)
end

return fishing.Register(FISH)
