local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local sounds = import("lua/sounds.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local FishingSeagull = import("lua/components/fishing_seagull.lua")
local UP = Vec3(0, 1, 0)
-- a zombie rowing a boat with a turret that keeps the seagulls away.
-- The rower rows as fast as the boat moves and the turret (mounted upside down) follows what it shoots at
local META = objects.CreateTemplate("fishing_rowing_zombie")
META.Network = {
	Aim = {"vec3", 0.1},
	Aiming = {"boolean", 0.1, "reliable"},
}
META:StartStorable()
META:GetSet("TurretRange", fishing.Units(2000))
META:GetSet("FireRate", 10)
META:GetSet("BulletDamage", 3)
-- meters of rowing per cycle of the row animation
META:GetSet("StrokeLength", 1.5)
META:EndStorable()
META:GetSet("Aim", Vec3())
META:IsSet("Aiming", false)

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.next_shot = 0
	self.stroke = 0

	if RENDER_3D then self:AddGlobalEvent("Update") end
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:FindSeagull()
	local position = self:GetItem():GetPosition()

	for _, seagull in ipairs(FishingSeagull.Instances or {}) do
		if seagull:IsValid() and seagull:GetPosition():Distance(position) < self.TurretRange then
			return seagull
		end
	end
end

function META:GetShootPosition()
	local node = RENDER_3D and self.Owner.prefab:GetNode("shootpos")

	if node then return node.transform:GetWorldPosition() end

	return self:GetItem():GetPosition() + Vec3(0, 0.6, 0)
end

function META:OnFishMove(body, dt)
	local seagull = self:FindSeagull()
	self:SetAiming(seagull ~= nil)

	if not seagull then return end

	self:SetAim(seagull:GetPosition())
	local now = system.GetElapsedTime()

	if self.next_shot > now then return end

	self.next_shot = now + 1 / self.FireRate
	local origin = self:GetShootPosition()
	bullets.Fire{
		Attacker = self.Owner,
		Origin = origin,
		Direction = (seagull:GetPosition() - origin):GetNormalized(),
		Spread = 0.05,
		Damage = self.BulletDamage,
		Range = self.TurretRange,
		Impulse = 1,
	}
	sounds.Emit(
		self.Owner,
		"npc/turret_floor/shoot" .. math.random(3) .. ".wav",
		120,
		math.randomf(0.7, 0.8)
	)
end

function META:OnDeath()
	if network.HasAuthority() then self:SetAiming(false) end
end

function META:OnUpdate(dt)
	local prefab = self.Owner.prefab
	local rower = prefab:GetNode("classic_model")

	if rower then
		local clip = rower.animator:GetClip()
		local speed = self:GetItem():GetVelocity():GetLength()
		self.stroke = (self.stroke + speed * dt / self.StrokeLength) % 1

		if clip then rower.animator:SetTime(self.stroke * clip.Duration) end
	end

	local turret = prefab:GetNode("ceiling turret_model")

	if turret and self.Aiming then
		local position = turret.transform:GetWorldPosition()
		local parent = turret:GetParent().transform:GetWorldRotation()
		local direction = (self.Aim - position):GetNormalized()
		turret.transform:SetRotation(parent:GetConjugated() * Quat():SetLookDirection(direction, -UP))
	end
end

return META:Register()
