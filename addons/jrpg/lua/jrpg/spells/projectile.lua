local magic_projectile = import("lua/components/magic_projectile.lua")
return {
	Mana = 15,
	Damage = 30,
	Range = 60,
	Cast = function(cast)
		return magic_projectile.Cast(
			cast.Origin,
			cast.Caster,
			cast.Direction,
			cast.Target,
			cast.TargetPoint,
			table.concat(cast.Elements, ","),
			cast.Damage,
			cast.Bow,
			cast.Weapon
		)
	end,
}
