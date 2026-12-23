local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local magic = {}
magic.Values = {
	WorldSize = Vec3(0.16, 0.16, 0.16),
	WorldCenter = Vec3(),
	Slot = 5,
	Category = "magic",
	FireRate = 0.5,
	Automatic = true,
}

function magic.CreateNodes(color)
	return {
		{
			guid = "orb",
			parent = "model",
			properties = {Name = "orb"},
			components = {transform = {Position = Vec3(0, 0.02, -0.04)}},
		},
		{
			guid = "glow",
			parent = "orb",
			properties = {Name = "glow"},
			components = {
				transform = {},
				light_point = {
					Range = 4,
					OcclusionMap = false,
					Lumen = 2,
					Color = Color(color.r, color.g, color.b, 1),
				},
			},
		},
	}
end

magic.Source = [=====[
local objects = import("goluwa/objects/objects.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local magic_projectile = import("lua/components/magic_projectile.lua")
local damage = import("lua/damage.lua")
local effects = import("lua/jrpg/effects.lua")
local cast_gestures = import("lua/jrpg/cast_gestures.lua")
local magic_visuals = effects.Visual and import("lua/jrpg/magic_visuals.lua")
local META = objects.CreateTemplate("weapon_magic")
META:StartStorable()
META:GetSet("Element", "generic")
META:GetSet("ManaCost", 15)
META:GetSet("Damage", 30)
META:GetSet("CastTime", 0.5)
META:GetSet("Range", 60)
META:EndStorable()
local NO_MANA = Color(0.5, 0.6, 1, 1)
-- where the hand is when the spell leaves it, from the eye in the frame of the aim
local HAND_FORWARD = 0.65
local HAND_SIDE = 0.18
local HAND_DROP = 0.2
-- casting again within this goes on with the next gesture
local COMBO_WINDOW = 0.6

function META:Initialize()
	self.gesture = 0
	self.since_cast = math.huge
	self.release_in = nil
	self.was_active = false
	self.seen_actions = nil
	self:AddGlobalEvent("Update")
end

function META:GetCaster()
	return self.Owner:GetParent()
end

function META:Cast(self_target)
	local caster = self:GetCaster()
	local rpg = caster.rpg

	if rpg and not rpg:DrainMana(self.ManaCost) then
		effects.Text(caster, "NO MANA", NO_MANA)
		return false
	end

	if self.since_cast > self.CastTime + COMBO_WINDOW then self.gesture = 0 end

	self.gesture = self.gesture % #cast_gestures.List + 1
	self.since_cast = 0
	self.left = self.Owner.weapon:GetEquipped() == "left"
	self.self_target = self_target
	self.release_in = self.CastTime * cast_gestures.RELEASE
	caster.character_pose:PlayAction(
		cast_gestures.List[self.gesture].Name .. (self.left and "_l" or "_r"),
		self.CastTime
	)
end

function META:Release(view)
	local caster = self:GetCaster()
	local forward = view:GetForward()
	local side = self.left and -1 or 1
	local eye = caster.transform:GetPosition() + caster.character_movement:GetViewOffset()
	local origin = eye + forward * HAND_FORWARD + view:GetRight() * (HAND_SIDE * side) - Vec3(0, HAND_DROP, 0)
	local hand = cast_gestures.List[self.gesture].Hand
	local target, target_point

	if self.self_target then
		target = caster
	else
		local hit = damage.Sweep(eye, forward * self.Range, caster)

		if hit then
			target_point = hit.point:Copy()

			if hit.entity then
				local victim = damage.GetVictim(hit.entity)

				if victim and victim.health and victim ~= caster then target = victim end
			end
		else
			target_point = eye + forward * self.Range
		end
	end

	magic_projectile.Cast(
		origin,
		caster,
		forward,
		target,
		target_point,
		self.Element,
		self.Damage,
		{x = hand.x * side, y = hand.y}
	)
end

function META:OnWeaponPrimary()
	return self:Cast(false)
end

function META:OnWeaponSecondary()
	return self:Cast(true)
end

function META:OnWeaponThink(dt, cmd)
	self.since_cast = self.since_cast + dt

	if not self.release_in then return end

	self.release_in = self.release_in - dt

	if self.release_in > 0 then return end

	self.release_in = nil
	self:Release(cmd.aim)
end

function META:OnWeaponHolster()
	self.release_in = nil
end

function META:OnUpdate(dt)
	if not magic_visuals then return end

	if not self.visuals then self.visuals = magic_visuals.NewHeld(self.Element) end

	local visuals = self.visuals
	local orb = self.Owner.prefab:GetNode("orb")
	local position = Vec3(orb.transform:GetWorldMatrix():GetTranslation())
	local caster = self:GetCaster()
	local pose = caster:IsValid() and caster.character_pose
	local active = pose and self.Owner.weapon:IsEquipped() or false

	if active then
		if not self.was_active then
			self.seen_actions = pose.Actions
			visuals:Wield(caster, position)
		end

		local action, phase = pose:GetActiveAction()

		if not cast_gestures.Is(action) then
			self.thrown = true
		elseif self.seen_actions ~= pose.Actions then
			self.seen_actions = pose.Actions
			self.thrown = false
			visuals:WindUp(position, self.CastTime * cast_gestures.RELEASE)
		elseif not self.thrown and phase >= cast_gestures.RELEASE then
			self.thrown = true
			visuals:Release(caster, position, pose.aim:GetForward())
		end
	end

	self.was_active = active
	visuals:Update(dt, position, not orb.visibility_hidden)
end

function META:OnRemove()
	if self.visuals then self.visuals:Remove() end
end

return META:Register()
]=====]
return magic
