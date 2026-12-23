local bullets = import("lua/bullets.lua")
local hl2 = import("lua/hl2.lua")
local hl2_swing = import("lua/hl2_swing.lua")
local sounds = import("lua/sounds.lua")
local damage = import("lua/damage.lua")
local weapon_effects = import("lua/weapon_effects.lua")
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

-- hits what the weapon runs into on its way down, not what is in front when the button is pressed
function hl2_gun.Melee(META, config)
	META:GetSet("Damage", config.Damage)
	META:GetSet("Impulse", config.Impulse or 8)

	function META:OnWeaponPrimary()
		local character = self.Owner:GetParent()
		local pose = character.character_pose

		if pose then pose:PlayAction(hl2_swing.Action, hl2_swing.Duration) end

		sounds.EmitRandom(self.Owner, config.SwingSounds, 70)
		self.swing = hl2_swing.Start(character, config.Length)
		return config.Delay
	end

	function META:OnWeaponThink(dt, cmd)
		if not self.swing then return end

		local going = hl2_swing.Update(
			self.swing,
			dt,
			cmd.aim,
			function(hit, direction, victim)
				self:Strike(hit, direction, victim)
			end
		)

		if not going then self.swing = nil end
	end

	function META:OnWeaponHolster()
		self.swing = nil
	end

	function META:Strike(hit, direction, victim)
		local force = direction * self.Impulse
		hl2.DealHit(
			hit,
			{
				Attacker = self.Owner:GetParent(),
				Inflictor = self.Owner,
				Damage = self.Damage * self.Owner.weapon:GetDamageScale(),
				Type = config.DamageType or "generic",
				Attributes = self.Owner.weapon.Attributes,
				Force = force,
			}
		)
		local body = hl2.GetDynamicBody(hit)

		if body then body:ApplyImpulse(force, hit.point) end

		weapon_effects.Hit(self.Owner, hit.point, hit.normal, force, weapon_effects.GetSurface(hit))
		local paths = victim and config.FleshSounds or config.HitSounds
		sounds.EmitAt(hit.point, paths[math.random(#paths)], 80, math.randomf(0.95, 1.05), nil)
	end

	return META
end

return hl2_gun
