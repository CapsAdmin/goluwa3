local magic_beam = import("lua/components/magic_beam.lua")
return {
	-- to begin with, and then a second for as long as it is held
	Mana = 5,
	Drain = 25,
	-- a second
	Damage = 50,
	Range = 24,
	Cast = function(cast)
		return magic_beam.Cast{
			Caster = cast.Caster,
			Weapon = cast.Weapon,
			Move = cast.Move,
			Origin = cast.Origin,
			Direction = cast.Direction,
			Range = cast.Spell.Range,
			Drain = cast.Spell.Drain,
			Damage = cast.Damage,
			Elements = cast.Elements,
		}
	end,
}
