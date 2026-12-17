local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local physics = import("goluwa/physics.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
-- a saw blade that glides spinning along the bottom and goes for melons in the water, biting them as fish do.
-- A burn or a hit over KillDamage kills it
local META = objects.CreateTemplate("fishing_sawray")
META:StartStorable()
META:GetSet("Prey", "fishing_melon")
META:GetSet("HuntRange", fishing.Units(10000))
META:GetSet("HuntAcceleration", 10)
META:GetSet("GlideAcceleration", 3)
META:GetSet("SinkAcceleration", 0.6)
-- how close the bottom may come before it lifts off it
META:GetSet("Clearance", fishing.Units(8))
META:GetSet("LiftAcceleration", 8)
META:GetSet("WaterDamping", 3)
META:GetSet("AirDamping", 1)
META:GetSet("SpinSpeed", math.rad(360))
-- hops a second out of the water, like the original's chance a tick
META:GetSet("HopRate", 3.3)
META:GetSet("HopSpeed", fishing.Units(50))
META:GetSet("KillDamage", 15)
META:EndStorable()
local UP = Vec3(0, 1, 0)
local FORWARD = Vec3(0, 0, -1)

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_hunt = 0
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:FindPrey()
	local item = self:GetItem()

	for _, bait in ipairs(FishingItem.FindInRadius(item:GetPosition(), self.HuntRange, "bait")) do
		if bait:GetClass() == self.Prey and bait:IsInWater() then return bait end
	end
end

function META:OnUpdate()
	local now = system.GetElapsedTime()

	if not network.HasAuthority() or now < self.next_hunt then return end

	self.next_hunt = now + 1
	self.target = self:FindPrey()
end

function META:Spin(body)
	body:SetAngularVelocity(body:GetRotation():VecMul(UP) * self.SpinSpeed)
end

function META:OnFishMove(body, dt)
	local item = self:GetItem()

	if item:GetHook() then return end

	if not item:IsInWater() then
		item:Damp(self.AirDamping, dt)

		if math.random() < self.HopRate * dt then
			body:SetVelocity(
				body:GetVelocity() + Vec3(math.randomf(-1, 1), math.randomf(-1, 1), math.randomf(-1, 1)) * self.HopSpeed
			)
			self:Spin(body)
		end

		return false
	end

	local target = self.target

	if target and target:IsValid() then
		local offset = target:GetPosition() - item:GetPosition()
		local distance = offset:GetLength()
		item:Accelerate(offset / math.max(distance, 0.01) * self.HuntAcceleration, dt)

		if distance < 0.15 * target.Size + 0.15 * item.Size then
			target.Owner.fishing_bait:TakeBite(self.Owner.fishing_fish)
			self.target = nil
		end
	else
		local forward = body:GetRotation():VecMul(FORWARD)
		item:Accelerate(forward * self.GlideAcceleration - UP * self.SinkAcceleration, dt)
		local position = item:GetPosition()
		local hit = physics.RayCast(position, -UP, self.Clearance * item.Size)

		if hit then item:Accelerate(UP * self.LiftAcceleration, dt) end
	end

	item:Damp(self.WaterDamping, dt)
	self:Spin(body)
	return false
end

function META:OnDeath()
	if network.HasAuthority() then
		sounds.Emit(self.Owner, "ambient/creatures/teddy.wav", 100, math.random(60, 80) / 100)
	end
end

-- only a burn or a hit over KillDamage gets through; the fish dies of the first one that does
event.AddListener("ModifyDamage", "fishing_sawray", function(victim, info)
	local sawray = victim.fishing_sawray

	if
		sawray and
		info.Damage <= sawray.KillDamage and
		not table.has_value(info.Attributes, "fire")
	then
		info.Damage = 0
	end
end)

return META:Register()
