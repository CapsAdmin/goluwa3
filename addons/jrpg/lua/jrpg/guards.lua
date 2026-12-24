-- the guard somebody holds up, on the authority. Weapons set it and ModifyDamage in jrpg.lua reads it, with or
-- without rpg mode: {Weapon, Angle, Physical, Magic, Cost, Parry, Raised}
local guards = {}
local active = table.weak("k")

function guards.Set(entity, guard)
	active[entity] = guard
end

function guards.Get(entity)
	return active[entity]
end

return guards
