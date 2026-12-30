local objects = import("goluwa/objects/objects.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local network = import("goluwa/network/network.lua")
local event = import("goluwa/event.lua")
local animations = import("lua/animations.lua")
local prefab = import("goluwa/entities/prefab.lua")
local model_replacements = import("lua/model_replacements.lua")
local BoxShape = import("goluwa/physics/shapes/box.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local character_scale = import("lua/character_scale.lua")
local Quat = import("goluwa/structs/quat.lua")
local META = objects.CreateTemplate("weapon")
local BUTTON = usercmd.BUTTON
local RELOAD_STOP_TIME = 0.15
local SOCKETS = {[""] = "grip_r", right = "grip_r", left = "grip_l", chest = "chest"}
META.Network = {
	Slot = {"number", 0.5, "reliable"},
	Equipped = {"string", 0.05, "reliable"},
	Drawn = {"boolean", 0.05, "reliable"},
	PoseArms = {"boolean", 0.1, "reliable"},
	HoldOffset = {"vec3", 0.1, "reliable"},
	SupportGrip = {"vec3", 0.1, "reliable"},
	Attributes = {"table", 0.5, "reliable"},
	Statuses = {"table", 0.5, "reliable"},
	Strength = {"number", 0.5, "reliable"},
	RateMultiplier = {"number", 0.5, "reliable"},
	DamageMultiplier = {"number", 0.5, "reliable"},
	Rarity = {"string", 0.5, "reliable"},
	Title = {"string", 0.5, "reliable"},
	Clip = {"number", 0.05, "reliable"},
	Reloading = {"boolean", 0.05, "reliable"},
}
META:StartStorable()
META:GetSet("Slot", 1)
META:GetSet("DisplayName", "")
META:GetSet("Category", "tools")
META:GetSet("Mount", "hand")
META:GetSet("Stance", "all")
-- how it is carried while running, see lua/carry_pose.lua. Without one it is held as when standing
META:GetSet("Carry", "")
-- how it is held against the body, see lua/hold_pose.lua. Without one it is held at HoldOffset
META:GetSet("Hold", "")
-- how heavy it looks in the hands and not how much it is in anything: 1 is a pistol, 0 is that of its Hold. See weight_pose.lua
META:GetSet("Weight", 0)
META:IsSet("HiddenInFirstPerson", false)
META:IsSet("HeldAtEye", false)
META:IsSet("HidesPlayer", false)
META:IsSet("Handheld", false)
META:IsSet("TwoHanded", false)
META:IsSet("HoldFromHead", false)
META:IsSet("PoseArms", true)
META:IsSet("AlwaysPose", false)
META:IsSet("Holster", false)
META:IsSet("AimSlack", false)
-- the mouse wheel goes to the weapon as cmd.scroll instead of switching weapons
META:IsSet("ScrollInput", false)
META:GetSet("SupportGrip", Vec3())
META:GetSet("SupportRoll", 0)
META:IsSet("Offhand", false)
-- carried upright on the left arm whatever else the arms do, and brought up in front to block
META:IsSet("Shield", false)
META:GetSet("HoldOffset", Vec3())
META:GetSet("FireRate", 0.1)
META:GetSet("Automatic", false)
META:GetSet("WorldSize", Vec3(0.2, 0.2, 0.6))
META:GetSet("WorldCenter", Vec3())
META:GetSet("WorldMass", 3)
META:GetSet("Replacement", "")
META:GetSet("Attributes", {})
META:GetSet("Statuses", {})
META:GetSet("Strength", 1)
META:GetSet("RateMultiplier", 1)
META:GetSet("DamageMultiplier", 1)
META:GetSet("Rarity", "")
META:GetSet("Title", "")
META:IsSet("Rollable", false)
-- it has a use for the third button, which what is worn on the body does not get while it is in a hand
META:IsSet("Tertiary", false)
META:GetSet("Sheath", "")
META:GetSet("SheathOffset", Vec3())
META:GetSet("SheathRotation", Quat(0, 0, 0, 1))
META:GetSet("SheathDelay", 5)
META:GetSet("AmmoType", "")
META:GetSet("SecondaryAmmoType", "")
META:GetSet("ClipSize", -1)
META:GetSet("DefaultAmmo", 0)
META:GetSet("DefaultSecondaryAmmo", 0)
META:GetSet("ReloadTime", 1.5)
META:GetSet("ReloadIncrement", 0)
META:GetSet("DryFireDelay", 0.3)
META:EndStorable()
META:GetSet("Clip", -1)
META:IsSet("Reloading", false)
META:GetSet("Equipped", "")
META:IsSet("Drawn", false)
META:GetSet("PrimaryButton", BUTTON.ATTACK1)
META:GetSet("SecondaryButton", BUTTON.ATTACK2)
META:GetSet("TertiaryButton", BUTTON.ATTACK3)

function META:Initialize()
	self:AddGlobalEvent("SourceGameMounted")
	self.time = 0
	self.next_primary = 0
	self.next_secondary = 0
	self.sheath_time = 0
	self.reload_time = 0
end

function META:ApplyReplacement()
	local entry = self.Replacement ~= "" and model_replacements.Get(self.Replacement)

	if entry then
		local node = self.Owner.prefab:GetNode("replacement")
		prefab.Suppress()
		node.transform:SetPosition(entry.Position)
		node.transform:SetRotation(entry.Rotation)
		node.transform:SetScale(entry.Scale)
		node.model:SetModelPath(entry.Path)
		self.hand_turn = entry.HandTurn
		-- the material is the stand in's: the model that takes its place has its own, which changes of a material
		-- without one picked would be drawn in place of
		node.model:SetMaterialConfig(nil)
		prefab.Unsuppress()
	end
end

function META:OnSourceGameMounted()
	self:ApplyReplacement()
end

function META:OnEntityConstructed()
	self:ApplyReplacement()

	if self.Clip < 0 then self.Clip = self.ClipSize end

	if self.Rollable and self.Rarity == "" and network.HasAuthority() then
		event.Call("RollWeapon", self)
	end

	self:RefreshWorldState()
end

function META:GetDamageScale()
	return self.DamageMultiplier * (#self.Attributes > 0 and self.Strength or 1)
end

function META:GetTitle()
	return self.Title ~= "" and self.Title or self.DisplayName
end

function META:GetHolder()
	local parent = self.Owner:GetParent()
	return parent:IsValid() and parent.weapon_holder or nil
end

function META:IsHeld()
	return self:GetHolder() ~= nil
end

function META:IsEquipped()
	return self.Equipped ~= ""
end

function META:SetEquipped(where)
	if self.Equipped == where then return end

	self.Equipped = where

	if where == "" then self.Drawn = false end

	self:RefreshWorldState()
	local holder = self:GetHolder()
	local link = holder and holder.Owner.network

	if link and link.linked and not network.HasAuthority() then
		self.Owner:CallLocalEvent(where == "" and "OnWeaponHolster" or "OnWeaponEquip")
	end
end

function META:SetDrawn(drawn)
	if drawn then self.sheath_time = self.time + self.SheathDelay end

	if self.Drawn == drawn then return end

	self.Drawn = drawn
	self:RefreshWorldState()
end

function META:IsSheathed()
	return self.Sheath ~= "" and not self.Drawn
end

function META:GetDefaultPlace()
	if self.Mount ~= "hand" then return self.Mount end

	return self.Offhand and "left" or "right"
end

function META:CanEquip(where)
	if self.Mount ~= "hand" then return where == self.Mount end

	if where == "right" then return not self.Offhand end

	return where == "left" and not self.TwoHanded
end

function META:RefreshWorldState()
	local owner = self.Owner
	local held = self:IsHeld()
	local model = self:GetModel()

	if model then
		local sheathed = held and self:IsEquipped() and self:IsSheathed()
		local scale = 1

		if held then
			local character = owner:GetParent()
			scale = character_scale.Get(character) / character.transform:GetScale().y
		end

		prefab.Suppress()
		model.transform:SetScale(Vec3(scale, scale, scale))
		model.transform:SetAttachment(held and (sheathed and self.Sheath or SOCKETS[self.Equipped]) or "root")
		model.transform:SetPosition(sheathed and self.SheathOffset:Copy() or held and Vec3() or self.WorldCenter * -1)
		model.transform:SetRotation(sheathed and self.SheathRotation:Copy() or Quat(0, 0, 0, 1))
		model.visibility:SetVisible(not held)
		prefab.Unsuppress()
	end

	if not network.HasAuthority() then return end

	if held then
		if owner.rigid_body then owner:RemoveComponent("rigid_body") end
	elseif not owner.rigid_body then
		owner:EnsureComponent(
			"rigid_body",
			{
				Shape = BoxShape.New(self.WorldSize),
				MotionType = "dynamic",
				Mass = self.WorldMass,
				AutomaticMass = false,
				Friction = 0.6,
				LinearDamping = 0.05,
				AngularDamping = 0.2,
			}
		)
	end
end

function META:OnCanUse()
	if self:IsHeld() then return false end
end

function META:OnParent()
	self:RefreshWorldState()
end

function META:OnUnParent()
	self:RefreshWorldState()
end

function META:OnUsed(user)
	if self:IsHeld() or not network.HasAuthority() then return end

	return user.weapon_holder:Pickup(self.Owner)
end

function META:GetModel()
	local instance = self.Owner.prefab
	return instance and instance:GetNode("model")
end

-- how the hand is turned about its own axes to hold the weapon, away from pointing along the aim; nil when it is not
function META:GetHandTurn()
	return self.hand_turn
end

function META:GetMuzzle()
	return self.Owner.prefab:GetNode("muzzle")
end

function META:UpdateModel(visible)
	self:GetModel().visibility:SetVisible(visible)
end

function META:UsesAmmo()
	return self.AmmoType ~= "" or self.SecondaryAmmoType ~= ""
end

function META:GiveDefaultAmmo(holder)
	if self.AmmoType ~= "" then holder:GiveAmmo(self.AmmoType, self.DefaultAmmo) end

	if self.SecondaryAmmoType ~= "" then
		holder:GiveAmmo(self.SecondaryAmmoType, self.DefaultSecondaryAmmo)
	end
end

function META:GetReserve(kind)
	return self:GetHolder():GetAmmoCount(kind)
end

function META:HasPrimaryAmmo(count)
	count = count or 1

	if self.ClipSize > 0 then return self.Clip >= count end

	return self.AmmoType == "" or self:GetReserve(self.AmmoType) >= count
end

function META:HasSecondaryAmmo(count)
	return self.SecondaryAmmoType == "" or
		self:GetReserve(self.SecondaryAmmoType) >= (
			count or
			1
		)
end

function META:TakePrimaryAmmo(count)
	if not network.HasAuthority() then return end

	if self.ClipSize > 0 then
		self.Clip = self.Clip - count
	elseif self.AmmoType ~= "" then
		self:GetHolder():TakeAmmo(self.AmmoType, count)
	end
end

function META:TakeSecondaryAmmo(count)
	if not network.HasAuthority() or self.SecondaryAmmoType == "" then return end

	self:GetHolder():TakeAmmo(self.SecondaryAmmoType, count)
end

function META:CanReload()
	return self.ClipSize > 0 and
		not self.Reloading and
		self.Clip < self.ClipSize and
		self:GetReserve(self.AmmoType) > 0
end

function META:StartReload()
	if not network.HasAuthority() or not self:CanReload() then return false end

	self.Reloading = true
	self.reload_time = self.time + self.ReloadTime
	self:PlayReload()
	self.Owner:CallLocalEvent("OnWeaponReload")
	return true
end

-- how the holder moves while it reloads (see animations/reload.lua), by how it holds the weapon
function META:GetReloadAnimation()
	local holder = self:GetHolder()
	local other = holder:GetWeapon(self.Equipped == "left" and "right" or "left")

	if other and other ~= self.Owner then return "reload_dual" end

	if self.ReloadIncrement > 0 then return "reload_shell" end

	local name = "reload_" .. self.Stance

	if animations.Definitions[name] then return name end

	return self.TwoHanded and "reload_smg1" or "reload_pistol"
end

function META:PlayReload()
	local pose = self:GetHolder().Owner.character_pose

	if not pose then return end

	local rounds = 1

	if self.ReloadIncrement > 0 then
		local wanted = math.min(self.ClipSize - self.Clip, self:GetReserve(self.AmmoType))
		rounds = math.ceil(wanted / self.ReloadIncrement)
	end

	self.reload_animation = self:GetReloadAnimation()
	pose:PlayAction(self.reload_animation, self.ReloadTime * rounds)
end

function META:StopReload()
	if not self.Reloading then return end

	self.Reloading = false
	local holder = self:GetHolder()
	local pose = holder and holder.Owner.character_pose

	if
		pose and
		network.HasAuthority() and
		pose:GetActiveAction() == self.reload_animation
	then
		pose:RewindAction(RELOAD_STOP_TIME)
	end
end

function META:UpdateReload()
	if self.time < self.reload_time then return end

	local holder = self:GetHolder()
	local wanted = self.ClipSize - self.Clip

	if self.ReloadIncrement > 0 then
		wanted = math.min(wanted, self.ReloadIncrement)
	end

	self.Clip = self.Clip + holder:TakeAmmo(self.AmmoType, wanted)

	if
		self.ReloadIncrement > 0 and
		self:GetReserve(self.AmmoType) > 0 and
		self.Clip < self.ClipSize
	then
		self.reload_time = self.time + self.ReloadTime
		self.Owner:CallLocalEvent("OnWeaponReloadStep")
		return
	end

	self.Reloading = false
	self.Owner:CallLocalEvent("OnWeaponReloaded")
end

function META:OnWeaponHolster()
	self:StopReload()
end

function META:IsPrimaryDown(cmd)
	return usercmd.HasButton(cmd, BUTTON.ACTIVE) and
		usercmd.HasButton(cmd, self.PrimaryButton)
end

function META:WasPrimaryPressed(cmd)
	return usercmd.HasButton(cmd, BUTTON.ACTIVE) and
		usercmd.WasPressed(cmd, self.PrimaryButton)
end

function META:IsSecondaryDown(cmd)
	return usercmd.HasButton(cmd, BUTTON.ACTIVE) and
		usercmd.HasButton(cmd, self.SecondaryButton)
end

function META:WasSecondaryPressed(cmd)
	return usercmd.HasButton(cmd, BUTTON.ACTIVE) and
		usercmd.WasPressed(cmd, self.SecondaryButton)
end

function META:IsTertiaryDown(cmd)
	return usercmd.HasButton(cmd, BUTTON.ACTIVE) and
		usercmd.HasButton(cmd, self.TertiaryButton)
end

function META:WasTertiaryPressed(cmd)
	return usercmd.HasButton(cmd, BUTTON.ACTIVE) and
		usercmd.WasPressed(cmd, self.TertiaryButton)
end

local function fire(self, cmd, press, has_ammo, reload)
	if has_ammo then
		local delay = self.Owner:CallLocalEvent(press, cmd)

		if delay == false then return end

		return type(delay) == "number" and delay or self.FireRate / self.RateMultiplier,
		true
	end

	if network.HasAuthority() and not (reload and self:StartReload()) then
		self.Owner:CallLocalEvent("OnWeaponDryFire")
	end

	return self.DryFireDelay, false
end

local function run(
	self,
	dt,
	cmd,
	primary,
	secondary,
	tertiary,
	think,
	press_primary,
	press_secondary
)
	local owner = self.Owner
	self.time = self.time + dt

	if self.Drawn and self.Sheath ~= "" and self.time >= self.sheath_time then
		self:SetDrawn(false)
	end

	self.PrimaryButton = primary
	self.SecondaryButton = secondary
	self.TertiaryButton = tertiary or 0
	owner:CallLocalEvent(think, dt, cmd)

	if not usercmd.HasButton(cmd, BUTTON.ACTIVE) then return end

	local automatic = self.Automatic
	local primary_wanted = usercmd.WasPressed(cmd, primary) or automatic and usercmd.HasButton(cmd, primary)

	if self.Reloading then
		if self.ReloadIncrement > 0 and primary_wanted and self.Clip > 0 then
			self:StopReload()
		elseif network.HasAuthority() then
			self:UpdateReload()
			return
		else
			return
		end
	elseif usercmd.WasPressed(cmd, BUTTON.RELOAD) and self:StartReload() then
		return
	end

	if self.time >= self.next_primary and primary_wanted then
		local delay, fired = fire(self, cmd, press_primary, self:HasPrimaryAmmo(), true)

		if delay then self.next_primary = self.time + delay end

		if fired then
			local shooter = self:GetHolder().Owner
			local pose = shooter.character_pose

			if pose then pose:RegisterShot() end

			if self:UsesAmmo() then event.Call("WeaponFired", self.Owner, shooter) end
		end
	end

	if
		self.time >= self.next_secondary and
		(
			usercmd.WasPressed(cmd, secondary) or
			automatic and
			usercmd.HasButton(cmd, secondary)
		)
	then
		local delay = fire(self, cmd, press_secondary, self:HasSecondaryAmmo(), false)

		if delay then self.next_secondary = self.time + delay end
	end
end

function META:Think(dt, cmd, primary, secondary, tertiary)
	run(
		self,
		dt,
		cmd,
		primary,
		secondary,
		tertiary,
		"OnWeaponThink",
		"OnWeaponPrimary",
		"OnWeaponSecondary"
	)
end

function META:Predict(dt, cmd, primary, secondary, tertiary)
	run(
		self,
		dt,
		cmd,
		primary,
		secondary,
		tertiary,
		"OnWeaponPredictThink",
		"OnWeaponPredictPrimary",
		"OnWeaponPredictSecondary"
	)
end

return META:Register()
