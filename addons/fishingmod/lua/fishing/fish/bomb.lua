local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local explosions = import("lua/explosions.lua")
local grenade_effects = import("lua/grenade_effects.lua")
local fishing = import("lua/fishing.lua")
local SPIN_AXIS = Vec3(0, 0, 1)
local FISH = {
	ClassName = "bomb",
	Type = "fish",
	Model = "models/combine_helicopter/helicopter_bomb01.mdl",
	Outfit = "bomb",
	Forward = false,
	Rareness = 0.7,
	Fuse = 2,
	ChainRadius = fishing.Units(128),
	BlastRadius = fishing.Units(128),
	BlastDamage = 250,
	-- degrees per second, as the outfit's proxy turned it
	PropellerSpeed = 700,
	Description = "A fish that explodes when\ndamaged. It might be useful\nfor dynamite fishing.",
}

-- dying lights the fuse, and every bomb near it dies a fuse later
function FISH:OnDeath()
	fishing.Get("base_fish").OnDeath(self)
	local now = system.GetElapsedTime()
	self.explode_at = now + self:GetDefinition().Fuse
	sounds.Emit(self.Owner, "weapons/slam/mine_mode.wav", 80, 0.6)

	for _, component in ipairs(fishing.FindInRadius(self:GetPosition(), self:GetDefinition().ChainRadius, "fish")) do
		if component.Class == self.Class and not component.Dead then
			component.kill_at = component.kill_at or self.explode_at
		end
	end
end

function FISH:Think()
	local now = system.GetElapsedTime()

	if self.kill_at and now >= self.kill_at then
		self.kill_at = nil
		self:Kill()
	end

	if not (self.explode_at and now >= self.explode_at) then return end

	local definition = self:GetDefinition()
	local position = self:GetPosition()
	explosions.Blast{
		Position = position,
		Attacker = self.Owner,
		Inflictor = self.Owner,
		Damage = definition.BlastDamage,
		Radius = definition.BlastRadius * self.Size,
		Impulse = 12,
	}
	grenade_effects.ExplodeSmall(position, Vec3(0, 1, 0), 2.2 * self.Size)
	sounds.EmitAt(position, "ambient/explosions/explode_4.wav", 140, 1 / self.Size)
	self.Owner:Remove()
end

function FISH:Draw(dt)
	local propeller = self:GetOutfitModel("propeller1")

	if not propeller then return end

	self.propeller_rotation = self.propeller_rotation or propeller.transform:GetRotation():Copy()
	self.propeller_angle = (self.propeller_angle or 0) + math.rad(self:GetDefinition().PropellerSpeed) * dt
	propeller.transform:SetRotation(self.propeller_rotation * QuatFromAxis(self.propeller_angle, SPIN_AXIS))
end

return fishing.Register(FISH)
