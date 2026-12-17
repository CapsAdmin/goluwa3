local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local explosions = import("lua/explosions.lua")
local grenade_effects = import("lua/grenade_effects.lua")
local fishing = import("lua/fishing.lua")
local FishingItem = import("lua/components/fishing_item.lua")
local SPIN_AXIS = Vec3(0, 0, 1)
-- dying lights the fuse, every bomb near it dies a fuse later, and it blows up when the fuse burns down
local META = objects.CreateTemplate("fishing_bomb")
META:StartStorable()
META:GetSet("Fuse", 2)
META:GetSet("FuseSound", "weapons/slam/mine_mode.wav")
META:GetSet("ChainRadius", fishing.Units(128))
META:GetSet("BlastRadius", fishing.Units(128))
META:GetSet("BlastDamage", 250)
-- degrees per second, as the outfit's proxy turned it
META:GetSet("PropellerSpeed", 700)
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.propeller_angle = 0
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:OnDeath()
	if not network.HasAuthority() then return end

	local item = self:GetItem()
	self.explode_at = system.GetElapsedTime() + self.Fuse

	if self.FuseSound ~= "" then sounds.Emit(self.Owner, self.FuseSound, 80, 0.6) end

	for _, other in ipairs(FishingItem.FindInRadius(item:GetPosition(), self.ChainRadius, "fish")) do
		local bomb = other.Owner.fishing_bomb

		if bomb and not other:IsDead() then
			bomb.kill_at = bomb.kill_at or self.explode_at
		end
	end
end

function META:Explode()
	local item = self:GetItem()
	local position = item:GetPosition()
	explosions.Blast{
		Position = position,
		Attacker = self.Owner,
		Inflictor = self.Owner,
		Damage = self.BlastDamage,
		Radius = self.BlastRadius * item.Size,
		Impulse = 12,
	}
	grenade_effects.ExplodeSmall(position, Vec3(0, 1, 0), 2.2 * item.Size)
	sounds.EmitAt(position, "ambient/explosions/explode_4.wav", 140, 1 / item.Size)
	self.Owner:Remove()
end

function META:OnUpdate(dt)
	if RENDER_3D then self:SpinPropeller(dt) end

	if not network.HasAuthority() then return end

	local now = system.GetElapsedTime()

	if self.kill_at and now >= self.kill_at then
		self.kill_at = nil
		self:GetItem():Kill()
	end

	if self.explode_at and now >= self.explode_at then self:Explode() end
end

function META:SpinPropeller(dt)
	local propeller = self.Owner.prefab:GetNode("propeller1_model")

	if not propeller then return end

	self.propeller_rotation = self.propeller_rotation or propeller.transform:GetRotation():Copy()
	self.propeller_angle = self.propeller_angle + math.rad(self.PropellerSpeed) * dt
	propeller.transform:SetRotation(self.propeller_rotation * QuatFromAxis(self.propeller_angle, SPIN_AXIS))
end

return META:Register()
