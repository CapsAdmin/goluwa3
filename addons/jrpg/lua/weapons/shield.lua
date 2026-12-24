local blade = import("lua/weapons/blade.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- the energy of the sword it is carried with
local COLOR = Color(0.25, 0.85, 1, 1)
return {
	Values = {
		WorldSize = Vec3(0.5, 0.75, 0.12),
		WorldCenter = Vec3(0, -0.095, -0.05),
		Slot = 0,
		DisplayName = "Shield",
		Category = "defense",
		Offhand = true,
		Shield = true,
		PoseArms = false,
	},
	-- its length stands up and its face looks away from the hand
	Nodes = blade.Nodes{
		Model = "shield",
		Color = COLOR,
		Rotation = QuatDeg3(0, 180, 0) * QuatDeg3(90, 0, 0),
		Grip = 0,
		Base = -0.44,
		Tip = 0.19,
	},
	ScriptValues = {EnergyColor = COLOR},
	Source = [=====[
local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Color = import("goluwa/structs/color.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
local effects = import("lua/jrpg/effects.lua")
local guards = import("lua/jrpg/guards.lua")
local EnergyGlow = effects.Visual and import("lua/jrpg/energy_glow.lua")
local META = objects.CreateTemplate("weapon_shield")
META:StartStorable()
META:GetSet("EnergyColor", Color(0.25, 0.85, 1, 1))
META:EndStorable()
local GLOW_IDLE = 0.03
local GLOW_RAISED = 0.12
local BREAK_FALL = 12
local GLOW_HIT = {block = 0.7, parry = 1.6, ["break"] = 2}
-- bigger than a blade, so it sounds lower
META.GuardPitch = 0.86

function META:Initialize()
	self.guard = {
		Weapon = self.Owner,
		Physical = 1,
		Magic = 0.8,
		Angle = 0.2,
		Cost = 0.6,
		Parry = 0,
		Raised = 0,
	}
	self:AddGlobalEvent("Update")
end

function META:GetHolder()
	return self.Owner:GetParent()
end

function META:SetRaised(holder, up)
	local pose = holder.character_pose
	pose:SetBlocking(up)
	pose:SetState("block", up and "" or nil)
	guards.Set(holder, up and self.guard or nil)
end

function META:OnWeaponThink(dt, cmd)
	local holder = self:GetHolder()
	local rpg = holder.rpg
	local wants = self.Owner.weapon:IsPrimaryDown(cmd)
	local movement = holder.character_movement
	-- nor while they reel or a move holds them
	local able = not movement:IsRolling() and
		not movement:IsPinned()
		and
		not holder.character_pose:IsStunned()

	if rpg then
		able = able and rpg:GetStamina() > 0 and not rpg:IsStunned()
	end

	self:SetRaised(holder, wants and able)
end

function META:OnWeaponPrimary()
	return false
end

function META:Lower()
	local holder = self:GetHolder()

	if network.HasAuthority() and holder:IsValid() and holder.character_pose then
		self:SetRaised(holder, false)
	end
end

function META:OnWeaponHolster()
	self:Lower()
end

function META:GetGuardColor()
	local attributes = self.Owner.weapon.Attributes
	return #attributes > 0 and damage_types.MixColor(attributes) or self.EnergyColor
end

function META:OnGuardHit(kind)
	if self.glow then self.glow:Flash(GLOW_HIT[kind]) end
end

function META:OnUpdate(dt)
	if not effects.Visual then return end

	local attributes = self.Owner.weapon.Attributes
	self.glow = self.glow or EnergyGlow.New(self.Owner.prefab)

	if self.attributes ~= attributes then
		self.attributes = attributes
		self.glow:SetColor(self:GetGuardColor(), #attributes > 0)
	end

	local holder = self:GetHolder()
	local held = self.Owner.weapon:IsEquipped() and holder:IsValid()
	local raised = held and holder.character_pose and holder.character_pose:IsBlocking()
	-- a broken guard has no energy until its holder is back
	local broken = held and holder.rpg and holder.rpg:IsStunned()
	self.glow:Update(dt, broken and 0 or raised and GLOW_RAISED or GLOW_IDLE, broken and BREAK_FALL)
end

function META:OnRemove()
	self:Lower()
end

return META:Register()
]=====],
}
