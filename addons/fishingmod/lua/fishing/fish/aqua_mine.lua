local system = import("goluwa/system.lua")
local sounds = import("lua/sounds.lua")
local actors = import("lua/actors.lua")
local damage = import("lua/damage.lua")
local fishing = import("lua/fishing.lua")
local effects = import("lua/fishing/effects.lua")
local FISH = {
	ClassName = "aqua_mine",
	Type = "fish",
	Model = "models/roller.mdl",
	Forward = false,
	Rareness = 0.9,
	HuntRange = fishing.Units(500),
	HuntAcceleration = 5,
	ShockRadius = fishing.Units(16),
	Description = "Hunts angry babies and shocks\neverything it touches.",
}

function FISH:FindBaby()
	for _, component in ipairs(fishing.FindInRadius(self:GetPosition(), self:GetDefinition().HuntRange, "fish")) do
		if component.Class == "angry_baby" and not component.Dead then
			return component
		end
	end
end

function FISH:PreMove(body, dt)
	local target = self.target

	if not (target and target:IsValid() and not target.Dead) then return end

	local offset = target:GetPosition() - self:GetPosition()
	local acceleration = self:GetDefinition().HuntAcceleration * (self:IsInWater() and 1 or 0.02)
	self:Accelerate(offset:GetNormalized() * acceleration, dt)
end

function FISH:Think()
	if self.Dead then return end

	local now = system.GetElapsedTime()

	if (self.next_shock or 0) > now then return end

	self.next_shock = now + 1
	self.target = self:Call("FindBaby")
	local origin = self:GetPosition()

	for _, entity in ipairs(actors.Find(origin, self:GetDefinition().ShockRadius * self.Size + 0.5, self.Owner)) do
		local component = entity.fishing_entity

		if not (component and component.Class == self.Class) then
			local center = actors.GetCenter(entity)
			local direction = (center - origin):GetNormalized()
			damage.Deal(
				entity,
				{
					Damage = math.random(8, 13),
					Type = "shock",
					Attacker = self.Owner,
					Inflictor = self.Owner,
					Position = center,
					Normal = -direction,
					Force = direction * 2,
				}
			)
			sounds.Emit(
				entity,
				"ambient/energy/spark" .. math.random(1, 6) .. ".wav",
				100,
				math.randomf(0.9, 1.1) / self.Size
			)
			effects.Sparks(center, -direction)
		end
	end
end

function FISH:OnDeath()
	fishing.Get("base_fish").OnDeath(self)
	sounds.Emit(self.Owner, "buttons/combine_button5.wav", 120, math.randomf(0.9, 1.1) / self.Size)
end

return fishing.Register(FISH)
