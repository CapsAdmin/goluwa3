local system = import("goluwa/system.lua")
local sounds = import("lua/sounds.lua")
local actors = import("lua/actors.lua")
local fishing = import("lua/fishing.lua")
local FISH = {
	ClassName = "angry_baby",
	Type = "fish",
	Model = "models/props_c17/doll01.mdl",
	Mass = 25,
	Rareness = 0.5,
	HuntRange = fishing.Units(2000),
	HuntAcceleration = 10,
	Description = "Babies hunt as one. They go\nfor melons first, then for\nanything that splashes.",
}
-- every baby chases the same target, picked once a second around a random baby
local hive = {next = 0}

local function is_moving_in_water(position, velocity)
	return fishing.GetWaterDepth(position) and velocity:GetLength() > fishing.Units(20)
end

local function find_target(baby)
	local origin = baby:GetPosition()
	local range = baby:GetDefinition().HuntRange

	for _, component in ipairs(fishing.FindInRadius(origin, range, "bait")) do
		if component.Class == "melon" then return component.Owner end
	end

	local moving

	for _, entity in ipairs(actors.Find(origin, range, baby.Owner)) do
		local component = entity.fishing_entity

		if not (component and component.Class == baby.Class) then
			local body = entity.rigid_body
			local position = actors.GetCenter(entity)

			if body and is_moving_in_water(position, body:GetVelocity()) then
				if entity.player_controller then return entity end

				moving = moving or entity
			end
		end
	end

	return moving
end

function FISH:Think()
	local now = system.GetElapsedTime()

	if now < hive.next then return end

	hive.next = now + 1
	local babies = {}

	for _, component in ipairs(fishing.GetEntities("fish")) do
		if component.Class == self.Class and not component.Dead then
			babies[#babies + 1] = component
		end
	end

	hive.target = babies[1] and find_target(babies[math.random(#babies)])
end

function FISH:PreMove(body, dt)
	local target = hive.target

	if not (target and target:IsValid()) then return end

	local offset = actors.GetCenter(target) - self:GetPosition()
	local acceleration = self:GetDefinition().HuntAcceleration * (self:IsInWater() and 1 or 0.02)
	self:Accelerate(offset:GetNormalized() * acceleration, dt)
end

function FISH:OnDeath()
	fishing.Get("base_fish").OnDeath(self)
	sounds.Emit(self.Owner, "ambient/creatures/teddy.wav", 100, math.randomf(0.9, 1.1) / self.Size)
end

return fishing.Register(FISH)
