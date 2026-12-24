local bullets = import("lua/bullets.lua")
local hl2 = import("lua/hl2.lua")
local sounds = import("lua/sounds.lua")
local hl2_gun = {}

function hl2_gun.Gun(META, config)
	META:GetSet("Damage", config.Damage or 8)
	META:GetSet("Spread", config.Spread or 0.01)
	META:GetSet("Pellets", config.Pellets or 1)
	META:GetSet("Range", config.Range or 150)
	META:GetSet("Impulse", config.Impulse or 4)

	function META:GetCharacter()
		return self.Owner:GetParent()
	end

	function META:Shoot(cmd, pellets, spread, muzzle)
		local character = self:GetCharacter()
		bullets.Fire{
			Weapon = self.Owner,
			Attacker = character,
			Origin = hl2.GetEye(character),
			Direction = cmd.aim:GetForward(),
			Spread = spread or self.Spread,
			Count = pellets or self.Pellets,
			Range = self.Range,
			Damage = self.Damage,
			Impulse = self.Impulse,
			Muzzle = muzzle or config.Muzzle,
			HoleSize = config.HoleSize,
		}
	end

	function META:OnWeaponPredictPrimary(cmd)
		self:Shoot(cmd)
	end

	function META:OnWeaponPrimary(cmd)
		self:Shoot(cmd)
		self.Owner.weapon:TakePrimaryAmmo(1)
	end

	function META:OnWeaponReload()
		if config.ReloadSound then sounds.Emit(self.Owner, config.ReloadSound, 75, 1) end
	end

	function META:OnWeaponDryFire()
		if config.EmptySound then sounds.Emit(self.Owner, config.EmptySound, 70, 1) end
	end

	return META
end

return hl2_gun
