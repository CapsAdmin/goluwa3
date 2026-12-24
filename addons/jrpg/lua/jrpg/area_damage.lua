local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local damage = import("lua/damage.lua")
local actors = import("lua/actors.lua")
local damage_types = import("lua/jrpg/damage_types.lua")
-- spells that hit a place instead of someone
local area_damage = {}
local UP = Vec3(0, 1, 0)
local DOWN = Vec3(0, -1, 0)
-- what is left of the damage at the rim: whoever is inside of what was drawn on the ground is meant to feel it
local EDGE = 0.6
-- the middle of someone who stands on the rim is this much further away than the rim
local REACH = 1.1
local LIFT = 0.4
local OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}

-- only what stands still: nobody is cover for who is behind them, and no crate either, it is thrown out of the way
local function is_solid(entity, body)
	return not damage.GetVictim(entity).health and
		not entity.ragdoll and
		not (
			body and
			body:IsDynamic()
		)
end

-- the ground below a place, as a position and a normal, or nothing
function area_damage.FindGround(position, reach)
	local hit = physics.Sweep(position + UP * LIFT, DOWN * (reach + LIFT), 0, nil, is_solid, OPTIONS)

	if hit then return hit.point:Copy(), hit.normal:Copy() end
end

local function heals(elements)
	for _, name in ipairs(elements) do
		if damage_types.Get(name).Heals then return true end
	end

	return false
end

-- info = {Position, Normal, Radius, Damage, Impulse, Knockback, Elements, Attacker, Inflictor, Weapon}, on the authority. The attacker is
-- spared unless it heals. Returns how many it hit
function area_damage.Deal(info)
	local origin = info.Position + (info.Normal or UP) * LIFT
	local radius = info.Radius * REACH
	local hits = 0
	local spared = not heals(info.Elements) and info.Attacker or nil

	for _, victim in ipairs(actors.Find(info.Position, radius, spared)) do
		local center = actors.GetCenter(victim)
		local offset = center - origin

		if not physics.Sweep(origin, offset, 0, victim, is_solid, OPTIONS) then
			local out = Vec3(offset.x, 0, offset.z)
			local away = math.min(out:GetLength() / info.Radius, 1)
			local direction = (out / math.max(out:GetLength(), 0.01) * away + UP * 0.6):GetNormalized()
			hits = hits + 1
			damage.Deal(
				victim,
				{
					Attacker = info.Attacker,
					Inflictor = info.Inflictor,
					Weapon = info.Weapon,
					Damage = info.Damage * (1 - (1 - EDGE) * away),
					Type = "magic",
					Attributes = info.Elements,
					Position = center:Copy(),
					Normal = direction * -1,
					Force = direction * info.Impulse,
					Knockback = info.Knockback,
				}
			)
		end
	end

	for _, body in ipairs(physics.QueryBodiesInRadius(origin, radius)) do
		if body:IsDynamic() and not damage.GetVictim(body.Owner).health then
			local offset = body:GetPosition() - origin
			local distance = offset:GetLength()

			if distance < radius then
				local direction = (offset / math.max(distance, 0.01) + UP):GetNormalized()
				body:ApplyImpulse(
					direction * (info.Impulse * (1 - distance / radius) * body:GetMass()),
					body:GetPosition()
				)
			end
		end
	end

	return hits
end

return area_damage
