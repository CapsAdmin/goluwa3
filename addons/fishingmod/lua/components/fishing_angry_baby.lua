local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local sounds = import("lua/sounds.lua")
local actors = import("lua/actors.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
-- babies hunt as one: every baby chases the same target, picked once a second around a random baby.
-- They go for their favourite bait first, then for anything that splashes, players before the rest
local META = objects.CreateTemplate("fishing_angry_baby")
META:StartStorable()
META:GetSet("FavoriteBait", "fishing_melon")
META:GetSet("HuntRange", fishing.Units(2000))
META:GetSet("HuntAcceleration", 10)
META:EndStorable()
local hive = {next = 0}

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

local function is_moving_in_water(position, velocity)
	return fishing.GetWaterDepth(position) and velocity:GetLength() > fishing.Units(20)
end

function META:FindTarget()
	local item = self:GetItem()
	local origin = item:GetPosition()

	for _, bait in ipairs(FishingItem.FindInRadius(origin, self.HuntRange, "bait")) do
		if bait:GetClass() == self.FavoriteBait then return bait.Owner end
	end

	local moving

	for _, entity in ipairs(actors.Find(origin, self.HuntRange, self.Owner)) do
		local other = entity.fishing_item

		if not (other and other:GetClass() == item:GetClass()) then
			local body = entity.rigid_body

			if body and is_moving_in_water(actors.GetCenter(entity), body:GetVelocity()) then
				if entity.player_controller then return entity end

				moving = moving or entity
			end
		end
	end

	return moving
end

function META:OnUpdate()
	local now = system.GetElapsedTime()

	if not network.HasAuthority() or now < hive.next then return end

	hive.next = now + 1
	local babies = {}

	for _, other in ipairs(META.Instances or {}) do
		if other:IsValid() and not other:GetItem():IsDead() then
			babies[#babies + 1] = other
		end
	end

	hive.target = babies[1] and babies[math.random(#babies)]:FindTarget()
end

function META:OnFishMove(body, dt)
	local target = hive.target

	if not (target and target:IsValid()) then return end

	local item = self:GetItem()
	local offset = actors.GetCenter(target) - item:GetPosition()
	item:Accelerate(
		offset:GetNormalized() * (
				self.HuntAcceleration * (
					item:IsInWater() and
					1 or
					0.02
				)
			),
		dt
	)
end

function META:OnDeath()
	if network.HasAuthority() then
		sounds.Emit(
			self.Owner,
			"ambient/creatures/teddy.wav",
			100,
			math.randomf(0.9, 1.1) / self:GetItem().Size
		)
	end
end

return META:Register()
