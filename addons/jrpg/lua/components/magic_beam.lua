local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local damage = import("lua/damage.lua")
local actors = import("lua/actors.lua")
local effects = import("lua/jrpg/effects.lua")
local magic_visuals = effects.Visual and import("lua/jrpg/magic_visuals.lua")
-- what pours out of a staff for as long as its caster stays in the Channel of the move and has mana. Every machine works out
-- by itself where it goes, from the aim of the caster; only the authority hurts with it
local META = objects.CreateTemplate("magic_beam")
META.Network = {
	Types = {"string", 1, "reliable"},
	Range = {"number", 1, "reliable"},
	Caster = {"entity", 1, "reliable"},
	Weapon = {"entity", 1, "reliable"},
}
META:GetSet("Types", "generic")
META:GetSet("Range", 24)
META:GetSet("Caster", NULL)
META:GetSet("Weapon", NULL)
-- seconds between two hits
local TICK = 0.2
-- how fast it comes after the aim: it has some weight
local TURN = 9
local RADIUS = 0.1
-- metres a second it grows out of the staff by
local FRONT = 32
-- how far in front of the eye the staff is, when nobody sees it
local REACH = 0.9
-- metres a second that what it hits is pushed by, all of its hits in a second together
local PUSH = 4
local KNOCKBACK = 0.15

function META:Initialize()
	self.time = 0
	self.wait = 0
	self.reach = 0
	self:AddGlobalEvent("Update")
end

-- info = {Caster, Weapon, Move, Direction, Range, Drain, Damage = a second, Elements}
function META.Cast(info)
	local beam = Entity.New{
		Name = "magic_beam",
		transform = {Position = info.Origin},
		magic_beam = {Types = table.concat(info.Elements, ","), Range = info.Range},
		network = SERVER and {} or nil,
	}
	local self = beam.magic_beam
	self.info = info
	self.direction = info.Direction:Copy()
	self:SetCaster(info.Caster)
	self:SetWeapon(info.Weapon)
	return beam
end

-- what the beam meets: {point, normal, entity or nil}, and where it comes from
function META:Trace()
	local caster = self.Caster
	local eye = caster.transform:GetPosition() + caster.character_movement:GetViewOffset()
	local direction = self.direction
	local origin = eye + direction * REACH
	local hit = damage.Sweep(eye, direction * self.Range, caster, RADIUS)
	return hit, hit and hit.point or eye + direction * self.Range, origin
end

function META:Hurt(hit, seconds)
	local info = self.info
	local victim, part = damage.GetVictim(hit.entity)

	if victim.health then
		if victim.health:IsDead() then return end

		if hit.entity.ragdoll_part then part = hit.entity.ragdoll_part.Group end

		damage.Deal(
			victim,
			{
				Attacker = info.Caster,
				Inflictor = self.Owner,
				Weapon = info.Weapon:IsValid() and info.Weapon or nil,
				Damage = info.Damage * seconds,
				Type = "magic",
				Attributes = info.Elements,
				Position = hit.point:Copy(),
				Normal = hit.normal:Copy(),
				Force = self.direction * (PUSH * seconds),
				KnockbackScale = KNOCKBACK,
				Part = part,
			}
		)
		return
	end

	local body = hit.entity.rigid_body

	if body and body:IsDynamic() then
		body:ApplyImpulse(self.direction * (PUSH * seconds * body:GetMass()), hit.point)
	end
end

function META:IsHeld()
	local caster = self.info.Caster
	local runner = caster:IsValid() and caster.move_runner
	return runner and actors.IsAlive(caster) and runner:IsChanneling(self.info.Move)
end

function META:OnUpdate(dt)
	local authority = self.info ~= nil and network.HasAuthority()

	if authority and not self:IsHeld() then
		self.Owner:Remove()
		return
	end

	local caster = self.Caster

	-- it is not here yet, or already gone
	if not caster:IsValid() or not caster.character_pose then return end

	self.time = self.time + dt
	local aim = (
		authority and
		caster.character_movement:GetCommand().aim or
		caster.character_pose.aim
	):GetForward()
	self.direction = self.direction or aim:Copy()
	self.direction = (self.direction + (aim - self.direction) * (1 - math.exp(-TURN * dt))):GetNormalized()
	local hit, point, origin = self:Trace()
	self.Owner.transform:SetPosition(origin)
	local distance = math.max((point - origin):GetLength(), 0.01)
	self.reach = math.min(self.reach + dt * FRONT, distance)
	local arrived = self.reach >= distance

	if magic_visuals then
		self.visuals = self.visuals or magic_visuals.NewBeam(self.Types:split(","))
		local script = self.Weapon:IsValid() and self.Weapon.weapon_melee
		local visuals = script and script.visuals
		local head = visuals and visuals.head or origin
		local out = visuals and visuals:GetAlong() or self.direction
		-- as the staff points, but always forward
		out = (out * 0.8 + self.direction * 0.6):GetNormalized()
		self.visuals:Update(dt, head, out, point, self.reach / distance, hit and hit.normal)
	end

	if not authority then return end

	self.wait = self.wait - dt

	if self.wait > 0 then return end

	self.wait = self.wait + TICK
	local rpg = caster.rpg

	if rpg and not rpg:DrainMana(self.info.Drain * TICK) then
		caster.move_runner:ReleaseChannel()
		return
	end

	if arrived and hit and hit.entity then self:Hurt(hit, TICK) end
end

function META:OnRemove()
	if self.visuals then self.visuals:Remove() end
end

return META:Register()
