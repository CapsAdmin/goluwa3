local Vec3 = import("goluwa/structs/vec3.lua")
local magic_strike = import("lua/components/magic_strike.lua")
local area_damage = import("lua/jrpg/area_damage.lua")
local actors = import("lua/actors.lua")
-- how far above the ground what is aimed at may be. Further up it goes off in the air
local DROP = 12
-- a wall that is aimed at is hit at its foot, this far in front of it
local WALL_GAP = 0.4
return {
	Mana = 35,
	Damage = 55,
	Range = 30,
	-- it leaves the staff upwards and comes down where it was aimed at
	Up = true,
	Cast = function(cast)
		local above = cast.Target and
			actors.GetCenter(cast.Target) or
			cast.TargetPoint - cast.Direction * WALL_GAP
		local position, normal = area_damage.FindGround(above, DROP)
		return magic_strike.Cast{
			Position = position or above,
			Normal = normal or Vec3(0, 1, 0),
			Radius = 2.5,
			Delay = 0.6,
			Damage = cast.Damage,
			Impulse = 6,
			Elements = cast.Elements,
			Attacker = cast.Caster,
			Weapon = cast.Weapon,
		}
	end,
}
