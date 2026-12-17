local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local physics = import("goluwa/physics.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local actors = import("lua/actors.lua")
local damage = import("lua/damage.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local GROWLS = {
	"npc/ichthyosaur/attack_growl1.wav",
	"npc/ichthyosaur/attack_growl2.wav",
	"npc/ichthyosaur/attack_growl3.wav",
}
-- cruises the water turning away from walls, hunts players under water and gib bait, and eats any player in front of
-- its mouth; out of the water it thrashes and growls. The drawn ichthyosaur is the "body" node, ahead of the hidden
-- body that collides
local META = objects.CreateTemplate("fishing_ichthyosaur")
META:StartStorable()
META:GetSet("SightRange", fishing.Units(1024))
META:GetSet("CruiseSpeed", fishing.Units(250))
META:GetSet("SteerRate", 1.5)
META:GetSet("ChaseAcceleration", 10)
-- how far ahead it looks for walls and how far it keeps from them
META:GetSet("LookAhead", fishing.Units(1000))
META:GetSet("WallDistance", fishing.Units(500))
-- the mouth is this far ahead of the body node, and reaches this far
META:GetSet("MouthOffset", fishing.Units(84))
META:GetSet("MouthRange", fishing.Units(32))
META:GetSet("ThrashAcceleration", 15)
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_think = 0
	self.next_growl = 0
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:GetBody()
	return self.Owner.prefab:GetNode("body")
end

function META:GetForward()
	return self.Owner.transform:GetRotation():VecMul(self.Owner.fishing_fish.Forward)
end

function META:GetMouth()
	return self:GetBody().transform:GetWorldPosition() + self:GetForward() * (
			self.MouthOffset * self:GetItem().Size
		)
end

function META:FindPrey()
	local mouth = self:GetMouth()

	for _, player in ipairs(fishing.GetPlayers()) do
		if
			actors.IsAlive(player) and
			(
				actors.GetCenter(player) - mouth
			):GetLength() < self.MouthRange * self:GetItem().Size
		then
			return player
		end
	end
end

function META:FindTarget()
	local position = self:GetItem():GetPosition()

	for _, player in ipairs(fishing.GetPlayers()) do
		local center = actors.GetCenter(player)

		if
			actors.IsAlive(player) and
			fishing.GetWaterDepth(center) and
			(
				center - position
			):GetLength() < self.SightRange
		then
			return player
		end
	end

	for _, bait in ipairs(FishingItem.FindInRadius(position, self.SightRange, "bait")) do
		if bait.ShapeModel:find("gib", 1, true) and bait:IsInWater() then
			return bait.Owner
		end
	end
end

function META:OnUpdate(dt)
	local item = self:GetItem()
	local dead = item:IsDead()
	local in_water = item:IsInWater()
	local prey = not dead and self:FindPrey()

	if RENDER_3D then
		self:Animate(dead, in_water, prey)
		self:Breathe(not dead and in_water)
	end

	if not network.HasAuthority() or dead then return end

	local now = system.GetElapsedTime()

	if prey then
		self:Growl(2)
		damage.Deal(
			prey,
			{
				Damage = prey.health:GetMaxHealth() * 10,
				Type = "generic",
				Attacker = self.Owner,
				Inflictor = self.Owner,
			}
		)
	end

	if not in_water then
		self.target = nil
		self:Growl(math.randomf(2, 8))
		return
	end

	if now < self.next_think then return end

	self.next_think = now + 0.5
	self.target = self:FindTarget()
end

function META:Growl(interval)
	local now = system.GetElapsedTime()

	if now < self.next_growl then return end

	self.next_growl = now + interval
	sounds.Emit(self.Owner, GROWLS[math.random(#GROWLS)], 150, math.randomf(0.9, 1.1))
end

function META:Animate(dead, in_water, prey)
	local animator = self:GetBody().animator

	if dead then
		if animator:GetSequence() ~= "attackstart" or animator:GetPlaying() then
			animator:SetSequence("attackstart")
			animator:SetPlaying(false)
			animator:SetLoop(false)
			animator:SetTime(math.huge)
		end

		return
	end

	local sequence = prey and "attackstart" or in_water and "swim" or "thrash"

	if animator:GetSequence() ~= sequence then animator:SetSequence(sequence) end

	if not animator:GetPlaying() then
		animator:SetPlaying(true)
		animator:SetLoop(true)
	end

	animator:SetSpeed(
		sequence == "swim" and
			math.min(self:GetItem():GetVelocity():GetLength() / fishing.Units(500), 1) or
			1
	)
end

function META:Breathe(breathing)
	if breathing and not self.breath then
		self.breath = sounds.CreateSource("npc/ichthyosaur/water_breath.wav")

		if self.breath then
			self.breath:SetLooping(true)
			self.breath:SetGain(sounds.SPLToVolume(70))
			self.breath:Play()
		end
	elseif not breathing and self.breath then
		self.breath:Stop()
		self.breath = nil
	end

	if self.breath then
		self.breath:SetPosition(self:GetItem():GetPosition():Copy())
	end
end

-- a hooked ichthyosaur fights the line as any fish does
function META:OnFishMove(body, dt)
	local item = self:GetItem()

	if item:GetHook() then return end

	if not item:IsInWater() then
		item:Accelerate(
			Vec3(math.randomf(-1, 1), math.randomf(-1, 1), math.randomf(-1, 1)) * self.ThrashAcceleration,
			dt
		)
		return false
	end

	local target = self.target

	if target and target:IsValid() then
		local offset = actors.GetCenter(target) - self:GetMouth()
		item:Accelerate(offset:GetNormalized() * self.ChaseAcceleration, dt)
		item:Damp(1, dt)
		return false
	end

	local position = item:GetPosition()
	local forward = self:GetForward()
	forward.y = 0
	forward:Normalize()
	local look = (forward * self.LookAhead + Vec3(0, -fishing.Units(32), 0))
	local hit = physics.RayCast(position, look:GetNormalized(), look:GetLength(), self.Owner)
	local goal = hit and hit.position + hit.normal * self.WallDistance or position + look
	local direction = goal - position
	direction.y = 0
	local desired = direction:GetNormalized() * self.CruiseSpeed
	item:Accelerate((desired - item:GetVelocity()) * self.SteerRate, dt)
	return false
end

function META:OnDeath()
	if not network.HasAuthority() then return end

	self.next_growl = 0
	self:Growl(0)
end

function META:OnRemove()
	if self.breath then self.breath:Stop() end
end

return META:Register()
