local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local SphereShape = import("goluwa/physics/shapes/sphere.lua")
local damage = import("lua/damage.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local magic_flight = import("lua/jrpg/magic_flight.lua")
local actors = import("lua/actors.lua")
local effects = import("lua/jrpg/effects.lua")
local magic_visuals = effects.Visual and import("lua/jrpg/magic_visuals.lua")
local META = objects.CreateTemplate("magic_projectile")
META.Network = {
	Types = {"string", 1, "reliable"},
	Damage = {"number", 1, "reliable"},
}
META:GetSet("Types", "generic")
META:GetSet("Damage", 30)
-- how much longer than its way it flies on when it met nothing
META:GetSet("LifeTime", 0.5)
local CASTER_GRACE = 0.35
local PROJECTILE_GROUP = 0x4000
local UP = Vec3(0, 1, 0)
-- the way the hand went when nothing says so
local HAND = {x = 0.5, y = 0.7}

function META:Initialize()
	self.time = 0
	self.over = 0
	self.velocity = Vec3()
	self.pending_hit = nil
	self.type_list = {}
	self:AddGlobalEvent("Update")
	self:AddGlobalEvent("PhysicsUpdate")
end

function META.Cast(position, caster, direction, target, target_point, types, amount, hand, weapon)
	local projectile = Entity.New{
		Name = "magic_projectile",
		transform = {Position = position},
		rigid_body = {
			Shape = SphereShape.New(0.12),
			Mass = 0.05,
			AutomaticMass = false,
			GravityScale = 0,
			LinearDamping = 0,
			CCD = true,
			CanSleep = false,
			CollisionGroup = PROJECTILE_GROUP,
			CollisionMask = bit.bnot(PROJECTILE_GROUP),
		},
		magic_projectile = {Types = types, Damage = amount},
		network = SERVER and {} or nil,
	}
	projectile.magic_projectile.weapon = weapon
	projectile.magic_projectile:Launch(caster, direction, target, target_point, hand)
	return projectile
end

function META:Launch(caster, direction, target, target_point, hand)
	self.caster = caster
	self.target = target
	self.target_point = target_point
	local position = self.Owner.transform:GetPosition():Copy()
	local flight = damage_types.Get(self:GetTypeList()[1]).Flight
	self.target_point = self:GetTargetPoint() or position + direction * flight.Speed

	if target == caster then
		self.flight = magic_flight.NewLoop(flight, position, self.target_point, direction)
	else
		self.flight = magic_flight.New(
			flight,
			position,
			self.target_point,
			hand or HAND,
			function(from, to)
				return damage.Sweep(from, to - from, caster) == nil
			end
		)
	end

	self.velocity = direction * flight.Speed
end

function META:GetTypeList()
	if self.parsed_types ~= self.Types then
		self.parsed_types = self.Types
		table.clear(self.type_list)

		for name in self.Types:gmatch("[^,]+") do
			self.type_list[#self.type_list + 1] = name
		end
	end

	return self.type_list
end

function META:GetTargetPoint()
	local target = self.target

	if target and target:IsValid() and not (target.health and target.health:IsDead()) then
		self.target_point = actors.GetCenter(target)
	end

	return self.target_point
end

function META:GetBurstDirection(velocity, normal)
	local incoming = velocity:GetNormalized()
	local facing = normal

	if incoming:GetDot(normal) > 0 then facing = normal * -1 end

	local reflected = incoming - facing * (2 * incoming:GetDot(facing))
	return (normal * 0.35 + reflected * 0.65):GetNormalized()
end

function META:Explode(position, normal, victim, part)
	local types = self:GetTypeList()
	local direction = self:GetBurstDirection(self.velocity, normal)

	if victim and victim.health then
		damage.Deal(
			victim,
			{
				Attacker = self.caster,
				Inflictor = self.Owner,
				Weapon = self.weapon,
				Damage = self.Damage,
				Type = "magic",
				Attributes = types,
				Position = position,
				Normal = normal,
				Force = self.velocity:GetNormalized() * 4,
				Part = part,
			}
		)
	end

	for _, type_name in ipairs(types) do
		effects.Impact(position, normal, type_name, victim and 1.2 or 0.9, nil, direction)
	end

	self.end_position = position
	self.Owner:Remove()
end

function META:OnPhysicsUpdate(dt)
	if not self.flight or self.pending_hit then return end

	local body = self.Owner.rigid_body
	local next_position = self.flight:Step(dt, self:GetTargetPoint())

	if next_position then
		self.velocity = (next_position - body:GetPosition()) / dt
	else
		self.over = self.over + dt
	end

	body:SetVelocity(self.velocity)
end

function META:OnCollisionEnter(other, info)
	if
		not network.HasAuthority() or
		self.pending_hit or
		other == self.caster and
		(
			self.time < CASTER_GRACE or
			self.target ~= other
		)
	then
		return
	end

	local normal = info.normal

	if self.velocity:GetDot(normal) > 0 then normal = normal * -1 end

	self.pending_hit = {
		entity = other,
		body = info.other_body or other.rigid_body,
		normal = normal,
		position = self.Owner.rigid_body:GetPosition():Copy(),
	}
end

function META:ResolveHit(hit)
	local victim, part = damage.GetVictim(hit.entity)

	if victim.health and not victim.health:IsDead() then
		if hit.entity.ragdoll_part then part = hit.entity.ragdoll_part.Group end

		return self:Explode(hit.position, hit.normal, victim, part)
	end

	if hit.body and hit.body:IsDynamic() then
		hit.body:ApplyImpulse(self.velocity:GetNormalized() * 3, hit.position)
	end

	self:Explode(hit.position, hit.normal)
end

function META:OnUpdate(dt)
	self.time = self.time + dt

	if magic_visuals then
		if not self.visuals then
			self.visuals = magic_visuals.NewProjectile(self:GetTypeList())
		end

		self.visuals:Update(dt, Vec3(self.Owner.transform:GetWorldMatrix():GetTranslation()))
	end

	if not self.flight then return end

	if self.pending_hit then
		self:ResolveHit(self.pending_hit)
	elseif self.over > self.LifeTime then
		self:Explode(self.Owner.rigid_body:GetPosition():Copy(), UP)
	end
end

function META:OnRemove()
	if self.visuals then self.visuals:Remove(self.end_position) end
end

return META:Register()
