local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local network = import("goluwa/network/network.lua")
local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local fishing = import("lua/fishing.lua")
-- a saw blade that glides spinning along the bottom. It is an npc (kind "sawray", lua/fishing/prefabs/sawray.lua):
-- hungry it goes for melons in the water and bites them as fish do, and it runs from what frightens it.
-- A burn or a hit over KillDamage kills it
local META = objects.CreateTemplate("fishing_sawray")
META:StartStorable()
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
end

function META:GetItem()
	return self.Owner.fishing_item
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

	local ai = self.Owner.ai_controller
	local mood = ai and ai:GetMood()
	local craving = mood == "hungry" and ai:GetValidCraving()
	local direction

	if craving then
		direction = craving.transform:GetPosition() - item:GetPosition()
	elseif mood == "afraid" then
		direction = Vec3(ai.ax, ai.ay, ai.az)
	end

	if direction and direction:GetLength() > 0.0001 then
		item:Accelerate(direction:GetNormalized() * self.HuntAcceleration, dt)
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
