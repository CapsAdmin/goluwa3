local Vec3 = import("goluwa/structs/vec3.lua")
local magic_strike = import("lua/components/magic_strike.lua")
return {
	Mana = 30,
	Damage = 35,
	-- it goes into the ground through the staff and comes up around the caster
	Down = true,
	Cast = function(cast)
		return magic_strike.Cast{
			Position = cast.Caster.transform:GetPosition():Copy(),
			Normal = Vec3(0, 1, 0),
			Anchor = cast.Caster,
			Radius = 4,
			Delay = 0.4,
			Damage = cast.Damage,
			Impulse = 8,
			-- enough to take them off their feet, below about 6 they only slide
			Knockback = 6.5,
			Elements = cast.Elements,
			Attacker = cast.Caster,
			Weapon = cast.Weapon,
		}
	end,
}
